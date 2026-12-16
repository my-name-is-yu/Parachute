#define main checkpointClientMain
#include "../proxy-window/Client.m"
#undef main
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

static CGRect Frame(id element) {
    id position = Read(element, @"AXPosition"), size = Read(element, @"AXSize");
    CGPoint p;
    CGSize s;
    if (!position || !size ||
        !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &p) ||
        !AXValueGetValue((__bridge AXValueRef)size, kAXValueCGSizeType, &s)) return CGRectNull;
    return (CGRect){p, s};
}

static NSArray *Colors(CGImageRef image, CGRect area) {
    CGImageRef crop = CGImageCreateWithImageInRect(image, area);
    if (!crop) return @[];
    size_t w = CGImageGetWidth(crop), h = CGImageGetHeight(crop);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(rgb);
    if (!context) { CGImageRelease(crop); return @[]; }
    CGContextDrawImage(context, CGRectMake(0, 0, w, h), crop);
    uint8_t *bytes = CGBitmapContextGetData(context);
    NSUInteger red = 0, blue = 0, dark = 0;
    for (size_t i = 0; i < w * h * 4; i += 4) {
        red += bytes[i] > 180 && bytes[i + 1] < 80 && bytes[i + 2] < 80;
        blue += bytes[i + 2] > 180 && bytes[i] < 80 && bytes[i + 1] < 80;
        dark += bytes[i] < 80 && bytes[i + 1] < 80 && bytes[i + 2] < 80;
    }
    CGContextRelease(context);
    CGImageRelease(crop);
    return @[@(red), @(blue), @(dark)];
}

static BOOL TitleMatches(NSString *actual, NSString *title) {
    return [actual isEqual:title] || [actual hasPrefix:[title stringByAppendingString:@" - "]];
}

static void Output(NSDictionary *row) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
    printf("%s\n", [[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] UTF8String]);
    fflush(stdout);
}

static BOOL AwaitTextAttribute(id node, NSString *attribute, id expected) {
    for (NSUInteger n = 0; n < 30; n++) {
        if ([Read(node, attribute) isEqual:expected]) return YES;
        [NSThread sleepForTimeInterval:0.05];
    }
    Output(@{@"stage": @"AX text readback timed out", @"attribute": attribute});
    return NO;
}

static int ProbeText(pid_t pid, NSString *title, NSString *method) {
    if (!AXIsProcessTrusted()) return 2;
    id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
    id window = nil;
    for (id candidate in Read(app, @"AXWindows")) {
        if (![Read(candidate, @"AXTitle") isEqual:title]) continue;
        if (window) return 4;
        window = candidate;
    }
    CGRect frame = Frame(window);
    NSMutableArray *pending = [NSMutableArray array];
    for (id child in Read(window, @"AXChildren")) {
        if ([Read(child, @"AXRole") isEqual:@"AXGroup"]) [pending addObject:child];
    }
    id node = nil;
    NSUInteger fields = 0;
    NSMutableArray *roles = [NSMutableArray array];
    BOOL unexpected = NO;
    for (NSUInteger n = 0; pending.count && n < 128; n++) {
        id item = pending.lastObject;
        [pending removeLastObject];
        NSString *role = Read(item, @"AXRole") ?: @"";
        [roles addObject:role];
        if ([@[@"AXTextField", @"AXTextArea"] containsObject:role]) {
            CGRect bounds = Frame(item);
            if (!CGRectIsNull(bounds) && !CGRectIsEmpty(bounds) && CGRectContainsRect(frame, bounds)) {
                fields++;
                CGRect previous = Frame(node);
                if (!node || CGRectGetMinX(bounds) < CGRectGetMinX(previous) ||
                    (CGRectGetMinX(bounds) == CGRectGetMinX(previous) && CGRectGetMinY(bounds) < CGRectGetMinY(previous)))
                    node = item;
            }
        } else if (![role isEqual:@"AXGroup"]) unexpected = YES;
        for (id child in Read(item, @"AXChildren")) [pending addObject:child];
    }
    Output(@{@"stage": @"AX text discovery", @"windowFound": @(window != nil), @"fields": @(fields), @"roles": roles});
    if (unexpected) return 4;
    if ([method isEqual:@"absent"]) return window && !node && !pending.count ? 0 : 4;
    if (!node || pending.count) return 4;
    NSArray *names = @[@"AXFocused", @"AXValue", @"AXSelectedText", @"AXSelectedTextRange"];
    for (NSString *name in names) {
        Boolean settable = false;
        AXError status = AXUIElementIsAttributeSettable((__bridge AXUIElementRef)node, (__bridge CFStringRef)name, &settable);
        Output(@{@"attribute": name, @"status": @(status), @"settable": @(settable), @"fields": @(fields)});
        if (status || !settable) return 5;
    }
    if ([method isEqual:@"value"]) {
        if (Write(node, @"AXFocused", @YES) || ![Read(node, @"AXFocused") isEqual:@YES]) return 5;
        return Write(node, @"AXValue", @"172") || !AwaitTextAttribute(node, @"AXValue", @"172");
    }
    if (![method isEqual:@"selected"] || ![Read(node, @"AXValue") isEqual:@"172"]) return 5;
    CFRange selection = CFRangeMake(1, 1);
    id range = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &selection));
    if (Write(node, @"AXSelectedTextRange", range) || !AwaitTextAttribute(node, @"AXSelectedText", @"7")) return 6;
    return Write(node, @"AXSelectedText", @"8") || !AwaitTextAttribute(node, @"AXValue", @"182");
}

static NSArray *PixelButton(CGImageRef image, NSUInteger stage, uint64_t *digest) {
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(rgb);
    if (!ctx) return @[];
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    const uint8_t *bytes = CGBitmapContextGetData(ctx);
    const uint8_t colors[][3] = {{224, 24, 166}, {24, 190, 76}, {24, 122, 232}, {245, 142, 27},
        {104, 39, 184}, {24, 174, 178}, {184, 50, 64}, {117, 142, 21}};
    size_t n = 0, xs = 0, ys = 0, minX = w, minY = h, maxX = 0, maxY = 0;
    uint64_t hash = 14695981039346656037ULL;
    for (size_t y = 0; y < h; ++y) for (size_t x = 0; x < w; ++x) {
        const uint8_t *p = bytes + 4 * (y * w + x);
        if (digest && !(x % 8) && !(y % 8))
            for (size_t c = 0; c < 3; c++) hash = (hash ^ p[c]) * 1099511628211ULL;
        if (abs(p[0] - colors[stage][0]) > 22 || abs(p[1] - colors[stage][1]) > 22 ||
            abs(p[2] - colors[stage][2]) > 22) continue;
        ++n; xs += x; ys += y;
        minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y);
    }
    CGContextRelease(ctx);
    if (digest) *digest = hash;
    if (n < 350 || n < (maxX - minX + 1) * (maxY - minY + 1) / 2) return @[];
    return @[@((double)xs / n / w), @((double)ys / n / h), @(n)];
}

static pid_t FrontPID(void) {
    return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier;
}

static NSNumber *DockLists(NSString *name) {
    NSRunningApplication *dock = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.dock"].firstObject;
    if (!dock) return nil;
    id app = CFBridgingRelease(AXUIElementCreateApplication(dock.processIdentifier));
    if (!Read(app, @"AXChildren")) return nil;
    return @(Find(app, @"AXDockItem", name) != nil);
}

static int64_t const InterceptTag = 0x50415249;
typedef struct { pid_t pid; CGWindowID window; } TapTarget;

static CGEventTapLocation TapLocation(NSString *route) {
    return [route hasSuffix:@"hid"] ? kCGHIDEventTap : kCGSessionEventTap;
}

static CGEventRef InterceptInput(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        Output(@{@"stage": @"intercept-disabled", @"type": @(type)});
        return event;
    }
    int64_t sender = CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID);
    if (sender != getpid() || CGEventGetIntegerValueField(event, kCGEventSourceUserData) != InterceptTag)
        return event;
    TapTarget target = *(TapTarget *)context;
    if (type != kCGEventMouseMoved) {
        CGEventRef copy = CGEventCreateCopy(event);
        if (!copy) return NULL;
        if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp) {
            CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointer, target.window);
            CGEventSetIntegerValueField(copy, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, target.window);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            CGEventPostToPid(target.pid, copy);
            CFRelease(copy);
        });
    }
    Output(@{@"stage": @"intercepted", @"type": @(type), @"sender": @(sender),
             @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
    return NULL;
}

static void PixelPost(NSString *route, pid_t pid, CGEventRef event) {
    if ([route isEqual:@"pid"]) CGEventPostToPid(pid, event);
    else if ([route hasPrefix:@"intercept-"]) {
        CGEventSetIntegerValueField(event, kCGEventSourceUserData, InterceptTag);
        CGEventPost(TapLocation(route), event);
    } else CGEventPost([route hasSuffix:@"hid"] ? kCGHIDEventTap : kCGSessionEventTap, event);
}

static void PixelKey(NSString *route, pid_t pid, CGKeyCode code, CGEventFlags flags) {
    for (BOOL down = YES;; down = NO) {
        CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, down);
        if (!event) exit(8);
        CGEventSetFlags(event, flags);
        PixelPost(route, pid, event);
        CFRelease(event);
        if (!down) break;
    }
    usleep(160000);
}

static void PixelStep(SCContentFilter *filter, SCStreamConfiguration *config, CGRect frame, pid_t pid,
                      NSString *route, pid_t front, NSUInteger stage, NSUInteger retry,
                      CGPoint previous, uint64_t posted, SCContentFilter *display, BOOL metrics,
                      SCContentFilter *target, CGWindowID targetID, uint64_t priorFrame, NSInteger typingStep) {
    uint64_t requested = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (targetID) dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        typedef CGImageRef (*WindowCapture)(CGRect, CGWindowListOption, CGWindowID, CGWindowImageOption);
        WindowCapture capture = (WindowCapture)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
        CGImageRef image = capture ? capture(CGRectNull, kCGWindowListOptionIncludingWindow, targetID,
                                             kCGWindowImageBoundsIgnoreFraming) : NULL;
        uint64_t hash = 0;
        NSArray *match = image ? PixelButton(image, stage, &hash) : @[];
        Output(@{@"stage": @"target-cgwindow", @"step": @(stage), @"requested": @(requested),
                 @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"available": @(image != NULL),
                 @"expectedPixels": @(match.count != 0), @"hash": @(hash)});
        if (image) CGImageRelease(image);
    });
    if (target) [SCScreenshotManager captureImageWithFilter:target configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
            uint64_t hash = 0;
            NSArray *match = image ? PixelButton(image, stage, &hash) : @[];
            Output(@{@"stage": @"target-screenshot", @"step": @(stage), @"requested": @(requested),
                     @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"error": @(error.code),
                     @"expectedPixels": @(match.count != 0), @"hash": @(hash)});
        }];
    if (display) [SCScreenshotManager captureImageWithFilter:display configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
            NSArray *match = image ? PixelButton(image, stage, NULL) : @[];
            Output(@{@"stage": @"display-screenshot", @"step": @(stage), @"requested": @(requested),
                     @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"error": @(error.code),
                     @"expectedPixels": @(match.count != 0)});
        }];
    [SCScreenshotManager captureImageWithFilter:filter configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
        if (!image) { Output(@{@"stage": @"pixel screenshot", @"error": @(error.code)}); exit(6); }
        uint64_t hash = 0;
        NSArray *hit = PixelButton(image, stage, metrics ? &hash : NULL);
        CGPoint point = hit.count ? CGPointMake(frame.origin.x + frame.size.width * [hit[0] doubleValue],
                                                frame.origin.y + frame.size.height * [hit[1] doubleValue]) : CGPointZero;
        if (metrics) Output(@{@"stage": @"window-screenshot", @"step": @(stage), @"requested": @(requested),
                             @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"expectedPixels": @(hit.count != 0),
                             @"hash": @(hash)});
        BOOL expected = hit.count && (!stage || hypot(point.x - previous.x, point.y - previous.y) >= 40);
        if (!expected || (target && hash != priorFrame)) {
            if (!retry) { Output(@{@"stage": @"pixel timeout", @"step": @(stage)}); exit(7); }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 75 * NSEC_PER_MSEC),
                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                PixelStep(filter, config, frame, pid, route, front, stage, retry - 1, previous, posted, display,
                          metrics, target, targetID, expected ? hash : 0, typingStep);
            });
            return;
        }
        uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        Output(@{@"stage": @"pixel", @"step": @(stage), @"point": @[@(point.x), @(point.y)],
                 @"pixels": hit[2], @"t": @(t), @"posted": @(posted)});
        BOOL practical = typingStep == -4;
        if (stage == (practical ? 7 : 3)) exit(0);
        if (FrontPID() != front) { Output(@{@"stage": @"front changed"}); exit(8); }
        const char *warpGate = getenv("PARACHUTE_WARP_HUMAN_GATE");
        if (warpGate && [route hasPrefix:@"warp-"]) {
            NSString *marker = [@(warpGate) stringByAppendingPathComponent:
                [NSString stringWithFormat:@"click-%lu", (unsigned long)stage + 1]];
            Output(@{@"stage": @"await-human-move", @"step": @(stage + 1)});
            uint64_t deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 25 * NSEC_PER_SEC;
            while (![[NSFileManager defaultManager] fileExistsAtPath:marker]) {
                if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) >= deadline) exit(10);
                usleep(25000);
            }
            CGEventRef before = CGEventCreate(NULL);
            if (!before || FrontPID() != front) exit(8);
            CGPoint cursor = CGEventGetLocation(before);
            CFRelease(before);
            Output(@{@"stage": @"human-before-click", @"step": @(stage + 1),
                     @"x": @(cursor.x), @"y": @(cursor.y)});
        }
        uint64_t mouseUp = 0;
        BOOL restore = [route hasPrefix:@"session-restore"];
        if ([route hasPrefix:@"intercept-"] || [route hasPrefix:@"warp-"]) {
            CGEventRef moved = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, point, kCGMouseButtonLeft);
            if (!moved) exit(8);
            uint64_t moveAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            PixelPost(route, pid, moved);
            CFRelease(moved);
            BOOL warp = [route hasPrefix:@"warp-"];
            uint64_t displaced = 0, back = 0;
            CGPoint cursor = CGPointZero;
            if (!warp) usleep(35000);
            do {
                CGEventRef observed = CGEventCreate(NULL);
                if (!observed) exit(8);
                cursor = CGEventGetLocation(observed);
                CFRelease(observed);
                uint64_t at = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                if (hypot(cursor.x - point.x, cursor.y - point.y) < 2) {
                    if (!displaced) displaced = at;
                } else if (displaced && !back) back = at;
                if (warp) usleep(250);
            } while (warp && clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - moveAt < 35 * NSEC_PER_MSEC);
            if (warp)
                Output(@{@"stage": @"after-warp-move", @"step": @(stage), @"x": @(cursor.x), @"y": @(cursor.y),
                         @"posted": @(moveAt), @"firstDisplaced": @(displaced), @"firstBack": @(back),
                         @"atDestination": @(hypot(cursor.x - point.x, cursor.y - point.y) < 2)});
            else Output(@{@"stage": @"after-intercept-move", @"step": @(stage), @"x": @(cursor.x), @"y": @(cursor.y)});
        }
        CGEventRef before = restore ? CGEventCreate(NULL) : NULL;
        BOOL canRestore = before != NULL;
        CGPoint initial = before ? CGEventGetLocation(before) : CGPointZero;
        if (before) CFRelease(before);
        for (int i = 0; i < 2; ++i) {
            CGEventRef event = CGEventCreateMouseEvent(NULL, i ? kCGEventLeftMouseUp : kCGEventLeftMouseDown,
                                                       point, kCGMouseButtonLeft);
            if (!event) exit(8);
            if (stage == 2 && (typingStep == -3 || practical)) CGEventSetFlags(event, kCGEventFlagMaskCommand);
            CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
            if (i) mouseUp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            PixelPost(route, pid, event);
            CFRelease(event);
            if (!i) usleep(30000);
        }
        if (canRestore) {
            if ([route isEqual:@"session-restore-delayed"]) usleep(100000);
            CGEventRef current = CGEventCreate(NULL);
            CGPoint cursor = current ? CGEventGetLocation(current) : CGPointZero;
            BOOL atClick = current && hypot(cursor.x - point.x, cursor.y - point.y) < 2;
            if (current) CFRelease(current);
            CGError restored = atClick ? CGWarpMouseCursorPosition(initial) : kCGErrorCannotComplete;
            Output(@{@"stage": @"cursor-restore", @"step": @(stage), @"called": @(atClick),
                     @"status": @(restored), @"mouseUp": @(mouseUp), @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
        }
        if (practical && (stage == 0 || stage == 3 || stage == 4 || stage == 6)) {
            usleep(150000);
            if (FrontPID() != front) exit(8);
            if (stage == 4) {
                PixelKey(route, pid, kVK_Tab, 0);
                PixelKey(route, pid, kVK_ANSI_T, 0);
            } else {
                PixelKey(route, pid, stage == 6 ? kVK_Return : kVK_ANSI_7, 0);
            }
        } else if (typingStep == -2) {
            usleep(180000);
            if (FrontPID() != front) exit(8);
            if (stage == 0) {
                PixelKey(route, pid, kVK_ANSI_A, kCGEventFlagMaskCommand);
                PixelKey(route, pid, kVK_ANSI_C, kCGEventFlagMaskCommand);
                PixelKey(route, pid, kVK_ANSI_7, 0);
                PixelKey(route, pid, kVK_ANSI_V, kCGEventFlagMaskCommand);
                PixelKey(route, pid, kVK_ANSI_Z, kCGEventFlagMaskCommand);
                PixelKey(route, pid, kVK_Return, 0);
            } else if (stage == 1) {
                PixelKey(route, pid, kVK_Tab, 0);
                PixelKey(route, pid, kVK_ANSI_T, 0);
            } else {
                PixelKey(route, pid, kVK_Return, 0);
                PixelKey(route, pid, kVK_Escape, 0);
            }
        } else if ((NSInteger)stage == typingStep || (typingStep == -3 && !stage)) {
            usleep(75000);
            if (FrontPID() != front) exit(8);
            for (NSUInteger k = 0; k < 2; k++) {
                for (BOOL down = YES;; down = NO) {
                    CGEventRef event = CGEventCreateKeyboardEvent(NULL, k ? kVK_ANSI_7 : kVK_ANSI_A, down);
                    if (!event) exit(8);
                    CGEventSetFlags(event, k ? 0 : kCGEventFlagMaskCommand);
                    PixelPost(route, pid, event);
                    CFRelease(event);
                    if (!down) break;
                }
                usleep(100000);
            }
        }
        PixelStep(filter, config, frame, pid, route, front, stage + 1, 18, point, mouseUp, display, metrics, target,
                  targetID, 0, typingStep);
    }];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 5 && !strcmp(argv[1], "--ax-text"))
            return ProbeText((pid_t)atoi(argv[2]), @(argv[3]), @(argv[4]));
        if (argc < 3 || argc > 7 || !CGPreflightScreenCaptureAccess()) return 2;
        NSString *appName = @(argv[1]), *windowName = @(argv[2]);
        NSString *element = argc == 4 ? @(argv[3]) : nil;
        NSString *route = argc >= 5 ? @(argv[4]) : nil;
        BOOL metrics = route && !strcmp(argv[3], "--pixels-metrics");
        CGWindowID targetID = argc >= 6 && metrics ? (CGWindowID)strtoul(argv[5], NULL, 10) : 0;
        NSInteger typingStep = argc == 7 ? (!strcmp(argv[6], "controls") ? -2 :
            !strcmp(argv[6], "catalog-link") ? -3 : !strcmp(argv[6], "practical") ? -4 : atoi(argv[6])) : -1;
        BOOL intercept = [route hasPrefix:@"intercept-"];
        if ((argc >= 6 && !targetID) ||
            (argc == 7 && ((![route isEqual:@"pid"] && !intercept) ||
             (typingStep == -2 || typingStep == -3 || typingStep == -4 ? ![route isEqual:@"pid"] :
              typingStep < 0 || typingStep > 2)))) return 2;
        BOOL listing = argc == 3;
        if (route && ((!metrics && strcmp(argv[3], "--pixels")) ||
                      ![@[@"pid", @"hid", @"session", @"session-restore", @"session-restore-delayed",
                          @"intercept-hid", @"intercept-session", @"warp-hid", @"warp-session"] containsObject:route] ||
                      !CGPreflightPostEventAccess())) return 2;
        if (!route && !AXIsProcessTrusted()) return 2;
        NSArray *cg = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
        NSDictionary *selected = nil;
        for (NSDictionary *row in cg) {
            if ([row[@"kCGWindowOwnerName"] isEqual:appName] &&
                TitleMatches(row[@"kCGWindowName"], windowName) && [row[@"kCGWindowLayer"] isEqual:@0]) {
                if (selected) return 3;
                selected = row;
            }
        }
        if (!selected) { Output(@{@"stage": @"CGWindow name not found"}); return 3; }
        pid_t pid = [selected[@"kCGWindowOwnerPID"] intValue];
        CGWindowID wid = [selected[@"kCGWindowNumber"] unsignedIntValue];
        CGRect cgFrame;
        if (!CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)selected[@"kCGWindowBounds"], &cgFrame)) return 4;
        if (intercept) {
            if (![appName isEqual:@"Parachute Relay Research"] || ![windowName isEqual:@"Parachute Video Proxy"]) return 2;
            CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) |
                CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp) | CGEventMaskBit(kCGEventMouseMoved);
            static TapTarget target;
            target = (TapTarget){pid, wid};
            CFMachPortRef tap = CGEventTapCreate(TapLocation(route), kCGHeadInsertEventTap, kCGEventTapOptionDefault,
                                                mask, InterceptInput, &target);
            Output(@{@"stage": @"intercept-ready", @"enabled": @(tap && CGEventTapIsEnabled(tap)), @"scope": route});
            if (!tap || !CGEventTapIsEnabled(tap)) return 9;
            CFRunLoopSourceRef source = CFMachPortCreateRunLoopSource(NULL, tap, 0);
            if (!source) return 9;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
                CFRunLoopAddSource(CFRunLoopGetCurrent(), source, kCFRunLoopDefaultMode);
                CFRunLoopRun();
                CFRelease(source);
                CFRelease(tap);
            });
        }
        id app = route ? nil : CFBridgingRelease(AXUIElementCreateApplication(pid));
        id window = nil;
        for (id candidate in Read(app, @"AXWindows")) {
            if (!TitleMatches(Read(candidate, @"AXTitle"), windowName)) continue;
            if (window) return 4;
            window = candidate;
        }
        id node = Find(window, @"AXButton", element);
        CGRect nodeFrame = Frame(node);
        if (element && (!node || CGRectIsNull(nodeFrame))) {
            Output(@{@"stage": @"AX window or button not found", @"wid": @(wid)});
            return 4;
        }
        if (element && !CGRectContainsRect(cgFrame, nodeFrame)) return 4;
        AXUIElementRef hit = NULL;
        AXError hitStatus = element ? AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)app,
            CGRectGetMidX(nodeFrame), CGRectGetMidY(nodeFrame), &hit) : kAXErrorNotImplemented;
        BOOL matched = hit && CFEqual(hit, (__bridge AXUIElementRef)node);
        if (hit) CFRelease(hit);
        [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO
            completionHandler:^(SCShareableContent *content, NSError *error) {
            SCWindow *target = nil;
            for (SCWindow *entry in content.windows) {
                if (entry.windowID == wid && entry.owningApplication.processID == pid &&
                    TitleMatches(entry.title, windowName)) target = entry;
            }
            if (!target) { Output(@{@"stage": @"ScreenCaptureKit window not found", @"error": @(error.code)}); exit(5); }
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
            SCStreamConfiguration *config = [SCStreamConfiguration new];
            config.width = (size_t)cgFrame.size.width;
            config.height = (size_t)cgFrame.size.height;
            config.ignoreShadowsSingleWindow = YES;
            config.showsCursor = NO;
            if (route) {
                SCContentFilter *display = nil;
                SCContentFilter *targetFilter = nil;
                if (targetID) {
                    for (SCWindow *entry in content.windows)
                        if (entry.windowID == targetID)
                            targetFilter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:entry];
                    if (!targetFilter) {
                        Output(@{@"stage": @"target window not capturable", @"wid": @(targetID)});
                        exit(5);
                    }
                }
                if (metrics) for (SCDisplay *entry in content.displays) {
                    if (!CGRectContainsRect(entry.frame, cgFrame)) continue;
                    display = [[SCContentFilter alloc] initWithDisplay:entry excludingWindows:@[]];
                    break;
                }
                PixelStep(filter, config, cgFrame, pid, route, FrontPID(), 0, 18, CGPointZero, 0, display,
                          metrics, targetFilter, targetID, 0, typingStep);
                return;
            }
            if (listing) {
                NSRunningApplication *running = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
                Output(@{@"stage": @"listing", @"wid": @(wid), @"pid": @(pid),
                         @"workspace": @([NSWorkspace.sharedWorkspace.runningApplications containsObject:running]),
                         @"policy": @(running.activationPolicy), @"axWindow": @(window != nil),
                         @"dock": DockLists(running.localizedName ?: appName) ?: NSNull.null});
                exit(0);
            }
            CGRect area = CGRectMake(0, config.height * 0.76, config.width * 0.19, config.height * 0.24);
            CGRect button = CGRectOffset(nodeFrame, -cgFrame.origin.x, -cgFrame.origin.y);
            [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef first, NSError *firstError) {
                if (!first) { Output(@{@"stage": @"before screenshot", @"error": @(firstError.code)}); exit(6); }
                NSArray *before = Colors(first, area);
                NSArray *buttonPixels = Colors(first, button);
                uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
                AXError pressed = AXUIElementPerformAction((__bridge AXUIElementRef)node, kAXPressAction);
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC),
                               dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                    [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef next, NSError *nextError) {
                        Output(@{@"stage": @"complete", @"wid": @(wid), @"pid": @(pid), @"hit": @(matched),
                                 @"hitStatus": @(hitStatus), @"press": @(pressed), @"start": @(start),
                                 @"beforeRGB": before, @"afterRGB": next ? Colors(next, area) : @[],
                                 @"buttonRGB": buttonPixels, @"error": @(nextError.code)});
                        exit(next && pressed == kAXErrorSuccess ? 0 : 7);
                    }];
                });
            }];
        }];
        dispatch_main();
    }
}
