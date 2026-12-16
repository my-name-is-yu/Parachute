#include <signal.h>
#include <libproc.h>

#define main checkpointMain
#include "../proxy-window/Proxy.m"
#undef main
#import "../proxy-window/WorkspaceDisplay.h"

static pid_t Front(void) {
    return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
}

static BOOL IsChrome(NSRunningApplication *app) {
    return [@[@"com.google.Chrome", @"com.google.chrome.for.testing"] containsObject:app.bundleIdentifier ?: @""];
}

static NSDictionary *EventState(NSEvent *event) {
    CGEventRef raw = event.CGEvent;
    CGPoint point = raw ? CGEventGetLocation(raw) : CGPointZero;
    return @{@"type": @(event.type), @"window": @(event.windowNumber),
             @"local": @[@(event.locationInWindow.x), @(event.locationInWindow.y)],
             @"global": @[@(point.x), @(point.y)],
             @"source": @(raw ? CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID) : 0),
             @"tag": @(raw ? CGEventGetIntegerValueField(raw, kCGEventSourceUserData) : 0),
             @"under": @(raw ? CGEventGetIntegerValueField(raw, kCGMouseEventWindowUnderMousePointer) : 0),
             @"handler": @(raw ? CGEventGetIntegerValueField(raw, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent) : 0)};
}

static Node *NamedTarget(Mirror *mirror, NSString *role, NSString *name) {
    NSMutableArray<Node *> *pending = [NSMutableArray arrayWithObject:mirror.root];
    Node *result = nil;
    for (NSUInteger n = 0; pending.count && n < 384; ++n) {
        Node *node = pending.lastObject;
        [pending removeLastObject];
        if ([node.accessibilityRole isEqual:role] &&
            ([node.accessibilityTitle isEqual:name] || [node.accessibilityLabel isEqual:name])) {
            if (result) return nil;
            result = node;
        }
        NSArray *children = [node branch:YES];
        if (!children) return nil;
        [pending addObjectsFromArray:children];
    }
    return pending.count ? nil : result;
}

@interface RelaySurface : Surface
@property(nonatomic, strong) Node *slider;
@property(nonatomic, strong) Node *editor;
@property(nonatomic) int64_t sender;
@property(nonatomic) BOOL dragged;
@property(nonatomic) NSPoint dragStart;
- (void)relayScroll:(NSEvent *)event delta:(CGFloat)delta;
- (BOOL)relayKey:(NSEvent *)event sender:(int64_t)sender;
@end

@implementation RelaySurface
- (void)mouseDown:(NSEvent *)event {
    [super mouseDown:event];
    NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
    _slider = NamedTarget(self.mirror, @"AXSlider", @"Fixture range");
    if (!NSPointInRect(point, _slider.accessibilityFrame)) _slider = nil;
    _editor = NamedTarget(self.mirror, @"AXTextField", @"Fixture text");
    if (!NSPointInRect(point, _editor.accessibilityFrame)) _editor = nil;
    _sender = 0;
    _dragged = NO;
    _dragStart = point;
}
- (void)mouseDragged:(NSEvent *)event {
    [super mouseDragged:event];
    _dragged = YES;
    _editor = nil;
}
- (void)mouseUp:(NSEvent *)event {
    [super mouseUp:event];
    if (_slider && _dragged) {
        NSPoint point = [self.window convertPointToScreen:event.locationInWindow];
        CGFloat dx = point.x - _dragStart.x;
        if (fabs(dx) >= 2)
            [_slider relay:dx > 0 ? @"AXIncrement" : @"AXDecrement" value:nil path:@"slider-drag"];
    }
    _slider = nil;
}
- (void)relayScroll:(NSEvent *)event delta:(CGFloat)delta {
    [self receipt:event];
    if (!delta) return;
    NSString *anchor = delta < 0 ? @"Fixture scroll destination" : @"Fixture increment";
    Node *target = NamedTarget(self.mirror, @"AXButton", anchor);
    Log(@"scroll-anchor", @{@"resolved": @(target != nil)});
    [target relay:@"AXScrollToVisible" value:nil path:@"scroll-anchor"];
}
- (void)scrollWheel:(NSEvent *)event {
    if (event.momentumPhase == NSEventPhaseNone) [self relayScroll:event delta:event.scrollingDeltaY];
}
- (BOOL)relayKey:(NSEvent *)event sender:(int64_t)sender {
    if (!_editor || _sender != sender || sender <= 1) return NO;
    [self receipt:event];
    if (event.type == NSEventTypeKeyUp) return YES;
    NSString *chars = event.characters;
    if (chars.length != 1 || ![chars characterAtIndex:0] || [chars characterAtIndex:0] > 126 ||
        [chars characterAtIndex:0] < 32 || (event.modifierFlags &
        (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))) return YES;
    NSString *old = _editor.accessibilityValue;
    if ([old isKindOfClass:NSString.class] && old.length < 100)
        [_editor relay:@"AXValue" value:[old stringByAppendingString:chars] path:@"pid-text-append"];
    return YES;
}
@end

#include "generic/Surface.h"
#include "generic/Probe.h"
#include "generic/Cursor.h"

@interface LabApplication : ProxyApplication <NSApplicationDelegate>
@property(nonatomic, weak) NSWindow *target;
@property(nonatomic) pid_t human;
@property(nonatomic) BOOL bridge;
@property(nonatomic) BOOL yieldBack;
@property(nonatomic) BOOL yieldBefore;
@property(nonatomic) int64_t pointerOwner;
@property(nonatomic) BOOL keyDiagnostics;
@property(nonatomic) BOOL tapRedelivery;
@property(nonatomic, strong) CursorRestore *cursorRestore;
- (void)deliverWarpedMouse:(CGEventRef)event;
@end

@implementation LabApplication
- (void)deliverWarpedMouse:(CGEventRef)event {
    NSWindow *window = self.target;
    if (!window.isVisible || window.isKeyWindow || self.isActive ||
        (self.human && Front() != self.human) ||
        ![window.contentView isKindOfClass:GenericSurface.class]) return;
    CGPoint point = CGEventGetLocation(event);
    CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
    NSPoint local = [window convertPointFromScreen:NSMakePoint(point.x, top - point.y)];
    GenericSurface *surface = (GenericSurface *)window.contentView;
    CGEventType kind = CGEventGetType(event);
    NSEventType type = kind == kCGEventMouseMoved ? NSEventTypeMouseMoved :
        kind == kCGEventLeftMouseDown ? NSEventTypeLeftMouseDown :
        kind == kCGEventLeftMouseUp ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged;
    NSEvent *original = [NSEvent eventWithCGEvent:event];
    NSEvent *mapped = [NSEvent mouseEventWithType:type location:local modifierFlags:original.modifierFlags
        timestamp:original.timestamp windowNumber:window.windowNumber context:nil eventNumber:original.eventNumber
        clickCount:original.clickCount ?: 1 pressure:original.pressure];
    if (type == NSEventTypeLeftMouseDown) [surface mouseDown:mapped];
    else if (type == NSEventTypeLeftMouseUp) [surface mouseUp:mapped];
    else if (type == NSEventTypeMouseMoved) [surface mouseMoved:mapped];
    else [surface mouseDragged:mapped];
}
- (void)applicationWillBecomeActive:(NSNotification *)notification {
    Log(@"app-will-active", @{@"front": @(Front()), @"key": @(self.target.isKeyWindow)});
    if (_yieldBefore && _human) {
        NSRunningApplication *human = [NSRunningApplication runningApplicationWithProcessIdentifier:_human];
        [self yieldActivationToApplication:human];
        [self deactivate];
        Log(@"yield-before", @{@"requested": @([human activateWithOptions:0]), @"front": @(Front())});
    }
}
- (void)applicationDidBecomeActive:(NSNotification *)notification {
    Log(@"app-did-active", @{@"front": @(Front()), @"key": @(self.target.isKeyWindow)});
    if (_yieldBack && _human) {
        NSRunningApplication *human = [NSRunningApplication runningApplicationWithProcessIdentifier:_human];
        [self yieldActivationToApplication:human];
        BOOL requested = [human activateWithOptions:0];
        Log(@"yield", @{@"requested": @(requested), @"front": @(Front())});
    }
}
- (void)applicationDidResignActive:(NSNotification *)notification {
    Log(@"app-did-resign", @{@"front": @(Front()), @"key": @(self.target.isKeyWindow)});
}
- (void)sendEvent:(NSEvent *)event {
    NSEventType type = event.type;
    BOOL mouse = type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseUp ||
                 type == NSEventTypeLeftMouseDragged || type == NSEventTypeScrollWheel;
    BOOL hover = type == NSEventTypeMouseMoved;
    if (mouse || type == NSEventTypeKeyDown || type == NSEventTypeKeyUp)
        Log(@"lab-app-input", EventState(event));
    NSWindow *window = _target;
    CGEventRef raw = event.CGEvent;
    BOOL humanFront = !_human || Front() == _human;
    if (_cursorRestore && (type == NSEventTypeLeftMouseDown || type == NSEventTypeLeftMouseUp) &&
        window.isVisible && !window.isKeyWindow && !self.isActive && humanFront &&
        [_cursorRestore matches:event inWindow:window]) {
        if (type == NSEventTypeLeftMouseDown) [_cursorRestore arm:event];
        [super sendEvent:event];
        if (type == NSEventTypeLeftMouseUp) [_cursorRestore restoreAfter:event];
        return;
    }
    if (_keyDiagnostics && (type == NSEventTypeKeyDown || type == NSEventTypeKeyUp))
        Log(@"generic-key-gate", @{@"active": @(self.isActive), @"key": @(window.isKeyWindow),
            @"visible": @(window.isVisible), @"humanFront": @(humanFront), @"bridge": @(_bridge),
            @"source": EventState(event)[@"source"], @"window": @(event.windowNumber)});
    if (_bridge && !mouse && raw && (type == NSEventTypeKeyDown || type == NSEventTypeKeyUp) &&
        window.isVisible && !window.isKeyWindow && !self.isActive && humanFront &&
        [window.contentView isKindOfClass:RelaySurface.class] &&
        [(RelaySurface *)window.contentView relayKey:event
            sender:CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID)]) return;
    if (!_bridge || (!mouse && !hover) || !raw || !window.isVisible || self.isActive ||
        !humanFront || window.isKeyWindow || ![window.contentView isKindOfClass:Surface.class]) {
        if (type == NSEventTypeLeftMouseUp && raw &&
            CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID) == _pointerOwner) _pointerOwner = 0;
        [super sendEvent:event];
        return;
    }
    int64_t sender = CGEventGetIntegerValueField(raw, kCGEventSourceUnixProcessID);
    int64_t under = CGEventGetIntegerValueField(raw, kCGMouseEventWindowUnderMousePointer);
    int64_t handler = CGEventGetIntegerValueField(raw, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent);
    BOOL continuation = _pointerOwner == sender &&
        (type == NSEventTypeLeftMouseDragged || type == NSEventTypeLeftMouseUp);
    if (sender <= 1 || sender == getpid() || (!continuation &&
        ((under && under != window.windowNumber) || (handler && handler != window.windowNumber)))) {
        [super sendEvent:event];
        return;
    }
    CGPoint point = CGEventGetLocation(raw);
    CGPoint cursor = NSEvent.mouseLocation;
    CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
    NSPoint screen = NSMakePoint(point.x, top - point.y);
    NSPoint local = [window convertPointFromScreen:screen];
    Surface *surface = (Surface *)window.contentView;
    BOOL replay = NO;
    if (_tapRedelivery && CGEventGetIntegerValueField(raw, kCGEventSourceUserData) == 0x50415249) {
        char path[PROC_PIDPATHINFO_MAXSIZE];
        NSString *expected = [NSBundle.mainBundle.bundlePath.stringByDeletingLastPathComponent
            stringByAppendingPathComponent:@"discover"];
        replay = proc_pidpath((pid_t)sender, path, sizeof(path)) > 0 &&
            [expected isEqual:[NSString stringWithUTF8String:path]];
    }
    if (!continuation && ((!replay && hypot(cursor.x - screen.x, cursor.y - screen.y) < 2) ||
        !NSPointInRect([surface convertPoint:local fromView:nil], surface.bounds))) {
        [super sendEvent:event];
        return;
    }
    if (type == NSEventTypeScrollWheel) {
        int64_t delta = CGEventGetIntegerValueField(raw, kCGScrollWheelEventDeltaAxis1);
        if ([surface isKindOfClass:RelaySurface.class]) {
            [(RelaySurface *)surface relayScroll:event delta:delta];
            return;
        }
        [surface receipt:event];
        NSString *operation = delta < 0 ? @"AXScrollDownByPage" : @"AXScrollUpByPage";
        Node *target = delta ? [surface.mirror hit:screen operation:operation] : nil;
        Log(@"bridge-scroll", @{@"resolved": @(target != nil)});
        if (target) [target relay:operation value:nil path:@"untagged-scroll"];
        return;
    }
    if (type == NSEventTypeLeftMouseDown) {
        if (_pointerOwner) return;
        _pointerOwner = sender;
    } else if (!continuation && !hover) return;
    if (type == NSEventTypeLeftMouseUp) _pointerOwner = 0;
    NSEvent *localEvent = [NSEvent mouseEventWithType:type location:local modifierFlags:event.modifierFlags
        timestamp:event.timestamp windowNumber:window.windowNumber context:nil eventNumber:event.eventNumber
        clickCount:event.clickCount ?: 1 pressure:event.pressure];
    if (type == NSEventTypeLeftMouseDown) [surface mouseDown:localEvent];
    else if (type == NSEventTypeLeftMouseUp) {
        [surface mouseUp:localEvent];
        if ([surface isKindOfClass:RelaySurface.class]) [(RelaySurface *)surface setSender:sender];
    }
    else if (hover) [surface mouseMoved:localEvent];
    else [surface mouseDragged:localEvent];
}
@end

@interface VideoSurface : Surface
@end
@implementation VideoSurface
- (NSArray *)accessibilityChildren { return @[]; }
- (id)accessibilityHitTest:(NSPoint)point { return self; }
@end

@interface FixtureView : NSView
@end
@implementation FixtureView
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (BOOL)acceptsFirstResponder { return YES; }
- (void)drawRect:(NSRect)rect {
    [NSColor.systemBlueColor setFill];
    NSRectFill(rect);
}
- (void)mouseDown:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
- (void)mouseUp:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
- (void)mouseDragged:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
- (void)scrollWheel:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
- (void)keyDown:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
- (void)keyUp:(NSEvent *)event { Log(@"fixture-input", EventState(event)); }
@end

static int PostEvents(NSArray<NSString *> *args) {
    if (args.count != 8 || !CGPreflightPostEventAccess()) return 2;
    NSString *route = args[1], *operation = args[2];
    pid_t pid = args[3].intValue, front = args[7].intValue;
    CGPoint point = CGPointMake(args[4].doubleValue, args[5].doubleValue);
    CGWindowID wid = (CGWindowID)args[6].longLongValue;
    BOOL pidRoute = [route hasPrefix:@"pid"];
    if ((!pidRoute && ![route isEqual:@"hid"] && ![route isEqual:@"session"]) ||
        (pidRoute && pid <= 1) || front <= 1) return 2;
    BOOL activatedText = pidRoute && [operation isEqual:@"activated-text"];
    if (activatedText) {
        NSRunningApplication *helper = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (![helper.bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier]) return 3;
    }
    NSArray<NSNumber *> *plan = (@{
        @"click": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp)],
        @"drag": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseDragged), @(kCGEventLeftMouseDragged), @(kCGEventLeftMouseUp)],
        @"scroll": @[@(kCGEventScrollWheel)], @"key": @[@(kCGEventKeyDown), @(kCGEventKeyUp)],
        @"text": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp), @(kCGEventKeyDown), @(kCGEventKeyUp)]
    })[activatedText ? @"text" : operation];
    if (!plan) return 2;
    for (NSUInteger i = 0; i < plan.count; ++i) {
        if (activatedText && i == 2) {
            NSRunningApplication *helper = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            Log(@"activate-answer", @{@"accepted": @([helper activateWithOptions:NSApplicationActivateIgnoringOtherApps])});
            usleep(35000);
        }
        pid_t actual = Front();
        if (activatedText && i >= 2 ? (actual != front && actual != pid) : actual != front) return 4;
        CGEventType type = plan[i].unsignedIntValue;
        CGPoint p = point;
        if ([operation isEqual:@"drag"]) p.x += 12 * MIN(i, 2);
        CGEventRef event;
        if (type == kCGEventScrollWheel) event = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitLine, 1, -4);
        else if (type == kCGEventKeyDown || type == kCGEventKeyUp) event = CGEventCreateKeyboardEvent(NULL, kVK_ANSI_7, type == kCGEventKeyDown);
        else event = CGEventCreateMouseEvent(NULL, type, p, kCGMouseButtonLeft);
        if (!event) return 3;
        if (type == kCGEventScrollWheel) CGEventSetLocation(event, p);
        CGEventSetFlags(event, 0);
        if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp)
            CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
        if ([route isEqual:@"pid-fields"]) {
            CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, wid);
            CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
        }
        Log(@"posted", @{@"type": @(type)});
        if (pidRoute) CGEventPostToPid(pid, event);
        else CGEventPost([route isEqual:@"hid"] ? kCGHIDEventTap : kCGSessionEventTap, event);
        CFRelease(event);
        usleep(25000);
    }
    return 0;
}

static int Observe(pid_t human, pid_t proxy, NSString *humanTitle, NSTimeInterval seconds) {
    if (human <= 1 || proxy <= 1 || !AXIsProcessTrusted()) return 2;
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    id observer = [workspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification
        object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            NSRunningApplication *application = note.userInfo[NSWorkspaceApplicationKey];
            Log(@"workspace-activation", @{@"front": @(application.processIdentifier)});
        }];
    id humanApp = CFBridgingRelease(AXUIElementCreateApplication(human));
    AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)humanApp, 0.10);
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.02 repeats:YES block:^(NSTimer *tick) {
        pid_t front = Front();
        id focused = Read((__bridge AXUIElementRef)humanApp, @"AXFocusedWindow");
        NSString *title = Read((__bridge AXUIElementRef)focused, @"AXTitle") ?: @"";
        BOOL a = [title isEqual:humanTitle] || [title hasPrefix:[humanTitle stringByAppendingString:@" - "]];
        if ([humanTitle hasSuffix:@".txt"]) a |= [title isEqual:humanTitle.stringByDeletingPathExtension];
        CGEventRef event = CGEventCreate(NULL);
        CGPoint cursor = event ? CGEventGetLocation(event) : CGPointZero;
        if (event) CFRelease(event);
        NSArray *all = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
        NSMutableArray *windows = [NSMutableArray array];
        for (NSDictionary *item in all) {
            pid_t owner = [item[@"kCGWindowOwnerPID"] intValue];
            if ((owner != human && owner != proxy) || ![item[@"kCGWindowLayer"] isEqual:@0]) continue;
            CGRect frame = WindowBounds(item);
            [windows addObject:@[item[@"kCGWindowNumber"], @(frame.origin.x), @(frame.origin.y),
                                 @(frame.size.width), @(frame.size.height)]];
        }
        Log(@"watch", @{@"front": @(front), @"focusedWindow": title, @"aFocused": @(a && front == human),
                         @"z": windows, @"x": @(cursor.x), @"y": @(cursor.y)});
    }];
    [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:seconds]];
    [timer invalidate];
    [workspace.notificationCenter removeObserver:observer];
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        if (argc < 2) return 2;
        NSString *mode = args[1];
        if ([mode isEqual:@"hold-display"] && argc == 2) return HoldWorkspaceDisplay(NO);
        if ([mode isEqual:@"hold-large-display"] && argc == 2) return HoldWorkspaceDisplay(YES);
        if ([mode isEqual:@"activation-empty"] && argc == 3) {
            LabApplication *app = [LabApplication sharedApplication];
            [app setActivationPolicy:[args[2] isEqual:@"accessory"]
                ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular];
            app.delegate = app;
            [app finishLaunching];
            signal(SIGUSR1, SIG_IGN);
            dispatch_source_t request = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, dispatch_get_main_queue());
            dispatch_source_set_event_handler(request, ^{ [app activate]; });
            dispatch_resume(request);
            Log(@"activation-ready", @{@"pid": @(getpid()), @"policy": @(app.activationPolicy),
                                      @"windows": @(app.windows.count)});
            [app run];
            dispatch_source_cancel(request);
            return 0;
        }
        if ([mode isEqual:@"native-fixture"] && argc == 2) return RunNativeProbe();
        if ([mode isEqual:@"probe-point"] && argc == 5) return ProbePoint((CGWindowID)args[2].longLongValue, args[3], args[4]);
        if ([mode isEqual:@"windows"] && argc == 2) {
            if (!CGPreflightScreenCaptureAccess()) return 2;
            NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(
                kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
            for (NSDictionary *row in rows) {
                if (![row[@"kCGWindowLayer"] isEqual:@0] || ![row[@"kCGWindowName"] length]) continue;
                Log(@"window", @{@"wid": row[@"kCGWindowNumber"], @"owner": row[@"kCGWindowOwnerName"],
                                 @"title": row[@"kCGWindowName"]});
            }
            return 0;
        }
        if ([mode isEqual:@"watch"] && (argc == 5 || argc == 6))
            return Observe(args[2].intValue, args[3].intValue, args[4], argc == 6 ? args[5].doubleValue : 15);
        if ([mode isEqual:@"front"] && argc == 2) {
            NSRunningApplication *front = NSWorkspace.sharedWorkspace.frontmostApplication;
            Log(@"front", @{@"front": @(front.processIdentifier), @"bundle": front.bundleIdentifier ?: @""});
            return 0;
        }
        if ([mode isEqual:@"refocus"] && argc == 3) {
            pid_t pid = args[2].intValue;
            NSRunningApplication *chrome = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (!IsChrome(chrome)) return 2;
            id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
            id found = nil;
            for (id window in Read((__bridge AXUIElementRef)app, @"AXWindows")) {
                NSString *title = Read((__bridge AXUIElementRef)window, @"AXTitle");
                if (![title isEqual:@"Parachute Takeover A"] && ![title hasPrefix:@"Parachute Takeover A - "]) continue;
                if (found) return 2;
                found = window;
            }
            if (!found) return 2;
            if (Front() != pid)
                AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, kAXFrontmostAttribute, kCFBooleanTrue);
            return AXUIElementPerformAction((__bridge AXUIElementRef)found, kAXRaiseAction) != kAXErrorSuccess;
        }
        if ([mode isEqual:@"post"]) return PostEvents([args subarrayWithRange:NSMakeRange(1, args.count - 1)]);
        if ([mode isEqual:@"activate"] && argc == 4) {
            pid_t pid = args[2].intValue;
            NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (![app.bundleIdentifier isEqual:NSBundle.mainBundle.bundleIdentifier]) return 3;
            NSString *method = args[3];
            Log(@"activate-request", @{@"front": @(Front())});
            if ([method isEqual:@"front-window"]) {
                ProcessSerialNumber psn = {0};
                OSStatus status = GetProcessForPID(pid, &psn);
                if (!status) status = SetFrontProcessWithOptions(&psn, kSetFrontProcessFrontWindowOnly);
                Log(@"activate-answer", @{@"status": @(status)});
            } else if ([method isEqual:@"ax"]) {
                AXUIElementRef element = AXUIElementCreateApplication(pid);
                AXError status = AXUIElementSetAttributeValue(element, kAXFrontmostAttribute, kCFBooleanTrue);
                CFRelease(element);
                Log(@"activate-answer", @{@"status": @(status)});
            } else {
                BOOL result = [app activateWithOptions:[method isEqual:@"ignoring"] ? NSApplicationActivateIgnoringOtherApps : 0];
                Log(@"activate-answer", @{@"accepted": @(result)});
            }
            return 0;
        }
        BOOL genericLaunch = [mode isEqual:@"generic"] && argc >= 3;
        BOOL standalone = ([mode isEqual:@"mirror"] && argc == 4) || genericLaunch;
        if (!standalone && (![mode isEqual:@"host"] || argc != 6)) return 2;
        CGWindowID origin = (CGWindowID)(genericLaunch ? args[2] : standalone ? args[3] : args[4]).longLongValue;
        pid_t human = genericLaunch ? 0 : standalone ? [Window(origin)[@"kCGWindowOwnerPID"] intValue] : args[3].intValue;
        if (genericLaunch && (!AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess())) {
            Log(@"permissions-required", @{@"accessibility": @(AXIsProcessTrusted()),
                                           @"screenRecording": @(CGPreflightScreenCaptureAccess())});
            return 2;
        }
        if (standalone && (!origin || !AXIsProcessTrusted() || !CGPreflightScreenCaptureAccess() ||
            (!genericLaunch && (human <= 1 || ![@[@"accessory", @"regular", @"prohibited", @"yield", @"toggle", @"pre-yield"] containsObject:args[2]])))) {
            fprintf(stderr, "mirror needs a valid window ID, activation policy, Accessibility and Screen Recording\n");
            return 2;
        }
        NSArray *flags = genericLaunch ? [args subarrayWithRange:NSMakeRange(3, args.count - 3)] : @[];
        NSString *pairingFile = nil;
        NSString *cdpPortFile = nil, *cdpTargetURL = nil;
        CGDirectDisplayID reuseDisplay = 0, cdpTabDisplay = 0;
        for (NSString *flag in flags) {
            if ([flag hasPrefix:@"--cdp-port-file="]) {
                if (cdpPortFile) return 2;
                cdpPortFile = [flag substringFromIndex:@"--cdp-port-file=".length];
                if (!cdpPortFile.isAbsolutePath) return 2;
                continue;
            }
            if ([flag hasPrefix:@"--cdp-target-url="]) {
                if (cdpTargetURL) return 2;
                cdpTargetURL = [flag substringFromIndex:@"--cdp-target-url=".length];
                continue;
            }
            if ([flag hasPrefix:@"--cdp-tab-display="]) {
                NSString *value = [flag substringFromIndex:@"--cdp-tab-display=".length];
                long long display = value.longLongValue;
                if (cdpTabDisplay || display < 1 || display > UINT32_MAX || ![value isEqual:[@(display) stringValue]]) return 2;
                cdpTabDisplay = (CGDirectDisplayID)display;
                continue;
            }
            if ([flag hasPrefix:@"--cdp-pairing="]) {
                if (pairingFile) return 2;
                pairingFile = [flag substringFromIndex:@"--cdp-pairing=".length];
                if (!pairingFile.isAbsolutePath) return 2;
                continue;
            }
            if ([flag hasPrefix:@"--reuse-display="]) {
                NSString *arg = [flag substringFromIndex:@"--reuse-display=".length];
                long long value = arg.longLongValue;
                if (reuseDisplay || value <= 0 || value > UINT32_MAX ||
                    ![arg isEqual:[@(value) stringValue]]) return 2;
                reuseDisplay = (CGDirectDisplayID)value;
                continue;
            }
            if (![@[@"--physical", @"--read-only", @"--extra", @"--native-input", @"--hit-only", @"--chrome-gestures", @"--selection-drag",
                    @"--chrome-ax-manual", @"--chrome-ax-enhanced", @"--chrome-zero-height-scroll",
                    @"--key-diagnostics", @"--video-freshness", @"--restore-cursor", @"--ax-text-proxy",
                    @"--intent-trace", @"--edit-intents", @"--chrome-cdp", @"--chrome-cdp-ws", @"--cdp-ws-test-link",
                    @"--cdp-ws-test-submit-timeout", @"--cdp-ws-native-video", @"--cdp-ws-test-launch-endpoint",
                    @"--tap-redelivery",
                    @"--agent-cursor-warp", @"--agent-cursor-warp-hid"] containsObject:flag]) return 2;
        }
        BOOL chromeCDP = [flags containsObject:@"--chrome-cdp"];
        BOOL chromeWS = [flags containsObject:@"--chrome-cdp-ws"];
        BOOL wsTestLink = [flags containsObject:@"--cdp-ws-test-link"];
        BOOL testSubmitTimeout = [flags containsObject:@"--cdp-ws-test-submit-timeout"];
        BOOL wsNativeVideo = [flags containsObject:@"--cdp-ws-native-video"];
        BOOL wsTestLaunchEndpoint = [flags containsObject:@"--cdp-ws-test-launch-endpoint"];
        if (chromeCDP != (pairingFile != nil) || chromeWS != (cdpPortFile != nil) || chromeWS != (cdpTargetURL != nil) ||
            ((wsTestLink || cdpTabDisplay || testSubmitTimeout || wsNativeVideo || wsTestLaunchEndpoint) && !chromeWS) ||
            (wsNativeVideo && (cdpTabDisplay || wsTestLink)) || (chromeCDP && chromeWS) ||
            (wsTestLink && testSubmitTimeout) ||
            ((chromeCDP || chromeWS) && [flags containsObject:@"--ax-text-proxy"])) return 2;
        id<CDPVideoRelay> cdp = chromeCDP ? [[CDPRelay alloc] initWithPairing:pairingFile] :
            chromeWS ? [[CDPWebSocketRelay alloc] initWithPortFile:cdpPortFile targetURL:cdpTargetURL testLink:wsTestLink] : nil;
        if ((chromeCDP || chromeWS) && (!cdp || !origin)) return 2;
        if (chromeWS) {
            CDPWebSocketRelay *ws = (CDPWebSocketRelay *)cdp;
            ws.nativeVideo = wsNativeVideo;
            ws.testLaunchEndpoint = wsTestLaunchEndpoint;
        }
        if (reuseDisplay && [flags containsObject:@"--physical"]) return 2;
        if ([flags containsObject:@"--chrome-ax-manual"] && [flags containsObject:@"--chrome-ax-enhanced"]) return 2;
        NSString *kind = genericLaunch ? @"generic" : standalone ? @"pixels-bridge" : args[5];
        BOOL generic = [kind containsString:@"generic"];
        BOOL virtual = generic && ![flags containsObject:@"--physical"] && ![kind containsString:@"physical"];
        BOOL restoreCursor = [flags containsObject:@"--restore-cursor"] || [kind isEqual:@"generic-restore-cursor"];
        BOOL agentCursorWarp = [flags containsObject:@"--agent-cursor-warp"];
        BOOL hidWarp = [flags containsObject:@"--agent-cursor-warp-hid"];
        if (restoreCursor && !virtual) return 2;
        if ((hidWarp && !agentCursorWarp) ||
            (agentCursorWarp && (!virtual || restoreCursor || [flags containsObject:@"--tap-redelivery"]))) return 2;
        LabApplication *app = [LabApplication sharedApplication];
        NSString *policy = genericLaunch ? @"regular" : args[2];
        BOOL toggle = [policy isEqual:@"toggle"];
        [app setActivationPolicy:(toggle || [policy isEqual:@"regular"] || [policy isEqual:@"pre-yield"]) ? NSApplicationActivationPolicyRegular :
            [policy isEqual:@"prohibited"] ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyAccessory];
        app.delegate = app;
        app.human = human;
        app.yieldBack = [policy isEqual:@"yield"];
        app.yieldBefore = [policy isEqual:@"pre-yield"];
        app.tapRedelivery = [flags containsObject:@"--tap-redelivery"];
        BOOL axTextProxy = [flags containsObject:@"--ax-text-proxy"] || [kind isEqual:@"pixels-generic-ax-text-proxy"];
        if (axTextProxy && !generic) return 2;
        app.keyDiagnostics = axTextProxy || [flags containsObject:@"--key-diagnostics"] || [kind isEqual:@"generic-key-diagnostics"];
        app.bridge = (generic && ![flags containsObject:@"--native-input"]) ||
            [@[@"bridge", @"pixels-bridge", @"extended"] containsObject:kind];
        if (virtual) [app finishLaunching];
        id display __attribute__((objc_precise_lifetime)) = virtual && !reuseDisplay ? CreateWorkspaceDisplay() : nil;
        CGDirectDisplayID displayID = display ? WorkspaceDisplayID(display) : reuseDisplay;
        if (reuseDisplay && (CGDisplayVendorNumber(reuseDisplay) != 0x5052 ||
                             CGDisplayModelNumber(reuseDisplay) != 0x50)) return 3;
        if (cdpTabDisplay && (CGDisplayVendorNumber(cdpTabDisplay) != 0x5052 ||
                              CGDisplayModelNumber(cdpTabDisplay) != 0x50)) return 3;
        if (chromeWS) {
            CDPWebSocketRelay *ws = (CDPWebSocketRelay *)cdp;
            ws.tabDisplay = cdpTabDisplay ?: displayID;
            ws.testSubmitTimeout = testSubmitTimeout;
        }
        NSScreen *screen = virtual ? nil : NSScreen.mainScreen;
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (virtual && displayID && !(screen = WorkspaceScreen(displayID)) && deadline.timeIntervalSinceNow > 0) {
            NSEvent *event = [app nextEventMatchingMask:NSEventMaskAny
                untilDate:[NSDate dateWithTimeIntervalSinceNow:0.05] inMode:NSDefaultRunLoopMode dequeue:YES];
            if (event) [app sendEvent:event];
        }
        if (!screen) {
            Log(@"display-unavailable", @{@"display": @(displayID), @"screens": @(NSScreen.screens.count),
                @"active": @(CGDisplayIsActive(displayID)), @"mirrored": @(CGDisplayIsInMirrorSet(displayID)),
                @"main": @(CGDisplayIsMain(displayID))});
            return 3;
        }
        ProxySession *proxy = nil;
        NSWindow *window = nil;
        if (origin) {
            Class surfaceClass = generic ? GenericSurface.class : [kind isEqual:@"extended"] ? RelaySurface.class :
                [kind hasPrefix:@"pixels-"] ? VideoSurface.class : Surface.class;
            NSMutableSet *options = [NSMutableSet setWithArray:@[
                @"--video", @"--test-input", @"--first-mouse", @"--interactive", @"--metrics"]];
            if (cdp) {
                pid_t pid = [Window(origin)[@"kCGWindowOwnerPID"] intValue];
                if (!IsChrome([NSRunningApplication runningApplicationWithProcessIdentifier:pid])) return 2;
                if (!wsNativeVideo) [options removeObject:@"--video"];
            }
            if (virtual) [options addObject:@"--virtual-panel"];
            if ([flags containsObject:@"--video-freshness"] || [kind isEqual:@"generic-video-freshness"])
                [options addObject:@"--video-freshness"];
            proxy = OpenProxy(origin, screen, options, surfaceClass);
            window = proxy.panel;
            if (generic && window) {
                GenericSurface *surface = (GenericSurface *)window.contentView;
                surface.sourceSize = Bounds(Ref(surface.mirror.origin)).size;
                surface.extra = [flags containsObject:@"--extra"] || [kind containsString:@"extra"] ||
                    [kind isEqual:@"generic-key-diagnostics"];
                surface.readOnly = [flags containsObject:@"--read-only"];
                if (cdp) {
                    surface.cdp = cdp;
                    surface.executor = cdp;
                    __weak GenericSurface *weakSurface = surface;
                    cdp.frameChanged = ^{ [weakSurface setNeedsDisplay:YES]; };
                    [cdp startWithBounds:Bounds(Ref(surface.mirror.origin))];
                }
                surface.hitOnly = [flags containsObject:@"--hit-only"];
                surface.selectionDrag = [flags containsObject:@"--selection-drag"];
                surface.axTextProxy = axTextProxy;
                surface.traceIntents = [flags containsObject:@"--intent-trace"] || [kind isEqual:@"generic-video-freshness"];
                surface.editIntents = [flags containsObject:@"--edit-intents"];
                surface.zeroHeightScroll = [flags containsObject:@"--chrome-zero-height-scroll"] ||
                    [kind isEqual:@"generic-chrome-zero-height"];
                if ([flags containsObject:@"--chrome-ax-manual"] || [kind isEqual:@"generic-ax-manual"])
                    RequestWebArea(surface.mirror, @"manual");
                if ([flags containsObject:@"--chrome-ax-enhanced"] || [kind isEqual:@"generic-ax-enhanced"])
                    RequestWebArea(surface.mirror, @"enhanced");
                if ([kind isEqual:@"generic-ax-baseline"]) RequestWebArea(surface.mirror, @"baseline");
                surface.chromeGestures = ([flags containsObject:@"--chrome-gestures"] ||
                    [kind isEqual:@"generic-chrome-gestures"] || [kind isEqual:@"generic-chrome-zero-height"]) &&
                    [[NSRunningApplication runningApplicationWithProcessIdentifier:surface.mirror.pid].bundleIdentifier
                        isEqual:@"com.google.Chrome"];
                if (virtual) {
                    if (!NSContainsRect(screen.frame, window.frame)) {
                        [proxy close];
                        return 3;
                    }
                    for (NSScreen *other in NSScreen.screens)
                        if (![other.deviceDescription[@"NSScreenNumber"] isEqual:@(displayID)] &&
                            NSIntersectsRect(other.frame, window.frame)) {
                            [proxy close];
                            return 3;
                        }
                    [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
                        object:nil queue:nil usingBlock:^(NSNotification *note) {
                            NSScreen *current = WorkspaceScreen(displayID);
                            if (!current || !NSContainsRect(current.frame, window.frame)) [proxy close];
                        }];
                }
            }
            if ((generic || [kind hasPrefix:@"pixels-"]) && window) {
                Surface *surface = (Surface *)window.contentView;
                if (!standalone) {
                    NSRect source = Bounds(Ref(surface.mirror.origin));
                    NSRect bounds = [window convertRectToScreen:[surface convertRect:surface.bounds toView:nil]];
                    Log(@"pixel-geometry", @{@"source": NSStringFromRect(source), @"content": NSStringFromRect(bounds)});
                }
                proxy.panel.nativeHit = YES;
                window.title = @"Parachute Video Proxy";
            }
        } else {
            NSRect rect = NSMakeRect(NSMaxX(NSScreen.mainScreen.visibleFrame) - 315, 80, 270, 230);
            BOOL panel = [kind isEqual:@"panel"];
            if (panel) {
                PassivePanel *passive = [[PassivePanel alloc] initWithContentRect:rect
                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
                    backing:NSBackingStoreBuffered defer:NO];
                passive.hidesOnDeactivate = NO;
                window = passive;
            } else {
                window = [[NSWindow alloc] initWithContentRect:rect styleMask:NSWindowStyleMaskTitled
                                                       backing:NSBackingStoreBuffered defer:NO];
            }
            window.title = @"Parachute AppKit Fixture";
            window.contentView = [[FixtureView alloc] initWithFrame:NSMakeRect(0, 0, 270, 230)];
            [window makeFirstResponder:window.contentView];
            if ([kind isEqual:@"key"]) {
                [app activateIgnoringOtherApps:YES];
                [window makeKeyAndOrderFront:nil];
            } else [window orderFrontRegardless];
        }
        if (!window) return 3;
        app.target = window;
        AgentCursorWarp *agentWarp = nil;
        if (agentCursorWarp) {
            agentWarp = [AgentCursorWarp new];
            agentWarp.window = window;
            __weak LabApplication *weakApp = app;
            agentWarp.deliver = ^(CGEventRef event) { [weakApp deliverWarpedMouse:event]; };
            BOOL enabled = [agentWarp start:hidWarp ? kCGHIDEventTap : kCGSessionEventTap];
            Log(@"agent-cursor-warp-ready", @{@"enabled": @(enabled), @"hid": @(hidWarp)});
            if (!enabled) return 4;
        }
        if (restoreCursor) {
            CursorRestore *restore = [CursorRestore new];
            restore.display = displayID;
            app.cursorRestore = restore;
            [restore sample];
            NSTimer *timer = [NSTimer timerWithTimeInterval:0.01 repeats:YES block:^(NSTimer *tick) { [restore sample]; }];
            [NSRunLoop.currentRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
        }
        dispatch_source_t policySignal = nil;
        if (toggle) {
            signal(SIGUSR1, SIG_IGN);
            policySignal = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGUSR1, 0, dispatch_get_main_queue());
            dispatch_source_set_event_handler(policySignal, ^{
                NSApplicationActivationPolicy next = app.activationPolicy == NSApplicationActivationPolicyRegular
                    ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyRegular;
                BOOL accepted = [app setActivationPolicy:next];
                Log(@"policy-switch", @{@"accepted": @(accepted), @"policy": @(app.activationPolicy),
                                        @"front": @(Front()), @"visible": @(app.target.isVisible)});
            });
            dispatch_resume(policySignal);
        }
        [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidBecomeKeyNotification object:window queue:nil
            usingBlock:^(NSNotification *note) { Log(@"window-key", @{@"front": @(Front())}); }];
        NSRect frame = window.frame;
        NSRect contentFrame = [window convertRectToScreen:[window.contentView convertRect:window.contentView.bounds toView:nil]];
        CGFloat top = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
        CGRect bounds = CGRectMake(NSMinX(frame), CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID())) - NSMaxY(frame),
                                   NSWidth(frame), NSHeight(frame));
        Log(@"lab-ready", @{@"wid": @(window.windowNumber), @"pid": @(getpid()), @"front": @(Front()),
                           @"display": @(displayID),
                           @"content": @[@(NSMinX(contentFrame)), @(top - NSMaxY(contentFrame)),
                                         @(NSWidth(contentFrame)), @(NSHeight(contentFrame))],
                           @"policy": @(app.activationPolicy), @"key": @(window.isKeyWindow), @"visible": @(window.isVisible),
                           @"frame": @[@(bounds.origin.x), @(bounds.origin.y), @(bounds.size.width), @(bounds.size.height)]});
        [app run];
        [agentWarp setDeliver:nil];
        if (policySignal) dispatch_source_cancel(policySignal);
        [proxy close];
    }
    return 0;
}
