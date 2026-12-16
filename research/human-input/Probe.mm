#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#include "PointerDelivery.h"
#include <initializer_list>
#include <poll.h>

static uint64_t Now() { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }
static NSArray *XY(CGPoint p) { return @[@(p.x), @(p.y)]; }
static CGPoint ReadPoint(NSArray *a) { return CGPointMake([a[0] doubleValue], [a[1] doubleValue]); }
static CGPoint Pointer() {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}
static void Log(NSString *kind, NSDictionary *fields = @{}) {
    NSMutableDictionary *row = [fields mutableCopy];
    row[@"kind"] = kind;
    row[@"ns"] = @(Now());
    NSData *data = [NSJSONSerialization dataWithJSONObject:row options:NSJSONWritingSortedKeys error:nil];
    puts([[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding].UTF8String);
    fflush(stdout);
}
static void Pump(double seconds) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
    while (end.timeIntervalSinceNow > 0) {
        NSEvent *e = [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:end inMode:NSDefaultRunLoopMode dequeue:YES];
        if (e) [NSApp sendEvent:e];
    }
}
static NSDictionary *ChromeWindow(pid_t pid) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    for (NSDictionary *row in rows) {
        if ([row[(__bridge NSString *)kCGWindowOwnerPID] intValue] != pid ||
            [row[(__bridge NSString *)kCGWindowLayer] intValue] != 0) continue;
        CGRect box;
        if (CGRectMakeWithDictionaryRepresentation(
                (__bridge CFDictionaryRef)row[(__bridge NSString *)kCGWindowBounds], &box) && box.size.width >= 600)
            return row;
    }
    return nil;
}
static CGRect Bounds(NSDictionary *row) {
    CGRect result = CGRectNull;
    if (row) CGRectMakeWithDictionaryRepresentation(
        (__bridge CFDictionaryRef)row[(__bridge NSString *)kCGWindowBounds], &result);
    return result;
}
static CGWindowID WID(NSDictionary *row) { return [row[(__bridge NSString *)kCGWindowNumber] unsignedIntValue]; }
static pid_t Front() { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier; }
static NSString *const ChromeBundle = @"com.google.Chrome";
static BOOL IsChrome(pid_t pid, BOOL snapshot) {
    return [[[NSRunningApplication runningApplicationWithProcessIdentifier:pid] bundleIdentifier]
        isEqual:snapshot ? @"org.chromium.Chromium" : ChromeBundle];
}

@interface Overlay : NSPanel
@end
@implementation Overlay
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)canBecomeMainWindow { return NO; }
@end

@interface Counter : NSView
@property NSInteger count;
@property BOOL held;
@property NSTextField *label;
@end
@implementation Counter
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event { self.held = YES; Log(@"ai-down", @{@"local":XY(event.locationInWindow)}); }
- (void)mouseDragged:(NSEvent *)event {
    if (self.held) Log(@"ai-drag", @{@"local":XY(event.locationInWindow), @"system":XY(Pointer()),
        @"globalButtons":@(NSEvent.pressedMouseButtons)});
}
- (void)mouseUp:(NSEvent *)event {
    if (!self.held) return;
    self.held = NO;
    self.label.stringValue = [NSString stringWithFormat:@"AI clicks: %ld", ++self.count];
    Log(@"ai-click", @{@"count":@(self.count), @"local":XY(event.locationInWindow), @"system":XY(Pointer())});
}
@end

@interface MarkerStream : NSObject <SCStreamOutput>
@property CGPoint marker;
@property CGSize dimensions;
@property BOOL baseline;
@property BOOL changed;
@property SCStream *stream;
@end
@implementation MarkerStream
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (self.changed) return;
    CVPixelBufferRef pixel = CMSampleBufferGetImageBuffer(sample);
    if (!pixel || CVPixelBufferLockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    size_t width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel);
    size_t x = self.marker.x * width / self.dimensions.width, y = self.marker.y * height / self.dimensions.height;
    const uint8_t *bytes = (const uint8_t *)CVPixelBufferGetBaseAddress(pixel);
    if (bytes && x < width && y < height) {
        const uint8_t *color = bytes + y * CVPixelBufferGetBytesPerRow(pixel) + 4*x;
        if (!self.baseline && color[0] > 190 && color[2] < 90) {
            self.baseline = YES;
            Log(@"frame-baseline");
        }
        if (self.baseline && color[0] > 100 && color[2] > 190 && color[1] < 100) {
            self.changed = YES;
            Log(@"frame-changed");
        }
    }
    CVPixelBufferUnlockBaseAddress(pixel, kCVPixelBufferLock_ReadOnly);
}
@end

static MarkerStream *Capture(CGWindowID wid, CGPoint marker, CGSize dimensions) {
    MarkerStream *output = [MarkerStream new];
    output.marker = marker;
    output.dimensions = dimensions;
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) { Log(@"capture-error", @{@"error":error.localizedDescription}); return; }
                for (SCWindow *window in content.windows) {
                    if (window.windowID != wid) continue;
                    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:window];
                    SCStreamConfiguration *config = [SCStreamConfiguration new];
                    config.width = dimensions.width;
                    config.height = dimensions.height;
                    config.minimumFrameInterval = CMTimeMake(1, 60);
                    config.pixelFormat = kCVPixelFormatType_32BGRA;
                    config.showsCursor = NO;
                    config.ignoreShadowsSingleWindow = YES;
                    config.queueDepth = 3;
                    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:nil];
                    NSError *addError = nil;
                    if (![stream addStreamOutput:output type:SCStreamOutputTypeScreen
                        sampleHandlerQueue:dispatch_get_main_queue() error:&addError]) {
                        Log(@"capture-error", @{@"error":addError.localizedDescription ?: @"add output"});
                        return;
                    }
                    output.stream = stream;
                    [stream startCaptureWithCompletionHandler:^(NSError *startError) {
                        if (startError) Log(@"capture-error", @{@"error":startError.localizedDescription});
                    }];
                    return;
                }
                Log(@"capture-error", @{@"error":@"Chrome window absent from capture inventory"});
            });
        }];
    return output;
}

static void Snapshot(CGDirectDisplayID displayID, CGRect crop, NSString *path) {
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            if (error) { Log(@"snapshot-error", @{@"error":error.localizedDescription}); return; }
            for (SCDisplay *display in content.displays) {
                if (display.displayID != displayID) continue;
                SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
                SCStreamConfiguration *config = [SCStreamConfiguration new];
                config.sourceRect = crop;
                config.width = crop.size.width;
                config.height = crop.size.height;
                config.showsCursor = YES;
                [SCScreenshotManager captureImageWithFilter:filter configuration:config
                    completionHandler:^(CGImageRef image, NSError *captureError) {
                        if (!image || captureError) {
                            Log(@"snapshot-error", @{@"error":captureError.localizedDescription ?: @"No image"});
                            return;
                        }
                        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
                        BOOL saved = [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}]
                            writeToFile:path atomically:YES];
                        Log(@"snapshot", @{@"saved":@(saved), @"crop":@[@(crop.origin.x),@(crop.origin.y),
                            @(crop.size.width),@(crop.size.height)]});
                    }];
                return;
            }
            Log(@"snapshot-error", @{@"error":@"Display absent from capture inventory"});
        }];
}

static const int64_t humanTag = 0x50414855;
static CGPoint rewritePoint;
static BOOL tapDisabled;
static CGEventRef Rewrite(CGEventTapProxy proxy, CGEventType type, CGEventRef e, void *context) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) tapDisabled = YES;
    if (CGEventGetIntegerValueField(e, kCGEventSourceUserData) == humanTag) CGEventSetLocation(e, rewritePoint);
    return e;
}

static void Send(NSString *route, const Route &sky, CGEventSourceRef source, pid_t pid, CGWindowID wid,
                 CGRect bounds, CGEventType type, CGPoint point, CGPoint previous, CGPoint raw, int64_t group) {
    BOOL hidRewrite = [route isEqual:@"rewrite"];
    CGEventRef event = CGEventCreateMouseEvent(source, type, hidRewrite ? raw : point, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, type == kCGEventMouseMoved ? 0 : 1);
    CGEventSetIntegerValueField(event, kCGMouseEventDeltaX, llround(point.x - previous.x));
    CGEventSetIntegerValueField(event, kCGMouseEventDeltaY, llround(point.y - previous.y));
    CGEventSetDoubleValueField(event, kCGMouseEventPressure, type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged ? 1 : 0);
    if ([route isEqual:@"native"] || hidRewrite) {
        if (hidRewrite) {
            rewritePoint = point;
            CGEventSetIntegerValueField(event, kCGEventSourceUserData, humanTag);
        }
        CGEventPost(kCGHIDEventTap, event);
    } else {
        int status = PostTargeted(route, sky, event, pid, wid,
            CGPointMake(point.x - bounds.origin.x, point.y - bounds.origin.y), group);
        if (status) Log(@"post-error", @{@"route":route, @"status":@(status), @"type":@(type)});
    }
    CFRelease(event);
}

static int Run(NSDictionary *config) {
    if (!CGPreflightListenEventAccess() || !CGPreflightPostEventAccess()) return 2;
    NSString *mode = config[@"mode"];
    pid_t pid = [config[@"pid"] intValue];
    CGDirectDisplayID did = [config[@"display"] unsignedIntValue];
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyAccessory;
    [app finishLaunching];
    if ([mode isEqual:@"recover-shim"]) {
        CGRect main = CGDisplayBounds(CGMainDisplayID()), virtualBox = CGDisplayBounds(did);
        CGPoint initial = ReadPoint(config[@"initial"]), ai = ReadPoint(config[@"ai"]), current = Pointer();
        if (!CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did) ||
            !CGRectContainsPoint(main, initial) || !CGRectContainsPoint(virtualBox, ai) ||
            !CGRectContainsPoint(virtualBox, current) || fabs(ai.x-current.x) > 65 || fabs(ai.y-current.y) > 25) return 3;
        BOOL held = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
        if (held) {
            NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
            for (NSDictionary *window in windows)
                if ([window[(__bridge NSString *)kCGWindowLayer] intValue] == 0 && CGRectContainsPoint(Bounds(window), current)) return 3;
            CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventLeftMouseUp, current, kCGMouseButtonLeft);
            if (!up) return 4;
            CGEventPost(kCGHIDEventTap, up);
            CFRelease(up);
            Pump(.12);
        }
        CGError restored = CGWarpMouseCursorPosition(initial);
        BOOL cleared = !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
        Log(@"shim-recovery", @{@"wasHeld":@(held), @"cleared":@(cleared), @"restoreStatus":@(restored),
            @"actual":XY(Pointer()), @"expected":XY(initial)});
        return cleared && restored == kCGErrorSuccess ? 0 : 5;
    }
    for (int i = 0; i < 30 && Front() != pid; ++i) Pump(0.1);
    NSDictionary *row = ChromeWindow(pid);
    CGRect box = Bounds(row), main = CGDisplayBounds(CGMainDisplayID()), virtualBox = CGDisplayBounds(did);
    CGWindowID wid = WID(row);
    if (!IsChrome(pid, [config[@"chromiumSnapshot"] boolValue]) || !wid || !CGRectContainsRect(main, box) || Front() != pid ||
        !CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did)) return 3;
    NSDictionary *page = config[@"page"];
    CGPoint viewport = ReadPoint(page[@"viewport"]), outer = ReadPoint(page[@"outer"]);
    if (fabs(box.size.width - outer.x) > 2 || fabs(box.size.height - outer.y) > 2 ||
        outer.y - viewport.y < 0 || outer.y - viewport.y > 100) {
        Log(@"bad-viewport", @{@"window":@[@(box.size.width),@(box.size.height)], @"page":page});
        return 3;
    }
    CGPoint origin = CGPointMake(box.origin.x + (outer.x - viewport.x) / 2, box.origin.y + outer.y - viewport.y);
    CGPoint (^global)(NSArray *) = ^CGPoint(NSArray *p) {
        CGPoint q = ReadPoint(p);
        return CGPointMake(origin.x + q.x, origin.y + q.y);
    };
    CGPoint recovery = global(page[@"recovery"]), start = global(page[@"start"]), end = global(page[@"end"]);
    if (!CGRectContainsPoint(box, recovery) || !CGRectContainsPoint(box, start) || !CGRectContainsPoint(box, end)) return 3;
    Route sky;
    if (([mode hasPrefix:@"sky"] || [mode hasPrefix:@"alternative"]) && !sky.available()) return 4;
    CGEventSourceRef source = CGEventSourceCreate([mode isEqual:@"hold"] || [mode isEqual:@"recover"]
        ? kCGEventSourceStateHIDSystemState : kCGEventSourceStatePrivate);
    if (!source) return 4;
    CGPoint initial = Pointer();
    int64_t group = Now();
    if ([mode isEqual:@"recover"]) {
        BOOL ownedVirtualPoint = [config[@"ai"] isKindOfClass:NSArray.class] &&
            CGRectContainsPoint(virtualBox, initial) &&
            fabs(initial.x - ReadPoint(config[@"ai"]).x) <= 65 && fabs(initial.y - ReadPoint(config[@"ai"]).y) <= 25;
        if (![config[@"window"] isEqual:@(wid)] || (!CGRectContainsPoint(box, initial) && !ownedVirtualPoint)) return 3;
        if (ownedVirtualPoint) {
            NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
            for (NSDictionary *item in rows) {
                if ([item[(__bridge NSString *)kCGWindowLayer] intValue] == 0 && CGRectContainsPoint(Bounds(item), initial))
                    return 3;
            }
        }
        BOOL wasHeld = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
        if (wasHeld) {
            Send(@"native", sky, source, pid, wid, box, kCGEventLeftMouseUp, initial, initial, initial, group);
            Pump(0.12);
        }
        BOOL cleared = !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
        if (cleared && Front() == pid) {
            for (CGEventType t : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
                Send(@"native", sky, source, pid, wid, box, t, recovery, recovery, recovery, group);
                Pump(0.12);
            }
        }
        CGPoint restore = ReadPoint(config[@"initial"]);
        CGError restored = CGRectContainsPoint(main, restore) ? CGWarpMouseCursorPosition(restore) : kCGErrorIllegalArgument;
        Log(@"recovery", @{@"wasHeld":@(wasHeld), @"cleared":@(cleared),
            @"afterClickReleased":@(!CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
            @"restoreStatus":@(restored), @"actual":XY(Pointer()), @"expected":XY(restore)});
        CFRelease(source);
        return cleared && restored == kCGErrorSuccess ? 0 : 5;
    }
    if (NSEvent.pressedMouseButtons || !CGRectContainsPoint(main, initial)) return 3;
    NSScreen *virtualScreen = nil;
    for (int i = 0; i < 15 && !virtualScreen; ++i) {
        for (NSScreen *screen in NSScreen.screens)
            if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == did) virtualScreen = screen;
        if (!virtualScreen) Pump(0.05);
    }
    if (!virtualScreen) return 3;
    CGRect vf = virtualScreen.frame;
    CGRect frame = CGRectMake(CGRectGetMidX(vf)-120, CGRectGetMidY(vf)-80, 240,160);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.level = NSFloatingWindowLevel;
    [panel setFrame:frame display:NO];
    Counter *counter = [[Counter alloc] initWithFrame:CGRectMake(0,0,240,160)];
    counter.label = [NSTextField labelWithString:@"AI clicks: 0"];
    counter.label.frame = CGRectMake(18,120,170,22);
    [counter addSubview:counter.label];
    panel.contentView = counter;
    [panel orderFrontRegardless];
    Overlay *overlay = [[Overlay alloc] initWithContentRect:CGRectMake(0,0,32,32)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    overlay.opaque = NO;
    overlay.hasShadow = NO;
    overlay.backgroundColor = NSColor.clearColor;
    overlay.ignoresMouseEvents = YES;
    overlay.level = NSStatusWindowLevel;
    NSCursor *shape = NSCursor.IBeamCursor;
    NSImageView *image = [[NSImageView alloc] initWithFrame:(CGRect){CGPointZero,shape.image.size}];
    image.image = shape.image;
    overlay.contentView = image;
    CFMachPortRef tap = NULL;
    if ([mode isEqual:@"rewrite"]) {
        CGEventMask mask = CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDown) |
            CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventLeftMouseUp);
        tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, Rewrite, NULL);
        if (!tap) return 4;
        CFRunLoopSourceRef runLoopSource = CFMachPortCreateRunLoopSource(NULL, tap, 0);
        CFRunLoopAddSource(CFRunLoopGetCurrent(), runLoopSource, kCFRunLoopCommonModes);
        CFRelease(runLoopSource);
    }
    BOOL inverse = [mode hasPrefix:@"alternative"];
    BOOL dual = [mode hasSuffix:@"-dual"];
    BOOL shim = [mode hasPrefix:@"shim-"];
    BOOL hover = [mode hasPrefix:@"shim-hover"];
    BOOL native = [mode isEqual:@"native"] || [mode isEqual:@"hold"] || inverse;
    BOOL hasAI = ![mode isEqual:@"native"] && ![mode isEqual:@"hold"];
    BOOL cdp = [mode hasPrefix:@"cdp"];
    CGPoint ai = CGPointMake(CGRectGetMidX(virtualBox), CGRectGetMidY(virtualBox));
    CGPoint marker = global(page[@"marker"]);
    MarkerStream *capture = CGPreflightScreenCaptureAccess()
        ? Capture(wid, CGPointMake(marker.x - box.origin.x, marker.y - box.origin.y), box.size) : nil;
    for (int i = 0; i < 15 && capture && !capture.baseline; i++) Pump(0.1);
    if (panel.screen != virtualScreen || !panel.visible || Front() != pid) return 3;
    CGWindowID panelID = (CGWindowID)panel.windowNumber;
    CGRect panelBounds = CGRectMake(ai.x - 120, ai.y - 80, 240, 160);
    Log(@"setup", @{@"mode":mode, @"chromeWindow":@(wid), @"initial":XY(initial),
        @"chromeOrigin":XY(origin), @"ai":XY(ai), @"panelWindow":@(panelID), @"markerCalibrated":@(capture.baseline)});
    if (!native) {
        Send(@"native", sky, source, getpid(), panelID, panelBounds, kCGEventMouseMoved, ai, ai, ai, group);
        Pump(0.13);
    }
    CGPoint last = start;
    CGPoint aiLast = ai;
    NSString *aiRoute = inverse ? @"sky" : @"native";
    BOOL aiHeld = NO;
    BOOL healthy = YES;
    BOOL held = NO;
    int seq = 0;
    for (int i = -1; i <= 9; i++) {
        NSDictionary *current = ChromeWindow(pid);
        if (Front() != pid || WID(current) != wid || !CGRectEqualToRect(box, Bounds(current)) ||
            tapDisabled || !CGDisplayIsActive(did) || !CGRectEqualToRect(virtualBox, CGDisplayBounds(did))) {
            healthy = NO;
            break;
        }
        double fraction = fmax(0, fmin(i, 8)) / 8.0;
        CGPoint p = CGPointMake(round(start.x + (end.x - start.x) * fraction), round(start.y + (end.y - start.y) * fraction));
        CGEventType type = i == -1 || hover ? kCGEventMouseMoved : i == 0 ? kCGEventLeftMouseDown :
            i == 9 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
        if (!native) {
            [overlay setContentSize:shape.image.size];
            [overlay setFrameTopLeftPoint:NSMakePoint(p.x-shape.hotSpot.x, CGRectGetMaxY(main)-p.y+shape.hotSpot.y)];
            [overlay orderFrontRegardless];
        }
        uint64_t sendNs = Now();
        CGPoint client = CGPointMake(p.x-origin.x, p.y-origin.y);
        if (cdp || shim) {
            CGPoint delivered = CGPointMake(p.x, p.y + [config[@"shimScreenYOffset"] doubleValue]);
            struct pollfd input = {STDIN_FILENO, POLLIN, 0};
            Log(cdp ? @"cdp-command" : @"shim-command", @{@"type":@(type), @"client":XY(client),
                @"point":XY(delivered), @"window":@(wid)});
            if (poll(&input, 1, 1000) != 1 || getchar() != '+') { healthy = NO; break; }
        } else {
            Send(native ? @"native" : mode, sky, source, pid, wid, box, type, p, last, ai, group);
        }
        held = type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged;
        last = p;
        Pump(0.13);
        NSRect overlayFrame = overlay.frame;
        CGPoint overlayHotspot = CGPointMake(NSMinX(overlayFrame) + shape.hotSpot.x,
            CGRectGetMaxY(main) - NSMaxY(overlayFrame) + shape.hotSpot.y);
        Log(@"human", @{@"seq":@(++seq), @"type":@(type), @"held":@(held), @"sendNs":@(sendNs), @"point":XY(p),
            @"client":XY(client), @"system":XY(Pointer()),
            @"overlay":native ? (id)NSNull.null : XY(overlayHotspot), @"front":@(Front() == pid),
            @"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft))});
        if ([mode isEqual:@"hold"] && i == 2) {
            Log(@"held-barrier", @{@"window":@(wid)});
            Pump(7);
            healthy = NO;
            break;
        }
        if ((dual || hover) && (i == -1 || i == 2 || i == 4 || i == 6 || i == 9)) {
            if (panel.screen != virtualScreen || !panel.visible || Front() != pid) { healthy = NO; break; }
            CGEventType phase = i == -1 ? kCGEventLeftMouseDown : i == 9 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
            CGPoint target = CGPointMake(ai.x + (i == 9 ? 44 : i == -1 ? 0 : i * 7), ai.y);
            Send(aiRoute, sky, source, getpid(), panelID, panelBounds, phase, target, aiLast, target, group + 100);
            aiHeld = i != 9;
            aiLast = target;
            Pump(0.13);
            Log(@"overlap", @{@"humanSeq":@(seq), @"humanHeld":@(held), @"aiCount":@(counter.count),
                @"aiHeld":@(aiHeld), @"system":XY(Pointer()), @"target":XY(target), @"front":@(Front() == pid)});
        } else if (hasAI && !dual && !hover && (i == 2 || i == 4 || i == 6)) {
            if (panel.screen != virtualScreen || !panel.visible || Front() != pid) { healthy = NO; break; }
            CGPoint target = CGPointMake(ai.x + (i-4)*22, ai.y);
            for (CGEventType t : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
                Send(aiRoute, sky, source, getpid(), panelID, panelBounds, t, target, target, target, group + i);
                Pump(0.09);
            }
            Log(@"overlap", @{@"humanSeq":@(seq), @"humanHeld":@(held), @"aiCount":@(counter.count),
                @"system":XY(Pointer()), @"target":XY(target), @"front":@(Front() == pid)});
            if (i == 4 && config[@"snapshot"]) {
                CGRect crop = CGRectMake(p.x - 120, p.y - 35, 260, 80);
                if (CGRectContainsRect(box, crop)) Snapshot(CGMainDisplayID(), crop, config[@"snapshot"]);
            }
        }
    }
    if (aiHeld && panel.screen == virtualScreen && panel.visible)
        Send(aiRoute, sky, source, getpid(), panelID, panelBounds, kCGEventLeftMouseUp, aiLast, aiLast, aiLast, group + 100);
    if (held && !cdp && !shim && Front() == pid && WID(ChromeWindow(pid)) == wid)
        Send(native ? @"native" : ([mode isEqual:@"rewrite"] ? @"native" : mode), sky,
            source, pid, wid, box, kCGEventLeftMouseUp, last, last, ai, group);
    Pump(0.35);
    Log(@"finish", @{@"healthy":@(healthy), @"aiCount":@(counter.count), @"front":@(Front() == pid),
        @"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
        @"system":XY(Pointer())});
    if (tap) { CFMachPortInvalidate(tap); CFRelease(tap); }
    [overlay orderOut:nil];
    [panel orderOut:nil];
    [capture.stream stopCaptureWithCompletionHandler:nil];
    CGError restored = CGWarpMouseCursorPosition(initial);
    Log(@"restored", @{@"status":@(restored), @"system":XY(Pointer()), @"initial":XY(initial)});
    CFRelease(source);
    return healthy ? 0 : 5;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 2;
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *config = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        return config ? Run(config) : 2;
    }
}
