#define main checkpointClientMain
#include "../proxy-window/Client.m"
#undef main
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreGraphics/CoreGraphics.h>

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

static NSArray *PixelButton(CGImageRef image, NSUInteger stage) {
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(rgb);
    if (!ctx) return @[];
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
    const uint8_t *bytes = CGBitmapContextGetData(ctx);
    const uint8_t colors[][3] = {{224, 24, 166}, {24, 190, 76}, {24, 122, 232}, {245, 142, 27}};
    size_t n = 0, xs = 0, ys = 0, minX = w, minY = h, maxX = 0, maxY = 0;
    for (size_t y = 0; y < h; ++y) for (size_t x = 0; x < w; ++x) {
        const uint8_t *p = bytes + 4 * (y * w + x);
        if (abs(p[0] - colors[stage][0]) > 22 || abs(p[1] - colors[stage][1]) > 22 ||
            abs(p[2] - colors[stage][2]) > 22) continue;
        ++n; xs += x; ys += y;
        minX = MIN(minX, x); maxX = MAX(maxX, x); minY = MIN(minY, y); maxY = MAX(maxY, y);
    }
    CGContextRelease(ctx);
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

static void PixelStep(SCContentFilter *filter, SCStreamConfiguration *config, CGRect frame, pid_t pid,
                      NSString *route, pid_t front, NSUInteger stage, NSUInteger retry,
                      CGPoint previous, uint64_t posted, SCContentFilter *display, BOOL metrics) {
    uint64_t requested = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (display) [SCScreenshotManager captureImageWithFilter:display configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
            NSArray *match = image ? PixelButton(image, stage) : @[];
            Output(@{@"stage": @"display-screenshot", @"step": @(stage), @"requested": @(requested),
                     @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"error": @(error.code),
                     @"expectedPixels": @(match.count != 0)});
        }];
    [SCScreenshotManager captureImageWithFilter:filter configuration:config
        completionHandler:^(CGImageRef image, NSError *error) {
        if (!image) { Output(@{@"stage": @"pixel screenshot", @"error": @(error.code)}); exit(6); }
        NSArray *hit = PixelButton(image, stage);
        CGPoint point = hit.count ? CGPointMake(frame.origin.x + frame.size.width * [hit[0] doubleValue],
                                                frame.origin.y + frame.size.height * [hit[1] doubleValue]) : CGPointZero;
        if (metrics) Output(@{@"stage": @"window-screenshot", @"step": @(stage), @"requested": @(requested),
                             @"t": @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)), @"expectedPixels": @(hit.count != 0)});
        if (!hit.count || (stage && hypot(point.x - previous.x, point.y - previous.y) < 40)) {
            if (!retry) { Output(@{@"stage": @"pixel timeout", @"step": @(stage)}); exit(7); }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 75 * NSEC_PER_MSEC),
                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                PixelStep(filter, config, frame, pid, route, front, stage, retry - 1, previous, posted, display, metrics);
            });
            return;
        }
        uint64_t t = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        Output(@{@"stage": @"pixel", @"step": @(stage), @"point": @[@(point.x), @(point.y)],
                 @"pixels": hit[2], @"t": @(t), @"posted": @(posted)});
        if (stage == 3) exit(0);
        if (FrontPID() != front) { Output(@{@"stage": @"front changed"}); exit(8); }
        uint64_t mouseUp = 0;
        BOOL restore = [route hasPrefix:@"session-restore"];
        CGEventRef before = restore ? CGEventCreate(NULL) : NULL;
        BOOL canRestore = before != NULL;
        CGPoint initial = before ? CGEventGetLocation(before) : CGPointZero;
        if (before) CFRelease(before);
        for (int i = 0; i < 2; ++i) {
            CGEventRef event = CGEventCreateMouseEvent(NULL, i ? kCGEventLeftMouseUp : kCGEventLeftMouseDown,
                                                       point, kCGMouseButtonLeft);
            if (!event) exit(8);
            CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
            if (i) mouseUp = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
            if ([route isEqual:@"pid"]) CGEventPostToPid(pid, event);
            else CGEventPost([route isEqual:@"hid"] ? kCGHIDEventTap : kCGSessionEventTap, event);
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
        PixelStep(filter, config, frame, pid, route, front, stage + 1, 18, point, mouseUp, display, metrics);
    }];
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 5 && !strcmp(argv[1], "--ax-text"))
            return ProbeText((pid_t)atoi(argv[2]), @(argv[3]), @(argv[4]));
        if ((argc != 3 && argc != 4 && argc != 5) || !CGPreflightScreenCaptureAccess()) return 2;
        NSString *appName = @(argv[1]), *windowName = @(argv[2]);
        NSString *element = argc == 4 ? @(argv[3]) : nil;
        NSString *route = argc == 5 ? @(argv[4]) : nil;
        BOOL metrics = route && !strcmp(argv[3], "--pixels-metrics");
        BOOL listing = argc == 3;
        if (route && ((!metrics && strcmp(argv[3], "--pixels")) ||
                      ![@[@"pid", @"hid", @"session", @"session-restore", @"session-restore-delayed"] containsObject:route] ||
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
                if (metrics) for (SCDisplay *entry in content.displays) {
                    if (!CGRectContainsRect(entry.frame, cgFrame)) continue;
                    display = [[SCContentFilter alloc] initWithDisplay:entry excludingWindows:@[]];
                    break;
                }
                PixelStep(filter, config, cgFrame, pid, route, FrontPID(), 0, 18, CGPointZero, 0, display, metrics);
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
