#import "Camera.h"
#import "Glyphs.h"
#import "Preview.h"
#import "Sharing.h"
#import "Toast.h"
#include "Layout.hpp"

@implementation CameraView
- (void)drawRect:(NSRect)rect {
    [[NSColor colorWithWhite:0.09 alpha:1] setFill];
    NSRectFill(rect);
    NSString *label = [self.sourceName stringByAppendingString:@"  ·  Camera Off"];
    NSDictionary *style = @{NSFontAttributeName:[NSFont systemFontOfSize:self.bounds.size.width / 20 weight:NSFontWeightMedium],
                            NSForegroundColorAttributeName:NSColor.whiteColor};
    NSSize size = [label sizeWithAttributes:style];
    double y = NSMidY(self.bounds)-size.height/2;
    if (self.detail.length) {
        NSMutableParagraphStyle *centered = [NSMutableParagraphStyle new];
        centered.alignment = NSTextAlignmentCenter;
        // The card is always dark, so resolve the secondary label color for dark appearance.
        __block NSColor *secondary = nil;
        [[NSAppearance appearanceNamed:NSAppearanceNameDarkAqua] performAsCurrentDrawingAppearance:^{
            secondary = [NSColor colorWithCGColor:NSColor.secondaryLabelColor.CGColor];
        }];
        NSDictionary *small = @{NSFontAttributeName:[NSFont systemFontOfSize:MAX(11., self.bounds.size.width / 40)],
                                NSForegroundColorAttributeName:secondary,
                                NSParagraphStyleAttributeName:centered};
        NSRect box = NSInsetRect(self.bounds, self.bounds.size.width / 10, 0);
        box.size.height = ceil([self.detail boundingRectWithSize:box.size options:NSStringDrawingUsesLineFragmentOrigin
            attributes:small].size.height);
        double gap = size.height * .3;
        box.origin.y = NSMidY(self.bounds) - (size.height + gap + box.size.height)/2;
        y = NSMaxY(box) + gap;
        [self.detail drawWithRect:box options:NSStringDrawingUsesLineFragmentOrigin attributes:small];
    }
    [label drawAtPoint:NSMakePoint(NSMidX(self.bounds)-size.width/2, y) withAttributes:style];
}
- (void)setDetail:(NSString *)detail {
    if (detail == _detail || [detail isEqual:_detail]) return;
    _detail = [detail copy];
    self.needsDisplay = YES;
}
@end

enum Mode { Hidden, Card, Icon };

// Text on top of video, sized and filled like the glyph controls beside it.
static NSDictionary *overlayText() {
    return @{NSFontAttributeName:[NSFont systemFontOfSize:11 weight:NSFontWeightSemibold],
             NSForegroundColorAttributeName:NSColor.whiteColor};
}
static void fillOverlay(NSRect rect) {
    NSBezierPath *capsule = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(rect,.5,.5)
        xRadius:NSHeight(rect)/2-.5 yRadius:NSHeight(rect)/2-.5];
    [[NSColor colorWithWhite:0 alpha:glyph::controlFill] setFill];
    [capsule fill];
    [[NSColor colorWithWhite:1 alpha:glyph::controlRim] setStroke];
    [capsule stroke];
}

// Shows that the camera is live. Display only: clicks fall through to the preview.
@interface LiveBadge : NSView
@end

@implementation LiveBadge
- (instancetype)init {
    NSString *title = cameraStateTitle(CameraState::Live);
    double w = ceil([title sizeWithAttributes:overlayText()].width)+26;
    if (!(self = [super initWithFrame:NSMakeRect(0,0,w,glyph::controlSize)])) return nil;
    self.accessibilityElement = YES;
    self.accessibilityRole = NSAccessibilityStaticTextRole;
    self.accessibilityLabel = title;
    return self;
}
- (NSView *)hitTest:(NSPoint)point { return nil; }
- (void)drawRect:(NSRect)rect {
    NSRect b = self.bounds;
    fillOverlay(b);
    [cameraStateColor(CameraState::Live) setFill];
    glyph::dot(NSMakePoint(11,NSMidY(b)),7);
    NSString *title = cameraStateTitle(CameraState::Live);
    NSSize size = [title sizeWithAttributes:overlayText()];
    [title drawAtPoint:NSMakePoint(19,NSMidY(b)-size.height/2) withAttributes:overlayText()];
}
@end

// A text button drawn like the glyph controls, for actions that need a word.
@interface OverlayButton : NSButton
@end

@implementation OverlayButton
- (void)drawRect:(NSRect)rect {
    fillOverlay(self.bounds);
    NSSize size = [self.title sizeWithAttributes:overlayText()];
    [self.title drawAtPoint:NSMakePoint(NSMidX(self.bounds)-size.width/2,NSMidY(self.bounds)-size.height/2)
             withAttributes:overlayText()];
}
@end

@interface Preview ()
@property Camera *camera;
@property(copy) NSString *sourceName;
@property NSPanel *panel;
@property NSMenu *menu;
@property BOOL phone;
@property(weak) Preview *peer;
@property(weak) NSMenuItem *captureItem;
@property Mode mode;
@property NSRect area, cardFrame, iconFrame;
@property CameraView *card;
@property NSButton *fold, *hide, *stop, *settings;
@property LiveBadge *badge;
@property(weak) Toast *toast;
@property NSMenuItem *stopBothItem;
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
    [[NSColor colorWithWhite:1 alpha:.9] setStroke];
    glyph::draw(self.owner.phone ? glyph::Phone : glyph::Laptop, NSInsetRect(self.bounds, 11, 11));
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
    _panel.sharingType = localSharingType();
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
    _badge.frame = NSMakeRect(8,_cardFrame.size.height-8-NSHeight(_badge.frame),NSWidth(_badge.frame),NSHeight(_badge.frame));
    _badge.autoresizingMask = NSViewMinYMargin|NSViewMaxXMargin;
    [surface addSubview:_badge];
    _fold = [self control:glyph::Collapse title:@"Collapse to Icon" x:58 action:@selector(foldCard:)];
    _hide = [self control:glyph::Close title:@"Hide Preview" x:30 action:@selector(hideCard:)];
    _stop = [OverlayButton buttonWithTitle:@"Stop Camera" target:self action:@selector(stopCamera:)];
    _stop.bordered = NO;
    double w = ceil([_stop.title sizeWithAttributes:overlayText()].width)+20;
    _stop.frame = NSMakeRect(NSMinX(_fold.frame)-6-w,NSMinY(_fold.frame),w,glyph::controlSize);
    _stop.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
    [_panel.contentView addSubview:_stop];
    [self showControls:NO];
    _settings = [NSButton buttonWithTitle:@"Open System Settings" target:_camera action:@selector(openSettings:)];
    _settings.controlSize = NSControlSizeSmall;
    _settings.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    [_settings sizeToFit];
    NSRect b = surface.bounds;
    [_settings setFrameOrigin:NSMakePoint(round(NSMidX(b)-NSWidth(_settings.frame)/2), 14)];
    _settings.autoresizingMask = NSViewMinXMargin|NSViewMaxXMargin|NSViewMaxYMargin;
    [surface addSubview:_settings];
    [self refreshFailure];
}
- (void)refreshFailure {
    // Only the local preview explains the failure. The virtual display is what a
    // meeting sees, so it keeps showing the plain off state.
    _card.detail = _camera.failureReason;
    _settings.hidden = !_camera.needsPermission || _mode != Card;
}
- (NSButton *)control:(glyph::Kind)kind title:(NSString *)title x:(double)x action:(SEL)action {
    NSButton *button = [NSButton buttonWithImage:glyph::controlImage(kind,title) target:self action:action];
    button.toolTip = title;
    button.bordered = NO;
    button.imageScaling = NSImageScaleNone;
    NSRect b = _panel.contentView.bounds;
    button.frame = NSMakeRect(b.size.width-x,b.size.height-8-glyph::controlSize,glyph::controlSize,glyph::controlSize);
    button.autoresizingMask = NSViewMinXMargin|NSViewMinYMargin;
    [_panel.contentView addSubview:button];
    return button;
}
- (void)selectMode:(NSMenuItem *)sender { [self show:(Mode)(sender.tag-1)]; }
- (void)foldCard:(id)sender { [self show:Icon]; }
- (void)hideCard:(id)sender {
    [self show:Hidden];
    if (_camera.state != CameraState::Live) return;
    __weak Camera *camera = _camera;
    _toast = [Toast showText:@"Preview hidden. Video is still live." button:@"Stop Camera"
                      action:^{ [camera stop]; } near:NSEvent.mouseLocation duration:3];
}
- (void)stopCamera:(id)sender { [_camera stop]; }
// Stop Camera joins the other controls only while video is live. The badge steps
// aside when a small preview has no room for both.
- (void)showControls:(BOOL)visible {
    BOOL live = _camera.state == CameraState::Live;
    _fold.hidden = _hide.hidden = !visible;
    _stop.hidden = !visible || !live;
    _badge.hidden = !live || _mode != Card || (!_stop.hidden && NSIntersectsRect(_badge.frame,_stop.frame));
}
- (void)show:(Mode)mode {
    _mode = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    [_camera showPreviewIn:mode == Card ? _card : nil];
    for (int i=0;i<3;i++) [_menu itemWithTag:i+1].state = mode==i ? NSControlStateValueOn : NSControlStateValueOff;
    if (mode == Hidden) { [_panel orderOut:nil]; return; }
    _card.hidden = mode == Icon;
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
    Toast *toast = [Toast showText:@"Test" button:@"Stop Camera" action:nil near:NSEvent.mouseLocation duration:3];
    if (!toast.panel.visible || toast.panel.keyWindow || toast.panel.sharingType != NSWindowSharingNone) return NO;
    [toast close];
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
    // The global shortcut only ever stops, so it can be pressed without checking first.
    _stopBothItem = [menu insertItemWithTitle:@"Stop Both Cameras" action:@selector(stopBoth:) keyEquivalent:@"p" atIndex:1];
    _stopBothItem.keyEquivalentModifierMask = NSEventModifierFlagControl|NSEventModifierFlagOption|NSEventModifierFlagCommand;
    _stopBothItem.target = self;
    [menu insertItem:NSMenuItem.separatorItem atIndex:2];
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Show Both Previews" action:@selector(showBoth:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Hide Both Previews" action:@selector(hideBoth:) keyEquivalent:@""].target = self;
    NSMenuItem *capture = [menu addItemWithTitle:@"Hide Previews from Screen Sharing"
        action:@selector(toggleCapture:) keyEquivalent:@""];
    capture.target = self;
    capture.toolTip = @"Some apps that use ScreenCaptureKit on macOS 15 or later may still capture the previews.";
    capture.state = hideFromCapture() ? NSControlStateValueOn : NSControlStateValueOff;
    _captureItem = capture;
}
- (void)applyCapture:(BOOL)hidden {
    _panel.sharingType = sharingType(hidden);
    _peer.panel.sharingType = sharingType(hidden);
}
- (void)toggleCapture:(NSMenuItem *)sender {
    BOOL hidden = !hideFromCapture();
    [NSUserDefaults.standardUserDefaults setBool:hidden forKey:HideFromCaptureKey];
    [self applyCapture:hidden];
    sender.state = hidden ? NSControlStateValueOn : NSControlStateValueOff;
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
- (NSString *)failureReason { return _camera.failureReason; }
// Updates that belong to the preview itself, run before the app-wide handler.
- (void)cameraChanged {
    // Close only this preview's toast: the other camera's warning still applies.
    if (_camera.state != CameraState::Live && _toast == Toast.current) [_toast close];
    [self showControls:!_hide.hidden];
    [self refreshFailure];
}
- (void)onChange:(void (^)(void))handler {
    __weak Preview *weak = self;
    _camera.changed = ^{
        [weak cameraChanged];
        if (handler) handler();
    };
}
- (BOOL)testPair:(Preview *)other {
    if (_panel || other.panel) return NO;
    if (![_stopBothItem.keyEquivalent isEqual:@"p"]) return NO;
    [self showBoth:nil];
    NSRect original = other.panel.frame;
    BOOL ok = _panel.visible && other.panel.visible && !NSIntersectsRect(original,_panel.frame);
    // Toggle through the menu item, then restore the stored choice.
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    id saved = [defaults objectForKey:HideFromCaptureKey];
    auto matches = [&](BOOL hidden) {
        return _panel.sharingType == sharingType(hidden) && other.panel.sharingType == sharingType(hidden)
            && _captureItem.state == (hidden ? NSControlStateValueOn : NSControlStateValueOff);
    };
    BOOL hidden = hideFromCapture();
    ok = ok && matches(hidden);
    [NSApp sendAction:_captureItem.action to:_captureItem.target from:_captureItem];
    ok = ok && matches(!hidden);
    [NSApp sendAction:_captureItem.action to:_captureItem.target from:_captureItem];
    ok = ok && matches(hidden);
    Toast *toast = [Toast showText:@"Test" button:nil action:nil near:NSZeroPoint duration:1];
    ok = ok && toast.panel.sharingType == sharingType(hidden);
    [toast close];
    if (saved) [defaults setObject:saved forKey:HideFromCaptureKey];
    else [defaults removeObjectForKey:HideFromCaptureKey];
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
    [_panel orderOut:nil];
}
@end
