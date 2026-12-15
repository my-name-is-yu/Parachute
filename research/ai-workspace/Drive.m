#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

static CGRect Target(pid_t pid, CGWindowID wid, NSString *title) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    NSDictionary *row = rows.firstObject;
    if (![row[(id)kCGWindowOwnerPID] isEqual:@(pid)] || ![(row[(id)kCGWindowName] ?: @"") isEqual:title])
        return CGRectNull;
    CGRect bounds;
    return CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(id)kCGWindowBounds], &bounds)
        ? bounds : CGRectNull;
}

static pid_t Front(void) { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier; }
static void *Sky(void) {
    return dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
}
static int Focus(void *sky, CGWindowID wid) {
    uint32_t (*connection)(void) = dlsym(sky, "CGSMainConnectionID");
    int (*owner)(uint32_t, uint32_t, uint32_t *) = dlsym(sky, "SLSGetWindowOwner");
    int (*getPSN)(uint32_t, ProcessSerialNumber *) = dlsym(sky, "SLSGetConnectionPSN");
    int (*record)(ProcessSerialNumber *, const void *) = dlsym(sky, "SLPSPostEventRecordTo");
    ProcessSerialNumber psn = {0};
    uint32_t ownerID = 0;
    if (!connection || !owner || !getPSN || !record ||
        owner(connection(), wid, &ownerID) || !ownerID || getPSN(ownerID, &psn)) return -1;
    uint8_t bytes[0xf8] = {0};
    bytes[4] = 0xf8;
    bytes[8] = 0x0d;
    bytes[0x8a] = 1;
    memcpy(bytes + 0x3c, &wid, sizeof(wid));
    return record(&psn, bytes);
}
static CGPoint Pointer(void) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}

static void Event(void *sky, CGEventRef e, pid_t pid, CGWindowID wid, int mode, CGPoint local, NSInteger phase,
                  NSInteger clicks, int64_t group) {
    if (mode == 0) {
        CGEventPost(kCGHIDEventTap, e);
        return;
    }
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    if (mode >= 2) {
        void (*post)(pid_t, CGEventRef) = dlsym(sky, "SLEventPostToPid");
        void (*location)(CGEventRef, double, double) = dlsym(sky, "CGEventSetWindowLocation");
        void (*stamp)(CGEventRef, uint32_t, int64_t) = dlsym(sky, "SLEventSetIntegerValueField");
        if (!post || !location) exit(5);
        if (mode >= 3) {
            if (!stamp) exit(5);
            const uint32_t fields[] = {0, 1, 3, 7, 40, 51, 58, 91, 92};
            const int64_t values[] = {phase, clicks, 0, 3, pid, wid, group, wid, wid};
            for (NSUInteger i = 0; i < sizeof(fields)/sizeof(fields[0]); i++) stamp(e, fields[i], values[i]);
        }
        location(e, local.x, local.y);
        post(pid, e);
    } else {
        CGEventPostToPid(pid, e);
    }
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if ((argc != 6 && argc != 9) || !CGPreflightPostEventAccess()) return 2;
        NSInteger mode = atoi(argv[1]);
        NSString *op = @(argv[2]);
        pid_t pid = atoi(argv[3]), front = atoi(argv[5]);
        CGWindowID wid = atoi(argv[4]);
        BOOL human = [op isEqual:@"human"];
        if (mode < 0 || mode > 6 || pid < 2 || front < 2 || (mode == 0 ? pid != front : pid == front) ||
            (human && mode != 0 && argc != 9)) return 2;
        NSString *title = argc == 9 ? @(argv[6]) : human ? @"Parachute Workspace Human Fixture" : @"Parachute Workspace Agent Fixture";
        CGRect box = Target(pid, wid, title);
        if (CGRectIsNull(box) || front != Front()) {
            printf("{\"targetMatched\":%s,\"front\":%d,\"expectedFront\":%d}\n",
                   CGRectIsNull(box) ? "false" : "true", Front(), front);
            return 3;
        }
        CGPoint pointer = Pointer();
        void *sky = mode >= 2 ? Sky() : NULL;
        if (mode >= 2 && !sky) return 5;
        CGPoint local = CGPointMake(90, [op isEqual:@"field"] ? 300 : 120);
        if (argc == 9) local = CGPointMake(atof(argv[7]), atof(argv[8]));
        CGEventType mouse[] = {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp,
            kCGEventLeftMouseDown, kCGEventLeftMouseUp};
        NSUInteger count = 0;
        CGEventFlags flags = 0;
        CGKeyCode keys[48] = {0};
        if (human) {
            CGKeyCode alphabet[] = {18, 19, 20, 21, 23, 22};
            count = 48;
            for (NSUInteger i = 0; i < count; i++) keys[i] = alphabet[i % 6];
        } else if ([op isEqual:@"text"]) {
            CGKeyCode letters[] = {0, 5, 14, 45, 17};
            memcpy(keys, letters, sizeof(letters));
            count = 5;
        } else if ([op isEqual:@"compose"]) {
            keys[0] = kVK_ANSI_K;
            keys[1] = kVK_ANSI_A;
            count = 2;
        } else if ([op isEqual:@"undo"] || [op isEqual:@"save"] || [op isEqual:@"new"] || [op isEqual:@"escape"] ||
                   [op isEqual:@"select"] || [op isEqual:@"return"]) {
            keys[0] = [op isEqual:@"undo"] ? kVK_ANSI_Z : [op isEqual:@"save"] ? kVK_ANSI_S :
                      [op isEqual:@"new"] ? kVK_ANSI_N : [op isEqual:@"select"] ? kVK_ANSI_A :
                      [op isEqual:@"return"] ? kVK_Return : kVK_Escape;
            flags = [op isEqual:@"escape"] || [op isEqual:@"return"] ? 0 : kCGEventFlagMaskCommand;
            count = 1;
        }
        if (!count && ![@[@"click", @"field", @"double", @"right", @"drag", @"scroll"] containsObject:op]) return 2;
        CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
        if (!source) return 4;
        int focusStatus = -999;
        BOOL left = [op isEqual:@"click"] || [op isEqual:@"drag"] || (argc == 9 && [op isEqual:@"field"]);
        BOOL prime = (mode == 4 || mode == 6) && left;
        if ((mode == 4 || mode == 5) && (left || (argc == 9 && count && !human))) {
            focusStatus = Focus(sky, wid);
            usleep(50000);
        }
        int64_t group = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) % 1000000000;
        NSUInteger steps = count ? count * 2 : [op isEqual:@"double"] ? 5 : [op isEqual:@"drag"] ? 5 :
                           [op isEqual:@"scroll"] ? 2 : 3;
        int status = 0;
        for (NSUInteger i = 0; i < steps; i++) {
            if (Front() != front || !CGRectEqualToRect(Target(pid, wid, title), box)) { status = 3; break; }
            CGEventRef e;
            CGPoint p = local;
            if ([op isEqual:@"drag"] && i > 1) p.x += (i - 1) * 45;
            if (!count && !CGRectContainsPoint((CGRect){CGPointZero, box.size}, p)) { status = 3; break; }
            CGPoint global = CGPointMake(box.origin.x + p.x, box.origin.y + p.y);
            if (count) {
                e = CGEventCreateKeyboardEvent(source, keys[i / 2], !(i % 2));
                CGEventSetFlags(e, flags);
            } else if ([op isEqual:@"scroll"] && i == 1) {
                e = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 1, -80);
                CGEventSetLocation(e, global);
            } else {
                BOOL right = [op isEqual:@"right"];
                CGEventType type = mouse[i];
                if (right && i) type = i == 1 ? kCGEventRightMouseDown : kCGEventRightMouseUp;
                if ([op isEqual:@"drag"] && i > 1) type = i == 4 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                e = CGEventCreateMouseEvent(source, type, global, right ? kCGMouseButtonRight : kCGMouseButtonLeft);
                CGEventSetIntegerValueField(e, kCGMouseEventClickState, [op isEqual:@"double"] && i >= 3 ? 2 : 1);
            }
            if (!e) { status = 4; break; }
            BOOL pointerEvent = !count;
            Event(sky, e, pid, wid, (int)(pointerEvent ? mode : MIN(mode, 2)), p,
                  i == 0 ? 2 : 3, [op isEqual:@"double"] && i >= 3 ? 2 : 1, group);
            CFRelease(e);
            if (prime && !i) {
                CGPoint off = CGPointMake(-1, -1);
                for (NSUInteger j = 0; j < 2 && Front() == front && CGRectEqualToRect(Target(pid, wid, title), box); j++) {
                    CGEventRef primer = CGEventCreateMouseEvent(source, j ? kCGEventLeftMouseUp : kCGEventLeftMouseDown,
                                                               off, kCGMouseButtonLeft);
                    if (!primer) break;
                    Event(sky, primer, pid, wid, (int)mode, off, j ? 2 : 1, 1, group);
                    CFRelease(primer);
                    usleep(j ? 100000 : 1000);
                }
            }
            usleep(human && (i % 2) ? 63000 : 15000);
        }
        CFRelease(source);
        if (sky) dlclose(sky);
        printf("{\"status\":%d,\"focusStatus\":%d,\"front\":%d,\"pointerChanged\":%s}\n", status, focusStatus, Front(),
               CGPointEqualToPoint(pointer, Pointer()) ? "false" : "true");
        return status;
    }
}
