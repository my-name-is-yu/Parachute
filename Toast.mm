#import "Sharing.h"
#import "Toast.h"
#include "Layout.hpp"

static Toast *shown;

@interface Toast ()
@property(copy) void (^action)(void);
@property NSTimer *timer;
@property NSTimeInterval duration;
@property NSRect home;
- (void)follow:(NSPoint)offset;
- (void)settle;
@end

// Lets the toast be dragged or swiped with two fingers. Let go far enough away and
// it leaves in that direction; otherwise it returns.
@interface ToastView : NSVisualEffectView
@property(weak) Toast *owner;
@end

@implementation ToastView {
    NSPoint start, scrolled;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event { start = NSEvent.mouseLocation; }
- (void)mouseDragged:(NSEvent *)event {
    NSPoint now = NSEvent.mouseLocation;
    [self.owner follow:NSMakePoint(now.x-start.x,now.y-start.y)];
}
- (void)mouseUp:(NSEvent *)event { [self.owner settle]; }
- (void)scrollWheel:(NSEvent *)event {
    if (!event.hasPreciseScrollingDeltas || event.momentumPhase != NSEventPhaseNone) return;
    if (event.phase == NSEventPhaseBegan) scrolled = NSZeroPoint;
    // Move with the fingers whatever the scroll direction setting is.
    double sign = event.isDirectionInvertedFromDevice ? 1 : -1;
    scrolled.x += sign*event.scrollingDeltaX;
    scrolled.y -= sign*event.scrollingDeltaY;
    [self.owner follow:scrolled];
    if (event.phase == NSEventPhaseEnded || event.phase == NSEventPhaseCancelled) [self.owner settle];
}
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
    label.font = [NSFont systemFontOfSize:13];
    label.textColor = NSColor.labelColor;
    [label sizeToFit];
    const double h = 36, inset = 16;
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
    // Keep it out of screen sharing like the preview: it is a note for this person only.
    _panel.sharingType = NSWindowSharingNone;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;

    _home = frame;
    ToastView *content = [[ToastView alloc] initWithFrame:NSMakeRect(0, 0, w, h)];
    content.owner = self;
    content.material = NSVisualEffectMaterialPopover;
    content.state = NSVisualEffectStateActive;
    NSImage *mask = [NSImage imageWithSize:NSMakeSize(h+1, h) flipped:NO drawingHandler:^BOOL(NSRect r) {
        [[NSBezierPath bezierPathWithRoundedRect:r xRadius:h/2 yRadius:h/2] fill];
        return YES;
    }];
    mask.capInsets = NSEdgeInsetsMake(h/2, h/2, h/2, h/2);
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
    NSAccessibilityPostNotificationWithUserInfo(NSApp, NSAccessibilityAnnouncementRequestedNotification,
        @{NSAccessibilityAnnouncementKey:text, NSAccessibilityPriorityKey:@(NSAccessibilityPriorityHigh)});
    [self scheduleClose:duration];
}
- (void)follow:(NSPoint)offset {
    [_timer invalidate];
    _timer = nil;
    [_panel setFrameOrigin:NSMakePoint(NSMinX(_home)+offset.x, NSMinY(_home)+offset.y)];
}
- (void)settle {
    NSPoint offset = NSMakePoint(NSMinX(_panel.frame)-NSMinX(_home), NSMinY(_panel.frame)-NSMinY(_home));
    double distance = hypot(offset.x, offset.y);
    if (distance > 40) {
        [self fadeOutToward:NSMakePoint(offset.x/distance, offset.y/distance)];
        return;
    }
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        [self.panel.animator setFrame:self.home display:YES];
    }];
    // Leaving the toast restarts the countdown; while the pointer is on it, stay open.
    if (!NSMouseInRect(NSEvent.mouseLocation, _home, NO)) [self scheduleClose:MIN(_duration, 1.5)];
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
- (void)fadeOut { [self fadeOutToward:NSZeroPoint]; }
- (void)fadeOutToward:(NSPoint)direction {
    NSPanel *panel = _panel;
    BOOL still = NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    NSRect end = NSOffsetRect(panel.frame, still ? 0 : direction.x*24, still ? 0 : direction.y*24);
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = .2;
        panel.animator.alphaValue = 0;
        [panel.animator setFrame:end display:YES];
    } completionHandler:^{ [self close]; }];
}
- (void)close {
    [_timer invalidate];
    _timer = nil;
    [_panel orderOut:nil];
    if (shown == self) shown = nil;
}
@end
