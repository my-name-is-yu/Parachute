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
    Sender(NSString *route, pid_t pid, CGWindowID window, CGRect bounds)
        : route(route), pid(pid), window(window), bounds(bounds), source(CGEventSourceCreate(kCGEventSourceStatePrivate)),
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
        @"logical":XY(NSEvent.mouseLocation), @"buttons":@(NSEvent.pressedMouseButtons),
        @"ibeam":@([NSCursor.currentCursor.image.TIFFRepresentation isEqual:NSCursor.IBeamCursor.image.TIFFRepresentation])} mutableCopy];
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

static CGPoint logicalPoint;
static NSUInteger logicalButtons;
static CGPoint LogicalPoint(id, SEL) { return logicalPoint; }
static NSUInteger LogicalButtons(id, SEL) { return logicalButtons; }
static NSCursor *LogicalCursor(id, SEL) { return NSCursor.IBeamCursor; }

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

static int AppKit(NSString *route, CGPoint virtualPoint) {
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    [app finishLaunching];
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(320,480,520,320)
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
    Sender sender(route,pid,wid,b);
    sender.mouse(kCGEventMouseMoved,start); Pump(.15);
    sender.mouse(kCGEventLeftMouseDown,start); Pump(.15);
    CGPoint maxErrorFromV = Pointer();
    double maxDelta = hypot(maxErrorFromV.x - virtualPoint.x, maxErrorFromV.y - virtualPoint.y);
    for (int index = 1; index <= 8; index++) {
        if (Front() != pid || !CGRectEqualToRect(Box(Window(pid, title)),b)) {
            if ([route isEqual:@"native"]) {
                CGPoint pointer = Pointer();
                sender.mouse(kCGEventLeftMouseUp, pointer);
            }
            return 5;
        }
        CGPoint point = CGPointMake(start.x + (end.x - start.x) * index / 8.0, end.y);
        sender.mouse(kCGEventLeftMouseDragged,point); Pump(.1);
        CGPoint sampled = Pointer();
        maxDelta = fmax(maxDelta, hypot(sampled.x - virtualPoint.x, sampled.y - virtualPoint.y));
    }
    sender.mouse(kCGEventLeftMouseUp,end); Pump(.2);
    CFRange selected = {};
    id rangeValue = AXRead(text,kAXSelectedTextRangeAttribute);
    if (rangeValue && CFGetTypeID((__bridge CFTypeRef)rangeValue) == AXValueGetTypeID())
        AXValueGetValue((__bridge AXValueRef)rangeValue,kAXValueTypeCFRange,&selected);
    NSString *selectedText = AXRead(text,kAXSelectedTextAttribute);
    Emit(@"textedit-selection", @{@"route":route, @"text":selectedText ?: @"", @"range":@[@(selected.location),@(selected.length)],
        @"system":XY(Pointer()), @"virtual":XY(virtualPoint), @"maxHeldDistanceFromVirtual":@(maxDelta), @"front":@(Front() == pid)});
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
