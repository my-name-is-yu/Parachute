#import "Camera.h"
#import "Glyphs.h"
#import <QuartzCore/QuartzCore.h>
#import "Preview.h"
#include "Layout.hpp"

@implementation CameraView
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithWhite:0.09 alpha:1] setFill];
    NSRectFill(rect);
    NSString *label = [self.sourceName stringByAppendingString:@"  ·  Camera Off"];
    NSDictionary *style = @{NSFontAttributeName:[NSFont systemFontOfSize:self.bounds.size.width / 20 weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName:NSColor.whiteColor};
    NSSize size = [label sizeWithAttributes:style];
    [label drawAtPoint:NSMakePoint(NSMidX(self.bounds)-size.width/2, NSMidY(self.bounds)-size.height/2)
            withAttributes:style];
}
@end

enum Mode { Hidden, Card, Icon };
enum Grip { Move, Corner, Side, Edge };

// The panel is larger than the visible preview so edges are easy to grab.
static const double pad = 6, edgeGrip = 10, cornerGrip = 22;
// Self-tests apply every change at once and never touch saved positions.
static BOOL instant = NO;
struct InstantScope {
    BOOL old = instant;
    InstantScope() { instant = YES; }
    ~InstantScope() { instant = old; }
};
static BOOL reduceMotion() { return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion; }

// A display a preview can sit on. Parachute's own virtual displays are left out:
// anything placed on them would show up in the camera feed.
struct Place {
    NSString *key;
    CGRect frame, area;
    CGDirectDisplayID display;
};
static std::vector<CGDirectDisplayID> privateDisplays;
// Self-tests stand in their own display arrangement.
static const std::vector<Place> *testPlaces = nullptr;
// Display IDs change between launches, so the remembered display is named by
// vendor, model and serial number instead.
static NSString *displayKey(CGDirectDisplayID display) {
    return [NSString stringWithFormat:@"%u-%u-%u", CGDisplayVendorNumber(display),
            CGDisplayModelNumber(display), CGDisplaySerialNumber(display)];
}
static std::vector<Place> places() {
    if (testPlaces) return *testPlaces;
    std::vector<Place> list;
    for (NSScreen *screen in NSScreen.screens) {
        CGDirectDisplayID display = [screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue];
        if (std::find(privateDisplays.begin(), privateDisplays.end(), display) != privateDisplays.end()) continue;
        // Identical monitors without serial numbers share a key; number the later ones.
        NSString *key = displayKey(display);
        int same = 0;
        for (const Place &place : list)
            if ([place.key isEqualToString:key] || [place.key hasPrefix:[key stringByAppendingString:@"#"]]) same++;
        if (same) key = [NSString stringWithFormat:@"%@#%d", key, same+1];
        list.push_back({key, screen.frame, screen.visibleFrame, display});
    }
    if (list.empty()) {
        NSScreen *main = NSScreen.screens.firstObject;
        list.push_back({@"main", main.frame, main.visibleFrame, CGMainDisplayID()});
    }
    return list;
}
static std::vector<CGRect> frames(const std::vector<Place> &list) {
    std::vector<CGRect> result;
    for (const Place &place : list) result.push_back(place.frame);
    return result;
}
static NSCursor *resizeCursor(BOOL left, BOOL right, BOOL bottom, BOOL top) {
    if (@available(macOS 15.0, *)) {
        NSUInteger position = 0;
        if (left) position |= NSCursorFrameResizePositionLeft;
        if (right) position |= NSCursorFrameResizePositionRight;
        if (bottom) position |= NSCursorFrameResizePositionBottom;
        if (top) position |= NSCursorFrameResizePositionTop;
        return [NSCursor frameResizeCursorFromPosition:(NSCursorFrameResizePosition)position inDirections:NSCursorFrameResizeDirectionsAll];
    }
    return (bottom || top) && !left && !right ? NSCursor.resizeUpDownCursor : NSCursor.resizeLeftRightCursor;
}

@interface Preview ()
@property Camera *camera;
@property(copy) NSString *sourceName;
@property NSPanel *panel;
@property NSMenu *menu;
@property BOOL phone;
@property(weak) Preview *peer;
@property Mode mode;
@property NSRect area, cardFrame, iconFrame;
@property CameraView *card;
@property NSView *body;
@property NSImageView *glyph;
@property NSButton *fold, *hide, *dismiss;
@property NSTextField *name;
@property NSTimer *motion;
@property(copy) void (^finishMotion)(void);
@property NSTimeInterval restoredAt;
@property double pinchWidth;
@property BOOL pinchOpened;
@property BOOL hovered;
// Whether the card was last settled into a corner rather than placed freely.
@property BOOL cornered;
@property BOOL behind;
// The display the preview is on, the one it was last put on, and the one a
// gesture started on.
@property(copy) NSString *here, *home, *grabbedOn;
- (BOOL)enterDisplayAt:(NSPoint)point;
- (void)show:(Mode)mode;
- (NSRect)shown;
- (void)place:(NSRect)frame;
- (void)droppedWithVelocity:(NSPoint)velocity moved:(NSPoint)moved free:(BOOL)free;
- (void)pinch:(double)scale phase:(NSEventPhase)phase;
- (void)pointerInside:(BOOL)inside;
- (void)toggleSize;
- (void)stopMotion;
- (void)finishTransition;
- (void)fadeControls:(BOOL)visible;
- (void)carry;
@end

@interface Surface : NSView
@property(weak) Preview *owner;
@end

// Recent pointer positions, for the release velocity.
struct Track {
    static constexpr int size = 8;
    NSPoint points[size];
    NSTimeInterval times[size];
    int count = 0;
    void clear() { count = 0; }
    void add(NSPoint p, NSTimeInterval t) {
        if (count == size) {
            std::copy(points+1, points+size, points);
            std::copy(times+1, times+size, times);
            count--;
        }
        points[count] = p;
        times[count++] = t;
    }
    // Points per second over the last 80 ms, or zero if the pointer had stopped.
    NSPoint velocity(NSTimeInterval now) const {
        if (count < 2 || now - times[count-1] > .05) return NSZeroPoint;
        int i = count-2;
        while (i > 0 && times[count-1] - times[i-1] <= .08) i--;
        double dt = times[count-1] - times[i];
        if (dt <= 0) return NSZeroPoint;
        return NSMakePoint((points[count-1].x-points[i].x)/dt, (points[count-1].y-points[i].y)/dt);
    }
};

@implementation Surface {
    NSPoint start;
    NSRect initial;
    Grip grip;
    BOOL left, bottom, moved, pressed, scrolling, interrupted, grabbed;
    NSTimeInterval pointerMoved;
    NSPoint offset, travel;
    Track track;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (NSView *)hitTest:(NSPoint)p {
    NSView *hit = [super hitTest:p];
    return [hit isKindOfClass:NSButton.class] ? hit : hit ? self : nil;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited|NSTrackingMouseMoved
        owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event {
    pointerMoved = event.timestamp;
    [self.owner fadeControls:YES];
    [self.owner pointerInside:YES];
}
- (void)mouseMoved:(NSEvent *)event { pointerMoved = event.timestamp; }
- (void)mouseExited:(NSEvent *)event {
    [self.owner fadeControls:NO];
    [self.owner pointerInside:NO];
}
- (void)resetCursorRects {
    NSRect b = self.bounds;
    [self addCursorRect:b cursor:self.owner.mode == Icon ? NSCursor.arrowCursor : NSCursor.openHandCursor];
    if (self.owner.mode != Card) return;
    double g = pad+edgeGrip, w = b.size.width, h = b.size.height;
    [self addCursorRect:NSMakeRect(0,0,g,h) cursor:resizeCursor(YES,NO,NO,NO)];
    [self addCursorRect:NSMakeRect(w-g,0,g,h) cursor:resizeCursor(NO,YES,NO,NO)];
    [self addCursorRect:NSMakeRect(0,0,w,g) cursor:resizeCursor(NO,NO,YES,NO)];
    [self addCursorRect:NSMakeRect(0,h-g,w,g) cursor:resizeCursor(NO,NO,NO,YES)];
    double c = pad+cornerGrip;
    for (int i=0; i<4; i++)
        [self addCursorRect:NSMakeRect(i&1 ? w-c : 0, i&2 ? h-c : 0,c,c) cursor:resizeCursor(!(i&1),i&1,!(i&2),i&2)];
    for (NSButton *button in @[self.owner.fold,self.owner.hide])
        [self addCursorRect:[self convertRect:button.frame fromView:button.superview] cursor:NSCursor.arrowCursor];
}
- (void)mouseDown:(NSEvent *)event {
    // A click completes a show, hide or collapse at once; a spring keeps running until a drag starts.
    [self.owner finishTransition];
    start = [self.window convertPointToScreen:event.locationInWindow];
    initial = self.owner.shown;
    NSRect area = self.owner.area;
    NSPoint p = event.locationInWindow;
    double x = p.x-pad, y = p.y-pad, w = initial.size.width, h = initial.size.height;
    BOOL nearX = x < edgeGrip || x > w-edgeGrip, nearY = y < edgeGrip || y > h-edgeGrip;
    BOOL cornerX = x < cornerGrip || x > w-cornerGrip, cornerY = y < cornerGrip || y > h-cornerGrip;
    grip = self.owner.mode != Card ? Move : cornerX && cornerY ? Corner : nearX ? Side : nearY ? Edge : Move;
    left = x < w/2;
    bottom = y < h/2;
    // On a side or top/bottom edge, keep the side nearest the screen edge anchored.
    if (grip == Side) bottom = NSMidY(initial) > NSMidY(area);
    if (grip == Edge) left = NSMidX(initial) > NSMidX(area);
    moved = NO;
    pressed = YES;
    self.owner.grabbedOn = self.owner.here;
    grabbed = grip == Move && self.owner.mode == Card;
    if (grabbed) [NSCursor.closedHandCursor push];
    travel = NSZeroPoint;
    track.clear();
    track.add(start, event.timestamp);
}
- (void)followDelta:(NSPoint)delta {
    double dx = delta.x, dy = delta.y;
    // The hover controls step aside while the preview is moving.
    if (NSEqualPoints(travel,NSZeroPoint)) [self.owner fadeControls:NO];
    travel = NSMakePoint(dx,dy);
    // The preview belongs to the display under the pointer, or under its middle
    // when two fingers move it, and shrinks if it is too big for that display.
    NSPoint probe = scrolling ? NSMakePoint(NSMidX(initial)+dx,NSMidY(initial)+dy) : NSMakePoint(start.x+dx,start.y+dy);
    if (grip == Move && [self.owner enterDisplayAt:probe] && self.owner.mode == Card) {
        double w = MIN(NSWidth(initial),layout::widest(self.owner.area));
        initial = NSInsetRect(initial,(NSWidth(initial)-w)/2,(NSHeight(initial)-w*9/16)/2);
    }
    NSRect area = self.owner.area;
    NSRect next = grip == Corner ? layout::resize(initial,area,left,bottom,dx,dy)
                : grip != Move ? layout::resizeEdge(initial,area,grip == Side,left,bottom,dx,dy)
                : layout::fitLoose(NSOffsetRect(initial,dx,dy),area);
    [self.owner place:next];
    if (self.owner.mode == Card) {
        self.owner.cardFrame = next;
        self.owner.iconFrame = NSZeroRect;
    } else {
        self.owner.iconFrame = next;
        self.owner.cardFrame = layout::swapSize(next,self.owner.cardFrame.size,area);
        [self.owner carry];
    }
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
    double dx = point.x-start.x, dy = point.y-start.y;
    if (!moved && hypot(dx,dy)<3) return;
    if (!moved && self.owner.motion) {
        // Pick the preview up where the spring has carried it.
        [self.owner stopMotion];
        initial = self.owner.shown;
        start = point;
        dx = dy = 0;
    }
    moved = YES;
    track.add(point, event.timestamp);
    [self followDelta:NSMakePoint(dx,dy)];
}
// Two fingers on the trackpad move the preview without clicking. Momentum
// events are ignored; the release velocity decides where it goes instead.
- (void)scrollWheel:(NSEvent *)event {
    if (!event.hasPreciseScrollingDeltas || event.momentumPhase != NSEventPhaseNone ||
        self.owner.mode == Hidden || pressed) return;
    if (event.phase & NSEventPhaseBegan) {
        // Only a swipe that starts once the pointer has come to rest on the preview
        // moves it, so scrolling the page underneath doesn't send it flying.
        if (event.timestamp - pointerMoved < layout::restBeforeSwipe) return;
        [self.owner finishTransition];
        // Touching stops a settling preview where it is, under the fingers.
        interrupted = self.owner.motion != nil;
        [self.owner stopMotion];
        grip = Move;
        initial = self.owner.shown;
        self.owner.grabbedOn = self.owner.here;
        offset = travel = NSZeroPoint;
        scrolling = YES;
        track.clear();
        track.add(offset, event.timestamp);
        return;
    }
    if (!scrolling) return;
    if (event.phase & NSEventPhaseChanged) {
        double sign = event.directionInvertedFromDevice ? 1 : -1;
        offset.x += sign*event.scrollingDeltaX;
        offset.y -= sign*event.scrollingDeltaY;
        track.add(offset, event.timestamp);
        [self followDelta:offset];
    } else if (event.phase & (NSEventPhaseEnded|NSEventPhaseCancelled)) {
        scrolling = NO;
        if (hypot(offset.x,offset.y) < 3 && !interrupted) return;
        [self.owner droppedWithVelocity:track.velocity(event.timestamp) moved:offset
            free:(event.modifierFlags & NSEventModifierFlagCommand) != 0];
    }
}
- (void)magnifyWithEvent:(NSEvent *)event {
    if (self.owner.mode == Hidden || pressed || scrolling) return;
    [self.owner pinch:event.magnification phase:event.phase];
}
- (void)mouseUp:(NSEvent *)event {
    if (grabbed) [NSCursor pop];
    grabbed = NO;
    pressed = NO;
    if (moved) {
        BOOL move = grip == Move;
        [self.owner droppedWithVelocity:move ? track.velocity(event.timestamp) : NSZeroPoint
            moved:move ? travel : NSZeroPoint free:(event.modifierFlags & NSEventModifierFlagCommand) != 0];
    } else if (self.owner.mode == Icon) {
        self.owner.restoredAt = event.timestamp;
        [self.owner show:Card];
    } else if (event.clickCount == 2 && event.timestamp-self.owner.restoredAt > NSEvent.doubleClickInterval)
        [self.owner toggleSize];
}
@end

@implementation Preview
- (NSString *)key:(NSString *)name { return [NSString stringWithFormat:@"Preview.%@.%@", _phone ? @"iPhone" : @"Mac", name]; }
- (void)resetFrame {
    const double m = layout::margin;
    double w = MIN(layout::smallWidth, MIN(_area.size.width,_area.size.height*16/9)-2*m);
    _cardFrame = NSMakeRect(NSMaxX(_area)-w-m, NSMinY(_area)+m,w,w*9/16);
    if (_phone) _cardFrame.origin.y += _cardFrame.size.height + m;
    _iconFrame = NSZeroRect;
}
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone {
    if (!(self = [super init])) return nil;
    _area = screen.visibleFrame;
    _phone = phone;
    // Saved frames are relative to the display they were saved on.
    NSUserDefaults *saves = NSUserDefaults.standardUserDefaults;
    _home = [saves stringForKey:[self key:@"display"]];
    NSString *savedArea = [saves stringForKey:[self key:@"area"]];
    if (savedArea && NSRectFromString(savedArea).size.width > 0) _area = NSRectFromString(savedArea);
    _restoredAt = -INFINITY;
    _cornered = YES;
    [self resetFrame];
    // Earlier versions saved the frame as PreviewFrame.Mac.
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:[self key:@"frame"]]
        ?: [NSUserDefaults.standardUserDefaults stringForKey:_phone ? @"PreviewFrame.iPhone" : @"PreviewFrame.Mac"];
    NSRect frame = saved ? NSRectFromString(saved) : NSZeroRect;
    if (frame.size.width >= 100) {
        double w = MIN(frame.size.width, MIN(_area.size.width,_area.size.height*16/9)-2*layout::margin);
        frame.size = NSMakeSize(w,w*9/16);
        _cardFrame = layout::fit(frame,_area);
    }
    // A freely placed icon comes back where it was left.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *icon = [defaults stringForKey:[self key:@"icon"]];
    NSRect iconFrame = icon ? NSRectFromString(icon) : NSZeroRect;
    if ([defaults objectForKey:[self key:@"cornered"]]) _cornered = [defaults boolForKey:[self key:@"cornered"]];
    if (iconFrame.size.width == layout::iconSize) _iconFrame = layout::fit(iconFrame,_area);
    [self moveTo:self.homePlace];
    _sourceName = display.sourceName;
    _menu = menu;
    _camera = [[Camera alloc] initWithDisplay:display menu:menu phone:phone];
    [_menu addItem:NSMenuItem.separatorItem];
    NSInteger modeTag = 1;
    for (NSString *title in @[@"Hide Preview", @"Show Preview", @"Collapse to Icon"]) {
        NSMenuItem *entry = [_menu addItemWithTitle:title action:@selector(selectMode:) keyEquivalent:@""];
        entry.target = self;
        entry.tag = modeTag++;
    }
    [self show:Hidden];
    return self;
}
- (void)createPanel {
    _panel = [[NSPanel alloc] initWithContentRect:NSInsetRect(_cardFrame,-pad,-pad)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.level = NSFloatingWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    Surface *surface = [[Surface alloc] initWithFrame:NSMakeRect(0,0,_cardFrame.size.width+2*pad,_cardFrame.size.height+2*pad)];
    surface.owner = self;
    surface.accessibilityElement = YES;
    surface.accessibilityRole = NSAccessibilityGroupRole;
    surface.accessibilityLabel = [_sourceName stringByAppendingString:@" Preview"];
    surface.wantsLayer = YES;
    // Nearly invisible, but not fully clear, so the grab margin receives clicks.
    surface.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:.02].CGColor;
    _panel.contentView = surface;
    _body = [[NSView alloc] initWithFrame:NSInsetRect(surface.bounds,pad,pad)];
    _body.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _body.wantsLayer = YES;
    _body.layer.masksToBounds = YES;
    _body.layer.cornerCurve = kCACornerCurveContinuous;
    _body.layer.cornerRadius = layout::cornerRadius(_cardFrame.size.height);
    _body.layer.borderWidth = 1;
    _body.layer.borderColor = [NSColor colorWithWhite:1 alpha:.24].CGColor;
    _body.layer.backgroundColor = [NSColor colorWithWhite:.11 alpha:.96].CGColor;
    [surface addSubview:_body];
    _card = [[CameraView alloc] initWithFrame:_body.bounds];
    _card.sourceName = _sourceName;
    _card.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _card.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    [_body addSubview:_card];
    _glyph = [NSImageView imageViewWithImage:glyph::templateImage(_phone ? glyph::Phone : glyph::Laptop,18,_sourceName)];
    _glyph.contentTintColor = NSColor.whiteColor;
    _glyph.frame = NSMakeRect(NSMidX(_body.bounds)-9,NSMidY(_body.bounds)-9,18,18);
    _glyph.autoresizingMask = NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
    _glyph.alphaValue = 0;
    [_body addSubview:_glyph];
    _name = [NSTextField labelWithString:_sourceName];
    _name.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    _name.textColor = NSColor.whiteColor;
    _name.alignment = NSTextAlignmentCenter;
    _name.frame = NSMakeRect(0,3,layout::iconSize,14);
    _name.alphaValue = 0;
    _name.hidden = YES;
    [_body addSubview:_name];
    // Top left, close button at the corner, like window controls.
    _hide = [self control:glyph::Close title:@"Hide Preview" x:8 action:@selector(hideCard:)];
    _fold = [self control:glyph::Collapse title:@"Collapse to Icon" x:8+glyph::controlSize+6 action:@selector(foldCard:)];
    _dismiss = [self control:glyph::Close title:@"Hide Preview" x:8 action:@selector(hideCard:)];
    _dismiss.autoresizingMask = NSViewNotSizable;
    _dismiss.imageScaling = NSImageScaleProportionallyDown;
}
- (NSButton *)control:(glyph::Kind)kind title:(NSString *)title x:(double)x action:(SEL)action {
    NSButton *button = [NSButton buttonWithImage:glyph::controlImage(kind,title) target:self action:action];
    button.toolTip = title;
    button.bordered = NO;
    button.imageScaling = NSImageScaleNone;
    NSRect b = _body.bounds;
    button.frame = NSMakeRect(x,b.size.height-8-glyph::controlSize,glyph::controlSize,glyph::controlSize);
    button.autoresizingMask = NSViewMaxXMargin|NSViewMinYMargin;
    button.hidden = YES;
    button.alphaValue = 0;
    [_body addSubview:button];
    return button;
}
- (void)selectMode:(NSMenuItem *)sender { [self show:(Mode)(sender.tag-1)]; }
- (void)foldCard:(id)sender { [self show:Icon]; }
- (void)hideCard:(id)sender { [self show:Hidden]; }
- (NSRect)shown { return NSInsetRect(_panel.frame,pad,pad); }
- (void)place:(NSRect)frame {
    [_panel setFrame:NSInsetRect(frame,-pad,-pad) display:YES];
    [self updateCorners];
}
// Corners grow with the card and become a circle as it turns into an icon.
- (void)updateCorners {
    double h = NSHeight(self.shown), card = layout::cornerRadius(h);
    _body.layer.cornerRadius = MIN(card + (h/2-card)*self.iconness, h/2);
}
- (NSRect)occupied {
    if (!_panel.visible || _mode == Hidden) return NSZeroRect;
    return _mode == Card ? _cardFrame : _iconFrame;
}
// 0 shows the card and 1 shows the icon.
- (double)iconness { return _glyph.alphaValue; }
- (void)morph:(double)icon {
    _card.alphaValue = 1-icon;
    _glyph.alphaValue = icon;
    [self updateCorners];
}
- (void)stopMotion {
    [_motion invalidate];
    _motion = nil;
    _finishMotion = nil;
}
- (void)finishTransition {
    void (^finish)(void) = _finishMotion;
    if (!finish) return;
    [self stopMotion];
    finish();
}
// Window frames can't take a Core Animation spring, so a timer drives the frame directly.
// Springs settle in about a third of a second; appearing takes 0.15 s, other changes 0.2 s.
- (void)animateTo:(NSRect)frame alpha:(double)alpha icon:(double)icon spring:(BOOL)spring done:(void (^)(void))done {
    [self animateTo:frame alpha:alpha icon:icon spring:spring velocity:NSZeroPoint done:done];
}
- (void)animateTo:(NSRect)frame alpha:(double)alpha icon:(double)icon velocity:(NSPoint)velocity done:(void (^)(void))done {
    [self animateTo:frame alpha:alpha icon:icon spring:YES velocity:velocity done:done];
}
- (void)animateTo:(NSRect)frame alpha:(double)alpha icon:(double)icon spring:(BOOL)spring
         velocity:(NSPoint)velocity done:(void (^)(void))done {
    [self stopMotion];
    // With Reduce Motion on, the preview changes place and size at once and only fades.
    if (reduceMotion() && !instant) {
        if (alpha > 0) [self place:frame];
        else frame = self.shown;
        spring = NO;
    }
    NSRect from = self.shown;
    // The throw's speed along the path, as a fraction of the distance per second.
    double px = NSMinX(frame)-NSMinX(from), py = NSMinY(frame)-NSMinY(from), d2 = px*px+py*py;
    double v0 = d2 > 1 ? MIN(MAX((velocity.x*px+velocity.y*py)/d2,0.),40.) : 0;
    double fromAlpha = _panel.alphaValue, fromIcon = self.iconness;
    double duration = alpha > fromAlpha ? .15 : .2;
    void (^apply)(double) = ^(double p) {
        double q = MIN(MAX(p,0.),1.);
        [self place:layout::lerp(from,frame,p)];
        self.panel.alphaValue = fromAlpha + (alpha-fromAlpha)*q;
        [self morph:fromIcon + (icon-fromIcon)*q];
        [self.panel invalidateShadow];
    };
    if (instant) {
        apply(1);
        if (done) done();
        return;
    }
    double distance = MAX(MAX(fabs(NSMinX(frame)-NSMinX(from)),fabs(NSMinY(frame)-NSMinY(from))),
                          MAX(fabs(NSWidth(frame)-NSWidth(from)),fabs(NSHeight(frame)-NSHeight(from))));
    CFTimeInterval began = CACurrentMediaTime();
    if (!spring) _finishMotion = ^{
        apply(1);
        if (done) done();
    };
    __weak Preview *weakSelf = self;
    _motion = [NSTimer timerWithTimeInterval:1./120 repeats:YES block:^(NSTimer *timer) {
        double t = CACurrentMediaTime()-began;
        double p = spring ? layout::spring(t,v0) : layout::easeOut(t/duration);
        BOOL settled = spring ? t > .9 || (t > .1 && fabs(1-p)*distance < .25) : t >= duration;
        Preview *strong = weakSelf;
        if (!strong) { [timer invalidate]; return; }
        apply(settled ? 1 : p);
        if (!settled) return;
        [timer invalidate];
        if (strong.motion == timer) [strong stopMotion];
        if (done) done();
    }];
    [NSRunLoop.currentRunLoop addTimer:_motion forMode:NSRunLoopCommonModes];
}
- (void)fadeControls:(BOOL)visible {
    if (!_fold) return;
    if (visible && _mode == Hidden) return;
    BOOL icon = _mode == Icon;
    // The close mark sits on the outer edge, away from the icon peeking out behind,
    // and the camera name on the other edge, with the mark nudged away from it.
    BOOL top = NSMidY(self.shown) > NSMidY(_area);
    if (icon) {
        NSRect b = _body.bounds;
        BOOL right = NSMidX(self.shown) > NSMidX(_area);
        _dismiss.frame = NSMakeRect(right ? 2 : NSWidth(b)-20, top ? NSHeight(b)-20 : 2, 18, 18);
        _name.frame = NSMakeRect(0, top ? 3 : NSHeight(b)-17, NSWidth(b), 14);
    }
    double nudge = visible && icon ? (top ? 5 : -5) : 0;
    NSRect mark = NSMakeRect(NSMidX(_body.bounds)-9,NSMidY(_body.bounds)-9+nudge,18,18);
    if (instant) _glyph.frame = mark;
    else [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .15;
        self.glyph.animator.frame = mark;
    }];
    NSArray *shown = !visible ? @[] : icon ? @[_dismiss,_name] : @[_fold,_hide];
    for (NSView *button in @[_fold,_hide,_dismiss,_name]) {
        if (visible && ![shown containsObject:button]) continue;
        if (visible) button.hidden = NO;
        if (instant) {
            button.alphaValue = visible;
            button.hidden = !visible;
            continue;
        }
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = visible ? .15 : .2;
            button.animator.alphaValue = visible;
        } completionHandler:^{
            if (!visible && button.alphaValue == 0) button.hidden = YES;
        }];
    }
}
// The display the preview belongs on: the one it was last put on while that is
// connected, otherwise the main display.
- (Place)homePlace {
    std::vector<Place> list = places();
    for (const Place &place : list)
        if ([place.key isEqualToString:_home]) return place;
    return list.front();
}
// Take the card and icon spots along to another display.
- (void)moveTo:(const Place &)place {
    if (!NSEqualRects(place.area,_area)) {
        _cardFrame = layout::moveBetween(_cardFrame,_area,place.area,_cornered);
        if (!NSIsEmptyRect(_iconFrame)) _iconFrame = layout::moveBetween(_iconFrame,_area,place.area,_cornered);
        _area = place.area;
    }
    _here = place.key;
}
- (BOOL)enterDisplayAt:(NSPoint)point {
    std::vector<Place> list = places();
    int i = layout::screenAt(frames(list),point);
    if (i < 0 || [list[i].key isEqualToString:_here]) return NO;
    _area = list[i].area;
    _here = list[i].key;
    double w = MIN(NSWidth(_cardFrame),layout::widest(_area));
    _cardFrame.size = NSMakeSize(w,w*9/16);
    return YES;
}
// Icons in a pile share a display.
- (void)joinDisplayOf:(Preview *)other {
    [self moveTo:Place{other.here, NSZeroRect, other.area, 0}];
    _home = other.home;
}
// Whether another display adjoins this one past its left (-1) or right (1) edge,
// at the given height. Pushing a preview that way moves it there instead of away.
- (BOOL)displayBeyond:(int)side at:(double)y {
    std::vector<Place> list = places();
    for (const Place &place : list) {
        if (![place.key isEqualToString:_here]) continue;
        double x = side < 0 ? NSMinX(place.frame)-1 : NSMaxX(place.frame)+1;
        return layout::screenAt(frames(list),NSMakePoint(x,y)) >= 0;
    }
    return NO;
}
- (void)save {
    if (instant) return;
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(_cardFrame) forKey:[self key:@"frame"]];
    [NSUserDefaults.standardUserDefaults setInteger:_mode forKey:[self key:@"mode"]];
    [NSUserDefaults.standardUserDefaults setBool:_cornered forKey:[self key:@"cornered"]];
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(_area) forKey:[self key:@"area"]];
    if (_home) [NSUserDefaults.standardUserDefaults setObject:_home forKey:[self key:@"display"]];
    // The icon behind saves the pile's place, not its own offset one, so a relaunch doesn't drift.
    BOOL piled = _mode == Icon && _peer.isIcon;
    NSRect icon = piled && _behind ? _peer.iconFrame : _iconFrame;
    [NSUserDefaults.standardUserDefaults setBool:piled && _behind forKey:[self key:@"behind"]];
    if (NSIsEmptyRect(icon)) [NSUserDefaults.standardUserDefaults removeObjectForKey:[self key:@"icon"]];
    else [NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(icon) forKey:[self key:@"icon"]];
    if (piled && !_behind && _peer.behind) [_peer save];
}
- (void)restore {
    if (_panel.visible) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSInteger mode = [defaults integerForKey:[self key:@"mode"]];
    // The icon behind comes back first, so the front one joins it and the order holds.
    if (mode == Icon && ![defaults boolForKey:[self key:@"behind"]] &&
        [defaults integerForKey:[_peer key:@"mode"]] == Icon && [defaults boolForKey:[_peer key:@"behind"]])
        [_peer restore];
    if (mode == Card || mode == Icon) [self show:(Mode)mode];
}
- (void)updateRing {
    if (!_body) return;
    BOOL live = _mode == Icon && _camera.state == CameraState::Live;
    _body.layer.borderWidth = live ? 2 : 1;
    _body.layer.borderColor = live ? cameraStateColor(CameraState::Live).CGColor : [NSColor colorWithWhite:1 alpha:.24].CGColor;
}
- (BOOL)isIcon { return _mode == Icon && _panel.visible; }
// Tuck in behind the other icon, so collapsed previews are always in one place.
- (void)pileUnder:(Preview *)front {
    [self finishTransition];
    [self joinDisplayOf:front];
    _behind = YES;
    front.behind = NO;
    _iconFrame = layout::behind(front.iconFrame,_area);
    [self save];
    [self animateTo:_iconFrame alpha:1 icon:1 spring:YES done:nil];
    [front.panel orderFrontRegardless];
}
// A pile opens up while the pointer is on either icon, and closes shortly after it leaves.
- (void)pointerInside:(BOOL)inside {
    _hovered = inside;
    if (inside) return [self spreadPile];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.25*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
        [self spreadPile];
    });
}
- (void)spreadPile {
    Preview *back = _behind ? self : _peer, *front = back.peer;
    if (!back.isIcon || !front.isIcon || !back.behind) return;
    if (back.motion || front.motion) {
        // Look again once the pile has settled, so a pointer that arrived mid-animation still spreads it.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(.2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
            [self spreadPile];
        });
        return;
    }
    BOOL open = back.hovered || front.hovered;
    NSRect to = layout::behind(front.iconFrame,_area,open ? layout::spreadOffset : layout::pileOffset);
    if (!NSEqualRects(to,back.shown)) [back animateTo:to alpha:1 icon:1 spring:YES done:nil];
}
// The icon behind follows while the pile is dragged, and its card opens there too.
- (void)carry {
    Preview *other = _peer;
    if (!other.isIcon) return;
    [other finishTransition];
    [other stopMotion];
    [other joinDisplayOf:self];
    _behind = NO;
    other.behind = YES;
    other.iconFrame = layout::behind(_iconFrame,_area);
    other.cardFrame = layout::swapSize(other.iconFrame,other.cardFrame.size,_area);
    [other place:other.iconFrame];
}
// Step forward into the pile's place when the icon in front leaves.
- (void)comeForward:(NSRect)frame {
    [self finishTransition];
    _behind = NO;
    _iconFrame = frame;
    [self animateTo:frame alpha:1 icon:1 spring:YES done:nil];
}
// Move out of the way, vertically, when the other preview lands on this one.
- (void)yieldTo:(NSRect)rect {
    NSRect mine = self.occupied;
    if (NSIsEmptyRect(mine) || !NSIntersectsRect(mine,rect)) return;
    // Let a pending collapse finish, so a hidden card doesn't keep drawing the camera.
    [self finishTransition];
    NSRect to = layout::avoid(mine,rect,_area);
    // An icon steps aside but its card still opens where it was.
    if (_mode == Card) {
        _cardFrame = to;
        _iconFrame = NSZeroRect;
    } else _iconFrame = to;
    [self save];
    [self animateTo:to alpha:1 icon:_mode == Icon spring:YES done:nil];
}
// Where a released preview goes: the corner it was thrown or swiped toward, one
// step away when pushed off the left or right edge (card to icon, icon to hidden),
// a card when an icon is pulled toward the middle, or exactly where it is when
// Command is held.
- (void)droppedWithVelocity:(NSPoint)velocity moved:(NSPoint)moved free:(BOOL)free {
    NSRect here = self.shown;
    // A throw that would carry the preview onto another display lands there.
    if (!free && hypot(velocity.x,velocity.y) >= layout::intentSpeed) {
        CGPoint p = layout::projection(velocity);
        // Landing on a smaller display, it takes the size that fits there.
        if ([self enterDisplayAt:NSMakePoint(NSMidX(here)+p.x,NSMidY(here)+p.y)] && _mode == Card)
            here = NSInsetRect(here,(NSWidth(here)-NSWidth(_cardFrame))/2,(NSHeight(here)-NSHeight(_cardFrame))/2);
    }
    // Across displays, only a fling picks the corner, not the distance travelled.
    if (![_here isEqualToString:_grabbedOn]) moved = NSZeroPoint;
    _home = _here;
    int tucked = free ? 0 : layout::tuck(here,velocity,_area);
    if (tucked && [self displayBeyond:tucked at:NSMidY(here)]) tucked = 0;
    if (_mode == Card && !free) {
        int side = tucked;
        if (side) {
            NSRect corner = layout::aim(here,velocity,_area);
            corner.origin.x = side < 0 ? NSMinX(_area)+layout::margin : NSMaxX(_area)-layout::margin-NSWidth(here);
            _cardFrame = corner;
            _iconFrame = NSZeroRect;
            _cornered = YES;
            [self show:Icon];
            return;
        }
    }
    // Pushed off the side, an icon (with the pile) goes away; it comes back in that corner.
    if (_mode == Icon && !free && tucked) {
        _iconFrame = layout::snap(layout::fit(here,_area),_area);
        _cornered = YES;
        if (_peer.isIcon) [_peer show:Hidden];
        [self show:Hidden];
        return;
    }
    if (_mode == Icon && !free && layout::pulledOut(here,velocity,_area)) {
        _iconFrame = layout::aim(here,NSZeroPoint,_area);
        _cardFrame = layout::swapSize(_iconFrame,_cardFrame.size,_area);
        [self show:Card];
        return;
    }
    NSRect to = free ? layout::fit(here,_area) : layout::aim(here,velocity,_area,moved);
    _cornered = !free;
    BOOL pile = _mode == Icon && _peer.isIcon;
    if (!pile && !free) to = layout::avoid(to,_peer.occupied,_area);
    if (_mode == Card) {
        _cardFrame = to;
        _iconFrame = NSZeroRect;
    } else {
        _iconFrame = to;
        _cardFrame = layout::swapSize(to,_cardFrame.size,_area);
    }
    [self save];
    [self animateTo:to alpha:1 icon:_mode == Icon velocity:velocity done:^{
        // Bring the controls back once it has settled, if the pointer is still on it.
        if (NSPointInRect(NSEvent.mouseLocation,self.panel.frame)) [self fadeControls:YES];
    }];
    if (pile) {
        [_peer pileUnder:self];
        // The icon behind moved with the pile, so its card opens where the pile landed.
        _peer.cardFrame = layout::swapSize(_peer.iconFrame,_peer.cardFrame.size,_area);
        [_peer save];
    }
}
- (void)pinch:(double)magnification phase:(NSEventPhase)phase {
    double &width = _pinchWidth;
    if (phase & NSEventPhaseBegan) {
        [self finishTransition];
        [self stopMotion];
        _pinchOpened = NO;
        width = _mode == Icon ? 0 : NSWidth(self.shown);
        return;
    }
    if (_mode == Icon) {
        width += magnification;
        if (!_pinchOpened && width > layout::openSpread) {
            _pinchOpened = YES;
            [self show:Card];
        }
        return;
    }
    if (_pinchOpened) return;
    double limit = MIN(_area.size.width,_area.size.height*16/9)-2*layout::margin;
    if (phase & NSEventPhaseChanged) {
        double before = width;
        width = MIN(MAX(width*(1+magnification),layout::iconSize*2.),limit);
        // A light tap on the trackpad as the size passes small or large.
        for (double mark : {layout::smallWidth, layout::largeWidth})
            if ((before-mark)*(width-mark) < 0)
                [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:NSHapticFeedbackPatternAlignment
                    performanceTime:NSHapticFeedbackPerformanceTimeNow];
        _cardFrame = layout::swapSize(self.shown,NSMakeSize(width,width*9/16),_area);
        _iconFrame = NSZeroRect;
        [self place:_cardFrame];
        return;
    }
    if (!(phase & (NSEventPhaseEnded|NSEventPhaseCancelled))) return;
    double w = MIN(layout::detent(MAX(NSWidth(self.shown),192.)),limit);
    if (NSWidth(self.shown) < layout::collapseWidth) {
        // Pinched past the smallest size: it opens again at the small size.
        _cardFrame = layout::swapSize(self.shown,NSMakeSize(w,w*9/16),_area);
        _iconFrame = NSZeroRect;
        [self show:Icon];
        return;
    }
    _cardFrame = layout::swapSize(self.shown,NSMakeSize(w,w*9/16),_area);
    _iconFrame = NSZeroRect;
    [self save];
    [self animateTo:_cardFrame alpha:1 icon:0 spring:YES done:nil];
    [_peer yieldTo:_cardFrame];
}
- (void)toggleSize {
    double w = _cardFrame.size.width < (layout::smallWidth+layout::largeWidth)/2 ? layout::largeWidth : layout::smallWidth;
    w = MIN(w, MIN(_area.size.width,_area.size.height*16/9)-2*layout::margin);
    _cardFrame = layout::swapSize(_cardFrame,NSMakeSize(w,w*9/16),_area);
    _iconFrame = NSZeroRect;
    [self save];
    [self animateTo:_cardFrame alpha:1 icon:0 spring:YES done:nil];
    [_peer yieldTo:_cardFrame];
}
- (void)show:(Mode)mode {
    BOOL wasVisible = _panel.visible, wasIcon = wasVisible && _mode == Icon;
    // When the icon in front of the pile leaves, the one behind takes its place.
    if (_mode == Icon && mode != Icon && wasVisible && !_behind && _peer.isIcon && _peer.behind)
        [_peer comeForward:_iconFrame];
    if (mode != Icon) _behind = NO;
    _mode = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    for (int i=0;i<3;i++) [_menu itemWithTag:i+1].state = mode==i ? NSControlStateValueOn : NSControlStateValueOff;
    [self stopMotion];
    if (_fold) for (NSView *control in @[_fold,_hide,_dismiss,_name]) {
        control.hidden = YES;
        control.alphaValue = 0;
    }
    _glyph.frame = NSMakeRect(NSMidX(_body.bounds)-9,NSMidY(_body.bounds)-9,18,18);
    [self updateRing];
    if (_panel) [self save];
    if (mode == Hidden) {
        if (!wasVisible) {
            [_camera showPreviewIn:nil];
            [_panel orderOut:nil];
            return;
        }
        [self animateTo:layout::scaled(self.shown,.9) alpha:0 icon:self.iconness spring:NO done:^{
            [self.camera showPreviewIn:nil];
            [self.panel orderOut:nil];
            self.panel.alphaValue = 1;
        }];
        return;
    }
    if (mode == Card) [_camera showPreviewIn:_card];
    _card.hidden = NO;
    NSSize small = NSMakeSize(layout::iconSize,layout::iconSize);
    if (NSIsEmptyRect(_iconFrame)) {
        _iconFrame = layout::swapSize(_cardFrame,small,_area);
        // A card stacked in a corner collapses into the corner itself.
        if (_cornered) _iconFrame = layout::snap(_iconFrame,_area);
    }
    // Icons never scatter: a second icon joins the first one's pile, in front.
    BOOL pile = mode == Icon && !wasIcon && _peer.isIcon;
    if (pile) {
        [self joinDisplayOf:_peer];
        _iconFrame = _peer.iconFrame;
        [self save];
    }
    else if (mode == Icon && !_peer.isIcon) _iconFrame = layout::avoid(_iconFrame,_peer.occupied,_area);
    NSRect frame = mode == Card ? _cardFrame : _iconFrame;
    [_panel invalidateCursorRectsForView:_panel.contentView];
    if (mode == Card) [_peer yieldTo:frame];
    if (!wasVisible) {
        // Grow in from slightly smaller while fading in.
        [self place:layout::scaled(frame,.9)];
        _panel.alphaValue = 0;
        [self morph:mode == Icon];
        [_panel orderFrontRegardless];
    }
    [self animateTo:frame alpha:1 icon:mode == Icon spring:NO done:^{
        if (self.mode != mode) return;
        self.card.hidden = mode == Icon;
        if (mode == Icon) [self.camera showPreviewIn:nil];
    }];
    if (pile) [_peer pileUnder:self];
    [_panel display];
}
// Displays were connected, removed or rearranged: go back to the remembered
// display if it is there, or to the same corner of the main display if not.
- (void)updateScreen:(NSScreen *)screen {
    (void)screen;
    [self finishTransition];
    [self moveTo:self.homePlace];
    double w = MIN(_cardFrame.size.width, MIN(_area.size.width,_area.size.height*16/9));
    _cardFrame.size = NSMakeSize(w,w*9/16);
    _cardFrame = layout::fit(_cardFrame,_area);
    NSRect icon = _iconFrame;
    _iconFrame = NSZeroRect;
    if (_mode == Hidden) return;
    [self stopMotion];
    // An icon keeps its spot on the new screen, and a pile stays one pile.
    if (_mode == Icon && !NSIsEmptyRect(icon)) _iconFrame = layout::fit(icon,_area);
    else _iconFrame = layout::swapSize(_cardFrame,NSMakeSize(layout::iconSize,layout::iconSize),_area);
    if (_mode == Icon && _peer.isIcon) {
        if (_behind) {
            [self joinDisplayOf:_peer];
            _iconFrame = layout::behind(_peer.iconFrame,_area);
        } else if (_peer.behind) {
            [_peer joinDisplayOf:self];
            _peer.iconFrame = layout::behind(_iconFrame,_area);
            [_peer place:_peer.iconFrame];
        }
    }
    [self place:_mode == Card ? _cardFrame : _iconFrame];
    // Two cards that shared a corner on the old display land in the same corner here.
    if (_mode == Card) [_peer yieldTo:_cardFrame];
}
// Local events go directly to this view. No system-wide input is posted.
- (void)dragFrom:(NSPoint)start by:(NSPoint)delta clicks:(NSInteger)clicks {
    NSView *view = _panel.contentView;
    auto event = [&](NSEventType type, NSPoint point) {
        return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0
            windowNumber:_panel.windowNumber context:nil eventNumber:0 clickCount:clicks pressure:1];
    };
    [view mouseDown:event(NSEventTypeLeftMouseDown,start)];
    NSPoint end = NSMakePoint(start.x+delta.x,start.y+delta.y);
    [view mouseDragged:event(NSEventTypeLeftMouseDragged,end)];
    [view mouseUp:event(NSEventTypeLeftMouseUp,end)];
}
- (void)dragFrom:(NSPoint)start by:(NSPoint)delta { [self dragFrom:start by:delta clicks:1]; }
// A drag that takes the given time, in five steps, so it has a release velocity.
- (void)throwFrom:(NSPoint)start by:(NSPoint)delta over:(double)seconds flags:(NSEventModifierFlags)flags {
    NSView *view = _panel.contentView;
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    auto event = [&](NSEventType type, NSPoint point, double t) {
        return [NSEvent mouseEventWithType:type location:point modifierFlags:flags timestamp:now+t
            windowNumber:_panel.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    };
    [view mouseDown:event(NSEventTypeLeftMouseDown,start,0)];
    // The window follows the pointer, so each step is placed relative to where it is now.
    NSPoint origin = [_panel convertPointToScreen:start], end = start;
    for (int i=1; i<=5; i++) {
        end = [_panel convertPointFromScreen:NSMakePoint(origin.x+delta.x*i/5,origin.y+delta.y*i/5)];
        [view mouseDragged:event(NSEventTypeLeftMouseDragged,end,seconds*i/5)];
    }
    [view mouseUp:event(NSEventTypeLeftMouseUp,end,seconds)];
}
// Two-finger scrolling on the trackpad, built from Quartz events with phases.
- (void)swipe:(NSPoint)delta {
    NSView *view = _panel.contentView;
    // 10 ms apart, like a quick swipe.
    CGEventTimestamp now = (CGEventTimestamp)(NSProcessInfo.processInfo.systemUptime*1e9);
    int step = 0;
    auto event = [&](int phase, NSPoint d) {
        CGEventRef ref = CGEventCreateScrollWheelEvent(nullptr,kCGScrollEventUnitPixel,2,0,0);
        CGEventSetTimestamp(ref,now + (CGEventTimestamp)(step++)*10000000);
        CGEventSetIntegerValueField(ref,kCGScrollWheelEventIsContinuous,1);
        CGEventSetIntegerValueField(ref,kCGScrollWheelEventScrollPhase,phase);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventPointDeltaAxis1,d.y);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventPointDeltaAxis2,d.x);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventFixedPtDeltaAxis1,d.y);
        CGEventSetDoubleValueField(ref,kCGScrollWheelEventFixedPtDeltaAxis2,d.x);
        NSEvent *e = [NSEvent eventWithCGEvent:ref];
        CFRelease(ref);
        return e;
    };
    [view scrollWheel:event(kCGScrollPhaseBegan,NSZeroPoint)];
    NSEvent *probe = event(kCGScrollPhaseChanged,delta);
    step--;
    // Fingers move the preview the same way whether or not scrolling is natural.
    double sign = probe.directionInvertedFromDevice ? 1 : -1;
    [view scrollWheel:event(kCGScrollPhaseChanged,NSMakePoint(sign*delta.x/2,-sign*delta.y/2))];
    [view scrollWheel:event(kCGScrollPhaseChanged,NSMakePoint(sign*delta.x/2,-sign*delta.y/2))];
    [view scrollWheel:event(kCGScrollPhaseEnded,NSZeroPoint)];
}
- (BOOL)inCorner {
    NSRect r = self.shown, a = NSInsetRect(_area,layout::margin,layout::margin);
    return (fabs(NSMinX(r)-NSMinX(a)) < .01 || fabs(NSMaxX(r)-NSMaxX(a)) < .01) &&
           (fabs(NSMinY(r)-NSMinY(a)) < .01 || fabs(NSMaxY(r)-NSMaxY(a)) < .01);
}
+ (void)setPrivateDisplays:(NSArray<NSNumber *> *)displays {
    privateDisplays.clear();
    for (NSNumber *display in displays) privateDisplays.push_back(display.unsignedIntValue);
}
// Moving between displays, with a second display to the right of the main one.
- (BOOL)testDisplays {
    InstantScope scope;
    if (_panel.visible || privateDisplays.empty()) return NO;
    std::vector<Place> real = places();
    for (const Place &place : real)
        if (std::find(privateDisplays.begin(),privateDisplays.end(),place.display) != privateDisplays.end()) return NO;
    const Place main = real.front();
    const CGRect frame = CGRectMake(NSMaxX(main.frame),NSMinY(main.frame),1280,800);
    const Place external{@"external", frame, CGRectMake(NSMinX(frame),NSMinY(frame),1280,775), 0};
    const std::vector<Place> both{main, external}, mainOnly{main};
    struct Restore { ~Restore() { testPlaces = nullptr; } } restore;
    testPlaces = &both;
    _home = nil;
    [self moveTo:main];
    [self resetFrame];
    [self show:Card];
    const double m = layout::margin;
    auto cornered = [&](NSRect area, BOOL right, BOOL top) {
        NSRect r = self.shown;
        return NSContainsRect(area,r) && (right ? NSMaxX(r) == NSMaxX(area)-m : NSMinX(r) == NSMinX(area)+m) &&
               (top ? NSMaxY(r) == NSMaxY(area)-m : NSMinY(r) == NSMinY(area)+m);
    };
    // Dropped on the other display's lower left, it settles in that corner there, however far it travelled.
    NSRect start = self.shown;
    NSPoint grab = NSMakePoint(NSWidth(start)/2+pad,NSHeight(start)/2+pad);
    [self dragFrom:grab by:NSMakePoint(NSMinX(frame)+240-NSMidX(start),NSMinY(frame)+160-NSMidY(start))];
    BOOL ok = cornered(external.area,NO,NO) && [_home isEqualToString:@"external"];
    if (!ok) NSLog(@"Drag to display failed: %@", NSStringFromRect(self.shown));
    // The display is removed: the card goes to the same corner of the main display,
    // and comes back when the display does.
    testPlaces = &mainOnly;
    [self updateScreen:nil];
    BOOL fellBack = cornered(main.area,NO,NO) && [_home isEqualToString:@"external"];
    testPlaces = &both;
    [self updateScreen:nil];
    BOOL returned = cornered(external.area,NO,NO);
    if (!fellBack || !returned) NSLog(@"Display removal failed: %d %d %@", fellBack, returned, NSStringFromRect(self.shown));
    // Collapsed there, the icon stays on that display.
    [self show:Icon];
    BOOL icon = NSContainsRect(external.area,self.shown) && self.inCorner;
    [self show:Card];
    // A fast fling to the left carries it back to the main display.
    [self throwFrom:grab by:NSMakePoint(-200,0) over:.05 flags:0];
    BOOL thrown = NSContainsRect(main.area,self.shown) && self.inCorner && [_home isEqualToString:main.key];
    // Pushed past an edge with no display beyond, it still tucks away as an icon.
    [self dragFrom:grab by:NSMakePoint(NSMinX(main.area)-NSMinX(self.shown)-.8*NSWidth(self.shown),0)];
    BOOL tucked = _mode == Icon && NSContainsRect(main.area,self.shown);
    if (!icon || !thrown || !tucked) NSLog(@"Display moves failed: %d %d %d %@", icon, thrown, tucked, NSStringFromRect(self.shown));
    [self show:Hidden];
    testPlaces = nullptr;
    _home = nil;
    [self moveTo:main];
    [self resetFrame];
    return ok && fellBack && returned && icon && thrown && tucked && !_panel.visible;
}
- (BOOL)isAbove:(Preview *)other {
    NSArray<NSNumber *> *order = [NSWindow windowNumbersWithOptions:0];
    NSUInteger mine = [order indexOfObject:@(_panel.windowNumber)], theirs = [order indexOfObject:@(other.panel.windowNumber)];
    return mine != NSNotFound && theirs != NSNotFound && mine < theirs;
}
+ (BOOL)testLayout {
    CGRect area = CGRectMake(0,0,1000,700), card = CGRectMake(600,100,320,180);
    // A flick up from the lower right lands in the upper right, ignoring a small sideways drift.
    CGRect up = layout::aim(card,CGPointMake(-300,1500),area);
    if (CGRectGetMaxX(up) != 1000-layout::margin || CGRectGetMaxY(up) != 700-layout::margin) return NO;
    // Without velocity, the nearest corner wins.
    CGRect still = layout::aim(card,CGPointZero,area);
    if (CGRectGetMaxX(still) != 1000-layout::margin || CGRectGetMinY(still) != layout::margin) return NO;
    // A diagonal throw is not axis-locked.
    CGRect diagonal = layout::aim(card,CGPointMake(-2000,1500),area);
    if (CGRectGetMinX(diagonal) != layout::margin || CGRectGetMaxY(diagonal) != 700-layout::margin) return NO;
    // A short, slow swipe still counts once it is long enough; a nudge does not.
    CGRect swiped = layout::aim(card,CGPointMake(-100,0),area,CGPointMake(-50,6));
    if (CGRectGetMinX(swiped) != layout::margin || CGRectGetMinY(swiped) != layout::margin) return NO;
    CGRect nudged = layout::aim(card,CGPointMake(-100,0),area,CGPointMake(-20,0));
    if (CGRectGetMaxX(nudged) != 1000-layout::margin) return NO;
    // Fast enough is enough, however short; drift on the other axis is ignored.
    CGRect fast = layout::aim(card,CGPointMake(-500,90),area,CGPointMake(-8,30));
    if (CGRectGetMinX(fast) != layout::margin || CGRectGetMinY(fast) != layout::margin) return NO;
    // Pushing past an edge resists and stops at half the width.
    CGRect pushed = layout::fitLoose(CGRectOffset(card,1000,0),area);
    if (CGRectGetMaxX(pushed) != 1000+160 || CGRectGetMinY(pushed) != 100) return NO;
    // Tucking needs the card past the edge and a third of it off at rest.
    if (layout::tuck(card,CGPointMake(3000,0),area) != 0) return NO;
    if (layout::tuck(CGRectOffset(card,220,0),CGPointZero,area) != 1) return NO;
    if (layout::tuck(CGRectMake(-20,100,320,180),CGPointZero,area) != 0) return NO;
    if (layout::tuck(CGRectMake(-20,100,320,180),CGPointMake(-600,0),area) != -1) return NO;
    // An icon pulled toward the middle opens; one moved along the edge does not.
    CGRect icon = CGRectMake(940,12,48,48);
    if (!layout::pulledOut(CGRectOffset(icon,-400,0),CGPointZero,area)) return NO;
    if (layout::pulledOut(icon,CGPointMake(0,2000),area) || layout::pulledOut(icon,CGPointMake(-4000,0),area)) return NO;
    // The icon behind in a pile peeks out toward the middle; cards stack, or go side by side
    // when there is no room above.
    CGRect back = layout::behind(icon,area), backTop = layout::behind(CGRectMake(940,640,48,48),area);
    if (CGRectGetMinX(back) != 940 || CGRectGetMinY(back) != 12+layout::pileOffset ||
        CGRectGetMinY(backTop) != 640-layout::pileOffset) return NO;
    CGRect big = CGRectMake(428,12,560,315);
    CGRect stacked = layout::avoid(CGRectOffset(big,0,10),big,area);
    if (CGRectGetMinY(stacked) != 327+layout::margin) return NO;
    CGRect wide = CGRectMake(0,0,1400,600), right = CGRectMake(828,12,560,315);
    CGRect side = layout::avoid(right,right,wide);
    if (CGRectIntersectsRect(side,right) || CGRectGetMinY(side) != 12 || !CGRectContainsRect(wide,side)) return NO;
    // Corners grow with the card, within limits.
    if (std::fabs(layout::cornerRadius(180)-21.6) > 1e-9 || layout::cornerRadius(100) != 16 || layout::cornerRadius(400) != 30) return NO;
    // Pinches settle on the nearer size, by ratio.
    if (layout::detent(400) != layout::smallWidth || layout::detent(450) != layout::largeWidth) return NO;
    // A spring that starts with the throw's speed moves ahead of one that starts at rest.
    return layout::spring(.02,20) > layout::spring(.02) && std::fabs(layout::spring(2,20)-1) < 1e-3;
}
- (void)hover {
    [_panel.contentView mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
        modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil eventNumber:0
        trackingNumber:0 userData:nullptr]];
}
- (BOOL)testModes {
    InstantScope scope;
    if (_panel.visible) return NO;
    [self selectMode:[_menu itemWithTag:Card+1]];
    if (!_panel.visible || _card.hidden || _panel.keyWindow || !NSContainsRect(_area,_panel.frame)) return NO;
    if (![_camera testRenderingIn:_card]) { NSLog(@"Video test failed"); return NO; }
    NSView *view = _panel.contentView;
    if ([view hitTest:NSMakePoint(50,50)] != view) return NO;
    // A drop snaps to the nearest corner.
    NSRect original = self.shown;
    [self dragFrom:NSMakePoint(50,50) by:NSMakePoint(NSMinX(_area)-NSMinX(original),NSHeight(_area))];
    NSRect r = self.shown;
    if (NSMinX(r) != NSMinX(_area)+layout::margin || NSMaxY(r) != NSMaxY(_area)-layout::margin ||
        !NSEqualSizes(r.size,original.size)) return NO;
    // Corner resize keeps 16:9 and the snapped corner.
    double w = NSWidth(r);
    [self dragFrom:NSMakePoint(pad+w-6,pad+6) by:NSMakePoint(64,-36)];
    NSRect next = self.shown;
    if (fabs(NSWidth(next)-(w+64)) > .01 || fabs(NSHeight(next)*16/9-NSWidth(next)) > .01 ||
        NSMinX(next) != NSMinX(r) || NSMaxY(next) != NSMaxY(r)) return NO;
    // Side resize, grabbed just outside the visible edge.
    w = NSWidth(next);
    [self dragFrom:NSMakePoint(pad+w+3,pad+NSHeight(next)/2) by:NSMakePoint(-32,0)];
    r = self.shown;
    if (fabs(NSWidth(r)-(w-32)) > .01 || NSMinX(r) != NSMinX(next) || NSMaxY(r) != NSMaxY(next)) return NO;
    // Double-click toggles between the large and small size.
    [self dragFrom:NSMakePoint(pad+NSWidth(r)/2,pad+NSHeight(r)/2) by:NSZeroPoint clicks:2];
    NSRect large = self.shown;
    if (NSWidth(large) <= NSWidth(r) || NSMinX(large) != NSMinX(r) || NSMaxY(large) != NSMaxY(r)) return NO;
    [self dragFrom:NSMakePoint(pad+NSWidth(large)/2,pad+NSHeight(large)/2) by:NSZeroPoint clicks:2];
    NSRect before = self.shown;
    if (NSWidth(before) != layout::smallWidth || NSMinX(before) != NSMinX(r)) return NO;
    [self hover];
    if (_fold.hidden || [view hitTest:[view convertPoint:NSMakePoint(NSMidX(_fold.frame),NSMidY(_fold.frame)) fromView:_body]] != _fold) return NO;
    [_fold performClick:nil];
    if (self.shown.size.width != layout::iconSize || !_card.hidden) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    if (!NSEqualRects(before,self.shown)) return NO;
    [self show:Icon];
    NSRect start = self.shown;
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(NSMaxX(_area)-layout::margin-NSMaxX(start),
                                                      NSMinY(_area)+layout::margin-NSMinY(start)-NSHeight(_area))];
    NSRect icon = self.shown;
    if (NSMaxX(icon) != NSMaxX(_area)-layout::margin || NSMinY(icon) != NSMinY(_area)+layout::margin) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    r = self.shown;
    if (!NSEqualSizes(r.size,before.size) || NSMaxX(r) != NSMaxX(icon) || NSMinY(r) != NSMinY(icon)) return NO;
    // A quick flick up sends the card to the corner above.
    auto middle = [&] { return NSMakePoint(pad+NSWidth(self.shown)/2,pad+NSHeight(self.shown)/2); };
    [self throwFrom:middle() by:NSMakePoint(0,40) over:.02 flags:0];
    r = self.shown;
    if (NSMaxY(r) != NSMaxY(_area)-layout::margin || NSMaxX(r) != NSMaxX(_area)-layout::margin) {
        NSLog(@"Flick test failed: %@", NSStringFromRect(r));
        return NO;
    }
    // With Command held, it stays exactly where it is let go.
    [self throwFrom:middle() by:NSMakePoint(-120,-80) over:1 flags:NSEventModifierFlagCommand];
    NSRect placed = self.shown;
    if (!NSEqualRects(placed,NSOffsetRect(r,-120,-80))) {
        NSLog(@"Free drop failed: %@ from %@", NSStringFromRect(placed), NSStringFromRect(r));
        return NO;
    }
    // Pushed past the left edge, it tucks away as an icon in a corner on that side.
    w = NSWidth(placed);
    [self dragFrom:middle() by:NSMakePoint(NSMinX(_area)-NSMinX(placed)-.8*w,0)];
    if (_mode != Icon || NSMinX(self.shown) != NSMinX(_area)+layout::margin || !self.inCorner) {
        NSLog(@"Tuck test failed: %@", NSStringFromRect(self.shown));
        return NO;
    }
    // Hovering the icon shows the camera name and a close mark.
    [self hover];
    NSPoint mark = [view convertPoint:NSMakePoint(NSMidX(_dismiss.frame),NSMidY(_dismiss.frame)) fromView:_body];
    if (_dismiss.hidden || _name.hidden || [view hitTest:mark] != _dismiss) return NO;
    // Pulled toward the middle, the icon opens again in a corner.
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(NSMidX(_area)-NSMidX(self.shown),0)];
    if (_mode != Card || _card.hidden || NSWidth(self.shown) != w || !self.inCorner) return NO;
    // Pinches settle on the large or small size.
    double limit = MIN(_area.size.width,_area.size.height*16/9)-2*layout::margin;
    [self pinch:0 phase:NSEventPhaseBegan];
    [self pinch:.5 phase:NSEventPhaseChanged];
    [self pinch:0 phase:NSEventPhaseEnded];
    if (NSWidth(self.shown) != MIN(layout::largeWidth,limit) || !self.inCorner) return NO;
    [self pinch:0 phase:NSEventPhaseBegan];
    [self pinch:-.4 phase:NSEventPhaseChanged];
    [self pinch:0 phase:NSEventPhaseEnded];
    if (NSWidth(self.shown) != layout::smallWidth || !self.inCorner) return NO;
    // Pinching past the smallest size collapses it, and spreading the icon opens it at the small size.
    [self pinch:0 phase:NSEventPhaseBegan];
    [self pinch:-.6 phase:NSEventPhaseChanged];
    [self pinch:0 phase:NSEventPhaseEnded];
    if (_mode != Icon || !self.inCorner) return NO;
    [self pinch:0 phase:NSEventPhaseBegan];
    [self pinch:.2 phase:NSEventPhaseChanged];
    [self pinch:.2 phase:NSEventPhaseChanged];
    [self pinch:0 phase:NSEventPhaseEnded];
    if (_mode != Card || NSWidth(self.shown) != layout::smallWidth || !self.inCorner) return NO;
    // Two fingers move it without a click and it settles in a corner.
    NSRect resting = self.shown;
    [self swipe:NSMakePoint(NSMidX(_area) > NSMidX(resting) ? 80 : -80,0)];
    if (NSEqualRects(resting,self.shown) || !self.inCorner || _mode != Card) {
        NSLog(@"Swipe test failed: %@ -> %@", NSStringFromRect(resting), NSStringFromRect(self.shown));
        return NO;
    }
    // Collapsed and pushed off the side, it goes away.
    [self show:Icon];
    NSRect pushed = self.shown;
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(NSMidX(_area) > NSMidX(pushed) ? -NSWidth(_area) : NSWidth(_area),0)];
    if (_mode != Hidden) {
        NSLog(@"Push away test failed: %@ -> %@", NSStringFromRect(pushed), NSStringFromRect(self.shown));
        return NO;
    }
    [self show:Card];
    [self hover];
    [_hide performClick:nil];
    return !_panel.visible;
}
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other {
    _peer = other;
    other.peer = self;
    [menu insertItemWithTitle:@"Start Both Cameras" action:@selector(startBoth:) keyEquivalent:@"" atIndex:0].target = self;
    [menu insertItemWithTitle:@"Stop Both Cameras" action:@selector(stopBoth:) keyEquivalent:@"" atIndex:1].target = self;
    [menu insertItem:NSMenuItem.separatorItem atIndex:2];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Show Both Previews" action:@selector(showBoth:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Hide Both Previews" action:@selector(hideBoth:) keyEquivalent:@""].target = self;
}
- (void)collapseBoth:(id)sender {
    [self show:Icon];
    [self.peer show:Icon];
}
- (void)showBoth:(id)sender {
    [self show:Card];
    [self.peer show:Card];
}
- (void)hideBoth:(id)sender {
    [self show:Hidden];
    [self.peer show:Hidden];
}
- (void)startBoth:(id)sender {
    [_camera startOnlyDevice];
    [self.peer.camera startOnlyDevice];
}
- (void)stopBoth:(id)sender {
    [_camera stop];
    [self.peer.camera stop];
}
- (BOOL)streaming { return _camera.streaming; }
- (CameraState)state { return _camera.state; }
// Updates that belong to the preview itself, run before the app-wide handler.
- (void)cameraChanged {
    [self updateRing];
}
- (void)onChange:(void (^)(void))handler {
    __weak Preview *weak = self;
    _camera.changed = ^{
        [weak cameraChanged];
        if (handler) handler();
    };
}
- (BOOL)testPair:(Preview *)other {
    InstantScope scope;
    if (_panel || other.panel) return NO;
    [self resetFrame];
    [other resetFrame];
    [self showBoth:nil];
    NSRect original = other.shown;
    BOOL ok = _panel.visible && other.panel.visible && !NSIntersectsRect(original,self.shown);
    // Collapsed together, the icons pile up in one corner, the last one in front, and open where they were.
    [self collapseBoth:nil];
    NSRect a = self.shown, b = other.shown;
    ok = ok && _mode == Icon && other.mode == Icon && _behind && !other.behind &&
        NSMaxX(b) == NSMaxX(_area)-layout::margin && NSMinY(b) == NSMinY(_area)+layout::margin &&
        NSEqualRects(a,NSOffsetRect(b,0,layout::pileOffset)) && [other isAbove:self];
    // Dragging the pile carries both icons.
    [other dragFrom:NSMakePoint(24,24) by:NSMakePoint(NSMinX(_area)+layout::margin-NSMinX(b),
                                                       NSMaxY(_area)-layout::margin-NSMaxY(b))];
    ok = ok && NSMinX(other.shown) == NSMinX(_area)+layout::margin && NSMaxY(other.shown) == NSMaxY(_area)-layout::margin &&
        NSEqualRects(self.shown,NSOffsetRect(other.shown,0,-layout::pileOffset));
    // A screen change keeps the pile in one place, whichever preview hears of it first.
    NSRect pile = other.shown;
    NSScreen *screen = NSScreen.screens.firstObject;
    [self updateScreen:screen];
    [other updateScreen:screen];
    ok = ok && NSEqualRects(other.shown,pile) && NSEqualRects(self.shown,NSOffsetRect(pile,0,-layout::pileOffset));
    [other updateScreen:screen];
    [self updateScreen:screen];
    ok = ok && NSEqualRects(other.shown,pile) && NSEqualRects(self.shown,NSOffsetRect(pile,0,-layout::pileOffset));
    if (!ok) NSLog(@"Pile failed (%d %d %d): %@ %@ -> %@ %@", _behind, other.behind, [other isAbove:self],
                   NSStringFromRect(a), NSStringFromRect(b),
                   NSStringFromRect(self.shown), NSStringFromRect(other.shown));
    // Opening the front icon brings the one behind forward.
    [other show:Card];
    NSRect alone = self.shown;
    ok = ok && _mode == Icon && !_behind && !NSIntersectsRect(alone,other.shown);
    [other show:Icon];
    ok = ok && NSEqualRects(other.shown,alone) && _behind;
    if (!ok) NSLog(@"Pile restore failed: %@ %@", NSStringFromRect(self.shown), NSStringFromRect(other.shown));
    [self hideBoth:nil];
    [self resetFrame];
    [other resetFrame];
    [self showBoth:nil];
    ok = ok && NSEqualRects(original,other.shown) && !NSIntersectsRect(original,self.shown);
    if (!ok) NSLog(@"Collapse both failed: %@ %@", NSStringFromRect(a), NSStringFromRect(b));
    // Dropping one preview onto the other stacks them vertically.
    NSRect mine = self.shown;
    [other dragFrom:NSMakePoint(NSWidth(original)/2,NSHeight(original)/2)
        by:NSMakePoint(NSMidX(mine)-NSMidX(other.shown),NSMidY(mine)-NSMidY(other.shown))];
    ok = ok && NSEqualRects(original,other.shown) && !NSIntersectsRect(original,self.shown);
    [self show:Icon];
    ok = ok && other.mode == Card && NSEqualRects(original,other.shown);
    // Stacking flips direction when the preferred side would be clamped into an overlap.
    CGRect area = CGRectMake(0,0,1024,576), big = CGRectMake(692,12,320,315), upper = CGRectMake(692,204,320,180);
    ok = ok && !CGRectIntersectsRect(layout::avoid(upper,big,area),big);
    // Restoring an icon that the other preview is stacked on pushes the other one aside.
    NSRect icon = self.shown, card = other.shown;
    [other dragFrom:NSMakePoint(NSWidth(card)/2+pad,NSHeight(card)/2+pad)
        by:NSMakePoint(NSMidX(icon)-NSMidX(card),NSMidY(icon)-NSMidY(card))];
    ok = ok && !NSIntersectsRect(icon,other.shown);
    [self show:Card];
    ok = ok && !NSIntersectsRect(self.shown,other.shown);
    [self show:Hidden];
    ok = ok && other.panel.visible;
    [self hideBoth:nil];
    return ok && !_panel.visible && !other.panel.visible;
}
- (void)close {
    _camera.changed = nil;
    [_camera stop];
    [_panel orderOut:nil];

}
@end
