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
@property NSButton *fold, *hide;
@property NSView *badge;
@property NSPanel *toast;
@property NSTimer *toastTimer;
- (void)show:(Mode)mode;
- (void)stopCamera;
@end

static NSString *stateTitle(CameraState state) {
    switch (state) {
        case CameraStarting: return @"Starting";
        case CameraLive: return @"Live";
        case CameraDisconnected: return @"Disconnected";
        default: return @"";
    }
}

static NSColor *stateColor(CameraState state) {
    switch (state) {
        case CameraStarting: return NSColor.systemOrangeColor;
        case CameraLive: return NSColor.systemRedColor;
        default: return NSColor.systemGrayColor;
    }
}

// The status dot. Stays visible on the card and on the icon. Clicking it stops the camera.
@interface Badge : NSView
@property(weak) Preview *owner;
@property CameraState state;
@property BOOL compact, hovering;
@end

@implementation Badge
+ (NSDictionary *)textStyle {
    return @{NSFontAttributeName:[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],
             NSForegroundColorAttributeName:NSColor.whiteColor};
}
- (BOOL)active { return _state == CameraStarting || _state == CameraLive; }
- (NSSize)fittingSize {
    if (_compact) return NSMakeSize(18,18);
    return NSMakeSize(ceil([stateTitle(_state) sizeWithAttributes:Badge.textStyle].width)+30,20);
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
}
- (void)mouseEntered:(NSEvent *)event { self.hovering = YES; self.needsDisplay = YES; }
- (void)mouseExited:(NSEvent *)event { self.hovering = NO; self.needsDisplay = YES; }
- (void)resetCursorRects {
    if (self.active) [self addCursorRect:self.bounds cursor:NSCursor.pointingHandCursor];
}
// Keep the click here so it never starts a drag of the preview.
- (void)mouseDown:(NSEvent *)event {}
- (void)mouseDragged:(NSEvent *)event {}
- (void)mouseUp:(NSEvent *)event {
    if (self.active && NSPointInRect([self convertPoint:event.locationInWindow fromView:nil],self.bounds))
        [self.owner stopCamera];
}
- (void)drawRect:(NSRect)rect {
    NSRect b = self.bounds;
    BOOL stop = _hovering && self.active;
    if (_compact) {
        NSRect dot = NSInsetRect(b,2,2);
        [[NSColor colorWithWhite:.11 alpha:1] setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
        [stateColor(_state) setFill];
        [[NSBezierPath bezierPathWithOvalInRect:NSInsetRect(dot,2,2)] fill];
        if (stop) {
            [NSColor.whiteColor setFill];
            NSRect square = NSInsetRect(dot,5,5);
            [[NSBezierPath bezierPathWithRoundedRect:square xRadius:1 yRadius:1] fill];
        }
        return;
    }
    [[NSColor colorWithWhite:0 alpha:stop ? .72 : .55] setFill];
    [[NSBezierPath bezierPathWithRoundedRect:b xRadius:NSHeight(b)/2 yRadius:NSHeight(b)/2] fill];
    NSRect dot = NSMakeRect(8,NSMidY(b)-4,8,8);
    [stateColor(_state) setFill];
    if (stop) [[NSBezierPath bezierPathWithRoundedRect:dot xRadius:1.5 yRadius:1.5] fill];
    else [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
    NSString *title = stop ? @"Stop" : stateTitle(_state);
    NSSize size = [title sizeWithAttributes:Badge.textStyle];
    [title drawAtPoint:NSMakePoint(22,NSMidY(b)-size.height/2) withAttributes:Badge.textStyle];
}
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
- (void)mouseEntered:(NSEvent *)event {
    if (self.owner.mode == Card) self.owner.fold.hidden = self.owner.hide.hidden = NO;
}
- (void)mouseExited:(NSEvent *)event { self.owner.fold.hidden = self.owner.hide.hidden = YES; }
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
    Badge *badge = [Badge new];
    badge.owner = self;
    _badge = badge;
    [surface addSubview:badge];
    _fold = [self control:@"minus.circle.fill" title:@"Collapse to Icon" x:74 action:@selector(foldCard:)];
    _hide = [self control:@"xmark.circle.fill" title:@"Hide" x:44 action:@selector(hideCard:)];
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
    if (_camera.state == CameraLive) [self showToast];
}
- (void)stopCamera {
    [_camera stop];
    [self closeToast:NO];
}
- (void)updateBadge {
    Badge *badge = (Badge *)_badge;
    CameraState state = _camera.state;
    if (state != CameraLive) [self closeToast:NO];
    if (!badge) return;
    badge.state = state;
    badge.compact = _mode == Icon;
    badge.hidden = state == CameraOff;
    badge.toolTip = badge.active ? @"Stop camera" : nil;
    NSSize size = badge.fittingSize;
    NSRect b = _panel.contentView.bounds;
    // The icon is round, so sit the dot on its upper right edge rather than in the corner.
    double inset = NSWidth(b)*.235;
    badge.frame = badge.compact ? NSMakeRect(NSMidX(b)+inset-size.width/2,NSMidY(b)+inset-size.height/2,size.width,size.height)
                                : NSMakeRect(8,NSHeight(b)-size.height-8,size.width,size.height);
    badge.autoresizingMask = NSViewMinYMargin|(badge.compact ? NSViewMinXMargin : NSViewMaxXMargin);
    badge.needsDisplay = YES;
    [_panel invalidateCursorRectsForView:badge];
}
// A small note near the cursor so hiding the preview is not mistaken for stopping the video.
- (void)showToast {
    [self closeToast:NO];
    NSTextField *label = [NSTextField labelWithString:@"Preview hidden. Video is still live."];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    label.textColor = NSColor.labelColor;
    [label sizeToFit];
    NSButton *stop = [NSButton buttonWithTitle:@"Stop camera" target:self action:@selector(stopFromToast:)];
    stop.controlSize = NSControlSizeSmall;
    stop.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
    stop.bezelColor = NSColor.systemRedColor;
    stop.hasDestructiveAction = YES;
    [stop sizeToFit];
    double h = 40, w = 14+NSWidth(label.frame)+12+NSWidth(stop.frame)+10;
    label.frame = NSMakeRect(14,round((h-NSHeight(label.frame))/2),NSWidth(label.frame),NSHeight(label.frame));
    stop.frame = NSMakeRect(w-10-NSWidth(stop.frame),round((h-NSHeight(stop.frame))/2),NSWidth(stop.frame),NSHeight(stop.frame));

    NSPoint mouse = NSEvent.mouseLocation;
    NSRect area = _area;
    for (NSScreen *screen in NSScreen.screens)
        if (NSMouseInRect(mouse,screen.frame,NO)) area = screen.visibleFrame;
    NSRect frame = layout::fit(NSMakeRect(mouse.x+12,mouse.y-h-16,w,h),NSInsetRect(area,8,8));
    _toast = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _toast.opaque = NO;
    _toast.backgroundColor = NSColor.clearColor;
    _toast.hasShadow = YES;
    _toast.hidesOnDeactivate = NO;
    _toast.level = NSPopUpMenuWindowLevel;
    _toast.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _toast.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;
    NSVisualEffectView *content = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0,0,w,h)];
    content.material = NSVisualEffectMaterialHUDWindow;
    content.state = NSVisualEffectStateActive;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(21,21) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(10,10,10,10);
    mask.resizingMode = NSImageResizingModeStretch;
    content.maskImage = mask;
    [content addSubview:label];
    [content addSubview:stop];
    [content addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
    _toast.contentView = content;
    _toast.alphaValue = 0;
    [_toast orderFrontRegardless];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .15;
        self.toast.animator.alphaValue = 1;
    }];
    [self scheduleToastClose:3];
}
- (void)scheduleToastClose:(NSTimeInterval)delay {
    [_toastTimer invalidate];
    __weak Preview *weak = self;
    _toastTimer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *) {
        [weak closeToast:YES];
    }];
}
// Pause the countdown while the pointer is on the toast.
- (void)mouseEntered:(NSEvent *)event { [_toastTimer invalidate]; }
- (void)mouseExited:(NSEvent *)event { if (_toast) [self scheduleToastClose:1.5]; }
- (void)stopFromToast:(id)sender { [self stopCamera]; }
- (void)closeToast:(BOOL)animated {
    [_toastTimer invalidate];
    _toastTimer = nil;
    NSPanel *toast = _toast;
    _toast = nil;
    if (!toast) return;
    if (!animated) { [toast orderOut:nil]; return; }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        toast.animator.alphaValue = 0;
    } completionHandler:^{ [toast orderOut:nil]; }];
}
- (void)show:(Mode)mode {
    _mode = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    [_camera showPreviewIn:mode == Card ? _card : nil];
    for (int i=0;i<3;i++) [_menu itemWithTag:i+1].state = mode==i ? NSControlStateValueOn : NSControlStateValueOff;
    if (mode == Hidden) { [_panel orderOut:nil]; return; }
    _card.hidden = mode == Icon;
    _fold.hidden = _hide.hidden = YES;
    if (mode == Card) [self closeToast:NO];
    NSSize small = NSMakeSize(layout::iconSize,layout::iconSize);
    if (NSIsEmptyRect(_iconFrame)) _iconFrame = layout::swapSize(_cardFrame,small,_area);
    NSRect frame = mode == Card ? _cardFrame : _iconFrame;
    [_panel setFrame:frame display:NO];
    [self updateBadge];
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
    if (!_badge.hidden || _toast) return NO;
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
    [_fold performClick:nil];
    if (_panel.frame.size.width != layout::iconSize || !_card.hidden) return NO;
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    if (!NSEqualRects(before,_panel.frame)) return NO;
    [self show:Icon];
    NSRect icon = _panel.frame;
    [self dragFrom:NSMakePoint(24,24) by:NSMakePoint(-20,20)];
    if (!NSEqualRects(NSOffsetRect(icon,-20,20),_panel.frame)) return NO;
    NSRect dot = _badge.frame;
    if (hypot(NSMidX(dot)-24,NSMidY(dot)-24)+NSWidth(dot)/2-2 > 24 || [view hitTest:NSMakePoint(NSMidX(dot),NSMidY(dot))] != view) return NO;
    [self showToast];
    NSButton *stop = nil;
    for (NSView *sub in _toast.contentView.subviews)
        if ([sub isKindOfClass:NSButton.class]) stop = (NSButton *)sub;
    if (!_toast.visible || _toast.keyWindow || !stop) return NO;
    [stop performClick:nil];
    if (_toast) return NO;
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
        [weak updateBadge];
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
    [self closeToast:NO];
    [_panel orderOut:nil];

}
@end
