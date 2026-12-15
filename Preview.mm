#import "Camera.h"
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
static const double cardRadius = 13, iconRadius = 24;
// Self-tests apply every change at once and never touch saved positions.
static BOOL instant = NO;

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
@property NSButton *fold, *hide;
@property NSTimer *motion;
@property(copy) void (^finishMotion)(void);
@property NSTimeInterval restoredAt;
- (void)show:(Mode)mode;
- (NSRect)shown;
- (void)place:(NSRect)frame;
- (void)dropped;
- (void)toggleSize;
- (void)stopMotion;
- (void)finishTransition;
- (void)fadeControls:(BOOL)visible;
@end

@interface Surface : NSView
@property(weak) Preview *owner;
@end

@implementation Surface {
    NSPoint start;
    NSRect initial;
    Grip grip;
    BOOL left, bottom, moved;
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
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { [self.owner fadeControls:YES]; }
- (void)mouseExited:(NSEvent *)event { [self.owner fadeControls:NO]; }
- (void)resetCursorRects {
    NSRect b = self.bounds;
    [self addCursorRect:b cursor:self.owner.mode == Icon ? NSCursor.pointingHandCursor : NSCursor.openHandCursor];
    if (self.owner.mode != Card) return;
    double g = pad+edgeGrip, w = b.size.width, h = b.size.height;
    [self addCursorRect:NSMakeRect(0,0,g,h) cursor:NSCursor.resizeLeftRightCursor];
    [self addCursorRect:NSMakeRect(w-g,0,g,h) cursor:NSCursor.resizeLeftRightCursor];
    [self addCursorRect:NSMakeRect(0,0,w,g) cursor:NSCursor.resizeUpDownCursor];
    [self addCursorRect:NSMakeRect(0,h-g,w,g) cursor:NSCursor.resizeUpDownCursor];
    double c = pad+cornerGrip;
    for (int i=0; i<4; i++)
        [self addCursorRect:NSMakeRect(i&1 ? w-c : 0, i&2 ? h-c : 0,c,c) cursor:NSCursor.crosshairCursor];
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
    NSRect area = self.owner.area;
    NSRect next = grip == Corner ? layout::resize(initial,area,left,bottom,dx,dy)
                : grip == Move ? layout::fit(NSOffsetRect(initial,dx,dy),area)
                : layout::resizeEdge(initial,area,grip == Side,left,bottom,dx,dy);
    [self.owner place:next];
    if (self.owner.mode == Card) {
        self.owner.cardFrame = next;
        self.owner.iconFrame = NSZeroRect;
    } else {
        self.owner.iconFrame = next;
        self.owner.cardFrame = layout::swapSize(next,self.owner.cardFrame.size,area);
    }
}
- (void)mouseUp:(NSEvent *)event {
    if (moved) [self.owner dropped];
    else if (self.owner.mode == Icon) {
        self.owner.restoredAt = event.timestamp;
        [self.owner show:Card];
    } else if (event.clickCount == 2 && event.timestamp-self.owner.restoredAt > NSEvent.doubleClickInterval)
        [self.owner toggleSize];
}
@end

// Vector marks on an 18 pt grid: 1.3 pt outlines, 1 pt details, round caps and joins.
// Template images, so the view supplies the color.
static NSImage *drawn(void (^draw)(void)) {
    NSImage *image = [NSImage imageWithSize:NSMakeSize(18,18) flipped:NO drawingHandler:^BOOL(NSRect) {
        [NSColor.blackColor set];
        draw();
        return YES;
    }];
    [image setTemplate:YES];
    return image;
}
static NSBezierPath *line(double width) {
    NSBezierPath *path = [NSBezierPath bezierPath];
    path.lineWidth = width;
    path.lineCapStyle = NSLineCapStyleRound;
    path.lineJoinStyle = NSLineJoinStyleRound;
    return path;
}
static NSImage *deviceGlyph(BOOL phone) {
    return drawn(^{
        NSBezierPath *outline = phone
            ? [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(5.15,1.65,7.7,14.7) xRadius:2 yRadius:2]
            : [NSBezierPath bezierPathWithRoundedRect:NSMakeRect(3.15,5.65,11.7,8.2) xRadius:1.3 yRadius:1.3];
        outline.lineWidth = 1.3;
        outline.lineJoinStyle = NSLineJoinStyleRound;
        [outline stroke];
        NSBezierPath *detail = line(phone ? 1 : 1.3);
        [detail moveToPoint:phone ? NSMakePoint(8.25,13.9) : NSMakePoint(1.65,3.65)];
        [detail lineToPoint:phone ? NSMakePoint(9.75,13.9) : NSMakePoint(16.35,3.65)];
        [detail stroke];
    });
}
static NSImage *controlGlyph(BOOL close) {
    return drawn(^{
        NSBezierPath *mark = line(1.3);
        if (close) {
            [mark moveToPoint:NSMakePoint(6,6)];
            [mark lineToPoint:NSMakePoint(12,12)];
            [mark moveToPoint:NSMakePoint(12,6)];
            [mark lineToPoint:NSMakePoint(6,12)];
        } else {
            [mark moveToPoint:NSMakePoint(5.5,9)];
            [mark lineToPoint:NSMakePoint(12.5,9)];
        }
        [mark stroke];
    });
}

@implementation Preview
- (NSString *)savedKey { return _phone ? @"PreviewFrame.iPhone" : @"PreviewFrame.Mac"; }
- (void)resetFrame {
    double w = MIN(layout::smallWidth, MIN(_area.size.width,_area.size.height*16/9)-24);
    _cardFrame = NSMakeRect(NSMaxX(_area)-w-12, NSMinY(_area)+12,w,w*9/16);
    if (_phone) _cardFrame.origin.y += _cardFrame.size.height + 12;
    _iconFrame = NSZeroRect;
}
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone {
    if (!(self = [super init])) return nil;
    _area = screen.visibleFrame;
    _phone = phone;
    _restoredAt = -INFINITY;
    [self resetFrame];
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:self.savedKey];
    NSRect frame = saved ? NSRectFromString(saved) : NSZeroRect;
    if (frame.size.width >= 100) {
        double w = MIN(frame.size.width, MIN(_area.size.width,_area.size.height*16/9)-24);
        frame.size = NSMakeSize(w,w*9/16);
        _cardFrame = layout::fit(frame,_area);
    }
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
    surface.wantsLayer = YES;
    // Nearly invisible, but not fully clear, so the grab margin receives clicks.
    surface.layer.backgroundColor = [NSColor colorWithWhite:0 alpha:.02].CGColor;
    _panel.contentView = surface;
    _body = [[NSView alloc] initWithFrame:NSInsetRect(surface.bounds,pad,pad)];
    _body.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _body.wantsLayer = YES;
    _body.layer.masksToBounds = YES;
    _body.layer.cornerCurve = kCACornerCurveContinuous;
    _body.layer.cornerRadius = cardRadius;
    _body.layer.borderWidth = 1;
    _body.layer.borderColor = [NSColor colorWithWhite:1 alpha:.24].CGColor;
    _body.layer.backgroundColor = [NSColor colorWithWhite:.11 alpha:.96].CGColor;
    [surface addSubview:_body];
    _card = [[CameraView alloc] initWithFrame:_body.bounds];
    _card.sourceName = _sourceName;
    _card.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _card.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    [_body addSubview:_card];
    _glyph = [NSImageView imageViewWithImage:deviceGlyph(_phone)];
    _glyph.image.accessibilityDescription = _sourceName;
    _glyph.contentTintColor = NSColor.whiteColor;
    _glyph.frame = NSMakeRect(NSMidX(_body.bounds)-9,NSMidY(_body.bounds)-9,18,18);
    _glyph.autoresizingMask = NSViewMinXMargin|NSViewMaxXMargin|NSViewMinYMargin|NSViewMaxYMargin;
    _glyph.alphaValue = 0;
    [_body addSubview:_glyph];
    _fold = [self control:controlGlyph(NO) title:@"Collapse to Icon" x:58 action:@selector(foldCard:)];
    _hide = [self control:controlGlyph(YES) title:@"Hide" x:30 action:@selector(hideCard:)];
}
- (NSButton *)control:(NSImage *)image title:(NSString *)title x:(double)x action:(SEL)action {
    image.accessibilityDescription = title;
    NSButton *button = [NSButton buttonWithImage:image target:self action:action];
    button.toolTip = title;
    button.bordered = NO;
    button.imageScaling = NSImageScaleNone;
    button.contentTintColor = NSColor.whiteColor;
    // A dark disc keeps the mark readable over bright video.
    button.wantsLayer = YES;
    button.layer.cornerRadius = 11;
    button.layer.backgroundColor = [NSColor.blackColor colorWithAlphaComponent:.45].CGColor;
    button.layer.borderWidth = 1;
    button.layer.borderColor = [NSColor.whiteColor colorWithAlphaComponent:.16].CGColor;
    NSRect b = _body.bounds;
    button.frame = NSMakeRect(b.size.width-x,b.size.height-30,22,22);
    button.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
    button.hidden = YES;
    button.alphaValue = 0;
    [_body addSubview:button];
    return button;
}
- (void)selectMode:(NSMenuItem *)sender { [self show:(Mode)(sender.tag-1)]; }
- (void)foldCard:(id)sender { [self show:Icon]; }
- (void)hideCard:(id)sender { [self show:Hidden]; }
- (NSRect)shown { return NSInsetRect(_panel.frame,pad,pad); }
- (void)place:(NSRect)frame { [_panel setFrame:NSInsetRect(frame,-pad,-pad) display:YES]; }
- (NSRect)occupied {
    if (!_panel.visible || _mode == Hidden) return NSZeroRect;
    return _mode == Card ? _cardFrame : _iconFrame;
}
// 0 shows the card and 1 shows the icon.
- (double)iconness { return _glyph.alphaValue; }
- (void)morph:(double)icon {
    _card.alphaValue = 1-icon;
    _glyph.alphaValue = icon;
    _body.layer.cornerRadius = cardRadius + (iconRadius-cardRadius)*icon;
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
// Springs settle in about a third of a second; other changes ease out over 0.2 seconds.
- (void)animateTo:(NSRect)frame alpha:(double)alpha icon:(double)icon spring:(BOOL)spring done:(void (^)(void))done {
    [self stopMotion];
    NSRect from = self.shown;
    double fromAlpha = _panel.alphaValue, fromIcon = self.iconness;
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
        double p = spring ? layout::spring(t) : layout::easeOut(t/.2);
        BOOL settled = spring ? t > .6 || (t > .1 && fabs(1-p)*distance < .25) : t >= .2;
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
    if (visible && _mode != Card) return;
    for (NSButton *button in @[_fold,_hide]) {
        if (visible) button.hidden = NO;
        if (instant) {
            button.alphaValue = visible;
            button.hidden = !visible;
            continue;
        }
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = visible ? .12 : .2;
            button.animator.alphaValue = visible;
        } completionHandler:^{
            if (!visible && button.alphaValue == 0) button.hidden = YES;
        }];
    }
}
- (void)save {
    if (instant) return;
    [NSUserDefaults.standardUserDefaults setObject:NSStringFromRect(_cardFrame) forKey:self.savedKey];
}
// Move out of the way, vertically, when the other preview lands on this one.
- (void)yieldTo:(NSRect)rect {
    NSRect mine = self.occupied;
    if (NSIsEmptyRect(mine) || !NSIntersectsRect(mine,rect)) return;
    NSRect to = layout::avoid(mine,rect,_area);
    if (_mode == Card) {
        _cardFrame = to;
        _iconFrame = NSZeroRect;
    } else {
        _iconFrame = to;
        _cardFrame = layout::swapSize(to,_cardFrame.size,_area);
    }
    [self save];
    [self animateTo:to alpha:1 icon:_mode == Icon spring:YES done:nil];
}
- (void)dropped {
    NSRect to = layout::avoid(layout::snap(self.shown,_area),_peer.occupied,_area);
    if (_mode == Card) {
        _cardFrame = to;
        _iconFrame = NSZeroRect;
    } else {
        _iconFrame = to;
        _cardFrame = layout::swapSize(to,_cardFrame.size,_area);
    }
    [self save];
    [self animateTo:to alpha:1 icon:_mode == Icon spring:YES done:nil];
}
- (void)toggleSize {
    double w = _cardFrame.size.width < (layout::smallWidth+layout::largeWidth)/2 ? layout::largeWidth : layout::smallWidth;
    w = MIN(w, MIN(_area.size.width,_area.size.height*16/9)-24);
    _cardFrame = layout::swapSize(_cardFrame,NSMakeSize(w,w*9/16),_area);
    _iconFrame = NSZeroRect;
    [self save];
    [self animateTo:_cardFrame alpha:1 icon:0 spring:YES done:nil];
    [_peer yieldTo:_cardFrame];
}
- (void)show:(Mode)mode {
    BOOL wasVisible = _panel.visible;
    _mode = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    for (int i=0;i<3;i++) [_menu itemWithTag:i+1].state = mode==i ? NSControlStateValueOn : NSControlStateValueOff;
    [self stopMotion];
    if (_fold) for (NSButton *button in @[_fold,_hide]) {
        button.hidden = YES;
        button.alphaValue = 0;
    }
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
    if (NSIsEmptyRect(_iconFrame)) _iconFrame = layout::swapSize(_cardFrame,small,_area);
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
    [_panel display];
}
- (void)updateScreen:(NSScreen *)screen {
    _area = screen.visibleFrame;
    double w = MIN(_cardFrame.size.width, MIN(_area.size.width,_area.size.height*16/9));
    _cardFrame.size = NSMakeSize(w,w*9/16);
    _cardFrame = layout::fit(_cardFrame,_area);
    _iconFrame = NSZeroRect;
    [self finishTransition];
    if (_mode == Hidden) return;
    [self stopMotion];
    _iconFrame = layout::swapSize(_cardFrame,NSMakeSize(layout::iconSize,layout::iconSize),_area);
    [self place:_mode == Card ? _cardFrame : _iconFrame];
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
- (void)hover {
    [_panel.contentView mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
        modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil eventNumber:0
        trackingNumber:0 userData:nullptr]];
}
- (BOOL)testModes {
    instant = YES;
    if (_panel.visible) return NO;
    [self selectMode:[_menu itemWithTag:Card+1]];
    if (!_panel.visible || _card.hidden || _panel.keyWindow || !NSContainsRect(_area,_panel.frame)) return NO;
    if (![_camera testRenderingIn:_card]) { NSLog(@"Video test failed"); return NO; }
    NSView *view = _panel.contentView;
    if ([view hitTest:NSMakePoint(50,50)] != view) return NO;
    // A drop snaps to the nearest corner.
    NSRect original = self.shown;
    [self dragFrom:NSMakePoint(50,50) by:NSMakePoint(-NSWidth(_area),NSHeight(_area))];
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
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(NSWidth(_area),-NSHeight(_area))];
    NSRect icon = self.shown;
    if (NSMaxX(icon) != NSMaxX(_area)-layout::margin || NSMinY(icon) != NSMinY(_area)+layout::margin) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    r = self.shown;
    if (!NSEqualSizes(r.size,before.size) || NSMaxX(r) != NSMaxX(icon) || NSMinY(r) != NSMinY(icon)) return NO;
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
- (void)onChange:(void (^)(void))handler { _camera.changed = handler; }
- (BOOL)testPair:(Preview *)other {
    instant = YES;
    if (_panel || other.panel) return NO;
    [self resetFrame];
    [other resetFrame];
    [self showBoth:nil];
    NSRect original = other.shown;
    BOOL ok = _panel.visible && other.panel.visible && !NSIntersectsRect(original,self.shown);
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
