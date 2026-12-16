#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <stdatomic.h>

static CGPoint origin, destination;
static atomic_uint_fast64_t entered, restored, atEntry, atExit;
static atomic_int warpStatus;
static const int64_t tag = 0x5041524B;

static uint64_t Now(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static CGPoint Cursor(void) {
    CGEventRef event = CGEventCreate(NULL);
    CGPoint point = event ? CGEventGetLocation(event) : CGPointMake(NAN, NAN);
    if (event) CFRelease(event);
    return point;
}

static BOOL At(CGPoint a, CGPoint b) { return hypot(a.x - b.x, a.y - b.y) < 2; }

static CGEventRef Observe(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    if (type != kCGEventMouseMoved ||
        CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) != getpid() ||
        CGEventGetIntegerValueField(event, kCGEventSourceUserData) != tag) return event;
    atomic_store(&entered, Now());
    atomic_store(&atEntry, At(Cursor(), destination));
    if (context) {
        atomic_store(&warpStatus, CGWarpMouseCursorPosition(origin));
        atomic_store(&restored, Now());
    }
    atomic_store(&atExit, At(Cursor(), destination));
    return NULL;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 4 || !CGPreflightPostEventAccess() || !CGPreflightListenEventAccess()) return 2;
        NSString *route = @(argv[1]), *scope = @(argv[2]);
        BOOL warp = !strcmp(argv[3], "warp");
        NSDictionary *locations = @{@"hid": @(kCGHIDEventTap), @"session": @(kCGSessionEventTap),
            @"annotated": @(kCGAnnotatedSessionEventTap)};
        if ((!locations[route] && ![route isEqual:@"pid"]) ||
            (!locations[scope] && ![@[@"pid", @"psn"] containsObject:scope])) return 2;
        NSApplication.sharedApplication.activationPolicy = NSApplicationActivationPolicyAccessory;
        origin = Cursor();
        CGRect screen = CGDisplayBounds(CGMainDisplayID());
        destination = CGPointMake(CGRectGetMidX(screen), CGRectGetMidY(screen));
        if (At(origin, destination)) destination.x -= 200;
        CGEventMask mask = CGEventMaskBit(kCGEventMouseMoved);
        CFMachPortRef tap = NULL;
        void *context = warp ? &origin : NULL;
        if ([scope isEqual:@"pid"]) {
            tap = CGEventTapCreateForPid(getpid(), kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                                         mask, Observe, context);
        } else if ([scope isEqual:@"psn"]) {
            ProcessSerialNumber psn;
            if (GetProcessForPID(getpid(), &psn) == noErr)
                tap = CGEventTapCreateForPSN(&psn, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                                            mask, Observe, context);
        } else {
            tap = CGEventTapCreate([locations[scope] intValue], kCGHeadInsertEventTap,
                                   kCGEventTapOptionDefault, mask, Observe, context);
        }
        if (!tap) {
            printf("%s/%s tap-create-failed\n", argv[1], argv[2]);
            return 3;
        }
        CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
        if (!source) return 3;
        CFRunLoopAddSource(CFRunLoopGetMain(), source, kCFRunLoopDefaultMode);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
            CGEventRef event = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, destination, kCGMouseButtonLeft);
            CGEventSetIntegerValueField(event, kCGEventSourceUserData, tag);
            uint64_t start = Now();
            if ([route isEqual:@"pid"]) CGEventPostToPid(getpid(), event);
            else CGEventPost([locations[route] intValue], event);
            uint64_t returned = Now();
            CGPoint atReturn = Cursor();
            uint64_t first = At(atReturn, destination) ? returned : 0, back = 0;
            while (Now() - start < 100 * NSEC_PER_MSEC) {
                CGPoint current = Cursor();
                if (!first && At(current, destination)) first = Now();
                if (first && At(current, origin)) { back = Now(); break; }
                usleep(250);
            }
            uint64_t callback = atomic_load(&entered), finish = atomic_load(&restored);
            printf("%s/%s %s post_us=%llu at_return=%d callback_us=%lld at_entry=%d at_exit=%d "
                   "warp_us=%lld warp_status=%d observed_displacement_us=%lld\n", argv[1], argv[2], argv[3],
                   (unsigned long long)((returned - start) / 1000), At(atReturn, destination),
                   callback ? (long long)((callback - start) / 1000) : -1, (int)atomic_load(&atEntry),
                   (int)atomic_load(&atExit), finish ? (long long)((finish - start) / 1000) : -1,
                   atomic_load(&warpStatus), first ? (back ? (long long)((back - first) / 1000) : 100000LL) : -1LL);
            CGWarpMouseCursorPosition(origin);
            CFRelease(event);
            dispatch_async(dispatch_get_main_queue(), ^{ CFRunLoopStop(CFRunLoopGetMain()); });
        });
        CFRunLoopRun();
        CFRelease(source);
        CFRelease(tap);
    }
}
