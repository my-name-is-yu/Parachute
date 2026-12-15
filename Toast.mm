#import "Sharing.h"
#import "Toast.h"
#include "Layout.hpp"

static Toast *shown;

@interface Toast ()
@property(copy) void (^action)(void);
@property NSTimer *timer;
@property NSTimeInterval duration;
@end

@implementation Toast
+ (Toast *)current { return shown; }
+ (Toast *)showText:(NSString *)text button:(NSString *)buttonTitle action:(void (^)(void))action
                near:(NSPoint)point duration:(NSTimeInterval)duration {
    [shown close];
    shown = [Toast new];
    [shown openText:text button:buttonTitle action:action near:point duration:duration];
    return shown;
}
- (void)openText:(NSString *)text button:(NSString *)buttonTitle action:(void (^)(void))action
            near:(NSPoint)point duration:(NSTimeInterval)duration {
    _action = action;
    _duration = duration;
    NSTextField *label = [NSTextField labelWithString:text];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    label.textColor = NSColor.labelColor;
    [label sizeToFit];
    const double h = 40, inset = 14;
    double w = inset + NSWidth(label.frame) + inset;
    if (buttonTitle) {
        _button = [NSButton buttonWithTitle:buttonTitle target:self action:@selector(pressed:)];
        _button.controlSize = NSControlSizeSmall;
        _button.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize weight:NSFontWeightMedium];
        [_button sizeToFit];
        w += NSWidth(_button.frame) - 4;
        _button.frame = NSMakeRect(w - 10 - NSWidth(_button.frame), round((h - NSHeight(_button.frame))/2),
                                   NSWidth(_button.frame), NSHeight(_button.frame));
    }
    label.frame = NSMakeRect(inset, round((h - NSHeight(label.frame))/2), NSWidth(label.frame), NSHeight(label.frame));

    NSRect area = NSScreen.mainScreen.visibleFrame;
    for (NSScreen *screen in NSScreen.screens)
        if (NSMouseInRect(point, screen.frame, NO)) area = screen.visibleFrame;
    NSRect frame = layout::fit(NSMakeRect(point.x + 12, point.y - h - 16, w, h), NSInsetRect(area, 8, 8));
    _panel = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.releasedWhenClosed = NO;
    _panel.sharingType = localSharingType();
    _panel.level = NSPopUpMenuWindowLevel;
    _panel.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;

    NSVisualEffectView *content = [[NSVisualEffectView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    content.material = NSVisualEffectMaterialHUDWindow;
    content.state = NSVisualEffectStateActive;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(21, 21) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:10 yRadius:10] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(10, 10, 10, 10);
    mask.resizingMode = NSImageResizingModeStretch;
    content.maskImage = mask;
    [content addSubview:label];
    if (_button) [content addSubview:_button];
    [content addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingInVisibleRect|NSTrackingActiveAlways|NSTrackingMouseEnteredAndExited
        owner:self userInfo:nil]];
    _panel.contentView = content;
    _panel.alphaValue = 0;
    [_panel orderFrontRegardless];
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .15;
        self.panel.animator.alphaValue = 1;
    }];
    [self scheduleClose:duration];
}
- (void)scheduleClose:(NSTimeInterval)delay {
    [_timer invalidate];
    __weak Toast *weak = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:delay repeats:NO block:^(NSTimer *) { [weak fadeOut]; }];
}
- (void)mouseEntered:(NSEvent *)event {
    [_timer invalidate];
    _timer = nil;
}
- (void)mouseExited:(NSEvent *)event { [self scheduleClose:MIN(_duration, 1.5)]; }
- (void)pressed:(id)sender {
    void (^action)(void) = _action;
    [self close];
    if (action) action();
}
- (void)fadeOut {
    NSPanel *panel = _panel;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        panel.animator.alphaValue = 0;
    } completionHandler:^{ [self close]; }];
}
- (void)close {
    [_timer invalidate];
    _timer = nil;
    [_panel orderOut:nil];
    if (shown == self) shown = nil;
}
@end
