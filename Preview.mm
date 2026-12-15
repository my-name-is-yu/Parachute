#import "Camera.h"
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

// Draw on top of video: a 45% black capsule with white text, the same on any wallpaper.
static NSDictionary *overlayText() {
    return @{NSFontAttributeName:[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],
             NSForegroundColorAttributeName:NSColor.whiteColor};
}
static NSColor *overlayFill() { return [NSColor colorWithWhite:0 alpha:.45]; }

// Shows that the camera is live. Display only: clicks fall through to the preview.
@interface LiveBadge : NSView
@end

@implementation LiveBadge
- (instancetype)init {
    if (!(self = [super initWithFrame:NSMakeRect(0,0,ceil([@"Live" sizeWithAttributes:overlayText()].width)+28,20)])) return nil;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityStaticTextRole;
    self.accessibilityLabel = @"Live";
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)rect {
    NSRect b = self.bounds;
    [overlayFill() setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:NSHeight(b)/2 yRadius:NSHeight(b)/2] fill];
    [NSColor.systemRedColor setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(8,NSMidY(b)-3.5,7,7)] fill];
    NSSize size = [@"Live" sizeWithAttributes:overlayText()];
    [@"Live" drawAtPoint:NSMakePoint(20,NSMidY(b)-size.height/2) withAttributes:overlayText()];
}
@end

// A short note beside the pointer with one action. Closes after a few seconds,
// stays while the pointer is on it, and can be swiped away.
@interface Toast : NSPanel
+ (Toast *)showNear:(NSPoint)point text:(NSString *)text button:(NSString *)title target:(id)target action:(SEL)action;
- (void)closeAfter:(NSTimeInterval)delay;
- (void)dismiss:(BOOL)animated;
- (void)offsetBy:(NSPoint)delta;
- (void)settle;
@end

@interface ToastView : NSVisualEffectView
@property(weak) Toast *toast;
@end

@implementation Toast {
    NSTimer *timer;
    NSRect home;
}
+ (Toast *)showNear:(NSPoint)point text:(NSString *)text button:(NSString *)title target:(id)target action:(SEL)action {
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13];
    [label sizeToFit];
    NSButton *button = [NSButton buttonWithTitle:title target:target action:action];
    button.controlSize = NSControlSizeSmall;
    [button sizeToFit];
    const double h = 36;
    const double w = 16+NSWidth(label.frame)+12+NSWidth(button.frame)+8;
    label.frame = NSMakeRect(16,round((h-NSHeight(label.frame))/2),NSWidth(label.frame),NSHeight(label.frame));
    button.frame = NSMakeRect(w-8-NSWidth(button.frame),round((h-NSHeight(button.frame))/2),NSWidth(button.frame),NSHeight(button.frame));

    NSRect area = NSScreen.mainScreen.visibleFrame;
    for (NSScreen *screen in NSScreen.screens)
        if (NSMouseInRect(point,screen.frame,NO)) area = screen.visibleFrame;
    NSRect frame = layout::fit(NSMakeRect(point.x+12,point.y-h-16,w,h),NSInsetRect(area,8,8));
    Toast *toast = [[Toast alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    toast->home = frame;
    toast.releasedWhenClosed = NO;
    toast.opaque = NO;
    toast.backgroundColor = NSColor.clearColor;
    toast.hasShadow = YES;
    toast.hidesOnDeactivate = NO;
    toast.level = NSPopUpMenuWindowLevel;
    toast.sharingType = NSWindowSharingNone;
    toast.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    ToastView *content = [[ToastView alloc] initWithFrame:NSMakeRect(0,0,w,h)];
    content.toast = toast;
    content.material = NSVisualEffectMaterialPopover;
    content.state = NSVisualEffectStateActive;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(h+1,h) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:h/2 yRadius:h/2] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(h/2,h/2,h/2,h/2);
    mask.resizingMode = NSImageResizingModeStretch;
    content.maskImage = mask;
    [content addSubview:label];
    [content addSubview:button];
    toast.contentView = content;
    toast.alphaValue = 0;
    [toast orderFrontRegardless];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .15;
        toast.animator.alphaValue = 1;
    }];
    NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey:text, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityHigh)});
    [toast closeAfter:3];
    return toast;
}
- (void)closeAfter:(NSTimeInterval)delay {
    [timer invalidate];
    __weak Toast *weak = self;
    timer = delay > 0 ? [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *) {
        [weak dismiss:YES];
    }] : nil;
}
- (void)dismiss:(BOOL)animated { [self dismissToward:NSZeroPoint animated:animated]; }
- (void)dismissToward:(NSPoint)direction animated:(BOOL)animated {
    [timer invalidate];
    timer = nil;
    if (!self.visible) return;
    if (!animated) { [self orderOut:nil]; return; }
    BOOL still = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    NSRect end = NSOffsetRect(self.frame,still ? 0 : direction.x*24,still ? 0 : direction.y*24);
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        self.animator.alphaValue = 0;
        [self.animator setFrame:end display:YES];
    } completionHandler:^{ [self orderOut:nil]; }];
}
// Follow the pointer or the fingers, then either leave in that direction or return.
- (void)offsetBy:(NSPoint)delta {
    [self setFrameOrigin:NSMakePoint(NSMinX(home)+delta.x,NSMinY(home)+delta.y)];
}
- (void)settle {
    NSPoint delta = NSMakePoint(NSMinX(self.frame)-NSMinX(home),NSMinY(self.frame)-NSMinY(home));
    double distance = hypot(delta.x,delta.y);
    if (distance > 40) {
        [self dismissToward:NSMakePoint(delta.x/distance,delta.y/distance) animated:YES];
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        [self.animator setFrame:self->home display:YES];
    }];
}
@end

@implementation ToastView {
    NSPoint start, scrolled;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { [self.toast closeAfter:0]; }
- (void)mouseExited:(NSEvent *)event { if (self.toast.visible) [self.toast closeAfter:1.5]; }
- (void)mouseDown:(NSEvent *)event { start = NSEvent.mouseLocation; }
- (void)mouseDragged:(NSEvent *)event {
    NSPoint now = NSEvent.mouseLocation;
    [self.toast offsetBy:NSMakePoint(now.x-start.x,now.y-start.y)];
}
- (void)mouseUp:(NSEvent *)event { [self.toast settle]; }
- (void)scrollWheel:(NSEvent *)event {
    if (!event.hasPreciseScrollingDeltas || event.momentumPhase != NSEventPhaseNone) return;
    if (event.phase == NSEventPhaseBegan) scrolled = NSZeroPoint;
    double sign = event.isDirectionInvertedFromDevice ? 1 : -1;
    scrolled.x += sign*event.scrollingDeltaX;
    scrolled.y -= sign*event.scrollingDeltaY;
    [self.toast offsetBy:scrolled];
    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) [self.toast settle];
}
@end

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
@property NSButton *fold, *hide, *stop;
@property LiveBadge *badge;
@property Toast *toast;
- (void)show:(Mode)mode;
- (void)showControls:(BOOL)visible;
@end

@interface Surface : NSView
@property(weak) Preview *owner;
@end

@implementation Surface {
    NSPoint start;
    NSRect initial;
    BOOL resizing, left, bottom, moved;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (NSView *)hitTest:(NSPoint)p {
    NSView *hit = [super hitTest:p];
    return hit == self.owner.card ? self : hit;
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { [self.owner showControls:self.owner.mode == Card]; }
- (void)mouseExited:(NSEvent *)event { [self.owner showControls:NO]; }
- (void)resetCursorRects {
    [self addCursorRect:self.bounds cursor:self.owner.mode == Icon ? NSCursor.pointingHandCursor : NSCursor.openHandCursor];
    if (self.owner.mode != Card) return;
    for (int i=0; i<4; i++) {
        NSRect r = NSMakeRect(i&1 ? self.bounds.size.width-18 : 0, i&2 ? self.bounds.size.height-18 : 0,18,18);
        [self addCursorRect:r cursor:NSCursor.crosshairCursor];
    }
}
- (void)mouseDown:(NSEvent *)event {
    start = [self.window convertPointToScreen:event.locationInWindow];
    initial = self.window.frame;
    NSPoint p = event.locationInWindow;
    left = p.x < 18;
    bottom = p.y < 18;
    resizing = self.owner.mode == Card && (left || p.x > initial.size.width-18)
        && (bottom || p.y > initial.size.height-18);
    moved = NO;
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
    double dx = point.x-start.x, dy = point.y-start.y;
    if (!moved && hypot(dx,dy)<3) return;
    moved = YES;
    NSRect area = self.owner.area;
    NSRect next = resizing ? layout::resize(initial,area,left,bottom,dx,dy)
                           : layout::fit(NSOffsetRect(initial,dx,dy),area);
    [self.window setFrame:next display:YES];
    if (self.owner.mode == Card) {
        self.owner.cardFrame = next;
        self.owner.iconFrame = NSZeroRect;
    } else {
        self.owner.iconFrame = next;
        self.owner.cardFrame = layout::swapSize(next,self.owner.cardFrame.size,area);
    }
}
- (void)mouseUp:(NSEvent *)event {
    if (!moved && self.owner.mode == Icon) [self.owner show:Card];
}
- (void)drawRect:(NSRect)rect {
    if (self.owner.mode != Icon) return;
    [[NSColor colorWithWhite:.11 alpha:.96] setFill];
    NSRectFill(rect);
    [(self.owner.phone ? @"📱" : @"💻") drawAtPoint:NSMakePoint(8,7) withAttributes:@{NSFontAttributeName:[NSFont systemFontOfSize:28]}];
}
@end

@implementation Preview
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone {
    if (!(self = [super init])) return nil;
    _area = screen.visibleFrame;
    double w = MIN(320., MIN(_area.size.width,_area.size.height*16/9)-24);
    _cardFrame = NSMakeRect(NSMaxX(_area)-w-12, NSMinY(_area)+12,w,w*9/16);
    _phone = phone;
    if (phone) _cardFrame.origin.y += _cardFrame.size.height + 12;
    _sourceName = display.sourceName;
    _menu = menu;
    _camera = [[Camera alloc] initWithDisplay:display menu:menu phone:phone];
    [self onChange:nil];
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
    _panel = [[NSPanel alloc] initWithContentRect:_cardFrame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.level = NSFloatingWindowLevel;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    Surface *surface = [[Surface alloc] initWithFrame:NSMakeRect(0,0,_cardFrame.size.width,_cardFrame.size.height)];
    surface.owner = self;
    surface.wantsLayer = YES;
    surface.layer.masksToBounds = YES;
    surface.layer.borderWidth = 1;
    surface.layer.borderColor = [NSColor colorWithWhite:1 alpha:.24].CGColor;
    _panel.contentView = surface;
    _card = [[CameraView alloc] initWithFrame:surface.bounds];
    _card.sourceName = _sourceName;
    _card.autoresizingMask = NSViewWidthSizable|NSViewHeightSizable;
    _card.layerContentsRedrawPolicy = NSViewLayerContentsRedrawDuringViewResize;
    [surface addSubview:_card];
    _badge = [LiveBadge new];
    _badge.frame = NSMakeRect(8,_cardFrame.size.height-NSHeight(_badge.frame)-8,NSWidth(_badge.frame),NSHeight(_badge.frame));
    _badge.autoresizingMask = NSViewMinYMargin|NSViewMaxXMargin;
    [surface addSubview:_badge];
    _fold = [self control:@"minus.circle.fill" title:@"Collapse to Icon" x:74 action:@selector(foldCard:)];
    _hide = [self control:@"xmark.circle.fill" title:@"Hide" x:44 action:@selector(hideCard:)];
    _stop = [NSButton buttonWithTitle:@"" target:self action:@selector(stopCamera:)];
    _stop.bordered = NO;
    _stop.attributedTitle = [[NSAttributedString alloc] initWithString:@"Stop Camera" attributes:overlayText()];
    _stop.wantsLayer = YES;
    _stop.layer.backgroundColor = overlayFill().CGColor;
    _stop.layer.cornerRadius = 11;
    double w = ceil(_stop.attributedTitle.size.width)+20;
    _stop.frame = NSMakeRect(NSMinX(_fold.frame)-6-w,NSMidY(_fold.frame)-11,w,22);
    _stop.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
    _stop.hidden = YES;
    [_panel.contentView addSubview:_stop];
    [self cameraChanged];
}
- (NSButton *)control:(NSString *)symbol title:(NSString *)title x:(double)x action:(SEL)action {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title]
        target:self action:action];
    button.toolTip = title;
    button.bordered = NO;
    button.contentTintColor = NSColor.whiteColor;
    button.imageScaling = NSImageScaleProportionallyUpOrDown;
    NSRect b = _panel.contentView.bounds;
    button.frame = NSMakeRect(b.size.width-x,b.size.height-32,24,24);
    button.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
    [_panel.contentView addSubview:button];
    return button;
}
- (void)selectMode:(NSMenuItem *)sender { [self show:(Mode)(sender.tag-1)]; }
- (void)foldCard:(id)sender { [self show:Icon]; }
- (void)hideCard:(id)sender {
    [self show:Hidden];
    if (_camera.streaming) [self showToast];
}
- (void)showToast {
    [_toast dismiss:NO];
    _toast = [Toast showNear:NSEvent.mouseLocation text:@"Preview hidden. Video is still live."
        button:@"Stop Camera" target:self action:@selector(stopCamera:)];
}
- (void)stopCamera:(id)sender { [_camera stop]; }
// Stop Camera appears with the other controls only while video is live.
- (void)showControls:(BOOL)visible {
    _fold.hidden = _hide.hidden = !visible;
    _stop.hidden = !visible || !_camera.streaming;
    _badge.hidden = !_camera.streaming || _mode != Card || (!_stop.hidden && NSIntersectsRect(_badge.frame,_stop.frame));
}
- (void)cameraChanged {
    if (!_camera.streaming) [_toast dismiss:YES];
    [self showControls:!_hide.hidden];
}
- (void)show:(Mode)mode {
    _mode = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    [_camera showPreviewIn:mode == Card ? _card : nil];
    for (int i=0;i<3;i++) [_menu itemWithTag:i+1].state = mode==i ? NSControlStateValueOn : NSControlStateValueOff;
    if (mode == Hidden) { [_panel orderOut:nil]; return; }
    _card.hidden = mode == Icon;
    if (mode == Card) [_toast dismiss:NO];
    NSSize small = NSMakeSize(layout::iconSize,layout::iconSize);
    if (NSIsEmptyRect(_iconFrame)) _iconFrame = layout::swapSize(_cardFrame,small,_area);
    NSRect frame = mode == Card ? _cardFrame : _iconFrame;
    [_panel setFrame:frame display:NO];
    [self showControls:NO];
    _panel.contentView.layer.cornerRadius = mode == Icon ? 24 : 13;
    _panel.contentView.needsDisplay = YES;
    [_panel invalidateCursorRectsForView:_panel.contentView];
    [_panel orderFrontRegardless];
    [_panel display];
}
- (void)updateScreen:(NSScreen *)screen {
    _area = screen.visibleFrame;
    double w = MIN(_cardFrame.size.width, MIN(_area.size.width,_area.size.height*16/9));
    _cardFrame.size = NSMakeSize(w,w*9/16);
    _cardFrame = layout::fit(_cardFrame,_area);
    _iconFrame = NSZeroRect;
    [self show:_mode];
}
// Local events go directly to this view. No system-wide input is posted.
- (void)dragFrom:(NSPoint)start by:(NSPoint)delta {
    NSView *view = _panel.contentView;
    auto event = [&](NSEventType type, NSPoint point) {
        return [NSEvent mouseEventWithType:type location:point modifierFlags:0 timestamp:0
            windowNumber:_panel.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    };
    [view mouseDown:event(NSEventTypeLeftMouseDown,start)];
    NSPoint end = NSMakePoint(start.x+delta.x,start.y+delta.y);
    [view mouseDragged:event(NSEventTypeLeftMouseDragged,end)];
    [view mouseUp:event(NSEventTypeLeftMouseUp,end)];
}
- (BOOL)testModes {
    if (_panel.visible) return NO;
    [self selectMode:[_menu itemWithTag:Card+1]];
    if (!_panel.visible || _card.hidden || _panel.keyWindow || !NSContainsRect(_area,_panel.frame)) return NO;
    if (!_badge.hidden || [_panel.contentView hitTest:NSMakePoint(NSMidX(_badge.frame),NSMidY(_badge.frame))] != _panel.contentView) return NO;
    if (![_camera testRenderingIn:_card]) { NSLog(@"Video test failed"); return NO; }
    NSView *view = _panel.contentView;
    if ([view hitTest:NSMakePoint(50,50)] != view) return NO;
    NSRect original = _panel.frame;
    [self dragFrom:NSMakePoint(50,50) by:NSMakePoint(-80,60)];
    if (!NSEqualRects(_panel.frame,NSOffsetRect(original,-80,60))) return NO;
    [self dragFrom:NSMakePoint(6,NSHeight(original)-6) by:NSMakePoint(-64,36)];
    NSRect before = _panel.frame;
    if (NSWidth(before) != NSWidth(original)+64 || NSHeight(before) != NSHeight(original)+36 ||
        NSMaxX(before) != NSMaxX(original)-80 || NSMinY(before) != NSMinY(original)+60) return NO;
    [view mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
        modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil eventNumber:0
        trackingNumber:0 userData:nullptr]];
    if (_fold.hidden || [view hitTest:NSMakePoint(NSMidX(_fold.frame),NSMidY(_fold.frame))] != _fold) return NO;
    if (!_stop.hidden || NSIntersectsRect(_stop.frame,_fold.frame) || NSMinX(_stop.frame) < 0) return NO;
    [self showToast];
    NSButton *stopToast = nil;
    for (NSView *sub in _toast.contentView.subviews)
        if ([sub isKindOfClass:NSButton.class]) stopToast = (NSButton *)sub;
    if (!_toast.visible || _toast.keyWindow || _toast.sharingType != NSWindowSharingNone || !stopToast) return NO;
    [_toast dismiss:NO];
    if (_toast.visible) return NO;
    [_fold performClick:nil];
    if (_panel.frame.size.width != layout::iconSize || !_card.hidden) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    if (!NSEqualRects(before,_panel.frame)) return NO;
    [self show:Icon];
    NSRect icon = _panel.frame;
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(-20,20)];
    if (!NSEqualRects(NSOffsetRect(icon,-20,20),_panel.frame)) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    if (!NSEqualRects(NSOffsetRect(before,-20,20),_panel.frame)) return NO;
    [view mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
        modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil eventNumber:0
        trackingNumber:0 userData:nullptr]];
    [_hide performClick:nil];
    return !_panel.visible;
}
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other {
    _peer = other;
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
- (void)onChange:(void (^)(void))handler {
    __weak Preview *weak = self;
    _camera.changed = ^{
        [weak cameraChanged];
        if (handler) handler();
    };
}
- (BOOL)testPair:(Preview *)other {
    if (_panel || other.panel) return NO;
    [self showBoth:nil];
    NSRect original = other.panel.frame;
    BOOL ok = _panel.visible && other.panel.visible && !NSIntersectsRect(original,_panel.frame);
    [self show:Icon];
    ok = ok && other.mode == Card && NSEqualRects(original,other.panel.frame);
    [self show:Hidden];
    ok = ok && other.panel.visible;
    [self hideBoth:nil];
    return ok && !_panel.visible && !other.panel.visible;
}
- (void)close {
    _camera.changed = nil;
    [_camera stop];
    [_toast dismiss:NO];
    [_panel orderOut:nil];

}
@end
