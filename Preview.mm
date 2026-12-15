#import "Camera.h"
#import "Glyphs.h"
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

@interface Preview () <NSMenuItemValidation>
@property Camera *camera;
@property(copy) NSString *sourceName;
@property NSPanel *panel;
@property BOOL phone;
@property(weak) Preview *peer;
@property Mode mode, lastShown;
@property NSRect area, cardFrame, iconFrame;
@property CameraView *card;
@property NSButton *fold, *hide;
- (void)show:(Mode)mode;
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
    _lastShown = Card;
    _camera = [[Camera alloc] initWithDisplay:display menu:menu phone:phone];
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
    _fold = [self control:glyph::Collapse title:@"Collapse to Icon" x:58 action:@selector(foldCard:)];
    _hide = [self control:glyph::Close title:@"Hide Preview" x:30 action:@selector(hideCard:)];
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
- (void)foldCard:(id)sender { [self show:Icon]; }
- (void)hideCard:(id)sender { [self show:Hidden]; }
- (void)show:(Mode)mode {
    _mode = mode;
    if (mode != Hidden) _lastShown = mode;
    if (mode != Hidden && !_panel) [self createPanel];
    [_camera showPreviewIn:mode == Card ? _card : nil];
    if (mode == Hidden) { [_panel orderOut:nil]; return; }
    _card.hidden = mode == Icon;
    _fold.hidden = _hide.hidden = YES;
    NSSize small = NSMakeSize(layout::iconSize,layout::iconSize);
    if (NSIsEmptyRect(_iconFrame)) _iconFrame = layout::swapSize(_cardFrame,small,_area);
    NSRect frame = mode == Card ? _cardFrame : _iconFrame;
    [_panel setFrame:frame display:NO];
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
    [self show:Card];
    if (!_panel.visible || _card.hidden || _panel.keyWindow || !NSContainsRect(_area,_panel.frame)) return NO;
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
    [self dragFrom:NSMakePoint(24,24) by:NSZeroPoint];
    if (!NSEqualRects(NSOffsetRect(before,-20,20),_panel.frame)) return NO;
    [view mouseEntered:[NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSMakePoint(50,50)
        modifierFlags:0 timestamp:0 windowNumber:_panel.windowNumber context:nil eventNumber:0
        trackingNumber:0 userData:nullptr]];
    [_hide performClick:nil];
    return !_panel.visible;
}
// The menu, top to bottom: one row per camera (with its failure reason under it),
// then the both-cameras item, then the preview items, then the app items and Quit.
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other {
    _peer = other;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Start Both Cameras" action:@selector(toggleBoth:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Show Preview" action:@selector(togglePreview:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Collapse Previews" action:@selector(collapseBoth:) keyEquivalent:@""].target = self;
}
// Titles and check marks follow the current state each time the menu opens.
- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(toggleBoth:)) {
        BOOL running = [self anyRunning];
        item.title = running ? @"Stop Both Cameras" : @"Start Both Cameras";
        return running || _camera.available || _peer.camera.available;
    }
    if (item.action == @selector(togglePreview:))
        item.state = [self previewShown] ? NSControlStateValueOn : NSControlStateValueOff;
    if (item.action == @selector(collapseBoth:))
        return _mode == Card || _peer.mode == Card;
    return YES;
}
- (BOOL)anyRunning {
    auto running = [](CameraState state) { return state == CameraState::Starting || state == CameraState::Live; };
    return running(_camera.state) || running(_peer.camera.state);
}
- (BOOL)previewShown { return _mode != Hidden || _peer.mode != Hidden; }
- (void)togglePreview:(id)sender {
    if ([self previewShown]) [self hideBoth:sender];
    else [self showBoth:sender];
}
- (void)toggleBoth:(id)sender {
    if ([self anyRunning]) [self stopBoth:sender];
    else [self startBoth:sender];
}
- (void)showBoth:(id)sender {
    [self show:_lastShown];
    [self.peer show:self.peer.lastShown];
}
- (void)collapseBoth:(id)sender {
    if (_mode == Card) [self show:Icon];
    if (_peer.mode == Card) [self.peer show:Icon];
}
- (void)hideBoth:(id)sender {
    [self show:Hidden];
    [self.peer show:Hidden];
}
- (void)startBoth:(id)sender {
    [_camera startPreferredDevice];
    [self.peer.camera startPreferredDevice];
}
- (void)stopBoth:(id)sender {
    [_camera stop];
    [self.peer.camera stop];
}
- (BOOL)streaming { return _camera.streaming; }
- (CameraState)state { return _camera.state; }
// Updates that belong to the preview itself, run before the app-wide handler.
- (void)cameraChanged {
}
- (void)onChange:(void (^)(void))handler {
    __weak Preview *weak = self;
    _camera.changed = ^{
        [weak cameraChanged];
        if (handler) handler();
    };
}
- (BOOL)testPair:(Preview *)other {
    if (_panel || other.panel || [self previewShown]) return NO;
    NSMenuItem *toggle = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(togglePreview:) keyEquivalent:@""];
    [self togglePreview:toggle];
    [self validateMenuItem:toggle];
    if (toggle.state != NSControlStateValueOn) return NO;
    NSRect original = other.panel.frame;
    BOOL ok = _panel.visible && other.panel.visible && !NSIntersectsRect(original,_panel.frame);
    NSMenuItem *collapse = [[NSMenuItem alloc] initWithTitle:@"" action:@selector(collapseBoth:) keyEquivalent:@""];
    ok = ok && [self validateMenuItem:collapse];
    [self collapseBoth:collapse];
    ok = ok && _mode == Icon && other.mode == Icon && ![self validateMenuItem:collapse];
    [self togglePreview:toggle];
    [self togglePreview:toggle];
    ok = ok && _mode == Icon && other.mode == Icon;
    [other show:Card];
    ok = ok && NSEqualRects(original,other.panel.frame);
    [self show:Hidden];
    ok = ok && other.panel.visible;
    [self togglePreview:toggle];
    [self validateMenuItem:toggle];
    return ok && !_panel.visible && !other.panel.visible && toggle.state == NSControlStateValueOff;
}
- (void)close {
    _camera.changed = nil;
    [_camera stop];
    [_panel orderOut:nil];
}
@end
