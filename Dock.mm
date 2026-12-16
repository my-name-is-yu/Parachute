#import "Dock.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>
#include "DockRaster.hpp"

namespace {
NSString *const preference = @"ShowInDock";
double unit(double t) { return std::clamp(t,0.,1.); }
double ease(double t) { t = unit(t); return t*t*(3-2*t); }
double glide(double t) {
    t = unit(t);
    return 1-(1+6.8*t)*std::exp(-6.8*t)*(1-t*t);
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

template<typename Draw>
void cloudsAt(double t, Draw draw) {
    for (int side : {-1,1}) {
        for (int layer = 0; layer < 3; layer++) {
            static constexpr double speed[] = {6,11,17}, width[] = {114,153,187};
            static constexpr double offset[] = {3,27,53}, alpha[] = {.47,.69,.83};
            double w = width[layer];
            for (int i=0; i<5; i++) {
                double a = std::fmod(t*speed[layer]+i*69+25*layer+side*18+345,345)-83;
                double x = side<0 ? a : 165-a;
                double fade = unit(std::min((x+20)/58,(221-x)/61));
                if (!fade) continue;
                double y = 77+.49*(std::abs(256-x)-45)-offset[layer]-5*std::sin(i*11+side+t*.53);
                draw((side>0 ? 15 : 0)+layer*5+i,(i+layer*2+side+1)%8,side<0 ? x : 512-x,y,w,side*.23,fade*alpha[layer]);
            }
        }
    }
}
}

@implementation ParachuteDock {
    NSImage *sky, *canopy, *numbers, *clouds;
    Sprites<5,4> digits;
    Sprites<4,2> puffs;
    NSTimer *timer;
    int current, previous, trailing;
    Pose departing, tail;
    double changed, launched, flightStart, initial;
    BOOL enabled, reduced, sleeping, inactive;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    std::unique_ptr<dock::Raster> raster;
#endif
}

- (void)installInMenu:(NSMenu *)menu {
    NSMenuItem *toggle = [menu addItemWithTitle:@"Show in Dock" action:@selector(toggle:) keyEquivalent:@""];
    toggle.target = self;
    if ([NSUserDefaults.standardUserDefaults boolForKey:preference]) [self toggle:toggle];
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    for (NSString *event in @[NSWorkspaceScreensDidSleepNotification, NSWorkspaceScreensDidWakeNotification,
                              NSWorkspaceSessionDidResignActiveNotification, NSWorkspaceSessionDidBecomeActiveNotification])
        [center addObserver:self selector:@selector(visibilityChanged:) name:event object:nil];
    [center addObserver:self selector:@selector(accessibilityChanged:)
        name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
}

- (void)toggle:(NSMenuItem *)sender {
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
    [self refresh];
}

- (void)accessibilityChanged:(NSNotification *)note { [self reset]; }

- (void)reset {
    reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    previous = trailing = 0;
    initial = current ? 1 : 0;
    launched = CACurrentMediaTime();
    changed = flightStart = launched-2;
    [self refresh];
}

- (void)stop {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    enabled = NO;
    [self refresh];
}

- (double)flight:(double)now {
    double t = now-flightStart;
    return current ? initial+(1-initial)*glide(t/.53) : initial*(1-glide((t-.065)/.845));
}

- (void)showCount:(int)count {
    count = std::clamp(count,0,10);
    if (count == current) return;
    double now = CACurrentMediaTime();
    if (!current || !count) {
        initial = [self flight:now];
        flightStart = now;
        if (!current && !initial) launched = now;
    }
    // Preserve in-flight poses if both cameras change in quick succession.
    Motion motion(current,previous,now-changed);
    trailing = motion.exit<1 ? previous : 0;
    tail = motion.leaving(departing);
    departing = motion.entering();
    previous = current;
    current = count;
    changed = now;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    // Bound decoded glyph storage, even after cycling through all counts.
    if (raster) for (int i=0;i<20;i++) {
        int value=i%10+1;
        if (value!=current && value!=previous && value!=trailing) raster->digits[i].pixels.reset();
    }
#endif
    [self refresh];
}

- (void)refresh {
    double now = CACurrentMediaTime();
    BOOL moving = !reduced && (now-changed < (previous ? .519 : .63) || now-flightStart < (current ? .53 : .91));
    NSDockTile *tile = NSApp.dockTile;
    if (!enabled || sleeping || inactive || (!current && !moving)) {
        [timer invalidate];
        timer = nil;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
        raster.reset();
#endif
        if (enabled && (sleeping || inactive)) return;
        if (tile.contentView == self) {
            tile.contentView = nil;
            digits.clear();
            puffs.clear();
            [tile display];
        }
        return;
    }
    if (tile.contentView != self) {
        sky = [NSImage imageNamed:@"Sky"];
        canopy = [NSImage imageNamed:@"Canopy"];
        numbers = [NSImage imageNamed:@"Counts"];
        clouds = [NSImage imageNamed:@"Clouds"];
        self.frame = (NSRect){NSZeroPoint,tile.size};
        tile.contentView = self;
    }
    [tile display];
    double interval = moving ? 1./60 : 1./8;
    if (reduced || timer.timeInterval != interval) {
        [timer invalidate];
        timer = nil;
        if (reduced) return;
        __weak ParachuteDock *weakSelf = self;
        timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *) { [weakSelf refresh]; }];
        [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    }
}

- (void)drawClouds:(double)t opacity:(double)opacity {
    cloudsAt(t,[&](int, int index,double x,double y,double w,double angle,double a) {
        [NSGraphicsContext saveGraphicsState];
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextTranslateCTM(ctx,x,y);
        CGContextRotateCTM(ctx,angle);
        puffs.draw(clouds,index,NSMakeRect(-w/2,-w*.43,w,w*.61),opacity*a);
        [NSGraphicsContext restoreGraphicsState];
    });
}

- (bool)drawNumbers:(double)age draw:(bool (^)(int, double, double, double))draw {
    Motion motion(current,previous,age);
    auto number = [&](int value, Pose p) {
        if (!value || !p.opacity) return true;
        if (p.blur>0 && !draw(value+9,p.y,p.scale,p.opacity*p.blur)) return false;
        return p.blur>=1 || draw(value-1,p.y,p.scale,p.opacity*(1-p.blur));
    };
    return number(trailing,motion.leaving(tail)) && number(previous,motion.leaving(departing))
        && number(current,motion.entering());
}

#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
- (bool)render:(dock::Pixel *)dst space:(CGColorSpaceRef)space age:(double)age flight:(double)flight wind:(double)t {
    if (!raster) raster.reset(new(std::nothrow) dock::Raster());
    if (!raster) return false;
    if (!raster->sky.pixels && !raster->prepare([sky CGImageForProposedRect:nullptr context:nil hints:nil],space))
        return false;
    auto &r = *raster;
    memcpy(dst,r.sky.pixels.get(),dock::side*dock::side*sizeof(*dst));
    bool ok = true;
    if (flight>0) cloudsAt(t,[&](int key,int index,double x,double y,double w,double angle,double alpha) {
        auto &cloud = r.clouds[key];
        if (!cloud.prepare(puffs.get(clouds,index),space,w,angle)) { ok=false; return; }
        r.stamp(dst,cloud,x+std::sin(angle)*w*.125,y-std::cos(angle)*w*.125,
                alpha*unit(t/1.15)*flight);
    });
    if (!ok || ![self drawNumbers:age draw:^bool(int index,double y,double scale,double alpha) {
        auto &digit = r.digits[index];
        if (!digit.load(digits.get(numbers,index),space)) return false;
        r.glyph(dst,digit,y,scale,alpha);
        return true;
    }]) return false;
    if (flight<1) {
        if (!r.canopy.pixels && !r.canopy.load([canopy CGImageForProposedRect:nullptr context:nil hints:nil],space)) return false;
        double sway=std::sin(flight*M_PI), size=512*(1-.18*flight);
        double angle=-.054*sway;
        r.blend(dst,r.canopy,256+14*sway+3*std::sin(angle)*size/512,
                259+358*flight-3*std::cos(angle)*size/512,size,size,angle,1);
    }
    return true;
}
#endif

- (void)drawRect:(NSRect)dirty {
    double now = CACurrentMediaTime(), age = reduced ? 2 : now-changed;
    double flight = reduced ? 1 : [self flight:now];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
#if defined(__ARM_FEATURE_FP16_VECTOR_ARITHMETIC)
    if (auto *dst = reduced ? nullptr : dock::surface(ctx,self.bounds)) {
        if ([self render:dst space:CGBitmapContextGetColorSpace(ctx) age:age flight:flight wind:now-launched]) return;
        CGContextClearRect(ctx,self.bounds);
    }
#endif
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,self.bounds.size.width/512,self.bounds.size.height/512);
    [sky drawInRect:NSMakeRect(0,0,512,512)];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(50,50,412,412) xRadius:110 yRadius:110] addClip];
    if (!reduced) [self drawClouds:now-launched opacity:unit((now-launched)/1.15)*flight];
    [self drawNumbers:age draw:^(int index,double y,double scale,double alpha) {
        NSRect rect = NSMakeRect(256-192*scale,256+y-144*scale,384*scale,288*scale);
        digits.draw(numbers,index,rect,alpha);
        return true;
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
