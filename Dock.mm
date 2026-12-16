#import "Dock.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>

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

    void draw(NSImage *atlas, int index, CGRect rect, double alpha) {
        if (alpha <= 0) return;
        auto &piece = pieces[index];
        if (!piece) {
            CGImageRef source = [atlas CGImageForProposedRect:nullptr context:nil hints:nil];
            if (!source) return;
            double w = CGImageGetWidth(source)/columns, h = CGImageGetHeight(source)/rows;
            piece = CGImageCreateWithImageInRect(source,CGRectMake(index%columns*w,index/columns*h,w,h));
            if (!piece) return;
        }
        CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
        CGContextSaveGState(ctx);
        CGContextSetAlpha(ctx,alpha);
        CGContextDrawImage(ctx,rect,piece);
        CGContextRestoreGState(ctx);
    }
};
}

@implementation ParachuteDock {
    NSImage *sky, *canopy, *numbers, *clouds;
    Sprites<5,4> digits;
    Sprites<4,2> puffs;
    NSTimer *timer;
    int current, previous;
    double changed, launched, flightStart, initial;
    BOOL enabled, reduced;
}

- (void)installInMenu:(NSMenu *)menu {
    NSMenuItem *toggle = [menu addItemWithTitle:@"Show in Dock" action:@selector(toggle:) keyEquivalent:@""];
    toggle.target = self;
    if ([NSUserDefaults.standardUserDefaults boolForKey:preference]) [self toggle:toggle];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(accessibilityChanged:)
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

- (void)accessibilityChanged:(NSNotification *)note { [self reset]; }

- (void)reset {
    reduced = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    previous = 0;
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
    previous = current;
    current = count;
    changed = now;
    [self refresh];
}

- (void)refresh {
    double now = CACurrentMediaTime();
    BOOL moving = !reduced && (now-changed < .63 || now-flightStart < (current ? .53 : .91));
    NSDockTile *tile = NSApp.dockTile;
    if (!enabled || (!current && !moving)) {
        [timer invalidate];
        timer = nil;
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
                [NSGraphicsContext saveGraphicsState];
                CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
                CGContextTranslateCTM(ctx,side<0 ? x : 512-x,y);
                CGContextRotateCTM(ctx,side*.23);
                puffs.draw(clouds,(i+layer*2+side+1)%8,NSMakeRect(-w/2,-w*.43,w,w*.61),opacity*fade*alpha[layer]);
                [NSGraphicsContext restoreGraphicsState];
            }
        }
    }
}

- (void)drawNumber:(int)value y:(double)y scale:(double)s opacity:(double)a blur:(double)blur {
    if (!value || !a) return;
    NSRect rect = NSMakeRect(256-192*s,256+y-144*s,384*s,288*s);
    digits.draw(numbers,value+9,rect,a*blur);
    digits.draw(numbers,value-1,rect,a*(1-blur));
}

- (void)drawRect:(NSRect)dirty {
    double now = CACurrentMediaTime(), age = reduced ? 2 : now-changed;
    double flight = reduced ? 1 : [self flight:now];
    CGContextRef ctx = NSGraphicsContext.currentContext.CGContext;
    CGContextSaveGState(ctx);
    CGContextScaleCTM(ctx,self.bounds.size.width/512,self.bounds.size.height/512);
    [sky drawInRect:NSMakeRect(0,0,512,512)];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(50,50,412,412) xRadius:110 yRadius:110] addClip];
    if (!reduced) [self drawClouds:now-launched opacity:unit((now-launched)/1.15)*flight];
    int dir = current && current<previous ? -1 : 1;
    double q = ease(age/.233), p = glide((age-(previous ? .044 : .155))/.475);
    [self drawNumber:previous y:dir*84*q scale:1-.23*q opacity:1-q blur:q];
    [self drawNumber:current y:-dir*94*(1-p) scale:.78+.22*p opacity:ease(p*1.32) blur:1-p];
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
