#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>

typedef void (*Post)(pid_t, CGEventRef);
typedef void (*WindowLocation)(CGEventRef, double, double);

static NSDictionary *Lookup(CGWindowID window) {
    NSArray *result = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, window));
    return result.firstObject;
}

static BOOL Matches(NSDictionary *row, pid_t pid, NSString *title) {
    NSString *name = row[(__bridge NSString *)kCGWindowName];
    return [row[(__bridge NSString *)kCGWindowOwnerPID] isEqual:@(pid)] &&
        ([name isEqual:title] || [name hasPrefix:[title stringByAppendingString:@" - "]]);
}

static BOOL TopAt(CGWindowID target, CGPoint point) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *row in rows) {
        if (![row[(__bridge NSString *)kCGWindowLayer] isEqual:@0]) continue;
        CGRect frame;
        id bounds = row[(__bridge NSString *)kCGWindowBounds];
        if (bounds && CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)bounds, &frame) &&
            CGRectContainsPoint(frame, point)) return [row[(__bridge NSString *)kCGWindowNumber] unsignedIntValue] == target;
    }
    return NO;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 9 || !CGPreflightPostEventAccess()) return 2;
        NSString *route = @(argv[1]), *operation = @(argv[2]), *title = @(argv[5]);
        pid_t pid = atoi(argv[3]), front = atoi(argv[8]);
        CGWindowID window = (CGWindowID)strtoul(argv[4], NULL, 10);
        CGPoint point = CGPointMake(atof(argv[6]), atof(argv[7]));
        BOOL proxy = [title isEqual:@"Parachute AX Proxy"];
        BOOL hid = ([route isEqual:@"hid"] && proxy) || ([route isEqual:@"hid-control"] && !proxy);
        if ((!proxy && ![title isEqual:@"Parachute Takeover B"]) ||
            (![route isEqual:@"pid"] && ![route isEqual:@"sky"] && !hid) ||
            (proxy ? pid == front : pid != front)) return 2;
        NSDictionary *target = Lookup(window);
        if (!Matches(target, pid, title)) return 3;
        CGRect bounds;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)target[(__bridge NSString *)kCGWindowBounds], &bounds) ||
            !CGRectContainsPoint(CGRectInset(bounds, 4, 4), point)) return 3;
        void *sky = NULL;
        Post skyPost = NULL;
        WindowLocation setLocal = NULL;
        if ([route isEqual:@"sky"]) {
            sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL);
            if (!sky) return 3;
            skyPost = (Post)dlsym(sky, "SLEventPostToPid");
            setLocal = (WindowLocation)dlsym(sky, "CGEventSetWindowLocation");
            if (!skyPost || !setLocal) { dlclose(sky); return 3; }
        }
        NSDictionary *plans = @{
            @"click": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp)],
            @"double": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp), @(kCGEventLeftMouseDown), @(kCGEventLeftMouseUp)],
            @"right": @[@(kCGEventRightMouseDown), @(kCGEventRightMouseUp)],
            @"scroll": @[@(kCGEventScrollWheel)],
            @"key": @[@(kCGEventKeyDown), @(kCGEventKeyUp)],
            @"shortcut": @[@(kCGEventKeyDown), @(kCGEventKeyUp)],
            @"drag": @[@(kCGEventLeftMouseDown), @(kCGEventLeftMouseDragged), @(kCGEventLeftMouseDragged), @(kCGEventLeftMouseUp)],
            @"hover": @[@(kCGEventMouseMoved)]
        };
        NSArray *plan = plans[operation];
        if (!plan || (hid && ![operation isEqual:@"click"])) return 2;
        CGEventRef cursor = CGEventCreate(NULL);
        CGPoint original = CGEventGetLocation(cursor);
        CFRelease(cursor);
        CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
        int status = 0;
        for (NSUInteger index = 0; index < plan.count; index++) {
            if (NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier != front ||
                !Matches(Lookup(window), pid, title) || (hid && !TopAt(window, point))) { status = 4; break; }
            CGEventType type = [plan[index] unsignedIntValue];
            CGPoint p = point;
            if ([operation isEqual:@"drag"] && index) p.x += proxy ? 8 : MIN(index * 18, 36);
            if (!CGRectContainsPoint(bounds, p)) { status = 4; break; }
            CGEventRef event;
            if (type == kCGEventKeyDown || type == kCGEventKeyUp) {
                BOOL shortcut = [operation isEqual:@"shortcut"];
                event = CGEventCreateKeyboardEvent(source, shortcut ? 36 : 26, type == kCGEventKeyDown);
                if (event) CGEventSetFlags(event, shortcut ? kCGEventFlagMaskCommand : 0);
            } else if (type == kCGEventScrollWheel) {
                event = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 1, -90);
                if (event) CGEventSetLocation(event, p);
            } else {
                event = CGEventCreateMouseEvent(source, type, p,
                    [operation isEqual:@"right"] ? kCGMouseButtonRight : kCGMouseButtonLeft);
            }
            if (!event) { status = 3; break; }
            CGEventSetIntegerValueField(event, kCGEventSourceUserData, 0x50415242);
            CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, window);
            CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, window);
            CGEventSetIntegerValueField(event, kCGMouseEventClickState, [operation isEqual:@"double"] && index >= 2 ? 2 : 1);
            if (skyPost) {
                setLocal(event, p.x - bounds.origin.x, p.y - bounds.origin.y);
                skyPost(pid, event);
            } else if (hid) CGEventPost(kCGHIDEventTap, event);
            else CGEventPostToPid(pid, event);
            printf("posted type=%u\n", type);
            CFRelease(event);
            usleep(25000);
        }
        if (source) CFRelease(source);
        if (sky) dlclose(sky);
        if (hid) CGWarpMouseCursorPosition(original);
        return status;
    }
}
