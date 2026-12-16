#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <memory>
#include "PointerDelivery.h"

static void Emit(NSString *kind, NSDictionary *data) {
    NSMutableDictionary *row = [data mutableCopy];
    row[@"kind"] = kind;
    NSData *json = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
    puts([[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}
static NSArray *XY(CGPoint point) { return @[@(point.x), @(point.y)]; }
static CGPoint Pointer() {
    CGEventRef event = CGEventCreate(NULL);
    CGPoint point = CGEventGetLocation(event);
    CFRelease(event);
    return point;
}
static void Pump(double seconds) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (deadline.timeIntervalSinceNow > 0) {
        NSEvent *event = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:deadline inMode:NSDefaultRunLoopMode dequeue:YES];
        if (event) [NSApp sendEvent:event];
    }
}
static NSDictionary *Window(pid_t pid, NSString *title) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *row in rows) {
        if ([row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == pid &&
            [row[(__bridge NSString *)kCGWindowLayer] intValue] == 0 &&
            ([row[(__bridge NSString *)kCGWindowName] isEqual:title] ||
             [row[(__bridge NSString *)kCGWindowName] isEqual:[title stringByAppendingPathExtension:@"txt"]])) return row;
    }
    return nil;
}
static CGRect Box(NSDictionary *row) {
    CGRect bounds = CGRectNull;
    if (row) CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(__bridge NSString *)kCGWindowBounds], &bounds);
    return bounds;
}
static pid_t Front() { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier; }
static CGRect Primary() { return CGDisplayBounds(CGMainDisplayID()); }

struct Sender {
    NSString *route;
    Route sky;
    pid_t pid;
    CGWindowID window;
    CGRect bounds;
    CGEventSourceRef source;
    int64_t group;
    Sender(NSString *route, pid_t pid, CGWindowID window, CGRect bounds,
           CGEventSourceStateID state = kCGEventSourceStatePrivate)
        : route(route), pid(pid), window(window), bounds(bounds), source(CGEventSourceCreate(state)),
          group(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) {}
    ~Sender() { if (source) CFRelease(source); }
    void send(CGEventRef event, CGPoint point) const {
        CGEventSetLocation(event, point);
        int status = 0;
        if ([route isEqual:@"native"]) CGEventPost(kCGHIDEventTap, event);
        else status = PostTargeted(route, sky, event, pid, window,
            CGPointMake(point.x - bounds.origin.x, point.y - bounds.origin.y), group);
        if (status) Emit(@"post-error", @{@"status":@(status), @"type":@(CGEventGetType(event))});
    }
    void mouse(CGEventType type, CGPoint point) const {
        CGEventRef event = CGEventCreateMouseEvent(source, type, point, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, type == kCGEventMouseMoved ? 0 : 1);
        CGEventSetDoubleValueField(event, kCGMouseEventPressure, type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged ? 1 : 0);
        send(event, point);
        CFRelease(event);
    }
    void wheel(CGPoint point, int32_t pixels, int phase, int momentum) const {
        CGEventRef event = CGEventCreateScrollWheelEvent2(source, kCGScrollEventUnitPixel, 1, pixels, 0, 0);
        CGEventSetIntegerValueField(event, kCGScrollWheelEventIsContinuous, 1);
        CGEventSetIntegerValueField(event, kCGScrollWheelEventScrollPhase, phase);
        CGEventSetIntegerValueField(event, kCGScrollWheelEventMomentumPhase, momentum);
        send(event, point);
        CFRelease(event);
    }
};

@interface Surface : NSView
@property NSMutableArray *seen;
@property BOOL sourceProbe;
@property CGEventSourceStateID probeSourceID;
@end
@implementation Surface
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingActiveAlways |
        NSTrackingInVisibleRect | NSTrackingMouseMoved | NSTrackingMouseEnteredAndExited owner:self userInfo:nil]];
}
- (void)record:(NSString *)type event:(NSEvent *)event {
    NSMutableDictionary *row = [@{@"type":type, @"location":XY(event.locationInWindow), @"system":XY(Pointer()),
        @"ns":@(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)),
        @"logical":XY(NSEvent.mouseLocation), @"buttons":@(NSEvent.pressedMouseButtons),
        @"ibeam":@([NSCursor.currentCursor.image.TIFFRepresentation isEqual:NSCursor.IBeamCursor.image.TIFFRepresentation])} mutableCopy];
    if (self.sourceProbe && [@[@"down", @"drag", @"up", @"move"] containsObject:type]) {
        row[@"senderTableButtons"] = @(CGEventSourceButtonState(self.probeSourceID, kCGMouseButtonLeft));
        row[@"combinedButtons"] = @(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft));
        row[@"hidButtons"] = @(CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft));
        CGEventRef cg = event.CGEvent;
        if (cg) {
            row[@"sourceStateID"] = @(CGEventGetIntegerValueField(cg, kCGEventSourceStateID));
            row[@"sourceUserData"] = @(CGEventGetIntegerValueField(cg, kCGEventSourceUserData));
            row[@"buttonNumber"] = @(CGEventGetIntegerValueField(cg, kCGMouseEventButtonNumber));
            row[@"clickState"] = @(CGEventGetIntegerValueField(cg, kCGMouseEventClickState));
        }
    }
    if ([type isEqual:@"wheel"]) {
        row[@"phase"] = @(event.phase);
        row[@"momentum"] = @(event.momentumPhase);
        row[@"dy"] = @(event.scrollingDeltaY);
    }
    [self.seen addObject:row];
}
- (void)mouseEntered:(NSEvent *)event { [self record:@"enter" event:event]; }
- (void)mouseExited:(NSEvent *)event { [self record:@"exit" event:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:@"move" event:event]; }
- (void)mouseDown:(NSEvent *)event { [self record:@"down" event:event]; }
- (void)mouseDragged:(NSEvent *)event { [self record:@"drag" event:event]; }
- (void)mouseUp:(NSEvent *)event { [self record:@"up" event:event]; }
- (void)scrollWheel:(NSEvent *)event { [self record:@"wheel" event:event]; }
@end

struct VirtualHold {
    NSPanel *panel = nil;
    Surface *view = nil;
    CGPoint point;
    bool held = false;
    VirtualHold(CGPoint p) : point(p) {}
    void post(CGEventType type) const {
        CGEventRef event = CGEventCreateMouseEvent(NULL, type, point, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
    }
    bool open(pid_t foreground) {
        panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(point.x - 50,
            CGRectGetMaxY(Primary()) - point.y - 50, 100, 100)
            styleMask:NSWindowStyleMaskNonactivatingPanel | NSWindowStyleMaskBorderless
            backing:NSBackingStoreBuffered defer:NO];
        panel.title = @"Parachute source-state counter";
        view = [[Surface alloc] initWithFrame:panel.contentView.bounds];
        view.seen = [NSMutableArray array];
        panel.contentView = view;
        [panel orderFrontRegardless];
        Pump(.10);
        CGRect bounds = Box(Window(getpid(), panel.title));
        return panel.visible && Front() == foreground && CGRectContainsPoint(bounds, point) &&
            CGPointEqualToPoint(Pointer(), point);
    }
    bool start(pid_t foreground) {
        if (!open(foreground)) return false;
        post(kCGEventLeftMouseDown);
        held = true;
        Pump(.12);
        for (NSDictionary *event in view.seen)
            if ([event[@"type"] isEqual:@"down"]) return true;
        return false;
    }
    void release() {
        if (!held) return;
        post(kCGEventLeftMouseUp);
        held = false;
        Pump(.12);
    }
    ~VirtualHold() { release(); [panel orderOut:nil]; }
};

static CGPoint logicalPoint;
static NSUInteger logicalButtons;
static CGPoint LogicalPoint(id, SEL) { return logicalPoint; }
static NSUInteger LogicalButtons(id, SEL) { return logicalButtons; }
static NSCursor *LogicalCursor(id, SEL) { return NSCursor.IBeamCursor; }

@interface LogicalWindow : NSWindow
@property BOOL logicalTracking;
@end
@implementation LogicalWindow
- (NSPoint)mouseLocationOutsideOfEventStream {
    return self.logicalTracking ? [self convertPointFromScreen:logicalPoint] : [super mouseLocationOutsideOfEventStream];
}
@end

static int Tracking(LogicalWindow *window, Surface *view) {
    NSTrackingRectTag tag = [view addTrackingRect:NSMakeRect(40, 55, 280, 145) owner:view userData:NULL assumeInside:NO];
    [view.seen removeAllObjects];
    CGPoint before = Pointer();
    window.logicalTracking = YES;
    const NSEventType types[] = {NSEventTypeMouseEntered, NSEventTypeMouseMoved, NSEventTypeMouseExited};
    NSArray *local = @[@[@80,@90], @[@120,@110], @[@350,@110]];
    NSMutableArray *samples = [NSMutableArray array];
    for (int i = 0; i < 3; ++i) {
        CGPoint point = CGPointMake([local[i][0] doubleValue], [local[i][1] doubleValue]);
        logicalPoint = [window convertPointToScreen:point];
        NSEvent *event;
        NSTimeInterval timestamp = NSProcessInfo.processInfo.systemUptime;
        if (types[i] == NSEventTypeMouseMoved) {
            event = [NSEvent mouseEventWithType:types[i] location:point modifierFlags:0 timestamp:timestamp
                windowNumber:window.windowNumber context:nil eventNumber:i clickCount:0 pressure:0];
        } else {
            event = [NSEvent enterExitEventWithType:types[i] location:point modifierFlags:0 timestamp:timestamp
                windowNumber:window.windowNumber context:nil eventNumber:i trackingNumber:tag userData:NULL];
        }
        [window sendEvent:event];
        [samples addObject:XY(window.mouseLocationOutsideOfEventStream)];
    }
    window.logicalTracking = NO;
    [view removeTrackingRect:tag];
    CGPoint after = Pointer();
    Emit(@"tracking-dispatch", @{@"samples":samples, @"expected":local, @"events":view.seen,
        @"systemBefore":XY(before), @"systemAfter":XY(after)});
    return [samples isEqual:local] && CGPointEqualToPoint(before, after) ? 0 : 5;
}

static void Shim(NSWindow *window, Surface *view) {
    [view.seen removeAllObjects];
    Method methods[] = {class_getClassMethod(NSEvent.class, @selector(mouseLocation)),
        class_getClassMethod(NSEvent.class, @selector(pressedMouseButtons)), class_getClassMethod(NSCursor.class, @selector(currentCursor))};
    IMP replacements[] = {(IMP)LogicalPoint, (IMP)LogicalButtons, (IMP)LogicalCursor};
    IMP originals[3];
    for (int i = 0; i < 3; i++) originals[i] = method_setImplementation(methods[i], replacements[i]);
    const NSEventType events[] = {NSEventTypeMouseMoved,NSEventTypeLeftMouseDown,NSEventTypeLeftMouseDragged,NSEventTypeLeftMouseUp};
    for (int index = 0; index < 4; index++) {
        CGPoint point = CGPointMake(80 + index * 30, 100);
        logicalPoint = [window convertPointToScreen:point];
        logicalButtons = index == 1 || index == 2;
        NSEvent *event = [NSEvent mouseEventWithType:events[index] location:point modifierFlags:0
            timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window.windowNumber context:nil
            eventNumber:912 clickCount:1 pressure:logicalButtons ? 1 : 0];
        [window sendEvent:event];
    }
    for (int i = 0; i < 3; i++) method_setImplementation(methods[i], originals[i]);
    Emit(@"appkit-shim", @{@"events":view.seen, @"system":XY(Pointer()), @"globalButtonsAfter":@(NSEvent.pressedMouseButtons)});
}

static void Activate(NSApplication *app) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    [app activateIgnoringOtherApps:YES];
#pragma clang diagnostic pop
}

static int Geometry(NSString *route, NSWindow *window, Surface *view, CGRect origin, CGPoint waypoint);

struct TapTrial {
    CFMachPortRef tap = nullptr;
    CFRunLoopSourceRef loop = nullptr;
    int64_t tag;
    unsigned dropped = 0;
    bool disabled = false;
    explicit TapTrial(int64_t tag) : tag(tag) {}
    static CGEventRef filter(CGEventTapProxy, CGEventType type, CGEventRef event, void *context) {
        auto &trial = *static_cast<TapTrial *>(context);
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            trial.disabled = true;
            return event;
        }
        if (CGEventGetIntegerValueField(event, kCGEventSourceUserData) != trial.tag) return event;
        ++trial.dropped;
        return nullptr;
    }
    bool start(CGEventTapLocation location) {
        tap = CGEventTapCreate(location, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
            CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) |
            CGEventMaskBit(kCGEventLeftMouseDragged), filter, this);
        if (!tap) return false;
        loop = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0);
        if (!loop) return false;
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, kCFRunLoopDefaultMode);
        return true;
    }
    ~TapTrial() {
        if (loop) {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), loop, kCFRunLoopDefaultMode);
            CFRelease(loop);
        }
        if (tap) {
            CFMachPortInvalidate(tap);
            CFRelease(tap);
        }
    }
};

static int SourceState(NSString *route, NSWindow *window, Surface *view, CGRect bounds, CGPoint virtualPoint) {
    NSArray *parts = [route componentsSeparatedByString:@":"];
    if (parts.count != 3) return 2;
    CGEventSourceStateID state = (CGEventSourceStateID)[parts[1] intValue];
    BOOL held = [parts[2] isEqual:@"held"];
    VirtualHold ai(virtualPoint);
    if (held && !ai.start(getpid())) return 5;
    BOOL relay = [parts[0] isEqual:@"native-hid-relay"];
    BOOL hidDrop = relay || [parts[0] isEqual:@"native-hid-drop"];
    BOOL drop = hidDrop || [parts[0] isEqual:@"native-drop"];
    Sender sender(drop ? @"native" : parts[0], getpid(), (CGWindowID)window.windowNumber, bounds, state);
    if (!sender.source || ([parts[0] hasPrefix:@"sky"] && !sender.sky.available())) return 5;
    TapTrial tap(sender.group);
    if (drop && !tap.start(hidDrop ? kCGHIDEventTap : kCGAnnotatedSessionEventTap)) {
        Emit(@"tap-unavailable", @{@"listenAccess":@(CGPreflightListenEventAccess())});
        return 5;
    }
    if (relay && !ai.open(getpid())) return 5;
    CGRect aiBounds = relay ? Box(Window(getpid(), ai.panel.title)) : CGRectNull;
    Sender proxy(@"sky", getpid(), (CGWindowID)ai.panel.windowNumber, aiBounds, kCGEventSourceStatePrivate);
    if (relay && (!proxy.source || !proxy.sky.available())) return 5;
    view.sourceProbe = YES;
    view.probeSourceID = CGEventSourceGetSourceStateID(sender.source);
    [view.seen removeAllObjects];
    CGPoint start = relay ? virtualPoint : CGPointMake(bounds.origin.x + 90, bounds.origin.y + 140);
    const CGEventType types[] = {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseDragged, kCGEventLeftMouseUp};
    NSMutableArray *samples = [NSMutableArray array];
    for (NSUInteger index = 0; index < 4; ++index) {
        CGPoint point = CGPointMake(start.x + (index >= 2 ? (relay ? 25 : 105) : 0), start.y);
        CGEventRef event = CGEventCreateMouseEvent(sender.source, types[index], point, kCGMouseButtonLeft);
        if (!event) return 5;
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, sender.group);
        CGEventSetIntegerValueField(event, kCGEventSourceStateID, view.probeSourceID);
        CGEventSetIntegerValueField(event, kCGMouseEventButtonNumber, kCGMouseButtonLeft);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, index ? 1 : 0);
        unsigned before = tap.dropped;
        sender.send(event, point);
        CFRelease(event);
        Pump(.12);
        if (relay && index && tap.dropped == before + 1) {
            proxy.mouse(types[index], point);
            Pump(.12);
        }
        [samples addObject:@{@"system":XY(Pointer()), @"appkit":@(NSEvent.pressedMouseButtons),
            @"senderTable":@(CGEventSourceButtonState(view.probeSourceID, kCGMouseButtonLeft)),
            @"combined":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
            @"hid":@(CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft))}];
    }
    Emit(@"source-state", @{@"route":route, @"events":view.seen, @"samples":samples, @"tag":@(sender.group),
        @"senderTableID":@(view.probeSourceID), @"dropped":@(tap.dropped), @"tapDisabled":@(tap.disabled),
        @"virtual":XY(virtualPoint), @"aiEvents":ai.view.seen ?: @[]});
    return 0;
}

static int AppKit(NSString *route, CGPoint virtualPoint) {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    [app finishLaunching];
    LogicalWindow *window = [[LogicalWindow alloc] initWithContentRect:NSMakeRect(320,480,520,320)
        styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO];
    window.title = @"Parachute Phase 3 AppKit Fixture";
    window.acceptsMouseMovedEvents = YES;
    Surface *view = [[Surface alloc] initWithFrame:window.contentView.bounds];
    view.seen = [NSMutableArray array];
    window.contentView = view;
    [view addToolTipRect:NSMakeRect(20, 60, 380, 160) owner:@"Parachute synthetic tooltip" userData:NULL];
    [window makeKeyAndOrderFront:nil];
    Activate(app);
    for (int i = 0; i < 20 && !window.keyWindow; i++) Pump(.1);
    CGRect b = Box(Window(getpid(), window.title));
    if (!window.keyWindow || Front() != getpid() || !CGRectContainsRect(Primary(), b)) return 3;
    if (CGWarpMouseCursorPosition(virtualPoint) != kCGErrorSuccess) return 3;
    Pump(.1);
    if ([route containsString:@":"]) return SourceState(route, window, view, b, virtualPoint);
    if ([route hasPrefix:@"geometry-"] || [route isEqual:@"handover"])
        return Geometry(route, window, view, b, virtualPoint);
    if ([route isEqual:@"tracking"]) return Tracking(window, view);
    if ([route isEqual:@"shim"]) {
        Shim(window, view);
        return 0;
    }
    auto sender = std::make_shared<Sender>(route, getpid(), (CGWindowID)window.windowNumber, b);
    CGPoint start = CGPointMake(b.origin.x + 90, b.origin.y + 140), end = CGPointMake(start.x + 105, start.y);
    [view.seen removeAllObjects];
    sender->mouse(kCGEventMouseMoved, start); Pump(.3);
    Emit(@"appkit-before-down", @{@"route":route, @"events":[view.seen copy]});
    sender->mouse(kCGEventLeftMouseDown, start); Pump(.12);
    sender->mouse(kCGEventLeftMouseDragged, end); Pump(.12);
    sender->mouse(kCGEventLeftMouseUp, end); Pump(.12);
    sender->wheel(start, 12, kCGScrollPhaseBegan, 0); Pump(.12);
    sender->wheel(start, 15, kCGScrollPhaseChanged, 0); Pump(.12);
    sender->wheel(start, 0, kCGScrollPhaseEnded, 0); Pump(.12);
    sender->wheel(start, 8, 0, kCGMomentumScrollPhaseBegin); Pump(.12);
    sender->wheel(start, 4, 0, kCGMomentumScrollPhaseContinue); Pump(.12);
    sender->wheel(start, 0, 0, kCGMomentumScrollPhaseEnd); Pump(.12);
    Emit(@"appkit-input", @{@"route":route, @"events":view.seen});
    CGPoint title = CGPointMake(CGRectGetMidX(b), CGRectGetMinY(b) + 12);
    CGPoint titleEnd = CGPointMake(title.x + 75, title.y + 45);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        sender->mouse(kCGEventMouseMoved, title);
        usleep(110000);
        sender->mouse(kCGEventLeftMouseDown, title);
        usleep(110000);
        sender->mouse(kCGEventLeftMouseDragged, titleEnd);
        usleep(110000);
        sender->mouse(kCGEventLeftMouseUp, titleEnd);
    });
    Pump(.85);
    CGRect moved = Box(Window(getpid(), window.title));
    Emit(@"titlebar", @{@"route":route, @"delta":XY(CGPointMake(moved.origin.x - b.origin.x, moved.origin.y - b.origin.y)),
        @"expected":@[@75,@45]});
    return 0;
}

static id AXRead(AXUIElementRef element, CFStringRef key) {
    CFTypeRef value = NULL;
    return AXUIElementCopyAttributeValue(element, key, &value) == kAXErrorSuccess ? CFBridgingRelease(value) : nil;
}

static uint64_t Now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static double Distance(CGPoint a, CGPoint b) { return hypot(a.x - b.x, a.y - b.y); }

static int Geometry(NSString *route, NSWindow *window, Surface *view, CGRect origin, CGPoint waypoint) {
    auto sender = std::make_shared<Sender>(@"native", getpid(), (CGWindowID)window.windowNumber, origin);
    if ([route isEqual:@"handover"]) {
        CGPoint target = CGPointMake(CGRectGetMinX(origin) + 140, CGRectGetMinY(origin) + 100);
        if (NSEvent.pressedMouseButtons || Front() != getpid() || Distance(Pointer(), waypoint) > 1) return 5;
        [view.seen removeAllObjects];
        uint64_t start = Now(), motion = 0, receipt = 0;
        sender->mouse(kCGEventMouseMoved, target);
        while (Now() - start < 400000000 && (!motion || !receipt)) {
            Pump(.002);
            if (!motion && Distance(Pointer(), target) <= 1) motion = Now();
            for (NSDictionary *event in view.seen) {
                if (!receipt && [@[@"enter", @"move"] containsObject:event[@"type"]] &&
                    Distance(Pointer(), target) <= 1) receipt = [event[@"ns"] unsignedLongLongValue];
            }
        }
        if (NSEvent.pressedMouseButtons || !motion || !receipt) return 5;
        uint64_t back = Now();
        if (CGWarpMouseCursorPosition(waypoint) != kCGErrorSuccess) return 5;
        while (Now() - back < 400000000 && Distance(Pointer(), waypoint) > 1) Pump(.002);
        Emit(@"handover", @{@"cursorMs":@((motion - start)/1e6), @"callbackMs":@((receipt - start)/1e6),
            @"returnMs":@((Now() - back)/1e6), @"returnErrorPt":@(Distance(Pointer(), waypoint))});
        return Distance(Pointer(), waypoint) <= 1 ? 0 : 5;
    }
    bool resize = [route hasSuffix:@"resize"];
    bool native = [route hasPrefix:@"geometry-native"];
    CGPoint start = resize ? CGPointMake(CGRectGetMaxX(origin)-2, CGRectGetMaxY(origin)-2) :
        CGPointMake(CGRectGetMidX(origin), CGRectGetMinY(origin)+12);
    for (int step = 1; step <= 3; ++step) {
        if (Front() != getpid() || !window.keyWindow) return 5;
        CGPoint delta = CGPointMake(25 * step, 15 * step);
        CGPoint end = CGPointMake(start.x + delta.x, start.y + delta.y);
        CGRect expected = origin;
        if (resize) {
            expected.size.width += delta.x;
            expected.size.height += delta.y;
        } else {
            expected.origin.x += delta.x;
            expected.origin.y += delta.y;
        }
        CGRect previous = Box(Window(getpid(), window.title));
        if (CGRectIsNull(previous) || !CGRectContainsRect(Primary(), expected)) return 5;
        uint64_t issued, timer;
        AXError axStatus = kAXErrorSuccess;
        if (native) {
            CGPoint grip = CGPointMake(start.x + 25 * (step - 1), start.y + 15 * (step - 1));
            sender->mouse(kCGEventMouseMoved, grip); Pump(.06);
            issued = Now();
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                sender->mouse(kCGEventLeftMouseDown, grip);
                usleep(55000);
                sender->mouse(kCGEventLeftMouseDragged, end);
                usleep(55000);
                sender->mouse(kCGEventLeftMouseUp, end);
            });
            timer = issued + 200000000;
        } else {
            AXUIElementRef app = AXUIElementCreateApplication(getpid());
            id focused = AXRead(app, kAXFocusedWindowAttribute);
            CFRelease(app);
            if (!focused || ![AXRead((__bridge AXUIElementRef)focused, kAXTitleAttribute) isEqual:window.title]) return 5;
            AXValueRef value = resize ? AXValueCreate(kAXValueTypeCGSize, &expected.size) :
                AXValueCreate(kAXValueTypeCGPoint, &expected.origin);
            issued = Now();
            axStatus = AXUIElementSetAttributeValue((__bridge AXUIElementRef)focused,
                resize ? kAXSizeAttribute : kAXPositionAttribute, value);
            CFRelease(value);
            timer = issued + 100000000;
        }
        uint64_t reached = 0;
        do {
            Pump(.002);
            if (!reached && CGRectEqualToRect(Box(Window(getpid(), window.title)),expected)) reached = Now();
        } while (Now() < timer && (native || !reached));
        CGRect actual = Box(Window(getpid(), window.title));
        if (CGRectIsNull(actual)) return 5;
        Emit(@"geometry-step", @{@"step":@(step), @"axStatus":@(axStatus),
            @"errorPt":@(fmax(Distance(actual.origin,expected.origin),
                hypot(actual.size.width-expected.size.width,actual.size.height-expected.size.height))),
            @"matchMs":reached ? (id)@((reached-issued)/1e6) : NSNull.null, @"fromVirtualPt":@(Distance(Pointer(),waypoint)),
            @"actualOrigin":XY(actual.origin), @"actualSize":@[@(actual.size.width),@(actual.size.height)]});
    }
    return 0;
}
static id Editor(AXUIElementRef element, NSUInteger depth) {
    if (CFGetTypeID(element) != AXUIElementGetTypeID()) return nil;
    if ([AXRead(element,kAXRoleAttribute) isEqual:@"AXTextArea"])
        return (__bridge id)element;
    if (!depth) return nil;
    for (id child in AXRead(element,kAXChildrenAttribute)) {
        id match = Editor((__bridge AXUIElementRef)child, depth - 1);
        if (match) return match;
    }
    return nil;
}
static CGRect Glyph(AXUIElementRef editor, CFIndex location) {
    CFRange range = CFRangeMake(location, 1);
    AXValueRef input = AXValueCreate(kAXValueTypeCFRange, &range);
    CFTypeRef output = NULL;
    AXError status = AXUIElementCopyParameterizedAttributeValue(editor, kAXBoundsForRangeParameterizedAttribute, input, &output);
    CFRelease(input);
    CGRect bounds = CGRectNull;
    if (status == kAXErrorSuccess && output && CFGetTypeID(output) == AXValueGetTypeID())
        AXValueGetValue((AXValueRef)output, kAXValueTypeCGRect, &bounds);
    if (output) CFRelease(output);
    return bounds;
}
static int TextEdit(NSString *route, CGPoint virtualPoint, NSString *title) {
    NSArray *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.TextEdit"];
    if (apps.count != 1 || Front() != [apps[0] processIdentifier]) return 3;
    pid_t pid = [apps[0] processIdentifier];
    NSDictionary *row = Window(pid, title);
    CGRect b = Box(row);
    CGWindowID wid = [row[(__bridge NSString *)kCGWindowNumber] unsignedIntValue];
    if (!wid || !CGRectContainsRect(Primary(), b)) return 3;
    AXUIElementRef ax = AXUIElementCreateApplication(pid);
    id window = AXRead(ax,kAXFocusedWindowAttribute);
    id editor = window ? Editor((__bridge AXUIElementRef)window, 7) : nil;
    CFRelease(ax);
    AXUIElementRef text = (__bridge AXUIElementRef)editor;
    NSString *fixture = @"前置き｜青い空に白い雲が流れる｜後書き";
    if (!text || ![AXRead(text,kAXValueAttribute) isEqual:fixture]) {
        Emit(@"textedit-gate", @{@"window":@(wid), @"editor":@(text != NULL)});
        return 4;
    }
    CGRect a = Glyph(text, 4), z = Glyph(text, 14);
    CGPoint start = CGPointMake(CGRectGetMinX(a) + 2, CGRectGetMidY(a));
    CGPoint end = CGPointMake(CGRectGetMaxX(z) - 2, CGRectGetMidY(z));
    if (!CGRectContainsPoint(b, start) || !CGRectContainsPoint(b, end)) {
        Emit(@"textedit-gate", @{@"glyphBoundsValid":@NO});
        return 4;
    }
    CFRange reset = CFRangeMake(fixture.length, 0);
    AXValueRef resetValue = AXValueCreate(kAXValueTypeCFRange, &reset);
    AXError resetStatus = AXUIElementSetAttributeValue(text, kAXSelectedTextRangeAttribute, resetValue);
    CFRelease(resetValue);
    id prior = AXRead(text,kAXSelectedTextRangeAttribute);
    CFRange priorRange = CFRangeMake(-1, -1);
    if (prior && CFGetTypeID((__bridge CFTypeRef)prior) == AXValueGetTypeID())
        AXValueGetValue((__bridge AXValueRef)prior,kAXValueTypeCFRange,&priorRange);
    Emit(@"textedit-reset", @{@"status":@(resetStatus), @"range":@[@(priorRange.location),@(priorRange.length)]});
    if (resetStatus != kAXErrorSuccess || priorRange.location != reset.location || priorRange.length != reset.length) return 4;
    if (CGWarpMouseCursorPosition(virtualPoint) != kCGErrorSuccess) return 4;
    Pump(.1);
    NSArray *overlap = [route componentsSeparatedByString:@":"];
    BOOL hybrid = [route hasPrefix:@"hybrid-"];
    BOOL hover = hybrid && [route containsString:@"hover"];
    BOOL handover = hybrid && [route hasSuffix:@"-handover"];
    BOOL cursorOnV = hybrid && [route hasSuffix:@"-virtual"];
    CGEventSourceStateID state = overlap.count == 3 ? (CGEventSourceStateID)[overlap[1] intValue] : kCGEventSourceStatePrivate;
    BOOL realHeld = overlap.count == 3 && [overlap[2] isEqual:@"held"];
    VirtualHold ai(virtualPoint);
    if (realHeld && !ai.start(pid)) return 5;
    if (hybrid && !ai.open(pid)) return 5;
    Sender proxy(@"sky", getpid(), (CGWindowID)ai.panel.windowNumber,
        hybrid ? Box(Window(getpid(), ai.panel.title)) : CGRectNull);
    if (hybrid && (!proxy.source || !proxy.sky.available())) return 5;
    Sender sender(hybrid ? (cursorOnV ? @"sky" : @"native") : overlap[0],pid,wid,b,state);
    if (!sender.source) return 5;
    auto sendAI = [&](CGEventType type, CGPoint point) {
        if (cursorOnV || handover) CGWarpMouseCursorPosition(point);
        proxy.mouse(type, point);
        Pump(.08);
    };
    sender.mouse(kCGEventMouseMoved,start); Pump(.15);
    if (!hover) { sender.mouse(kCGEventLeftMouseDown,start); Pump(.15); }
    if (hover && !handover) sendAI(kCGEventLeftMouseDown, virtualPoint);
    CGPoint maxErrorFromV = Pointer();
    double maxDelta = hypot(maxErrorFromV.x - virtualPoint.x, maxErrorFromV.y - virtualPoint.y);
    int realHeldSamples = 0;
    double maxHumanCursorError = 0;
    for (int index = 1; index <= 8; index++) {
        if (Front() != pid || !CGRectEqualToRect(Box(Window(pid, title)),b)) {
            if (!hover && [sender.route isEqual:@"native"]) {
                CGPoint pointer = Pointer();
                sender.mouse(kCGEventLeftMouseUp, pointer);
            }
            if (hover && !handover) sendAI(kCGEventLeftMouseUp, virtualPoint);
            return 5;
        }
        CGPoint point = CGPointMake(start.x + (end.x - start.x) * index / 8.0, end.y);
        sender.mouse(hover ? kCGEventMouseMoved : kCGEventLeftMouseDragged,point); Pump(.1);
        CGPoint sampled = Pointer();
        maxHumanCursorError = fmax(maxHumanCursorError, Distance(sampled, point));
        realHeldSamples += CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft);
        maxDelta = fmax(maxDelta, hypot(sampled.x - virtualPoint.x, sampled.y - virtualPoint.y));
        if (hybrid && !handover && index % 2 == 0 && index <= 6) {
            CGPoint target = CGPointMake(virtualPoint.x + index * 4, virtualPoint.y);
            if (hover) sendAI(kCGEventLeftMouseDragged, target);
            else {
                sendAI(kCGEventLeftMouseDown, target);
                sendAI(kCGEventLeftMouseUp, target);
            }
        }
    }
    if (!hover) { sender.mouse(kCGEventLeftMouseUp,end); Pump(.2); }
    else if (!handover) sendAI(kCGEventLeftMouseUp, CGPointMake(virtualPoint.x + 30, virtualPoint.y));
    if (handover && !NSEvent.pressedMouseButtons && Front() == pid) {
        if (hover) {
            sendAI(kCGEventLeftMouseDown, virtualPoint);
            for (int i = 1; i <= 3; ++i) sendAI(kCGEventLeftMouseDragged, CGPointMake(virtualPoint.x + i * 8, virtualPoint.y));
            sendAI(kCGEventLeftMouseUp, CGPointMake(virtualPoint.x + 30, virtualPoint.y));
        } else {
            for (int i = 0; i < 3; ++i) {
                CGPoint point = CGPointMake(virtualPoint.x + i * 8, virtualPoint.y);
                sendAI(kCGEventLeftMouseDown, point);
                sendAI(kCGEventLeftMouseUp, point);
            }
        }
    }
    ai.release();
    CFRange selected = {};
    id rangeValue = AXRead(text,kAXSelectedTextRangeAttribute);
    if (rangeValue && CFGetTypeID((__bridge CFTypeRef)rangeValue) == AXValueGetTypeID())
        AXValueGetValue((__bridge AXValueRef)rangeValue,kAXValueTypeCFRange,&selected);
    NSString *selectedText = AXRead(text,kAXSelectedTextAttribute);
    Emit(@"textedit-selection", @{@"route":route, @"text":selectedText ?: @"", @"range":@[@(selected.location),@(selected.length)],
        @"system":XY(Pointer()), @"virtual":XY(virtualPoint), @"maxHeldDistanceFromVirtual":@(maxDelta), @"front":@(Front() == pid),
        @"realHeldSamples":@(realHeldSamples), @"humanCursorErrorPt":@(maxHumanCursorError), @"aiEvents":ai.view.seen ?: @[]});
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 4 || !AXIsProcessTrusted() || !CGPreflightPostEventAccess()) return 2;
        if (!strcmp(argv[1],"recover") && argc == 5) {
            CGPoint initial = CGPointMake(atof(argv[2]), atof(argv[3]));
            CGDirectDisplayID display = (CGDirectDisplayID)atoi(argv[4]);
            if (!CGRectContainsPoint(Primary(), initial)) return 3;
            if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)) {
                if (display == CGMainDisplayID() || !CGDisplayIsActive(display) || CGDisplayIsInMirrorSet(display)) return 3;
                CGRect other = CGDisplayBounds(display);
                CGPoint release = CGPointMake(CGRectGetMidX(other), CGRectGetMidY(other));
                CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, release, kCGMouseButtonLeft);
                CGEventPost(kCGHIDEventTap, up);
                CFRelease(up);
                usleep(100000);
            }
            CGWarpMouseCursorPosition(initial);
            Emit(@"native-probe-recovered", @{@"system":XY(Pointer()),
                @"buttons":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft))});
            return 0;
        }
        if (NSEvent.pressedMouseButtons) return 2;
        CGDirectDisplayID display = (CGDirectDisplayID)atoi(argv[3]);
        if (display == CGMainDisplayID() || !CGDisplayIsActive(display) || CGDisplayIsInMirrorSet(display)) return 3;
        CGRect other = CGDisplayBounds(display);
        CGPoint virtualPoint = CGPointMake(CGRectGetMidX(other), CGRectGetMidY(other)), initial = Pointer();
        if (!CGRectContainsPoint(Primary(), initial)) return 3;
        Emit(@"native-probe-start", @{@"system":XY(initial)});
        int status = 2;
        if (!strcmp(argv[1],"appkit") && argc == 4) status = AppKit(@(argv[2]),virtualPoint);
        if (!strcmp(argv[1],"textedit") && argc == 5) {
            NSApplication.sharedApplication.activationPolicy = NSApplicationActivationPolicyAccessory;
            [NSApp finishLaunching];
            status = TextEdit(@(argv[2]),virtualPoint,@(argv[4]));
        }
        CGError warp = CGWarpMouseCursorPosition(initial);
        if (warp != kCGErrorSuccess && !status) status = 6;
        Emit(@"native-probe-finish", @{@"status":@(status), @"system":XY(Pointer()),
            @"buttons":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft))});
        return status;
    }
}
