#import "Dock.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>
#include "DockRaster.hpp"

namespace {
struct ReleaseContext { void operator()(CGContextRef ctx) const { CGContextRelease(ctx); } };
NSString *const preference = @"ShowInDock";
double unit(double t) { return std::clamp(t,0.,1.); }
double ease(double t) { t = unit(t); return t*t*(3-2*t); }
double glide(double t) {
    t = unit(t);
    return 1-(1+6.8*t)*std::exp(-6.8*t)*(1-t*t);
}

// The named image cache outlives this view. Own the fallback images only
// while the Dock needs them, just like the mapped native artwork.
NSImage *fallbackImage(NSString *name) {
    NSURL *url=[NSBundle.mainBundle URLForResource:name withExtension:@"png"];
    return url ? [[NSImage alloc] initWithContentsOfURL:url] : nil;
}

// Crop only the frames that are used. CGImage uses top-down atlas coordinates.
template<int columns, int rows>
class Sprites {
    CGImageRef pieces[columns*rows] = {};
public:
    Sprites() = default;
    Sprites(const Sprites &) = delete;
    Sprites &operator=(const Sprites &) = delete;
    ~Sprites() { clear(); }

    void clear() {
        for (auto &piece : pieces) {
            if (piece) CGImageRelease(piece);
            piece = nullptr;
        }
    }

    CGImageRef get(NSImage *atlas, int index) {
        auto &piece = pieces[index];
        if (!piece) {
            CGImageRef source = [atlas CGImageForProposedRect:nullptr context:nil hints:nil];
            if (!source) return nullptr;
            double w = CGImageGetWidth(source)/columns, h = CGImageGetHeight(source)/rows;
            piece = CGImageCreateWithImageInRect(source,CGRectMake(index%columns*w,index/columns*h,w,h));
        }
        return piece;
    }

    void draw(NSImage *atlas, int index, CGRect rect, double alpha) {
        if (alpha <= 0) return;
        auto piece = get(atlas,index);
        if (!piece) return;
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx,alpha);
        CGContextDrawImage(ctx,rect,piece);
        CGContextRestoreGState(ctx);
    }
};

// A count change can arrive before the previous number is fully visible.
struct Pose {
    double y=0, scale=1, opacity=1, blur=0;
};

struct Motion {
    int direction;
    double progress, exit;
    Motion(int current, int previous, double age)
        : direction(current && current<previous ? -1 : 1),
          progress(glide((age-(previous ? .044 : .155))/.475)), exit(ease(age/.233)) {}

    Pose entering() const {
        return {-direction*94*(1-progress),.78+.22*progress,ease(progress*1.32),1-progress};
    }

    Pose leaving(Pose start) const {
        return {start.y*(1-exit)+direction*84*exit, start.scale*(1-exit)+.77*exit,
                start.opacity*(1-exit), start.blur*(1-exit)+exit};
    }
};

}

@implementation ParachuteDock {
    NSImage *sky, *canopy, *numbers, *clouds;
    NSGradient *countTint;
    Sprites<5,4> digits;
    Sprites<1,2> planes;
    id link; // CADisplayLink from macOS 14 onwards.
    NSTimer *timer;
    int current, previous, trailing;
    Pose departing, tail;
    double changed, flightStart, initial;
    dock::Wind wind;
    BOOL enabled, restoring, reduced, sleeping, inactive;
    bool acquiring;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    NSData *artwork;
    const dock::Atlas *raster; // Borrowed from artwork until discardArtwork.
    std::unique_ptr<CGContext,ReleaseContext> canvas;
    dock::Pixel *canvasPixels;
    double acquired;
#endif
}

- (void)installInMenu:(NSMenu *)menu {
    NSMenuItem *toggle = [menu addItemWithTitle:@"Show in Dock" action:@selector(toggle:) keyEquivalent:@""];
    toggle.target = self;
    // Switching to regular during launch loads extra AppKit resources for
    // the entire session. Restore the saved policy on the first main turn.
    if ([NSUserDefaults.standardUserDefaults boolForKey:preference]) {
        restoring=YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self->restoring) [self toggle:toggle];
        });
    }
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(screenChanged:)
        name:NSApplicationDidChangeScreenParametersNotification object:nil];
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *event in @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
                              NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification])
        [center addObserver:self selector:@selector(visibilityChanged:) name:event object:nil];
    [center addObserver:self selector:@selector(accessibilityChanged:)
        name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
}

- (void)toggle:(NSMenuItem *)sender {
    restoring=NO;
    BOOL show = !enabled;
    if (![NSApp setActivationPolicy:show ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory]) return;
    enabled = show;
    sender.state = show ? NSControlStateValueOn : NSControlStateValueOff;
    [NSUserDefaults.standardUserDefaults setBool:show forKey:preference];
    [self reset];
}

- (void)visibilityChanged:(NSNotification *)note {
    if ([note.name isEqual:NSWorkspaceScreensDidSleepNotification]) sleeping = YES;
    if ([note.name isEqual:NSWorkspaceScreensDidWakeNotification]) sleeping = NO;
    if ([note.name isEqual:NSWorkspaceSessionDidResignActiveNotification]) inactive = YES;
    if ([note.name isEqual:NSWorkspaceSessionDidBecomeActiveNotification]) inactive = NO;
    if (enabled) [self refresh];
}

- (void)accessibilityChanged:(NSNotification *)note {
    if (enabled && reduced!=NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) [self reset];
}

- (void)reset {
    double now=CACurrentMediaTime();
    if (!reduced && flightStart) wind=wind.advance(now-flightStart,current!=0);
    reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    previous = trailing = 0;
    initial = current ? 1 : 0;
    wind.speed=initial;
    changed=now-2;
    flightStart=now;
    [self refresh];
}

- (void)screenChanged:(NSNotification *)note {
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    canvas.reset();
#endif
    [link invalidate];
    link=nil;
    if (enabled) [self refresh];
}

- (void)stop {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    restoring=NO;
    if (enabled) {
        enabled=NO;
        [self refresh];
    }
}

- (double)flight:(double)now {
    double t = now-flightStart;
    return current ? initial+(1-initial)*glide(t/.53) : initial*(1-glide((t-.065)/.845));
}

- (void)showCount:(int)count {
    count = std::clamp(count,0,10);
    if (count == current) return;
    double now = CACurrentMediaTime();
    if (reduced) {
        wind.speed=count ? 1 : 0;
    } else if (!current || !count) {
        initial = [self flight:now];
        wind=wind.advance(now-flightStart,current!=0);
        flightStart = now;
    }
    // Preserve in-flight poses if both cameras change in quick succession.
    Motion motion(current,previous,now-changed);
    trailing = motion.exit<1 ? previous : 0;
    tail = motion.leaving(departing);
    departing = motion.entering();
    previous = current;
    current = count;
    changed = now;
    if (enabled) [self refresh];
}

- (void)stopUpdates {
    [link invalidate];
    link=nil;
    [timer invalidate];
    timer=nil;
    [self discardArtwork];
}

- (void)discardArtwork {
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    canvas.reset();
    raster=nullptr;
    artwork=nil;
#endif
    digits.clear();
    planes.clear();
    sky=canopy=numbers=clouds=nil;
    countTint=nil;
}

- (void)tick:(id)sender { [self refresh]; }

- (void)schedule:(BOOL)moving {
    if (moving) {
        if (link) return;
        if (@available(macOS 14.0,*)) {
            CADisplayLink *displayLink=[NSScreen.mainScreen displayLinkWithTarget:self selector:@selector(tick:)];
            if (displayLink) {
                link=displayLink;
                [timer invalidate];
                timer=nil;
                displayLink.preferredFrameRateRange=CAFrameRateRangeMake(60,60,60);
                [displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
                return;
            }
        }
    }
    [link invalidate];
    link=nil;
    double interval=moving ? 1./60 : dock::cloudInterval;
    if (timer.timeInterval==interval) return;
    [timer invalidate];
    __weak ParachuteDock *weakSelf=self;
    timer=[NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *) { [weakSelf refresh]; }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}

- (void)present:(NSDockTile *)tile at:(double)now {
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    // AppKit clears the entire tile and walks its view hierarchy for display.
    // Reuse only the exact backing captured during our own display call.
    // Let AppKit reacquire it on state changes and at least every four seconds.
    if (canvas && !reduced && acquired>=changed && now-acquired<4 &&
        dock::surface(canvas.get(),self.bounds)==canvasPixels) {
        auto weather=wind.advance(now-flightStart,current!=0);
        if ([self render:canvasPixels age:now-changed flight:[self flight:now] sky:weather reuse:true]) {
            CGContextFlush(canvas.get());
            return;
        }
    }
    canvas.reset();
#endif
    acquiring=true;
    [tile display];
    acquiring=false;
}

- (void)refresh {
    NSDockTile *tile=NSApp.dockTile;
    if (!enabled || sleeping || inactive) {
        [self stopUpdates];
        if (!enabled && tile.contentView==self) {
            tile.contentView=nil;
            [tile display];
        }
        return;
    }
    if (tile.contentView!=self) {
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        canvas.reset();
#endif
        self.autoresizingMask=NSViewWidthSizable | NSViewHeightSizable;
        self.frame=(NSRect){NSZeroPoint,tile.size};
        tile.contentView=self;
    }
    double now=CACurrentMediaTime();
    double target=current ? 1 : 0;
    BOOL flying=(initial!=target || wind.speed!=target) &&
        now-flightStart < (current ? dock::launchDuration : dock::returnDuration);
    BOOL moving=flying || now-changed < (previous ? .519 : dock::launchDuration);
    [self present:tile at:now];
    // Leave the landing frame installed without retaining the animation caches.
    if (reduced || (!current && !moving)) [self stopUpdates];
    else [self schedule:moving];
}

// Quartz fallback. Approximate the slow wind shear in short horizontal bands.
- (void)drawClouds:(dock::Wind)weather {
    auto ctx=NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,2,2);
    CGContextSetAlpha(ctx,weather.opacity());
    CGContextBeginTransparencyLayer(ctx,nullptr);
    constexpr int w=dock::panoramaWidth, h=dock::skyHeight, origin=dock::inset;
    dock::Drift drift(weather.phase);
    for (int plane=0;plane<2;plane++) {
        for (int y=0;y<h;y+=10) {
            int rows=std::min(10,h-y);
            double mid=y+(rows-1)*.5;
            dock::SkyRow row(mid);
            double x=dock::wrap(origin+(plane ? drift.front(row,mid) : drift.back(row)));
            double lift=plane ? weather.lift(mid) : 0;
            CGContextSaveGState(ctx);
            CGContextClipToRect(ctx,CGRectMake(origin,origin+h-y-rows,h,rows));
            planes.draw(clouds,plane,CGRectMake(origin-x,origin+lift,w,h),1);
            if (x+h>w) planes.draw(clouds,plane,CGRectMake(origin-x+w,origin+lift,w,h),1);
            CGContextRestoreGState(ctx);
        }
    }
    if (weather.speed>0) {
        using Tint=dock::CountTint;
        if (!countTint) {
            NSMutableArray<NSColor *> *stops=[NSMutableArray arrayWithCapacity:33];
            for (int i=0;i<=32;i++) {
                [stops addObject:[NSColor colorWithDisplayP3Red:Tint::red green:Tint::green
                    blue:Tint::blue alpha:Tint::opacity(i/32.)]];
            }
            countTint=[[NSGradient alloc] initWithColors:stops atLocations:nullptr
                                                 colorSpace:NSColorSpace.displayP3ColorSpace];
        }
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx,weather.speed);
        CGContextTranslateCTM(ctx,Tint::x,256-Tint::y);
        CGContextScaleCTM(ctx,Tint::radiusX,Tint::radiusY);
        [countTint drawFromCenter:NSZeroPoint radius:0 toCenter:NSZeroPoint radius:1 options:0];
        CGContextRestoreGState(ctx);
    }
    CGContextEndTransparencyLayer(ctx);
    CGContextRestoreGState(ctx);
}

- (void)drawNumbers:(double)age draw:(void (^)(int, double, double, double))draw {
    Motion motion(current,previous,age);
    auto number = [&](int value, Pose p) {
        if (!value || !p.opacity) return;
        if (p.blur>0) draw(value+9,p.y,p.scale,p.opacity*p.blur);
        if (p.blur<1) draw(value-1,p.y,p.scale,p.opacity*(1-p.blur));
    };
    number(trailing,motion.leaving(tail));
    number(previous,motion.leaving(departing));
    number(current,motion.entering());
}

#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
- (bool)render:(dock::Pixel *)dst age:(double)age flight:(double)flight sky:(dock::Wind)weather reuse:(bool)reuse {
    if (!raster) {
        NSURL *url=[NSBundle.mainBundle URLForResource:@"Dock" withExtension:@"rgba16f"];
        if (!url) return false;
        auto data=[[NSData alloc] initWithContentsOfURL:url options:NSDataReadingMappedAlways error:nil];
        raster=dock::Atlas::view(data.bytes,data.length);
        if (!raster) return false;
        artwork=data;
    }
    const auto &r=*raster;
    if (!reuse || weather.speed!=1) r.background(dst);
    r.skyAt(dst,weather);
    [self drawNumbers:age draw:^(int index,double y,double scale,double alpha) {
        r.glyph(dst,index,y,scale,alpha);
    }];
    if (flight<1) {
        double sway=std::sin(flight*M_PI), size=512*(1-.18*flight);
        double angle=-.054*sway;
        r.drawCanopy(dst,256+14*sway+3*std::sin(angle)*size/512,
                259+358*flight-3*std::cos(angle)*size/512,size,size,angle,1);
    }
    return true;
}
#endif

- (void)drawRect:(NSRect)dirty {
    [self drawTile];
    // AppKit can request another display long after the last landing.
    if (!acquiring && !link && !timer) [self discardArtwork];
}

- (void)drawTile {
    double now = CACurrentMediaTime(), age = reduced ? 2 : now-changed;
    double flight = reduced ? (current ? 1 : 0) : [self flight:now];
    dock::Wind weather=reduced ? wind : wind.advance(now-flightStart,current!=0);
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    if (canvas && canvas.get()!=ctx) canvas.reset();
    if (auto *dst=dock::surface(ctx,self.bounds)) {
        if ([self render:dst age:age flight:flight sky:weather reuse:false]) {
            if (acquiring && !reduced) {
                canvas.reset(CGContextRetain(ctx));
                canvasPixels=dst;
                acquired=now;
            }
            return;
        }
        CGContextClearRect(ctx,self.bounds);
    }
#endif
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,self.bounds.size.width/512,self.bounds.size.height/512);
    if (!sky) {
        sky=fallbackImage(@"Sky");
        canopy=fallbackImage(@"Canopy");
        numbers=fallbackImage(@"Counts");
        clouds=fallbackImage(@"Clouds");
    }
    [sky drawInRect:NSMakeRect(0,0,512,512)];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(50,50,412,412) xRadius:110 yRadius:110] addClip];
    [self drawClouds:weather];
    [self drawNumbers:age draw:^(int index,double y,double scale,double alpha) {
        NSRect rect = NSMakeRect(256-192*scale,256+y-144*scale,384*scale,288*scale);
        digits.draw(numbers,index,rect,alpha);
    }];
    if (flight<1) {
        double sway = std::sin(flight*M_PI);
        CGContextTranslateCTM(ctx,256+14*sway,259+358*flight);
        CGContextRotateCTM(ctx,-.054*sway);
        CGContextScaleCTM(ctx,1-.18*flight,1-.18*flight);
        [canopy drawInRect:NSMakeRect(-256,-259,512,512)];
    }
    CGContextRestoreGState(ctx);
}
@end
