#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <CoreServices/CoreServices.h>
#include "PointerDelivery.h"
#include <initializer_list>
#include <poll.h>
#include <pthread.h>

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
enum class FocusRequest { WithOptions, WindowRecords, Legacy };

static int ReassertFront(CGWindowID window, FocusRequest request = FocusRequest::WithOptions) {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY);
    if (!sky) return -1;
    auto main = reinterpret_cast<uint32_t (*)()>(dlsym(sky,"CGSMainConnectionID"));
    auto owner = reinterpret_cast<int (*)(uint32_t,uint32_t,uint32_t *)>(dlsym(sky,"SLSGetWindowOwner"));
    auto getPSN = reinterpret_cast<int (*)(uint32_t,ProcessSerialNumber *)>(dlsym(sky,"SLSGetConnectionPSN"));
    auto setFront = reinterpret_cast<int (*)(ProcessSerialNumber *,uint32_t,uint32_t)>(
        dlsym(sky,"_SLPSSetFrontProcessWithOptions"));
    uint32_t connection = 0;
    int status = main && owner && getPSN ? owner(main(),window,&connection) : -1;
    ProcessSerialNumber psn = {};
    if (!status) status = getPSN(connection,&psn);
    if (!status) {
        switch (request) {
        case FocusRequest::WithOptions:
            status = setFront ? setFront(&psn,window,0x200) : -1;
            break;
        case FocusRequest::WindowRecords: {
            auto post = reinterpret_cast<int (*)(ProcessSerialNumber *,const void *)>(dlsym(sky,"SLPSPostEventRecordTo"));
            uint8_t bytes[0xf8] = {};
            bytes[4] = sizeof(bytes);
            bytes[8] = 1;
            bytes[0x3a] = 0x10;
            memset(bytes+0x20,0xff,16);
            memcpy(bytes+0x3c,&window,sizeof(window));
            status = post ? post(&psn,bytes) : -1;
            if (!status) {
                bytes[8] = 2;
                status = post(&psn,bytes);
            }
            break;
        }
        case FocusRequest::Legacy: {
            auto front = reinterpret_cast<OSErr (*)(const ProcessSerialNumber *)>(dlsym(RTLD_DEFAULT,"SetFrontProcess"));
            status = front ? front(&psn) : -1;
            break;
        }
        }
    }
    dlclose(sky);
    return status;
}

static void FocusSample(NSString *stage, CGWindowID window, uint64_t created = 0, int status = 0) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
    NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *row in rows)
        if ([row[(__bridge NSString *)kCGWindowLayer] intValue] == 0) [order addObject:@(WID(row))];
    Log(@"phase25-focus", @{@"stageName":stage, @"front":@(Front()), @"window":@(window),
        @"order":order, @"system":XY(Pointer()), @"sessionNs":@(created), @"status":@(status)});
}
static NSString *const ChromeBundle = @"com.google.Chrome";
static BOOL IsChrome(pid_t pid, BOOL snapshot) {
    return [[[NSRunningApplication runningApplicationWithProcessIdentifier:pid] bundleIdentifier]
        isEqual:snapshot ? @"org.chromium.Chromium" : ChromeBundle];
}
static BOOL OnDisplay(NSWindow *window, CGDirectDisplayID did) {
    return [window.screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == did;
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

@interface ProxyDrag : NSObject <NSDraggingSource, NSFilePromiseProviderDelegate>
@property BOOL ended;
@property BOOL reject;
@property (copy) void (^sampleFront)(NSString *);
@property NSDragOperation operation;
@property (copy) NSString *promisePath;
@property (copy) void (^onEnd)(void);
@end
@implementation ProxyDrag
- (void)draggingSession:(NSDraggingSession *)session willBeginAtPoint:(NSPoint)point {
    if (self.sampleFront) self.sampleFront(@"will-begin");
    Log(@"proxy-drag-will-begin", @{@"pid":@(getpid()), @"point":XY(point)});
}
- (void)draggingSession:(NSDraggingSession *)session movedToPoint:(NSPoint)point {
    Log(@"proxy-drag-moved", @{@"pid":@(getpid()), @"point":XY(point)});
}
- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return self.reject ? NSDragOperationNone : NSDragOperationCopy;
}
- (void)draggingSession:(NSDraggingSession *)session endedAtPoint:(NSPoint)point operation:(NSDragOperation)operation {
    self.ended = YES;
    self.operation = operation;
    if (self.onEnd) self.onEnd();
    if (self.sampleFront) self.sampleFront(@"ended");
    Log(@"proxy-drag-ended", @{@"pid":@(getpid()), @"point":XY(point), @"operation":@(operation)});
}
- (NSString *)filePromiseProvider:(NSFilePromiseProvider *)provider fileNameForType:(NSString *)type {
    return self.promisePath.lastPathComponent;
}
- (void)filePromiseProvider:(NSFilePromiseProvider *)provider writePromiseToURL:(NSURL *)url
          completionHandler:(void (^)(NSError *))completionHandler {
    NSError *error = nil;
    BOOL copied = [NSFileManager.defaultManager copyItemAtURL:[NSURL fileURLWithPath:self.promisePath] toURL:url error:&error];
    Log(@"proxy-file-promise", @{@"copied":@(copied), @"code":@(error.code), @"path":url.path ?: @""});
    completionHandler(error);
}
@end

@interface FileDragSource : Counter
@property (copy) void (^startDrag)(NSEvent *);
@end
@implementation FileDragSource
- (void)mouseDown:(NSEvent *)event {
    if (self.startDrag) {
        void (^start)(NSEvent *) = self.startDrag;
        self.startDrag = nil;
        start(event);
    } else {
        [super mouseDown:event];
    }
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

@interface PointerFrames : NSObject <SCStreamOutput>
@property NSMutableArray<NSNumber *> *hashes;
@property SCStream *stream;
@end
@implementation PointerFrames
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, false);
    if (![attachments.firstObject[SCStreamFrameInfoStatus] isEqual:@(SCFrameStatusComplete)]) return;
    CVPixelBufferRef pixels = CMSampleBufferGetImageBuffer(sample);
    if (!pixels || CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return;
    const uint8_t *base = (const uint8_t *)CVPixelBufferGetBaseAddress(pixels);
    uint64_t hash = 14695981039346656037ULL;
    for (size_t y = 0; base && y < CVPixelBufferGetHeight(pixels); ++y)
        for (size_t x = 0; x < CVPixelBufferGetWidth(pixels) * 4; ++x)
            hash = (hash ^ base[y * CVPixelBufferGetBytesPerRow(pixels) + x]) * 1099511628211ULL;
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    if (base) [self.hashes addObject:@(hash)];
}
@end

static PointerFrames *CapturePointer(CGRect crop) {
    PointerFrames *output = [PointerFrames new];
    output.hashes = [NSMutableArray array];
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                for (SCDisplay *display in content.displays) {
                    if (display.displayID != CGMainDisplayID()) continue;
                    SCStreamConfiguration *config = [SCStreamConfiguration new];
                    config.sourceRect = crop;
                    config.width = crop.size.width;
                    config.height = crop.size.height;
                    config.showsCursor = YES;
                    config.pixelFormat = kCVPixelFormatType_32BGRA;
                    config.minimumFrameInterval = CMTimeMake(1, 60);
                    SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
                    SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:nil];
                    if (![stream addStreamOutput:output type:SCStreamOutputTypeScreen
                        sampleHandlerQueue:dispatch_get_main_queue() error:nil]) return;
                    output.stream = stream;
                    [stream startCaptureWithCompletionHandler:nil];
                    return;
                }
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
                 CGRect bounds, CGEventType type, CGPoint point, CGPoint previous, CGPoint raw, int64_t group,
                 bool zeroDelta = false, CGEventFlags flags = 0, int clickCount = 1) {
    BOOL hidRewrite = [route isEqual:@"rewrite"];
    CGEventRef event = CGEventCreateMouseEvent(source, type, hidRewrite ? raw : point, kCGMouseButtonLeft);
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, type == kCGEventMouseMoved ? 0 : clickCount);
    CGEventSetIntegerValueField(event, kCGMouseEventDeltaX, zeroDelta ? 0 : llround(point.x - previous.x));
    CGEventSetIntegerValueField(event, kCGMouseEventDeltaY, zeroDelta ? 0 : llround(point.y - previous.y));
    CGEventSetDoubleValueField(event, kCGMouseEventPressure, type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged ? 1 : 0);
    if (flags) CGEventSetFlags(event,flags);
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

static constexpr int64_t streamTag = 0x50414932;

static int EmitAIStream(bool zeroSuppression, bool roundTrip = false) {
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source || !CGPreflightPostEventAccess()) return 2;
    if (zeroSuppression) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        CGError suppression = CGSetLocalEventsSuppressionInterval(0);
#pragma clang diagnostic pop
        Log(@"legacy-suppression", @{@"status":@(suppression)});
        CGEventSourceSetLocalEventsSuppressionInterval(source, 0);
    }
    CGEventSourceSetUserData(source, streamTag);
    char line[128];
    while (fgets(line, sizeof(line), stdin)) {
        if (roundTrip) {
            CGPoint target, home;
            unsigned delay;
            if (sscanf(line,"%lf %lf %lf %lf %u",&target.x,&target.y,&home.x,&home.y,&delay) != 5 ||
                !isfinite(target.x) || !isfinite(target.y) || delay > 4000 ||
                !CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()),home)) break;
            uint64_t before = Now();
            CGError away = CGWarpMouseCursorPosition(target);
            if (delay) usleep(delay);
            uint64_t returnStart = Now();
            CGError back = CGWarpMouseCursorPosition(home);
            Log(@"warp-roundtrip-worker", @{@"startNs":@(before), @"restoreStartNs":@(returnStart),
                @"away":@(away), @"back":@(back)});
            continue;
        }
        unsigned kind;
        CGPoint target;
        if (sscanf(line, "%u %lf %lf", &kind, &target.x, &target.y) != 3 ||
            !isfinite(target.x) || !isfinite(target.y) || CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()), target) ||
            (kind != kCGEventNull && kind != kCGEventMouseMoved && kind != kCGEventLeftMouseDown &&
             kind != kCGEventLeftMouseDragged && kind != kCGEventLeftMouseUp)) break;
        if (kind == kCGEventNull) {
            if (CGWarpMouseCursorPosition(target) != kCGErrorSuccess) break;
            continue;
        }
        CGEventRef event = CGEventCreateMouseEvent(source, (CGEventType)kind, target, kCGMouseButtonLeft);
        if (!event) break;
        CGEventSetTimestamp(event, Now());
        CGError warp = CGWarpMouseCursorPosition(target);
        CGEventSetIntegerValueField(event, kCGMouseEventClickState, kind == kCGEventMouseMoved ? 0 : 1);
        CGEventPost(kCGHIDEventTap, event);
        CFRelease(event);
        if (warp != kCGErrorSuccess) break;
    }
    CFRelease(source);
    return 0;
}

struct StreamCapture {
    pid_t sender = 0;
    CFMachPortRef tap = nullptr;
    CFRunLoopSourceRef loop = nullptr;
    CGRect targetBounds = CGRectNull;
    CGPoint home = {};
    CGPoint observed = {};
    CGEventType kind = kCGEventNull;
    CGPoint target = {};
    uint64_t receipt = 0;
    uint64_t originNs = 0;
    uint64_t restoreNs = 0;
    CGError restoreStatus = kCGErrorSuccess;
    unsigned drops = 0;
    bool disabled = false;
    bool restore = true;
    bool tapOnly = false;
    bool disassociate = false;
    bool countMoves = false;
    unsigned untaggedMoves = 0;
    bool associated = true;

    static CGEventRef filter(CGEventTapProxy, CGEventType type, CGEventRef event, void *context) {
        auto &state = *static_cast<StreamCapture *>(context);
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            state.disabled = true;
            return event;
        }
        if (CGEventGetIntegerValueField(event, kCGEventSourceUnixProcessID) != state.sender ||
            CGEventGetIntegerValueField(event, kCGEventSourceUserData) != streamTag) {
            if (state.countMoves && type == kCGEventMouseMoved) ++state.untaggedMoves;
            return event;
        }
        ++state.drops;
        state.receipt = Now();
        state.originNs = CGEventGetTimestamp(event);
        state.observed = Pointer();
        state.kind = type;
        state.target = CGEventGetLocation(event);
        if (state.restore && CGRectContainsPoint(state.targetBounds, state.observed)) {
            state.restoreStatus = CGWarpMouseCursorPosition(state.home);
            state.restoreNs = Now() - state.receipt;
        } else {
            state.restoreNs = 0;
        }
        return nullptr;
    }

    bool start() {
        tap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault,
            CGEventMaskBit(kCGEventMouseMoved) | CGEventMaskBit(kCGEventLeftMouseDown) |
            CGEventMaskBit(kCGEventLeftMouseDragged) | CGEventMaskBit(kCGEventLeftMouseUp), filter, this);
        if (!tap || !(loop = CFMachPortCreateRunLoopSource(nullptr, tap, 0))) return false;
        CFRunLoopAddSource(CFRunLoopGetMain(), loop, kCFRunLoopDefaultMode);
        return true;
    }

    ~StreamCapture() {
        if (!associated) CGAssociateMouseAndMouseCursorPosition(true);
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

static NSDictionary *ButtonSample() {
    return @{@"appKit":@(NSEvent.pressedMouseButtons),
        @"combined":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
        @"hid":@(CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft))};
}

static NSDictionary *Phase25Buttons() {
    static auto read = reinterpret_cast<bool (*)(CGEventSourceStateID,CGMouseButton)>(
        dlsym(RTLD_DEFAULT,"SLEventSourceButtonState"));
    NSMutableDictionary *buttons = [ButtonSample() mutableCopy];
    if (read) buttons[@"slCombined"] = @(read(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft));
    return buttons;
}

static TISInputSourceRef CopyInputSource(NSString *identifier) {
    NSDictionary *filter = @{(__bridge NSString *)kTISPropertyInputSourceID:identifier};
    NSArray *matches = CFBridgingRelease(TISCreateInputSourceList((__bridge CFDictionaryRef)filter,true));
    return (__bridge_retained TISInputSourceRef)matches.firstObject;
}

static NSString *CurrentInputSourceID() {
    TISInputSourceRef current = TISCopyCurrentKeyboardInputSource();
    if (!current) return @"";
    NSString *identifier = (__bridge NSString *)TISGetInputSourceProperty(current,kTISPropertyInputSourceID);
    CFRelease(current);
    return identifier ?: @"";
}

static void ComposeJapanese(const Route &sky, CGEventSourceRef source, pid_t pid, CGWindowID window,
                            CGRect box, CGPoint point, void (^whileMarked)() = nil,
                            bool twoStrokes = false, void (^sample)(NSString *) = nil,
                            bool cancel = false, bool hiraganaKey = false, bool observePostDrop = false,
                            bool kanaTyping = false, bool keepResponder = false, NSString *keyboard = nil) {
    TISInputSourceRef previous = TISCopyCurrentKeyboardInputSource();
    if (!previous) {
        Log(@"phase25-ime", @{@"selectionStatus":@(-1)});
        return;
    }
    if (sample && !keepResponder && (observePostDrop || Front() == pid)) {
        for (CGEventType type : {kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp}) {
            Send(@"native",sky,source,pid,window,box,type,point,point,point,Now());
            Pump(.08);
        }
    }
    NSString *parentID = kanaTyping ? @"com.apple.inputmethod.Kotoeri.KanaTyping"
                                    : @"com.apple.inputmethod.Kotoeri.RomajiTyping";
    TISInputSourceRef parent = CopyInputSource(parentID);
    bool enabled = parent && TISGetInputSourceProperty(parent,kTISPropertyInputSourceIsEnabled) == kCFBooleanTrue;
    OSStatus enableStatus = parent ? (enabled ? noErr : TISEnableInputSource(parent)) : paramErr;
    TISInputSourceRef japanese = enableStatus ? nullptr : CopyInputSource([parentID stringByAppendingString:@".Japanese"]);
    OSStatus status = japanese ? TISSelectInputSource(japanese) : paramErr;
    Pump(kanaTyping ? 1.4 : sample ? .55 : .22);
    Log(@"phase25-ime", @{@"enableStatus":@(enableStatus), @"selectionStatus":@(status),
        @"front":@(Front()), @"source":CurrentInputSourceID()});
    if (!status && (observePostDrop || Front() == pid)) {
        if (!sample && !keepResponder) for (CGEventType type : {kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp}) {
            Send(@"native",sky,source,pid,window,box,type,point,point,point,Now());
            Pump(.08);
        }
        CGEventSourceRef hid = keyboard ? CGEventSourceCreate(kCGEventSourceStateHIDSystemState) : nullptr;
        CGEventTapLocation tap = [keyboard containsString:@"-session-"] ? kCGSessionEventTap : kCGHIDEventTap;
        bool jis = [keyboard containsString:@"-jis-"];
        CGEventSourceKeyboardType keyboardType = jis ? 42 : 40;
        if (hid) CGEventSourceSetKeyboardType(hid,keyboardType);
        void (^postKey)(CGKeyCode, CGEventFlags) = ^(CGKeyCode code, CGEventFlags flags) {
            Log(@"phase25-ime-key", @{@"code":@(code), @"front":@(Front()), @"flags":@(flags),
                @"source":CurrentInputSourceID(), @"tap":@(tap), @"keyboardType":hid ? @(keyboardType) : NSNull.null});
            for (bool down : {true,false}) {
                CGEventRef event = CGEventCreateKeyboardEvent(hid ?: (sample ? nullptr : source),code,down);
                if (event) {
                    if (flags) CGEventSetFlags(event,flags);
                    if (hid) CGEventSetIntegerValueField(event,kCGKeyboardEventKeyboardType,keyboardType);
                    CGEventPost(tap,event);
                    CFRelease(event);
                }
            }
            Pump(.2);
        };
        void (^key)(CGKeyCode) = ^(CGKeyCode code) { postKey(code,0); };
        if (jis) key(kVK_JIS_Kana);
        if (hiraganaKey) postKey(kVK_ANSI_J,kCGEventFlagMaskControl | kCGEventFlagMaskShift);
        key(kanaTyping ? kVK_ANSI_3 : kVK_ANSI_A);
        if (sample) sample(@"after-a");
        if (cancel) {
            key(kVK_Escape);
            sample(@"after-escape");
            key(kVK_ANSI_A);
            sample(@"after-retype");
        }
        if (whileMarked) {
            whileMarked();
            if (sample || Front() == pid) key(kanaTyping ? kVK_ANSI_E : kVK_ANSI_I);
        }
        if (sample) sample(@"pre-return");
        if (sample || Front() == pid) key(kVK_Return);
        if (sample) sample(@"post-return");
        if (twoStrokes && (sample || Front() == pid)) {
            key(kanaTyping ? kVK_ANSI_4 : kVK_ANSI_U);
            if (sample) sample(@"after-u");
            if (sample || Front() == pid) key(kVK_Return);
            if (sample) sample(@"post-next-return");
        }
        if (hid) CFRelease(hid);
    }
    OSStatus restore = status ? noErr : TISSelectInputSource(previous);
    OSStatus disable = !enabled && !enableStatus ? TISDisableInputSource(parent) : noErr;
    Log(@"phase25-ime-restore", @{@"status":@(restore), @"disableStatus":@(disable)});
    if (japanese) CFRelease(japanese);
    if (parent) CFRelease(parent);
    CFRelease(previous);
}

static constexpr int64_t dragTraceTag = 0x50413230;

static void ObservePeerEvent(NSString *kind, NSEvent *event) {
    CGEventRef cg = event.CGEvent;
    if (cg && CGEventGetIntegerValueField(cg,kCGEventSourceUserData) == dragTraceTag &&
        (event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseDragged ||
         event.type == NSEventTypeLeftMouseUp))
        Log(kind, @{@"type":@(event.type), @"point":XY(CGEventGetLocation(cg)),
            @"eventNs":@(CGEventGetTimestamp(cg)), @"window":@(event.windowNumber)});
}

@interface MousePeerApplication : NSApplication
@end
@implementation MousePeerApplication
- (NSEvent *)nextEventMatchingMask:(NSEventMask)mask untilDate:(NSDate *)date inMode:(NSRunLoopMode)mode dequeue:(BOOL)dequeue {
    NSEvent *event = [super nextEventMatchingMask:mask untilDate:date inMode:mode dequeue:dequeue];
    if (event && dequeue) ObservePeerEvent(@"mouse-peer-next",event);
    return event;
}
- (void)sendEvent:(NSEvent *)event {
    ObservePeerEvent(@"mouse-peer-send",event);
    [super sendEvent:event];
}
@end

@interface MousePeerWindow : NSWindow
@end
@implementation MousePeerWindow
- (void)sendEvent:(NSEvent *)event {
    ObservePeerEvent(@"mouse-peer-window",event);
    [super sendEvent:event];
}
@end

@interface MousePeerView : NSView
@property (copy) NSString *path;
@property BOOL capture;
@property BOOL captured;
@end
@implementation MousePeerView
- (void)mouseDown:(NSEvent *)event {
    ObservePeerEvent(@"mouse-peer-view",event);
    if (self.capture) self.captured = YES;
}
- (void)mouseDragged:(NSEvent *)event { ObservePeerEvent(@"mouse-peer-view",event); }
- (void)mouseUp:(NSEvent *)event {
    ObservePeerEvent(@"mouse-peer-view",event);
    self.captured = NO;
}
- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    Log(@"mouse-peer-drag-enter", @{@"point":XY(sender.draggingLocation)});
    return NSDragOperationCopy;
}
- (NSDragOperation)draggingUpdated:(id<NSDraggingInfo>)sender {
    Log(@"mouse-peer-drag-update", @{@"point":XY(sender.draggingLocation)});
    return NSDragOperationCopy;
}
- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    NSArray<NSURL *> *urls = [sender.draggingPasteboard readObjectsForClasses:@[NSURL.class]
        options:@{NSPasteboardURLReadingFileURLsOnlyKey:@YES}];
    BOOL exact = urls.count == 1 && [urls.firstObject.path isEqual:self.path];
    Log(@"mouse-peer-drop", @{@"exact":@(exact), @"point":XY(sender.draggingLocation),
        @"pid":@(getpid()), @"active":@(NSApp.isActive), @"key":@(self.window.isKeyWindow)});
    return exact;
}
@end

static int RunMousePeer(NSDictionary *config) {
    [MousePeerApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [NSApp finishLaunching];
    CGPoint topLeft = ReadPoint(config[@"point"]), size = ReadPoint(config[@"size"]);
    double top = NSMaxY(NSScreen.screens.firstObject.frame);
    bool capture = [config[@"capture"] boolValue];
    bool passive = [config[@"passive"] boolValue];
    Class windowClass = capture ? MousePeerWindow.class : NSWindow.class;
    NSWindow *window = [[windowClass alloc] initWithContentRect:NSMakeRect(topLeft.x,top-topLeft.y-size.y,size.x,size.y)
        styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    MousePeerView *view = [[MousePeerView alloc] initWithFrame:NSMakeRect(0,0,size.x,size.y)];
    view.path = config[@"path"];
    view.capture = capture;
    [view registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    window.contentView = view;
    if (!passive) [window makeKeyAndOrderFront:nil];
    [window orderFrontRegardless];
    if (!passive) [NSApp activate];
    id monitor = capture ? [NSEvent addLocalMonitorForEventsMatchingMask:
        NSEventMaskLeftMouseDown | NSEventMaskLeftMouseDragged | NSEventMaskLeftMouseUp handler:^NSEvent *(NSEvent *event) {
            ObservePeerEvent(view.captured ? @"mouse-peer-monitor-captured" : @"mouse-peer-monitor",event);
            if (view.captured && event.window != window) {
                if (event.type == NSEventTypeLeftMouseDragged) [view mouseDragged:event];
                if (event.type == NSEventTypeLeftMouseUp) [view mouseUp:event];
                return nil;
            }
            return event;
        }] : nil;
    Log(@"mouse-peer-ready", @{@"pid":@(getpid()), @"window":@(window.windowNumber)});
    [NSApp run];
    if (monitor) [NSEvent removeMonitor:monitor];
    return 0;
}

struct MousePeerProcess {
    NSTask *task;
    ~MousePeerProcess() {
        if (task.running) [task terminate];
    }
    pid_t start(CGRect box, NSString *path, bool capture, bool passive = false) {
        task = [NSTask new];
        NSDictionary *settings = @{@"point":XY(box.origin), @"size":@[@(box.size.width),@(box.size.height)],
            @"path":path, @"capture":@(capture), @"passive":@(passive)};
        NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
        task.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject];
        task.arguments = @[@"--mouse-peer",[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]];
        task.standardOutput = NSFileHandle.fileHandleWithStandardOutput;
        return [task launchAndReturnError:nil] ? task.processIdentifier : 0;
    }
};

struct FinderFileTrace {
    FSEventStreamRef stream = nullptr;
    bool started = false;
    NSString *stem;
    dispatch_queue_t queue = dispatch_queue_create("finder-file-trace",DISPATCH_QUEUE_SERIAL);
    static void Observe(ConstFSEventStreamRef, void *context, size_t count, void *paths,
                        const FSEventStreamEventFlags *flags, const FSEventStreamEventId *) {
        auto &trace = *static_cast<FinderFileTrace *>(context);
        NSArray<NSString *> *items = (__bridge NSArray *)paths;
        for (size_t i = 0; i < count; ++i) {
            NSString *path = items[i];
            if ([path.lastPathComponent containsString:trace.stem])
                Log(@"finder-file-event", @{@"path":path, @"flags":@(flags[i])});
            if (flags[i] & kFSEventStreamEventFlagMustScanSubDirs)
                Log(@"finder-file-event-gap", @{@"flags":@(flags[i])});
        }
    }
    void start(NSString *path) {
        stem = path.lastPathComponent.stringByDeletingPathExtension;
        FSEventStreamContext context = {0,this,nullptr,nullptr,nullptr};
        stream = FSEventStreamCreate(nullptr,Observe,&context,(__bridge CFArrayRef)@[NSHomeDirectory()],
            kFSEventStreamEventIdSinceNow,.10,kFSEventStreamCreateFlagUseCFTypes |
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer);
        if (stream) FSEventStreamSetDispatchQueue(stream,queue);
        started = stream && FSEventStreamStart(stream);
        Log(@"finder-file-trace-ready", @{@"started":@(started), @"stem":stem});
    }
    void flush() {
        if (started) FSEventStreamFlushSync(stream);
    }
    ~FinderFileTrace() {
        if (!stream) return;
        if (started) FSEventStreamStop(stream);
        FSEventStreamInvalidate(stream);
        dispatch_sync(queue,^{});
        FSEventStreamRelease(stream);
    }
};

struct DragEventTrace {
    CFRunLoopRef loop = nullptr;
    dispatch_semaphore_t stopped = dispatch_semaphore_create(0);
    static CGEventRef Observe(CGEventTapProxy, CGEventType type, CGEventRef event, void *context) {
        if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
            Log(@"drag-trace-disabled", @{@"tap":@((uintptr_t)context), @"type":@(type)});
            return event;
        }
        if (CGEventGetIntegerValueField(event,kCGEventSourceUserData) == dragTraceTag)
            Log(@"drag-trace-event", @{@"tap":@((uintptr_t)context), @"type":@(type),
                @"point":XY(CGEventGetLocation(event)), @"eventNs":@(CGEventGetTimestamp(event)),
                @"targetPID":@(CGEventGetIntegerValueField(event,kCGEventTargetUnixProcessID)),
                @"clickCount":@(CGEventGetIntegerValueField(event,kCGMouseEventClickState))});
        return event;
    }
    void start(pid_t pid) {
        dispatch_semaphore_t ready = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            CFMachPortRef taps[3] = {};
            CFRunLoopSourceRef sources[3] = {};
            loop = CFRunLoopGetCurrent();
            CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseDragged) |
                CGEventMaskBit(kCGEventLeftMouseUp);
            for (uintptr_t i = 0; i < 3; ++i) {
                void *context = reinterpret_cast<void *>(i);
                taps[i] = i == 2 ? CGEventTapCreateForPid(pid,kCGTailAppendEventTap,
                    kCGEventTapOptionListenOnly,mask,Observe,context) :
                    CGEventTapCreate(i ? kCGAnnotatedSessionEventTap : kCGSessionEventTap,
                    kCGTailAppendEventTap,kCGEventTapOptionListenOnly,mask,Observe,context);
                if (!taps[i]) continue;
                sources[i] = CFMachPortCreateRunLoopSource(nullptr,taps[i],0);
                CFRunLoopAddSource(loop,sources[i],kCFRunLoopDefaultMode);
            }
            Log(@"drag-trace-ready", @{@"session":@(taps[0] != nullptr), @"annotated":@(taps[1] != nullptr),
                @"perPID":@(taps[2] != nullptr), @"pid":@(pid), @"probePID":@(getpid())});
            if (taps[0] || taps[1] || taps[2]) {
                CFRunLoopPerformBlock(loop,kCFRunLoopDefaultMode,^{ dispatch_semaphore_signal(ready); });
                CFRunLoopRun();
            } else {
                loop = nullptr;
                dispatch_semaphore_signal(ready);
            }
            for (int i = 0; i < 3; ++i) {
                if (!taps[i]) continue;
                CFMachPortInvalidate(taps[i]);
                CFRelease(sources[i]);
                CFRelease(taps[i]);
            }
            dispatch_semaphore_signal(stopped);
        });
        dispatch_semaphore_wait(ready,DISPATCH_TIME_FOREVER);
    }
    ~DragEventTrace() {
        if (!loop) return;
        CFRunLoopStop(loop);
        dispatch_semaphore_wait(stopped,DISPATCH_TIME_FOREVER);
    }
};

static id ReadAX(AXUIElementRef element, CFStringRef key) {
    CFTypeRef value = nullptr;
    return AXUIElementCopyAttributeValue(element, key, &value) == kAXErrorSuccess ? CFBridgingRelease(value) : nil;
}

static id FindAX(id element, NSString *role, int depth) {
    if (!element) return nil;
    auto ax = (__bridge AXUIElementRef)element;
    if ([ReadAX(ax, kAXRoleAttribute) isEqual:role]) return element;
    if (depth > 0) for (id child in ReadAX(ax, kAXChildrenAttribute)) {
        id found = FindAX(child, role, depth-1);
        if (found) return found;
    }
    return nil;
}

static id FocusedWindowID(pid_t pid) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, .03);
    id window = ReadAX(app,kAXFocusedWindowAttribute);
    CFRelease(app);
    static auto windowID = reinterpret_cast<AXError (*)(AXUIElementRef,CGWindowID *)>(
        dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow"));
    CGWindowID wid = 0;
    return window && windowID && windowID((__bridge AXUIElementRef)window,&wid) == kAXErrorSuccess
        ? (id)@(wid) : NSNull.null;
}

static id DisposableWindow(NSString *bundle, NSString *title, pid_t &pid, CGPoint position, CGSize size) {
    NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundle];
    if (apps.count != 1) return nil;
    pid = apps.firstObject.processIdentifier;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, .15);
    id result = nil;
    for (id window in ReadAX(app, kAXWindowsAttribute)) {
        auto ax = (__bridge AXUIElementRef)window;
        NSString *actual = ReadAX(ax, kAXTitleAttribute);
        if (![actual isEqual:title] && ![actual isEqual:title.stringByDeletingPathExtension]) continue;
        AXValueRef a = AXValueCreate(kAXValueTypeCGPoint, &position);
        AXValueRef b = AXValueCreate(kAXValueTypeCGSize, &size);
        AXError moved = AXUIElementSetAttributeValue(ax, kAXPositionAttribute, a);
        AXError sized = AXUIElementSetAttributeValue(ax, kAXSizeAttribute, b);
        CFRelease(a);
        CFRelease(b);
        Log(@"comparison-window", @{@"bundle":bundle, @"move":@(moved), @"size":@(sized)});
        if (moved == kAXErrorSuccess && sized == kAXErrorSuccess) result = window;
        break;
    }
    CFRelease(app);
    return result;
}

static id FindNamedAX(id element, NSString *title, int depth) {
    if (!element) return nil;
    auto ax = (__bridge AXUIElementRef)element;
    if ([ReadAX(ax,kAXTitleAttribute) isEqual:title] || [ReadAX(ax,kAXDescriptionAttribute) isEqual:title])
        return element;
    if (depth > 0) for (id child in ReadAX(ax,kAXChildrenAttribute)) {
        id found = FindNamedAX(child,title,depth-1);
        if (found) return found;
    }
    return nil;
}

static NSString *AXFilePath(id document) {
    NSURL *url = [document isKindOfClass:NSURL.class] ? document :
        [document isKindOfClass:NSString.class] ? [NSURL URLWithString:document] : nil;
    if (url.isFileURL) return url.path.stringByStandardizingPath;
    return [document isKindOfClass:NSString.class] && [document hasPrefix:@"/"]
        ? [document stringByStandardizingPath] : nil;
}

static id FinderWindowForPath(NSString *path, NSString *markerPath, pid_t &pid, CGPoint position, CGSize size) {
    NSArray<NSRunningApplication *> *apps = [NSRunningApplication runningApplicationsWithBundleIdentifier:@"com.apple.finder"];
    if (apps.count != 1) return nil;
    pid = apps.firstObject.processIdentifier;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, .25);
    id result = nil;
    for (int attempt = 0; !result && attempt < 8; ++attempt) {
        NSMutableArray *matches = [NSMutableArray array];
        for (id window in ReadAX(app,kAXWindowsAttribute)) {
            auto ax = (__bridge AXUIElementRef)window;
            NSString *document = AXFilePath(ReadAX(ax,kAXDocumentAttribute));
            if (document && ![document isEqual:path.stringByStandardizingPath]) continue;
            if (!document) {
                if (![ReadAX(ax,kAXTitleAttribute) isEqual:path.lastPathComponent]) continue;
                id marker = FindNamedAX(window,markerPath.lastPathComponent,9);
                if (!marker) continue;
                NSString *url = AXFilePath(ReadAX((__bridge AXUIElementRef)marker,kAXURLAttribute));
                if (url && ![url isEqual:markerPath.stringByStandardizingPath]) continue;
            }
            [matches addObject:window];
        }
        if (matches.count == 1) result = matches.firstObject;
        else Pump(.1);
    }
    CFRelease(app);
    if (!result) return nil;
    auto ax = (__bridge AXUIElementRef)result;
    AXValueRef a = AXValueCreate(kAXValueTypeCGPoint,&position);
    AXValueRef b = AXValueCreate(kAXValueTypeCGSize,&size);
    AXError moved = AXUIElementSetAttributeValue(ax,kAXPositionAttribute,a);
    AXError sized = AXUIElementSetAttributeValue(ax,kAXSizeAttribute,b);
    CFRelease(a);
    CFRelease(b);
    Log(@"comparison-finder-window", @{@"path":path, @"move":@(moved), @"size":@(sized)});
    return moved == kAXErrorSuccess && sized == kAXErrorSuccess ? result : nil;
}

template <typename T>
static bool ReadAXValue(id element, CFStringRef key, AXValueType type, T &output) {
    id value = element ? ReadAX((__bridge AXUIElementRef)element, key) : nil;
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)value, type, &output);
}

static void ObserveCaret(AXObserverRef, AXUIElementRef editor, CFStringRef, void *) {
    uint64_t observed = Now();
    CFRange range = {};
    bool sampled = ReadAXValue((__bridge id)editor,kAXSelectedTextRangeAttribute,kAXValueTypeCFRange,range);
    Log(@"phase28-caret-notification", @{@"observedNs":@(observed), @"front":@(Front()),
        @"range":sampled ? @[@(range.location),@(range.length)] : NSNull.null});
}

static CGRect AXBounds(id element) {
    CGRect bounds = {};
    if (!ReadAXValue(element, kAXPositionAttribute, kAXValueTypeCGPoint, bounds.origin) ||
        !ReadAXValue(element, kAXSizeAttribute, kAXValueTypeCGSize, bounds.size)) return CGRectNull;
    return bounds;
}

static bool FinderNativeSource(NSDictionary *config, const Route &sky, CGEventSourceRef source, CGRect primary) {
    NSString *sourcePath = config[@"sourcePath"];
    NSString *receive = config[@"finderDestination"];
    NSString *marker = config[@"finderMarker"];
    bool text = [config[@"mode"] containsString:@"-textedit-"];
    pid_t fromPID = 0, toPID = 0;
    id target = FinderWindowForPath(receive,marker,toPID,CGPointMake(660,100),CGSizeMake(495,350));
    id origin = DisposableWindow(text ? @"com.apple.TextEdit" : @"com.apple.finder",
        text ? sourcePath.lastPathComponent : config[@"finderTitle"],fromPID,CGPointMake(65,100),CGSizeMake(480,350));
    if (!target || !origin) {
        Log(@"finder-native-source-gate", @{@"sourceWindow":@(origin != nil), @"targetWindow":@(target != nil)});
        return false;
    }
    CGRect from = AXBounds(origin), to = AXBounds(target);
    if (!CGRectContainsRect(primary,from) || !CGRectContainsRect(primary,to) || CGRectIntersectsRect(from,to))
        return false;
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:fromPID];
    [app activateWithOptions:0];
    Pump(.25);
    CGPoint previous = Pointer();
    id item = nil;
    if (text) {
        CGPoint title = CGPointMake(CGRectGetMidX(from),CGRectGetMinY(from)+15);
        Send(@"native",sky,source,fromPID,0,from,kCGEventMouseMoved,title,previous,previous,Now());
        previous = title;
        Pump(.6);
        item = ReadAX((__bridge AXUIElementRef)origin,kAXProxyAttribute);
    } else {
        item = FindNamedAX(origin,sourcePath.lastPathComponent,9);
        if (!item) item = FindNamedAX(origin,sourcePath.lastPathComponent.stringByDeletingPathExtension,9);
    }
    CGRect frame = AXBounds(item);
    CGPoint start = CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame));
    CGPoint end = CGPointMake(CGRectGetMidX(to),CGRectGetMidY(to));
    bool ready = !CGRectIsNull(frame) && CGRectContainsPoint(from,start) && Front() == fromPID;
    Log(@"finder-native-source-gate", @{@"ready":@(ready), @"proxyIcon":@(text && item), @"sourcePID":@(fromPID),
        @"targetPID":@(toPID), @"front":@(Front())});
    bool copied = false;
    if (ready) {
        CGEventSourceSetUserData(source,dragTraceTag);
        DragEventTrace trace;
        trace.start(toPID);
        Log(@"comparison-begin", @{@"start":XY(start), @"target":XY(end)});
        Send(@"native",sky,source,fromPID,0,from,kCGEventMouseMoved,start,previous,previous,Now());
        Pump(.1);
        Send(@"native",sky,source,fromPID,0,from,kCGEventLeftMouseDown,start,start,start,Now(),false,kCGEventFlagMaskAlternate);
        Pump(text ? .7 : .15);
        previous = start;
        for (int i = 1; i <= 12; ++i) {
            double fraction = i/12.0;
            CGPoint point = CGPointMake(round(start.x+(end.x-start.x)*fraction),round(start.y+(end.y-start.y)*fraction));
            Send(@"native",sky,source,fromPID,0,from,kCGEventLeftMouseDragged,point,previous,previous,Now(),false,kCGEventFlagMaskAlternate);
            previous = point;
            Pump(.1);
        }
        Pump(.5);
        Send(@"native",sky,source,toPID,0,to,kCGEventLeftMouseUp,previous,previous,previous,Now(),false,kCGEventFlagMaskAlternate);
        NSString *expected = [receive stringByAppendingPathComponent:sourcePath.lastPathComponent];
        NSData *payload = [NSData dataWithContentsOfFile:sourcePath];
        for (int i = 0; i < 20 && !copied; ++i) {
            Pump(.1);
            copied = [payload isEqual:[NSData dataWithContentsOfFile:expected]];
        }
        CGEventSourceSetUserData(source,0);
        Log(@"finder-native-source-result", @{@"exactCopy":@(copied), @"source":sourcePath, @"destination":expected});
        Log(@"comparison-end", @{@"healthy":@(copied)});
    }
    for (id window in @[target,origin]) {
        id close = ReadAX((__bridge AXUIElementRef)window,kAXCloseButtonAttribute);
        if (close) AXUIElementPerformAction((__bridge AXUIElementRef)close,kAXPressAction);
    }
    return copied;
}

static CGRect TextGlyph(id editor, CFIndex index) {
    CFRange range = CFRangeMake(index,1);
    AXValueRef value = AXValueCreate(kAXValueTypeCFRange, &range);
    CFTypeRef answer = nullptr;
    AXError status = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)editor,
        kAXBoundsForRangeParameterizedAttribute,value,&answer);
    CFRelease(value);
    CGRect result = CGRectNull;
    if (status == kAXErrorSuccess && answer && CFGetTypeID(answer) == AXValueGetTypeID())
        AXValueGetValue((AXValueRef)answer,kAXValueTypeCGRect,&result);
    if (answer) CFRelease(answer);
    return result;
}

static NSEvent *DragMouse(NSEventType type, NSPoint local, NSInteger window, NSInteger number) {
    return [NSEvent mouseEventWithType:type location:local modifierFlags:0
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:window
        context:nil eventNumber:number clickCount:1 pressure:type == NSEventTypeLeftMouseUp ? 0 : 1];
}

static constexpr int64_t phase31Tag = 0x50333100;

@interface Phase31View : Counter
@end
@implementation Phase31View
- (void)record:(NSEvent *)event {
    CGEventRef cg = event.CGEvent;
    int64_t tag = cg ? CGEventGetIntegerValueField(cg,kCGEventSourceUserData) : 0;
    Log(@"phase31-view", @{@"aEvent":tag > phase31Tag && tag < phase31Tag+128 ? @(tag-phase31Tag) : NSNull.null,
        @"type":@(event.type), @"point":XY(event.locationInWindow), @"held":@(self.held)});
}
- (void)mouseDown:(NSEvent *)event { [super mouseDown:event]; [self record:event]; }
- (void)mouseUp:(NSEvent *)event { [super mouseUp:event]; [self record:event]; }
- (void)mouseDragged:(NSEvent *)event { [super mouseDragged:event]; [self record:event]; }
- (void)mouseMoved:(NSEvent *)event { [self record:event]; }
@end

static CGEventRef Phase31Tap(CGEventTapProxy, CGEventType type, CGEventRef event, void *context) {
    int64_t tag = CGEventGetIntegerValueField(event,kCGEventSourceUserData);
    if (tag > phase31Tag && tag < phase31Tag+128)
        Log(@"phase31-tap", @{@"id":@(tag-phase31Tag), @"recipient":(uintptr_t)context == 1 ? @"A" : @"B",
            @"type":@(type), @"point":XY(CGEventGetLocation(event)), @"eventNs":@(CGEventGetTimestamp(event))});
    return event;
}

static bool Phase31Hit(CGWindowID wid, CGPoint point) {
    for (NSDictionary *row in CFBridgingRelease(CGWindowListCopyWindowInfo(
            kCGWindowListOptionOnScreenOnly,kCGNullWindowID))) {
        if ([row[(__bridge NSString *)kCGWindowLayer] intValue] == 0 && CGRectContainsPoint(Bounds(row),point))
            return WID(row) == wid;
    }
    return false;
}

static int RunPhase31(NSDictionary *config) {
    pid_t pid = [config[@"pid"] intValue];
    CGDirectDisplayID did = [config[@"display"] unsignedIntValue];
    bool text = [config[@"text"] boolValue];
    bool access = AXIsProcessTrusted() && CGPreflightListenEventAccess() && CGPreflightPostEventAccess();
    bool display = CGDisplayIsActive(did) && !CGDisplayIsMain(did) && !CGDisplayIsInMirrorSet(did)
        && CGDisplaySerialNumber(did) == [config[@"displayOwner"] unsignedIntValue];
    NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    bool bundle = [app.bundleIdentifier isEqual:text ? @"com.apple.TextEdit" : ChromeBundle];
    if (!access || !display || !bundle) {
        Log(@"phase31-preflight", @{@"access":@(access), @"display":@(display), @"bundle":@(bundle)});
        return 3;
    }
    AXUIElementRef axApp = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(axApp,.15);
    id window = nil;
    for (int i=0; i<20 && !window; ++i) {
        for (id candidate in ReadAX(axApp,kAXWindowsAttribute)) {
            auto ax = (__bridge AXUIElementRef)candidate;
            id value = ReadAX(ax,text ? kAXDocumentAttribute : kAXTitleAttribute);
            if (text && [value isKindOfClass:NSString.class]) {
                NSURL *url = [NSURL URLWithString:value];
                if (url.isFileURL) value = url.path;
            }
            if ([value isEqual:config[@"identity"]]) { window = candidate; break; }
        }
        if (!window) Pump(.1);
    }
    CFRelease(axApp);
    static auto windowID = reinterpret_cast<AXError (*)(AXUIElementRef,CGWindowID *)>(
        dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow"));
    CGWindowID wid = 0;
    pid_t owner = 0;
    bool verifiedWindow = window && windowID &&
        windowID((__bridge AXUIElementRef)window,&wid) == kAXErrorSuccess && wid &&
        AXUIElementGetPid((__bridge AXUIElementRef)window,&owner) == kAXErrorSuccess && owner == pid;
    CGRect box = AXBounds(window);
    bool region = !CGRectIsNull(box) && CGRectContainsRect(CGDisplayBounds(CGMainDisplayID()),box);
    Log(@"phase31-preflight", @{@"access":@(access), @"display":@(display), @"bundle":@(bundle),
        @"window":@(verifiedWindow), @"region":@(region)});
    if (!verifiedWindow || !region) return 3;
    [app activateWithOptions:0];
    Pump(.2);
    bool front = Front() == pid && [FocusedWindowID(pid) isEqual:@(wid)];
    Log(@"phase31-focus-gate", @{@"frontWindow":@(front), @"buttonClear":@(!NSEvent.pressedMouseButtons)});
    if (!front || NSEvent.pressedMouseButtons) return 3;

    id editor = text ? FindAX(window,@"AXTextArea",6) : nil;
    CGPoint start, finish, follow, imePoint = {};
    if (text) {
        if (!editor) return 3;
        CGRect a = TextGlyph(editor,4), b = TextGlyph(editor,15), c = TextGlyph(editor,23);
        if (CGRectIsNull(a) || CGRectIsNull(b) || CGRectIsNull(c)) return 3;
        start = CGPointMake(CGRectGetMinX(a)+1,CGRectGetMidY(a));
        finish = CGPointMake(CGRectGetMinX(b)+1,CGRectGetMidY(b));
        follow = CGPointMake(CGRectGetMinX(c)+1,CGRectGetMidY(c));
    } else {
        NSDictionary *page = config[@"page"];
        CGPoint view = ReadPoint(page[@"viewport"]), outer = ReadPoint(page[@"outer"]);
        bool boundsMatch = fabs(outer.x-box.size.width)<=2 && fabs(outer.y-box.size.height)<=2
            && outer.y-view.y>=0 && outer.y-view.y<100;
        Log(@"phase31-geometry-gate", @{@"boundsMatch":@(boundsMatch)});
        if (!boundsMatch) return 3;
        CGPoint origin = CGPointMake(box.origin.x+(outer.x-view.x)/2,box.origin.y+outer.y-view.y);
        auto global = [&](NSString *key) {
            CGPoint p = ReadPoint(page[key]);
            return CGPointMake(p.x+origin.x,p.y+origin.y);
        };
        start=global(@"start"); finish=global(@"end"); follow=global(@"phase31Follow"); imePoint=global(@"ime");
    }
    if (!Phase31Hit(wid,start) || !Phase31Hit(wid,finish) || !Phase31Hit(wid,follow)) return 3;
    [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyAccessory];
    CGRect bounds = CGDisplayBounds(did);
    NSRect frame = NSMakeRect(bounds.origin.x+100,0,260,140);
    NSScreen *screen = nil;
    for (NSScreen *item in NSScreen.screens)
        if ([item.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == did) screen = item;
    if (!screen) return 3;
    frame.origin = NSMakePoint(NSMidX(screen.frame)-130,NSMidY(screen.frame)-70);
    Overlay *panel = [[Overlay alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    Phase31View *proxy = [[Phase31View alloc] initWithFrame:NSMakeRect(0,0,260,140)];
    panel.contentView = proxy;
    panel.acceptsMouseMovedEvents = YES;
    [panel orderFrontRegardless];
    bool proxyDisplay = OnDisplay(panel,did);
    Log(@"phase31-proxy-gate", @{@"display":@(proxyDisplay), @"frontUnchanged":@(Front()==pid)});
    if (!proxyDisplay || Front()!=pid) return 3;

    CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown)|CGEventMaskBit(kCGEventLeftMouseUp)|
        CGEventMaskBit(kCGEventLeftMouseDragged)|CGEventMaskBit(kCGEventMouseMoved);
    CFMachPortRef taps[] = {
        CGEventTapCreateForPid(pid,kCGTailAppendEventTap,kCGEventTapOptionListenOnly,mask,Phase31Tap,(void *)1),
        CGEventTapCreateForPid(getpid(),kCGTailAppendEventTap,kCGEventTapOptionListenOnly,mask,Phase31Tap,(void *)2)
    };
    for (auto tap : taps) if (tap) {
        auto source = CFMachPortCreateRunLoopSource(nullptr,tap,0);
        CFRunLoopAddSource(CFRunLoopGetCurrent(),source,kCFRunLoopCommonModes);
        CFRelease(source);
    }
    Log(@"phase31-receipt-gate", @{@"aTap":@(taps[0]!=nullptr), @"bTap":@(taps[1]!=nullptr)});
    if (!taps[0] || !taps[1]) return 3;
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    if (!source) return 3;
    Route sky;
    bool aHeld = false, safe = true;
    int id = 0;
    CGPoint previous = Pointer();
    auto send = [&](NSString *stage, CGEventType type, CGPoint point) {
        if (!safe || Front()!=pid || !Phase31Hit(wid,point)) {
            Log(@"phase31-dispatch-gate", @{@"safe":@NO});
            safe = false;
            return;
        }
        if (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseUp)
            aHeld = type == kCGEventLeftMouseDown;
        CGEventSourceSetUserData(source,phase31Tag+(++id));
        Log(@"phase31-post", @{@"id":@(id), @"actor":@"A", @"checkpoint":stage, @"type":@(type), @"point":XY(point),
            @"actorDown":@{@"A":@(aHeld), @"B":@(proxy.held)}, @"sharedButtons":Phase25Buttons()});
        Send(@"native",sky,source,pid,wid,box,type,point,previous,previous,Now());
        previous = point;
    };
    auto sample = [&](NSString *stage) {
        uint64_t start = Now();
        CFRange range = {};
        bool valid = editor && ReadAXValue(editor,kAXSelectedTextRangeAttribute,kAXValueTypeCFRange,range);
        Log(@"phase31-sample", @{@"checkpoint":stage, @"queryStartNs":@(start),
            @"range":valid ? @[@(range.location),@(range.length)] : NSNull.null,
            @"aDown":@(aHeld), @"bDown":@(proxy.held), @"sharedButtons":Phase25Buttons()});
    };
    if ([config[@"arm"] isEqual:@"ime"]) {
        bool kana = [CurrentInputSourceID() isEqual:@"com.apple.inputmethod.Kotoeri.KanaTyping.Japanese"];
        bool romaji = [CurrentInputSourceID() isEqual:@"com.apple.inputmethod.Kotoeri.RomajiTyping.Japanese"];
        Log(@"phase31-ime-gate", @{@"japaneseAlreadyActive":@(kana||romaji)});
        if (kana || romaji) {
            send(@"ime-focus",kCGEventMouseMoved,imePoint); Pump(.07);
            send(@"ime-focus",kCGEventLeftMouseDown,imePoint); Pump(.07);
            send(@"ime-focus",kCGEventLeftMouseUp,imePoint); Pump(.18);
            CGKeyCode keys[] = {(CGKeyCode)(kana ? kVK_ANSI_3 : kVK_ANSI_A),
                (CGKeyCode)(kana ? kVK_ANSI_E : kVK_ANSI_I),kVK_Return,
                (CGKeyCode)(kana ? kVK_ANSI_4 : kVK_ANSI_U),kVK_Return};
            for (CGKeyCode key : keys) {
                if (!safe || Front()!=pid || ![FocusedWindowID(pid) isEqual:@(wid)]) { safe=false; break; }
                for (bool down : {true,false}) {
                    CGEventRef event = CGEventCreateKeyboardEvent(nullptr,key,down);
                    CGEventPost(kCGHIDEventTap,event);
                    CFRelease(event);
                }
                Pump(.2);
            }
        }
    } else {
        auto between = [&](double fraction) {
            return CGPointMake(start.x+fraction*(finish.x-start.x),start.y);
        };
        NSString *arm = config[@"arm"], *regionName = config[@"region"];
        bool solo = [arm isEqual:@"solo"], normal = [arm isEqual:@"normal"];
        CGPoint requested = [regionName isEqual:@"inside-selection"] ? between(.2) :
            [regionName isEqual:@"outside-selection-in-window"] ? follow : CGPointMake(CGRectGetMaxX(box)+5,start.y);
        CGFloat bX = [regionName isEqual:@"inside-selection"] ? 70 :
            [regionName isEqual:@"outside-selection-in-window"] ? 115 : 180;
        auto b = [&](NSString *stage, NSEventType type, CGFloat x, bool queued) {
            CGPoint before = Pointer();
            NSEvent *event = DragMouse(type,NSMakePoint(x,70),panel.windowNumber,411);
            Log(@"phase31-post", @{@"id":@(++id), @"actor":@"B", @"checkpoint":stage, @"type":@(type),
                @"point":XY(event.locationInWindow), @"requestedARegionPoint":XY(requested), @"queued":@(queued),
                @"actorDown":@{@"A":@(aHeld), @"B":@(type != NSEventTypeLeftMouseUp)},
                @"sharedButtons":Phase25Buttons()});
            if (queued) {
                [NSApp postEvent:event atStart:NO];
                Pump(.03);
            } else if (type == NSEventTypeLeftMouseDown) [proxy mouseDown:event];
            else if (type == NSEventTypeLeftMouseUp) [proxy mouseUp:event];
            else [proxy mouseDragged:event];
            Log(@"phase31-b-check", @{@"checkpoint":stage, @"type":@(type), @"held":@(proxy.held),
                @"cursorUnchanged":@(CGPointEqualToPoint(before,Pointer()))});
        };
        send(@"approach",kCGEventMouseMoved,start); Pump(.12);
        send(@"first-a",kCGEventLeftMouseDown,start); Pump(.08);
        send(@"initial-selection",kCGEventLeftMouseDragged,between(.42)); Pump(.13);
        sample(@"active-selection");
        if (!solo && safe) {
            b(@"first-b-local",NSEventTypeLeftMouseDown,65,false);
            b(@"first-b-local",NSEventTypeLeftMouseDragged,82,false);
            b(@"first-b-local",NSEventTypeLeftMouseUp,82,false);
            b(@"next-b",NSEventTypeLeftMouseDown,bX,normal);
        } else Pump(.03);
        if ([config[@"moves"] boolValue]) {
            send(@"during-next-b",kCGEventLeftMouseDragged,between(.7)); Pump(.07);
            send(@"during-next-b",kCGEventLeftMouseDragged,finish); Pump(.07);
        } else Pump(.14);
        send(@"a-release",kCGEventLeftMouseUp,previous); Pump(.05);
        sample(@"immediately-after-release");
        if (!solo && safe) b(@"next-b",NSEventTypeLeftMouseUp,bX,normal);
        Pump(.24);
        sample(@"idle-after-a-release");
        send(@"move-after-a-release",kCGEventMouseMoved,follow); Pump(.2);
        sample(@"after-post-release-move");
        send(@"a-follow-up",kCGEventLeftMouseDown,follow); Pump(.09);
        send(@"a-follow-up",kCGEventLeftMouseUp,follow); Pump(.25);
        sample(@"settled-after-follow-up");
    }
    for (auto tap : taps) { CFMachPortInvalidate(tap); CFRelease(tap); }
    CFRelease(source);
    bool done = safe && !aHeld && !NSEvent.pressedMouseButtons;
    Log(@"phase31-end", @{@"complete":@(done)});
    return done ? 0 : 5;
}

static bool CompareClickHistory(NSDictionary *config, const Route &sky, CGEventSourceRef source,
                                Counter *view, pid_t pid, CGWindowID wid, CGRect box, CGPoint origin) {
    NSString *mode = config[@"mode"];
    NSDictionary *page = config[@"page"];
    CGPoint start = ReadPoint(page[@"clickHistory"][0]), next = ReadPoint(page[@"clickHistory"][1]);
    start.x += origin.x; start.y += origin.y;
    next.x += origin.x; next.y += origin.y;
    id editor = nil;
    if ([mode containsString:@"-text-human-"]) {
        id window = DisposableWindow(@"com.apple.TextEdit",config[@"humanTitle"],pid,
                                     CGPointMake(70,65),CGSizeMake(495,350));
        editor = FindAX(window,@"AXTextArea",6);
        auto app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        [app activateWithOptions:0];
        Pump(.25);
        box = AXBounds(window);
        CGRect word = TextGlyph(editor,16), other = TextGlyph(editor,29);
        if (!editor || CGRectIsNull(word) || CGRectIsNull(other)) {
            Log(@"phase29-gate", @{@"editor":@(editor != nil)});
            return false;
        }
        start = CGPointMake(CGRectGetMidX(word),CGRectGetMidY(word));
        next = CGPointMake(CGRectGetMidX(other),CGRectGetMidY(other));
    }
    if (Front() != pid || !CGRectContainsPoint(box,start) || !CGRectContainsPoint(box,next)) {
        Log(@"phase29-gate", @{@"front":@(Front()), @"pid":@(pid), @"start":XY(start), @"next":XY(next)});
        return false;
    }
    DragEventTrace trace;
    CGEventSourceSetUserData(source,dragTraceTag);
    trace.start(pid);
    int interval = (int)ceil(NSEvent.doubleClickInterval * 1000);
    Log(@"comparison-begin", @{@"doubleClickIntervalMs":@(interval), @"humanPID":@(pid)});
    CGPoint previous = Pointer();
    int sampleID = 0;
    auto send = [&](NSString *step, CGEventType type, CGPoint point, int count) {
        uint64_t sent = Now();
        Log(@"phase29-a", @{@"step":step, @"type":@(type), @"clickCount":@(count), @"point":XY(point),
            @"sendNs":@(sent), @"bHeld":@(view.held), @"buttons":Phase25Buttons(), @"front":@(Front())});
        Send(@"native",sky,source,pid,wid,box,type,point,previous,previous,sent,false,0,count);
        previous = point;
    };
    auto local = [&](NSEventType type, CGFloat x) {
        NSEvent *event = DragMouse(type,NSMakePoint(x,80),view.window.windowNumber,411);
        if (type == NSEventTypeLeftMouseDown) [view mouseDown:event];
        else if (type == NSEventTypeLeftMouseUp) [view mouseUp:event];
        else [view mouseDragged:event];
        Log(@"phase29-b", @{@"type":@(type), @"held":@(view.held), @"point":XY(event.locationInWindow),
            @"buttons":Phase25Buttons()});
    };
    auto sample = [&](NSString *step) {
        if (!editor) return;
        CFRange range = {};
        bool valid = ReadAXValue(editor,kAXSelectedTextRangeAttribute,kAXValueTypeCFRange,range);
        auto ax = (__bridge AXUIElementRef)editor;
        CGRect glyph = TextGlyph(editor,0);
        Log(@"phase29-ax", @{@"step":step, @"range":valid ? @[@(range.location),@(range.length)] : NSNull.null,
            @"selection":ReadAX(ax,kAXSelectedTextAttribute) ?: NSNull.null,
            @"firstGlyph":CGRectIsNull(glyph) ? NSNull.null : (id)XY(glyph.origin)});
    };
    bool held = [mode hasSuffix:@"-held"], inside = [mode hasSuffix:@"-inside"], between = [mode hasSuffix:@"-between"];
    for (bool twice : {false,true}) for (int movement : {0,1,2,3,5}) {
        if ((twice && movement > 2) || (!twice && between)) continue;
        Log(@"phase29-case", @{@"id":@(++sampleID), @"double":@(twice), @"movement":@(movement)});
        send(@"reset-move",kCGEventMouseMoved,next,0);
        Pump(.02);
        send(@"reset-down",kCGEventLeftMouseDown,next,1);
        Pump(.04);
        send(@"reset-up",kCGEventLeftMouseUp,next,1);
        send(@"approach",kCGEventMouseMoved,start,0);
        Pump((interval+40)/1000.0);
        sample(@"baseline");
        uint64_t begin = Now();
        auto at = [&](int ms) {
            double seconds = ms/1000.0 - (Now()-begin)/1e9;
            if (seconds > 0) Pump(seconds);
        };
        if (held || between) local(NSEventTypeLeftMouseDown,120);
        at(20);
        send(@"first-down",kCGEventLeftMouseDown,start,1);
        at(38);
        if (inside) local(NSEventTypeLeftMouseDown,120);
        if (view.held) local(NSEventTypeLeftMouseDragged,126);
        sample(@"first-pressed");
        CGPoint moved = CGPointMake(start.x+movement,start.y);
        at(65);
        if (movement) send(@"first-move",kCGEventLeftMouseDragged,moved,1);
        at(85);
        if (held || inside) local(NSEventTypeLeftMouseUp,126);
        sample(@"first-before-up");
        at(115);
        send(@"first-up",kCGEventLeftMouseUp,moved,1);
        at(140);
        if (between) local(NSEventTypeLeftMouseUp,126);
        sample(@"first-released");
        if (twice) {
            at(200);
            send(@"second-down",kCGEventLeftMouseDown,moved,2);
            at(225);
            sample(@"second-pressed");
            at(250);
            send(@"second-up",kCGEventLeftMouseUp,moved,2);
            at(275);
            sample(@"second-released");
        }
        send(@"next-move",kCGEventMouseMoved,next,0);
        at(twice ? 310 : 175);
        send(@"next-down",kCGEventLeftMouseDown,next,1);
        Pump(.025);
        sample(@"next-pressed");
        send(@"next-up",kCGEventLeftMouseUp,next,1);
        Pump(.06);
        sample(@"next-released");
        Log(@"phase29-case-end");
    }
    CGEventSourceSetUserData(source,0);
    bool healthy = !view.held && Front() == pid;
    Log(@"comparison-end", @{@"healthy":@(healthy)});
    return healthy;
}

struct LogicalDragInput {
    CGPoint point;
    bool active;
    bool down;
    unsigned samples;
    unsigned buttonReads;
    unsigned pointReads;

    static int Sample(CGEventRef event, uint32_t *buttons, void *context, void *) {
        auto &input = *static_cast<LogicalDragInput *>(context);
        CGPoint prior = event ? CGEventGetLocation(event) : CGPointZero;
        CGEventType type = event ? CGEventGetType(event) : kCGEventNull;
        if (type == kCGEventLeftMouseDragged || type == kCGEventLeftMouseUp)
            input.down = type == kCGEventLeftMouseDragged;
        uint32_t original = *buttons;
        constexpr uint32_t left = 0x10000;
        *buttons = (original & ~left) | (input.down ? left : 0);
        Log(@"proxy-file-input-sample", @{@"sample":@(++input.samples), @"event":@(type),
            @"pid":@(getpid()),
            @"prior":XY(prior), @"point":XY(input.point), @"priorButtons":@(original), @"buttons":@(*buttons),
            @"logicalHeld":@(input.down), @"shared":ButtonSample(),
            @"sourceState":@(event ? CGEventGetIntegerValueField(event,kCGEventSourceStateID) : 0),
            @"tag":@(event ? CGEventGetIntegerValueField(event,kCGEventSourceUserData) : 0)});
        return 0;
    }
};

static LogicalDragInput logicalDrag = {};

#if defined(PARACHUTE_DRAG_INPUT)
extern "C" void SetDragButtonReader(bool (*reader)());
static bool ReadLogicalDragButton() {
    ++logicalDrag.buttonReads;
    return logicalDrag.down;
}
#endif

struct CoreDragMotion {
    void *(*current)() = nullptr;
    int (*set)(void *, CGPoint) = nullptr;
    int (*get)(void *, CGPoint *, CGPoint *) = nullptr;
    int (*input)(void *, decltype(&LogicalDragInput::Sample), void *) = nullptr;
    bool load() {
#if defined(__arm64__)
        if (![NSProcessInfo.processInfo.operatingSystemVersionString containsString:@"(Build 25G83)"]) return false;
        void *lib = dlopen("/System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/"
            "HIServices.framework/Versions/A/HIServices", RTLD_LAZY | RTLD_LOCAL);
        if (!lib) return false;
        current = reinterpret_cast<decltype(current)>(dlsym(lib,"CoreDragGetCurrentDrag"));
        set = reinterpret_cast<decltype(set)>(dlsym(lib,"CoreDragSetMouseLocation"));
        get = reinterpret_cast<decltype(get)>(dlsym(lib,"CoreDragGetMouseLocation"));
        input = reinterpret_cast<decltype(input)>(dlsym(lib,"CoreDragSetCGEventInputProc"));
        return current && set && get;
#else
        return false;
#endif
    }
};

#if defined(PARACHUTE_DRAG_INPUT)
static int RunPeerDrag(NSDictionary *config) {
    [NSApplication sharedApplication];
    CoreDragMotion motion;
    if (!motion.load() || !motion.input) return 2;
    CGPoint start = ReadPoint(config[@"start"]), target = ReadPoint(config[@"target"]);
    double top = NSMaxY(NSScreen.screens.firstObject.frame);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:NSMakeRect(start.x-40,top-start.y-40,80,80)
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    FileDragSource *view = [[FileDragSource alloc] initWithFrame:NSMakeRect(0,0,80,80)];
    panel.contentView = view;
    [panel orderFrontRegardless];
    NSInteger wid = panel.windowNumber;
    ProxyDrag *delegate = [ProxyDrag new];
    delegate.onEnd = ^{ SetDragButtonReader(nullptr); };
    __weak FileDragSource *dragView = view;
    view.startDrag = ^(NSEvent *event) {
        logicalDrag = {start,true,true,0,0,0};
        SetDragButtonReader(ReadLogicalDragButton);
        NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:[NSURL fileURLWithPath:config[@"path"]]];
        [item setDraggingFrame:NSMakeRect(40,40,24,24) contents:NSCursor.arrowCursor.image];
        NSDraggingSession *session = [dragView beginDraggingSessionWithItems:@[item] event:event source:delegate];
        Log(@"peer-session", @{@"created":@(session != nil), @"pid":@(getpid()),
            @"sequence":@(session.draggingSequenceNumber), @"button":ButtonSample()});
        NSInteger number = event.eventNumber;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            for (int step = 1; step <= 11; ++step) {
                double f = fmin(1,step/10.0);
                CGPoint point = CGPointMake(round(start.x+(target.x-start.x)*f),round(start.y+(target.y-start.y)*f));
                CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
                    if (delegate.ended) return;
                    void *drag = motion.current();
                    logicalDrag.point = point;
                    int status = drag ? motion.input(drag,&LogicalDragInput::Sample,&logicalDrag) : -1;
                    Log(@"peer-feed", @{@"step":@(step), @"point":XY(point), @"status":@(status)});
                    NSEvent *e = DragMouse(step == 11 ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged,
                        NSMakePoint(40+point.x-start.x,40-point.y+start.y),wid,number);
                    if (CGEventRef cg = e.CGEvent) CGEventSetLocation(cg,point);
                    [NSApp postEvent:e atStart:NO];
                });
                CFRunLoopWakeUp(CFRunLoopGetMain());
                bool separate = [config[@"separate"] boolValue];
                usleep(step == 1 && separate ? 650000 : step == 10 ? (separate ? 500000 : 300000) : 85000);
            }
        });
    };
    [NSApp postEvent:DragMouse(NSEventTypeLeftMouseDown,NSMakePoint(40,40),wid,421) atStart:NO];
    uint64_t deadline = Now()+3500000000;
    while (!delegate.ended && Now() < deadline) Pump(.03);
    SetDragButtonReader(nullptr);
    view.startDrag = nil;
    Log(@"peer-result", @{@"pid":@(getpid()), @"ended":@(delegate.ended), @"operation":@(delegate.operation),
        @"samples":@(logicalDrag.samples), @"buttonReads":@(logicalDrag.buttonReads)});
    return delegate.ended ? 0 : 5;
}
#endif

static bool CompareProxyFile(NSDictionary *config, const Route &sky, CGEventSourceRef source, FileDragSource *view,
                             pid_t chromePID, CGWindowID chromeWID, CGRect chromeBox, CGPoint origin, CGPoint ai,
                             CGRect primary) {
    NSString *mode = config[@"mode"];
    bool native = [mode hasSuffix:@"-native"];
    bool overlap = [mode hasSuffix:@"-overlap"];
    bool humanOnly = [mode hasSuffix:@"-human"];
    bool phase28 = [mode containsString:@"-phase28-"];
    bool phase27 = phase28 || [mode containsString:@"-phase27-"];
    bool phase26 = phase27 || [mode containsString:@"-phase26-"];
    bool phase25 = phase26 || [mode containsString:@"-phase25-"];
    bool timing25 = phase25 && [mode containsString:@"-timing-"];
    bool imeContinuity25 = timing25 && [mode containsString:@"-compose-"];
    bool twoStrokes25 = imeContinuity25 && [mode containsString:@"-two-"];
    bool textHuman25 = timing25 && [mode containsString:@"-text-human-"];
    bool ordinary25 = timing25 && [mode containsString:@"-local-"];
    bool delayedFocus = phase25 && !timing25 && ![mode containsString:@"-baseline-"] && overlap;
    int offset25 = [mode containsString:@"-early-"] ? -100 : [mode containsString:@"-inside-"] ? 30 :
        [mode containsString:@"-after-"] ? 65 : 200;
    FocusRequest focusRequest = [mode containsString:@"-records-"] ? FocusRequest::WindowRecords :
        [mode containsString:@"-legacy-"] ? FocusRequest::Legacy : FocusRequest::WithOptions;
    bool phase24Reassert = [mode containsString:@"-reassert-"];
    bool phase24NoAnimation = [mode containsString:@"-no-animation-"];
    bool phase24Formation = [mode containsString:@"-formation-"];
    bool core = [mode containsString:@"-core-"];
    bool input = [mode containsString:@"-input-"];
    bool semantic = [mode containsString:@"-semantic-"];
    bool promise = [mode containsString:@"-promise-"];
    bool humanDrag = [mode containsString:@"-drag-"];
    bool humanSelection = [mode containsString:@"-selection-"];
    bool humanThumb = [mode containsString:@"-thumb-"];
    bool sameThumb = [mode containsString:@"-same-thumb-"];
    bool phase20 = [mode containsString:@"-phase20-"];
    bool phase23 = [mode containsString:@"-phase23-"];
    bool phase21 = [mode containsString:@"-phase21-"] || [mode containsString:@"-phase22-"] ||
        [mode containsString:@"-phase24-"] || phase23 || phase25;
    bool mousePeer = [mode containsString:@"-appkit-"];
    bool sameApp = [mode containsString:@"-sameapp-"];
    bool separateDisplay = [mode containsString:@"-virtual-dest-"];
    bool logicalMotion = [mode containsString:@"-logical-motion-"];
    bool finderForeground = [mode containsString:@"-foreground-"];
    bool finderCentered = [mode containsString:@"-centered-"];
    bool logicalOnly = [mode containsString:@"-logical-"];
    bool deferred = [mode containsString:@"-deferred-"];
    bool primed = [mode containsString:@"-primed-"] || (overlap && (phase25 || [mode containsString:@"-phase24-"]));
    bool peer = [mode containsString:@"-peer-"];
    bool separatePeer = [mode containsString:@"-separate-peer-"];
    bool pauseFeed = [mode containsString:@"-pause-feed-"];
    bool reactivate = [mode containsString:@"-reactivate-"];
    bool peerOnly = peer && !overlap;
    bool scheduled = humanThumb || primed || [mode containsString:@"-after-"];
    NSString *destination = config[@"fileDestination"];
    NSString *path = config[@"proxyFile"];
    bool passiveDrop = phase28 && [mode containsString:@"-passive-"];
    NSString *releaseToken = phase28 && [mode containsString:@"-release-"]
        ? [[mode componentsSeparatedByString:@"-release-"].lastObject componentsSeparatedByString:@"-"].firstObject : nil;
    int releaseOffset = (int)[[releaseToken substringFromIndex:1] intValue] * ([releaseToken hasPrefix:@"m"] ? -1 : 1);
    NSDictionary *page = config[@"page"];
    CGPoint hover = ReadPoint(page[@"start"]), next = ReadPoint(page[@"recovery"]), target = ReadPoint(page[@"fileDrop"]);
    hover.x += origin.x; hover.y += origin.y;
    next.x += origin.x; next.y += origin.y;
    target.x += origin.x; target.y += origin.y;
    CGPoint humanStart = hover, humanEnd = hover;
    if (humanDrag || humanSelection || humanThumb) {
        NSArray *thumb = page[@"thumb"];
        humanStart = humanThumb ? CGPointMake([thumb[0] doubleValue], [thumb[1] doubleValue]) :
            humanDrag ? ReadPoint(page[@"drag"][0]) : ReadPoint(page[@"start"]);
        humanEnd = humanThumb ? CGPointMake([thumb[2] doubleValue], [thumb[1] doubleValue]) :
            humanDrag ? ReadPoint(page[@"drag"][1]) : ReadPoint(page[@"end"]);
        humanStart.x += origin.x; humanStart.y += origin.y;
        humanEnd.x += origin.x; humanEnd.y += origin.y;
    }
    pid_t destPID = chromePID;
    CGWindowID destWID = chromeWID, panelWID = (CGWindowID)view.window.windowNumber;
    CGRect destBox = chromeBox;
    id editor = nil, finderWindow = nil;
    MousePeerProcess mouseReceiver{};
    if (mousePeer) {
        chromePID = mouseReceiver.start(chromeBox,path,phase23);
        NSDictionary *row = nil;
        for (int i = 0; chromePID && i < 30; ++i) {
            row = ChromeWindow(chromePID);
            if (row && Front() == chromePID) break;
            if (row && i == 5) {
                CGPoint old = Pointer(), click = CGPointMake(CGRectGetMinX(chromeBox)+25,CGRectGetMinY(chromeBox)+60);
                Send(@"native",sky,source,chromePID,WID(row),chromeBox,kCGEventLeftMouseDown,click,old,old,Now());
                Pump(.10);
                Send(@"native",sky,source,chromePID,WID(row),chromeBox,kCGEventLeftMouseUp,click,click,click,Now());
                Pump(.10);
                CGWarpMouseCursorPosition(old);
            }
            Pump(.08);
        }
        if (!row || Front() != chromePID) {
            Log(@"mouse-peer-gate", @{@"pid":@(chromePID), @"front":@(Front()), @"window":@(row != nil)});
            return false;
        }
        chromeWID = destWID = WID(row);
        destPID = chromePID;
    }
    if (passiveDrop) {
        destBox = CGRectMake(720,65,495,350);
        destPID = mouseReceiver.start(destBox,path,false,true);
        NSDictionary *receiver = nil;
        for (int i = 0; destPID && i < 30 && !receiver; ++i) {
            for (NSDictionary *row in CFBridgingRelease(CGWindowListCopyWindowInfo(
                    kCGWindowListOptionOnScreenOnly,kCGNullWindowID)))
                if ([row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == destPID &&
                    CGRectEqualToRect(Bounds(row),destBox)) { receiver = row; break; }
            if (!receiver) Pump(.08);
        }
        if (!receiver) { Log(@"phase28-passive-gate"); return false; }
        destWID = WID(receiver);
        target = CGPointMake(CGRectGetMidX(destBox),CGRectGetMidY(destBox));
    } else if (![destination isEqual:@"chrome"] && !sameApp) {
        bool text = [destination isEqual:@"text"];
        id window = text
            ? DisposableWindow(@"com.apple.TextEdit", config[@"destinationTitle"], destPID,
                               separateDisplay ? CGPointMake(ai.x-200,ai.y+110) : CGPointMake(720,65), CGSizeMake(495,350))
            : FinderWindowForPath(config[@"finderDestination"], config[@"finderMarker"], destPID,
                                  CGPointMake(720,65), CGSizeMake(495,350));
        if (!text) finderWindow = window;
        Pump(.25);
        destBox = AXBounds(window);
        NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
                 kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
        NSArray *matches = [windows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:
            ^BOOL(NSDictionary *row, NSDictionary *) {
                return [row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == destPID &&
                    [row[(__bridge NSString *)kCGWindowLayer] intValue] == 0 && CGRectEqualToRect(destBox,Bounds(row));
            }]];
        if (matches.count == 1) destWID = WID(matches.firstObject);
        if (text) editor = FindAX(window,@"AXTextArea",6);
        CGRect area = text ? AXBounds(editor) : destBox;
        if (!window || CGRectIsNull(area) || destWID == chromeWID) {
            Log(@"proxy-file-destination-gate", @{@"window":@(window != nil), @"editor":@(editor != nil),
                @"windowMatches":@(destWID != chromeWID), @"destination":destination});
            return false;
        }
        target = CGPointMake(text || finderCentered ? CGRectGetMidX(area) : CGRectGetMaxX(area)-70, CGRectGetMidY(area));
        if (!text) {
            for (NSDictionary *row in windows) {
                if ([row[(__bridge NSString *)kCGWindowLayer] intValue] != 0 ||
                    !CGRectContainsPoint(Bounds(row),target)) continue;
                AXUIElementRef system = AXUIElementCreateSystemWide(), hit = nullptr;
                AXUIElementSetMessagingTimeout(system,.25);
                AXError status = AXUIElementCopyElementAtPosition(system,target.x,target.y,&hit);
                pid_t hitPID = 0;
                if (hit) AXUIElementGetPid(hit,&hitPID);
                NSString *role = hit ? ReadAX(hit,kAXRoleAttribute) : nil;
                Log(@"proxy-finder-target", @{@"point":XY(target), @"window":@(WID(row)), @"expected":@(destWID),
                    @"axStatus":@(status), @"axPID":@(hitPID), @"finderPID":@(destPID), @"role":role ?: @""});
                if (hit) CFRelease(hit);
                CFRelease(system);
                if (WID(row) != destWID || (hitPID && hitPID != destPID)) return false;
                break;
            }
        }
    }
    CGRect targetDisplay = separateDisplay ? CGDisplayBounds([config[@"display"] unsignedIntValue]) : primary;
    if (finderWindow && finderForeground) {
        CGPoint old = Pointer();
        Send(@"native",sky,source,destPID,destWID,destBox,kCGEventMouseMoved,target,old,old,Now());
        Pump(.10);
        Send(@"native",sky,source,destPID,destWID,destBox,kCGEventLeftMouseDown,target,target,target,Now());
        Pump(.08);
        Send(@"native",sky,source,destPID,destWID,destBox,kCGEventLeftMouseUp,target,target,target,Now());
        Pump(.25);
        CGWarpMouseCursorPosition(old);
        Log(@"proxy-finder-foreground", @{@"front":@(Front()), @"finderPID":@(destPID)});
    }
    id humanEditor = nil;
    CGPoint imePoint = ReadPoint(page[@"ime"]);
    imePoint.x += origin.x; imePoint.y += origin.y;
    if (textHuman25) {
        id window = DisposableWindow(@"com.apple.TextEdit",config[@"humanTitle"],chromePID,
                                     CGPointMake(70,65),CGSizeMake(495,350));
        humanEditor = FindAX(window,@"AXTextArea",6);
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:chromePID];
        [app activateWithOptions:0];
        if (window && destPID == chromePID)
            AXUIElementPerformAction((__bridge AXUIElementRef)window,kAXRaiseAction);
        Pump(.25);
        chromeWID = 0;
        chromeBox = AXBounds(window);
        for (NSDictionary *row in CFBridgingRelease(CGWindowListCopyWindowInfo(
                kCGWindowListOptionOnScreenOnly,kCGNullWindowID))) {
            if ([row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == chromePID &&
                [row[(__bridge NSString *)kCGWindowLayer] intValue] == 0 &&
                CGRectEqualToRect(chromeBox,Bounds(row))) {
                chromeWID = WID(row);
                break;
            }
        }
        CGRect first = TextGlyph(humanEditor,4), last = TextGlyph(humanEditor,14);
        CGRect final = TextGlyph(humanEditor,18);
        if (!window || !humanEditor || !chromeWID || CGRectIsNull(first) ||
            CGRectIsNull(last) || CGRectIsNull(final)) {
            Log(@"phase25-text-gate", @{@"window":@(window != nil), @"editor":@(humanEditor != nil)});
            return false;
        }
        hover = humanStart = CGPointMake(CGRectGetMinX(first)+2,CGRectGetMidY(first));
        humanEnd = CGPointMake(CGRectGetMaxX(last)-2,CGRectGetMidY(last));
        next = CGPointMake(CGRectGetMinX(first)-2,CGRectGetMidY(first));
        imePoint = CGPointMake(CGRectGetMaxX(final)+20,CGRectGetMidY(final));
    }
    pid_t expectedFront = finderForeground ? destPID : chromePID;
    if (!sky.available() || !CGRectContainsPoint(targetDisplay,target) || !CGRectContainsPoint(destBox,target) ||
        !CGRectContainsPoint(chromeBox,next) || !CGRectContainsPoint(chromeBox,hover) || Front() != expectedFront) {
        Log(@"proxy-file-geometry-gate", @{@"target":XY(target), @"primary":@(CGRectContainsPoint(primary,target)),
            @"insideWindow":@(CGRectContainsPoint(destBox,target)), @"chromeFront":@(Front() == chromePID), @"bounds":XY(destBox.origin)});
        return false;
    }
    ProxyDrag *delegate = [ProxyDrag new];
    dispatch_semaphore_t started25 = dispatch_semaphore_create(0);
    delegate.reject = phase26 && [mode containsString:@"-reject-"];
    bool watchFocus = phase27 && [mode containsString:@"-ax-"];
    if (phase26) delegate.sampleFront = ^(NSString *stage) {
        NSMutableArray *order = [NSMutableArray array];
        for (NSDictionary *row in CFBridgingRelease(CGWindowListCopyWindowInfo(
                kCGWindowListOptionOnScreenOnly,kCGNullWindowID))) {
            CGWindowID wid = WID(row);
            if (wid == chromeWID || wid == destWID) [order addObject:@(wid)];
        }
        Log(@"phase26-front", @{@"phase":stage, @"front":@(Front()), @"humanPID":@(chromePID),
            @"destinationPID":@(destPID), @"humanWindow":@(chromeWID), @"destinationWindow":@(destWID), @"order":order});
        if (watchFocus) {
            pid_t before = Front();
            id human = FocusedWindowID(chromePID);
            id dest = destPID == chromePID ? human : FocusedWindowID(destPID);
            Log(@"phase27-focus", @{@"phase":stage, @"frontBefore":@(before), @"frontAfter":@(Front()),
                @"humanFocused":human, @"destinationFocused":dest});
        }
    };
    FinderFileTrace finderTrace{};
    if (finderWindow && phase21) finderTrace.start(path);
    DragEventTrace eventTrace;
    if (phase20 || phase21 || finderWindow) {
        CGEventSourceSetUserData(source,dragTraceTag);
        eventTrace.start(finderWindow ? destPID : chromePID);
    }
    if (promise) delegate.promisePath = path;
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    id activation = phase26 ? [workspace addObserverForName:NSWorkspaceDidActivateApplicationNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
            NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
            Log(@"phase26-activation", @{@"pid":@(app.processIdentifier), @"bundle":app.bundleIdentifier ?: @""});
        }] : nil;
    CoreDragMotion coreMotion;
    if ((core || input) && (!coreMotion.load() || (input && !coreMotion.input))) {
        Log(@"proxy-file-core-gate");
        if (activation) [workspace removeObserver:activation];
        return false;
    }
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSTask *peerTask = peer ? [NSTask new] : nil;
    if (peer) {
        CGPoint peerTarget = ReadPoint(page[@"fileDrop"]);
        peerTarget.x += origin.x; peerTarget.y += origin.y;
        NSDictionary *settings = @{@"start":XY(CGPointMake(ai.x,ai.y+125)),
            @"target":XY(separatePeer ? target : peerTarget), @"path":path, @"separate":@(separatePeer)};
        NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
        peerTask.executableURL = [NSURL fileURLWithPath:NSProcessInfo.processInfo.arguments.firstObject];
        peerTask.arguments = @[@"--drag-peer",[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]];
        peerTask.standardOutput = NSFileHandle.fileHandleWithStandardOutput;
    }
    void (^launchPeer)(void) = ^{
        NSError *error = nil;
        BOOL launched = [peerTask launchAndReturnError:&error];
        Log(@"peer-launch", @{@"ok":@(launched), @"pid":@(launched ? peerTask.processIdentifier : 0),
            @"error":@(error.code)});
    };
    CGPoint parked = Pointer();
    const Route *route = &sky;
    NSRunningApplication *humanApp = reactivate ? [NSRunningApplication runningApplicationWithProcessIdentifier:chromePID] : nil;
    Log(@"comparison-begin", @{@"target":XY(target), @"destination":destination,
        @"inputPID":@(chromePID), @"wallSeconds":@(NSDate.date.timeIntervalSince1970)});
    const char *trace = getenv("PARACHUTE_DRAG_TRACE");
    if (trace && ([@(trace) isEqual:@"observe"] || [@(trace) isEqual:@"session-start"] ||
            ([@(trace) isEqual:@"override"] && input))) {
        Log(@"proxy-file-trace-ready", @{@"pid":@(getpid()), @"destinationPID":@(destPID)});
        sleep(6);
    }
    void (^feed)(NSInteger, int, CGPoint, bool) = ^(NSInteger mouseNumber, int step, CGPoint p, bool release) {
        CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
            if (delegate.ended) return;
            logicalDrag.point = p;
            void *drag = coreMotion.current();
            int status = drag ? coreMotion.input(drag,&LogicalDragInput::Sample,&logicalDrag) : -1;
            Log(@"proxy-file-input", @{@"step":@(step), @"active":@(drag != nullptr), @"status":@(status),
                @"point":XY(p), @"samples":@(logicalDrag.samples), @"buttonReads":@(logicalDrag.buttonReads),
                @"pointReads":@(logicalDrag.pointReads), @"release":@(release), @"front":@(Front())});
            NSEvent *event = DragMouse(release ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged,
                NSMakePoint(120+p.x-ai.x,80-p.y+ai.y),panelWID,mouseNumber);
            CGEventRef cg = event.CGEvent;
            if (cg) {
                CGEventSetLocation(cg,p);
                if (phase20) CGEventSetIntegerValueField(cg,kCGEventSourceUserData,dragTraceTag+1+step);
            }
            [NSApp postEvent:event atStart:NO];
            if (watchFocus) delegate.sampleFront(release ? @"release-posted" : @"motion-posted");
        });
        CFRunLoopWakeUp(CFRunLoopGetMain());
    };
    void (^sampleHuman)(NSString *, int) = ^(NSString *phase, int step) {
        if (!humanEditor) return;
        CFRange range = {};
        bool sampled = ReadAXValue(humanEditor,kAXSelectedTextRangeAttribute,kAXValueTypeCFRange,range);
        auto ax = (__bridge AXUIElementRef)humanEditor;
        Log(@"phase25-text-human", @{@"phase":phase, @"step":@(step),
            @"range":sampled ? @[@(range.location),@(range.length)] : NSNull.null,
            @"selection":ReadAX(ax,kAXSelectedTextAttribute) ?: NSNull.null,
            @"value":ReadAX(ax,kAXValueAttribute) ?: NSNull.null, @"front":@(Front() == chromePID)});
    };
    void (^sampleMarked)(NSString *) = ^(NSString *stage) {
        if (!humanEditor) return;
        sampleHuman(stage,0);
        auto ax = (__bridge AXUIElementRef)humanEditor;
        NSMutableDictionary *attrs = [NSMutableDictionary dictionary];
        for (NSString *name in @[@"AXMarkedTextRange",@"AXMarkedTextMarkerRange",@"AXSelectedTextMarkerRange"]) {
            CFTypeRef value = nullptr;
            AXError error = AXUIElementCopyAttributeValue(ax,(__bridge CFStringRef)name,&value);
            CFRange range = {};
            attrs[name] = !error && value && CFGetTypeID(value) == AXValueGetTypeID() &&
                AXValueGetValue((AXValueRef)value,kAXValueTypeCFRange,&range)
                ? @[@(range.location),@(range.length)] : @[@(error),@(value != nullptr)];
            if (value) CFRelease(value);
        }
        Log(@"phase26-marked-ax", @{@"phase":stage, @"attrs":attrs});
    };
    if (!phase26 || (!humanEditor && ![mode containsString:@"-owned-"])) sampleMarked = nil;
    AXObserverRef caretObserver = nullptr;
    if (releaseToken && humanEditor) {
        auto status = AXObserverCreate(chromePID,ObserveCaret,&caretObserver);
        if (!status) {
            status = AXObserverAddNotification(caretObserver,(__bridge AXUIElementRef)humanEditor,
                kAXSelectedTextChangedNotification,nullptr);
            if (!status) CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(caretObserver),
                kCFRunLoopCommonModes);
        }
        Log(@"phase28-caret-observer", @{@"status":@(status)});
    }
    void (^drive)(NSInteger, NSInteger) = ^(NSInteger sequence, NSInteger mouseNumber) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
            CGPoint last = ai, home = parked;
            CGPoint lastSame = humanStart;
            bool sameHeld = false;
            void (^sendSame)(int, CGEventType, CGPoint, CGPoint, bool) =
                ^(int tick, CGEventType type, CGPoint point, CGPoint previous, bool held) {
                    uint64_t sent = Now();
                    Send(@"sky-meta",*route,source,chromePID,chromeWID,chromeBox,type,point,previous,point,411);
                    Log(@"proxy-thumb-input", @{@"tick":@(tick), @"type":@(type), @"sendNs":@(sent),
                        @"hold":@(held), @"client":XY(CGPointMake(point.x-origin.x,point.y-origin.y)),
                        @"system":XY(Pointer()), @"shared":ButtonSample()});
                };
            int beginAI = primed || [mode containsString:@"-before-"] ? 0 : 4;
            int endAI = pauseFeed ? 23 : [mode containsString:@"-early-"] ? 10 : 14;
            for (int step = 0; step <= (pauseFeed ? 24 : scheduled ? 15 : 10); ++step) {
                if (peer && !peerOnly && !separatePeer && step == 2) launchPeer();
                if (scheduled) {
                    if (logicalMotion && step <= 12) {
                        double f = step/12.0;
                        CGPoint point = CGPointMake(round(ai.x+(target.x-ai.x)*f),round(ai.y+(target.y-ai.y)*f));
                        CFRunLoopPerformBlock(CFRunLoopGetMain(),kCFRunLoopCommonModes, ^{
                            view.held = true;
                            NSEvent *logicalEvent = DragMouse(NSEventTypeLeftMouseDragged,
                                NSMakePoint(120+point.x-ai.x,80-point.y+ai.y),panelWID,411);
                            [view mouseDragged:logicalEvent];
                            Log(@"proxy-file-logical-motion", @{@"step":@(step), @"point":XY(point),
                                @"held":@(view.held), @"system":XY(Pointer())});
                            if (step == 12) view.held = false;
                        });
                        CFRunLoopWakeUp(CFRunLoopGetMain());
                    }
                    if (input && !separatePeer && !logicalOnly && step == (deferred ? 13 : beginAI))
                        [NSApp postEvent:DragMouse(NSEventTypeLeftMouseDown,NSMakePoint(120,80),panelWID,411) atStart:NO];
                    if (primed && !separatePeer && step == 1) feed(mouseNumber,step,CGPointMake(ai.x+12,ai.y),false);
                    if (sameThumb && step == beginAI) {
                        lastSame = step == 0 ? humanStart : home;
                        sameHeld = true;
                        sendSame(step,kCGEventLeftMouseDown,lastSame,lastSame,sameHeld);
                    }
                    if (step >= 2 && step <= 12) {
                        int phase = step - 2;
                        double f = fmin(1,phase/9.0);
                        CGPoint p = CGPointMake(round(humanStart.x+(humanEnd.x-humanStart.x)*f),
                                                round(humanStart.y+(humanEnd.y-humanStart.y)*f));
                        CGEventType type = phase == 0 ? kCGEventLeftMouseDown :
                            phase == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                        if (phase == 0) {
                            if (humanApp) {
                                BOOL activated = [humanApp activateWithOptions:0];
                                Log(@"proxy-file-reactivate", @{@"activated":@(activated), @"front":@(Front())});
                            }
                            Send(@"native",*route,source,chromePID,chromeWID,chromeBox,kCGEventMouseMoved,p,home,home,Now());
                            usleep(25000);
                        }
                        uint64_t sent = Now();
                        Send(@"native",*route,source,chromePID,chromeWID,chromeBox,type,p,home,home,sent);
                        home = p;
                        usleep(45000);
                        Log(@"comparison-human", @{@"step":@(phase), @"tick":@(step), @"type":@(type), @"point":XY(p),
                            @"client":XY(CGPointMake(p.x-origin.x,p.y-origin.y)), @"sendNs":@(sent),
                            @"system":XY(Pointer()), @"buttons":ButtonSample(), @"front":@(Front() == chromePID)});
                    } else {
                        usleep(45000);
                    }
                    if (input && !separatePeer && !logicalOnly && step >= (pauseFeed ? 13 : 5) &&
                        step <= endAI && !deferred) {
                        double f = pauseFeed ? fmin(1,(step-12)/10.0) : fmin(1,(step-4)/5.0);
                        CGPoint p = CGPointMake(round(ai.x+(target.x-ai.x)*f),round(ai.y+(target.y-ai.y)*f));
                        feed(mouseNumber,step,p,step == endAI);
                    }
                    if (sameHeld && step >= 5 && step <= endAI) {
                        double f = fmin(1,(step-4)/5.0);
                        CGPoint p = CGPointMake(round(humanStart.x+(humanEnd.x-humanStart.x)*f/3),
                                                round(humanStart.y));
                        sameHeld = step != endAI;
                        sendSame(step,sameHeld ? kCGEventLeftMouseDragged : kCGEventLeftMouseUp,p,lastSame,sameHeld);
                        lastSame = p;
                    }
                    usleep(90000);
                    continue;
                }
                if ((overlap || humanOnly) && !peer) {
                    CGPoint p = CGPointMake(round(hover.x+step*6),round(hover.y));
                    CGEventType humanType = kCGEventMouseMoved;
                    if (humanDrag || humanSelection) {
                        double f = fmin(1,step/9.0);
                        p = CGPointMake(round(humanStart.x+(humanEnd.x-humanStart.x)*f),
                                        round(humanStart.y+(humanEnd.y-humanStart.y)*f));
                        humanType = step == 0 ? kCGEventLeftMouseDown :
                            step == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                    }
                    uint64_t sent = Now();
                    if (humanType == kCGEventLeftMouseDown) {
                        Send(@"native",*route,source,chromePID,chromeWID,chromeBox,kCGEventMouseMoved,p,home,home,sent);
                        usleep(25000);
                        sent = Now();
                    }
                    Send(@"native",*route,source,chromePID,chromeWID,chromeBox,humanType,p,home,home,sent);
                    home = p;
                    usleep(65000);
                    Log(@"comparison-human", @{@"step":@(step), @"type":@(humanType), @"point":XY(p),
                        @"client":XY(CGPointMake(p.x-origin.x,p.y-origin.y)), @"sendNs":@(sent),
                        @"system":XY(Pointer()), @"buttons":ButtonSample(), @"front":@(Front() == chromePID)});
                }
                if (semantic) {
                    if (step == 5) {
                        if (editor) {
                            auto element = (__bridge AXUIElementRef)editor;
                            NSString *fixture = @"Parachute drop destination\n";
                            id value = ReadAX(element,kAXValueAttribute);
                            AXError status = [value isEqual:fixture]
                                ? AXUIElementSetAttributeValue(element,kAXValueAttribute,
                                    (__bridge CFStringRef)[fixture stringByAppendingString:path]) : kAXErrorIllegalArgument;
                            Log(@"proxy-file-semantic", @{@"axStatus":@(status)});
                        } else {
                            NSString *output = [config[@"finderDestination"] stringByAppendingPathComponent:path.lastPathComponent];
                            BOOL copied = [NSFileManager.defaultManager copyItemAtPath:path toPath:output error:nullptr];
                            Log(@"proxy-file-semantic", @{@"copied":@(copied)});
                        }
                    }
                    usleep(85000);
                } else if (!humanOnly && !logicalOnly) {
                    double f = fmin(1,(step+1)/10.0);
                    CGPoint p = CGPointMake(round(ai.x+(target.x-ai.x)*f),round(ai.y+(target.y-ai.y)*f));
                    CGEventType type = step == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                    if (finderWindow && step == 0) p = CGPointMake(ai.x+16,ai.y);
                    if (native) {
                        Send(@"native",*route,source,destPID,destWID,destBox,type,p,last,last,sequence);
                    } else if (input) {
                        feed(mouseNumber,step,p,step == 10);
                    } else {
                        if (core) {
                            p = step == 0 ? CGPointMake(ai.x+12,ai.y) :
                                CGPointMake(target.x-(step < 9 ? 15-step : 0),target.y);
                            CFRunLoopPerformBlock(CFRunLoopGetMain(), kCFRunLoopCommonModes, ^{
                                if (delegate.ended) return;
                                void *drag = coreMotion.current();
                                if (!drag) {
                                    Log(@"proxy-file-core", @{@"step":@(step), @"active":@NO});
                                    return;
                                }
                                CGPoint mouse = {}, pinned = {};
                                int status = coreMotion.set(drag,p);
                                int read = coreMotion.get(drag,&mouse,&pinned);
                                Log(@"proxy-file-core", @{@"step":@(step), @"active":@YES, @"status":@(status),
                                    @"read":@(read), @"mouse":XY(mouse), @"pinned":XY(pinned), @"target":XY(p)});
                            });
                            CFRunLoopWakeUp(CFRunLoopGetMain());
                        }
                        if (CGRectContainsPoint(destBox,p))
                            Send(@"sky-meta",*route,source,destPID,destWID,destBox,type,p,last,last,sequence);
                        [NSApp postEvent:DragMouse(step == 10 ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged,
                            NSMakePoint(120+p.x-ai.x,80-p.y+ai.y),panelWID,mouseNumber) atStart:NO];
                    }
                    last = p;
                    usleep(step == 9 ? (finderWindow ? 900000 : 400000) : 85000);
                    Log(@"proxy-file-step", @{@"step":@(step), @"point":XY(p), @"system":XY(Pointer()),
                        @"humanPoint":XY(home), @"buttons":ButtonSample()});
                } else {
                    usleep(step == 9 && (humanDrag || humanSelection) ? 400000 : 85000);
                }
            }
            if (!deferred) dispatch_semaphore_signal(done);
        });
    };
    if (logicalOnly) {
        logicalDrag = {ai,false,true,0,0,0};
        Log(@"proxy-file-logical-down", @{@"shared":ButtonSample()});
    }
    if (separatePeer) {
        launchPeer();
        if (overlap) {
            Pump(.40);
            drive(0,0);
        } else {
            dispatch_semaphore_signal(done);
        }
    } else if (peerOnly) {
        launchPeer();
        dispatch_semaphore_signal(done);
    } else if ((humanOnly && !imeContinuity25 && !textHuman25 && !phase26) || semantic || sameThumb || logicalOnly) {
        drive(0,0);
    } else {
        __weak FileDragSource *dragView = view;
        void (^startDrag)(NSEvent *) = ^(NSEvent *event) {
            delegate.ended = NO;
            if (input) {
                logicalDrag = {ai,true,true,0,0,0};
#if defined(PARACHUTE_DRAG_INPUT)
                if (!trace || [@(trace) isEqual:@"session-start"]) SetDragButtonReader(ReadLogicalDragButton);
                delegate.onEnd = ^{ SetDragButtonReader(nullptr); };
#endif
                if (scheduled) Log(@"proxy-file-logical-down", @{@"shared":ButtonSample()});
            }
            id<NSPasteboardWriting> payload = promise
                ? [[NSFilePromiseProvider alloc] initWithFileType:@"public.plain-text" delegate:delegate]
                : [NSURL fileURLWithPath:path];
            NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:payload];
            [item setDraggingFrame:NSMakeRect(120,80,24,24) contents:NSCursor.arrowCursor.image];
            if (delegate.sampleFront) delegate.sampleFront(@"before-start");
            NSDraggingSession *session = [dragView beginDraggingSessionWithItems:@[item] event:event source:delegate];
            if (phase24NoAnimation) session.animatesToStartingPositionsOnCancelOrFail = NO;
            if (phase24Formation) session.draggingFormation = NSDraggingFormationStack;
            Log(@"proxy-file-session", @{@"created":@(session != nil),
                @"sequence":@(session.draggingSequenceNumber), @"mouseNumber":@(event.eventNumber)});
            if (timing25) {
                if (session) Log(@"phase25-b-start", @{@"os":@YES, @"buttons":Phase25Buttons()});
                dispatch_semaphore_signal(started25);
            }
            if (phase25 && !timing25 && session) {
                uint64_t created = Now();
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW,60000000),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                    FocusSample(@"before",chromeWID,created);
                    if (delayedFocus) {
                        int status = ReassertFront(chromeWID,focusRequest);
                        FocusSample(@"after",chromeWID,created,status);
                        dispatch_after(dispatch_time(DISPATCH_TIME_NOW,90000000),dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                            FocusSample(@"settled",chromeWID,created);
                        });
                    }
                });
            }
            if (phase24Reassert && session) {
                int status = ReassertFront(chromeWID);
                Log(@"proxy-file-reassert", @{@"status":@(status), @"front":@(Front()), @"window":@(chromeWID)});
            }
            if (!scheduled) drive(session.draggingSequenceNumber,event.eventNumber);
            NSInteger eventNumber = event.eventNumber;
            if (deferred) dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{
                for (int step = 1; step <= 11; ++step) {
                    double f = fmin(1,step/10.0);
                    feed(eventNumber,step,CGPointMake(round(ai.x+(target.x-ai.x)*f),
                        round(ai.y+(target.y-ai.y)*f)),step == 11);
                    usleep(step == 10 ? 400000 : 85000);
                }
                dispatch_semaphore_signal(done);
            });
        };
        view.startDrag = startDrag;
        if (timing25) {
            if (ordinary25) view.startDrag = nil;
            dispatch_group_t gestures = dispatch_group_create();
            dispatch_semaphore_t marked = dispatch_semaphore_create(0);
            dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0);
            if (!humanOnly) dispatch_group_async(gestures,queue,^{
                if (imeContinuity25 && dispatch_semaphore_wait(marked,dispatch_time(DISPATCH_TIME_NOW,2*NSEC_PER_SEC)))
                    return;
                if (offset25 < 0) usleep((25-offset25)*1000);
                for (int stroke = 1; stroke <= (twoStrokes25 ? 2 : 1); ++stroke) {
                    if (stroke == 2) usleep(320000);
                    NSInteger number = 410+stroke;
                    CFRunLoopPerformBlock(CFRunLoopGetMain(),kCFRunLoopCommonModes,^{
                        if (!ordinary25 && stroke == 2) view.startDrag = startDrag;
                        if (ordinary25) Log(@"phase25-b-start", @{@"os":@NO, @"buttons":Phase25Buttons()});
                        [view mouseDown:DragMouse(NSEventTypeLeftMouseDown,NSMakePoint(120,80),panelWID,number)];
                        if (ordinary25) dispatch_semaphore_signal(started25);
                    });
                    CFRunLoopWakeUp(CFRunLoopGetMain());
                    for (int step = 1; step <= 11; ++step) {
                        usleep(step == 1 ? 145000 : 125000);
                        bool release = step == 11;
                        if (ordinary25) {
                            CFRunLoopPerformBlock(CFRunLoopGetMain(),kCFRunLoopCommonModes,^{
                                NSEvent *event = DragMouse(release ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDragged,
                                    NSMakePoint(120+step*4,80+step+stroke-1),panelWID,number);
                                if (release) [view mouseUp:event]; else [view mouseDragged:event];
                                Log(@"phase25-b-local", @{@"stroke":@(stroke), @"step":@(step), @"point":XY(event.locationInWindow),
                                    @"held":@(view.held), @"buttons":Phase25Buttons(), @"system":XY(Pointer())});
                            });
                            CFRunLoopWakeUp(CFRunLoopGetMain());
                        } else {
                            if (releaseToken && step == 10) {
                                dispatch_group_enter(gestures);
                                dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW,(125+releaseOffset)*NSEC_PER_MSEC);
                                dispatch_after(deadline,queue,^{
                                    uint64_t sent = Now();
                                    pid_t front = Front();
                                    Send(@"native",*route,source,chromePID,chromeWID,chromeBox,
                                        kCGEventLeftMouseDown,next,next,next,sent);
                                    Log(@"phase28-next-down", @{@"sendNs":@(sent), @"offsetMs":@(releaseOffset),
                                        @"frontBefore":@(front), @"point":XY(next)});
                                    usleep(85000);
                                    Send(@"native",*route,source,chromePID,chromeWID,chromeBox,
                                        kCGEventLeftMouseUp,next,next,next,Now());
                                    dispatch_group_leave(gestures);
                                });
                            }
                            double f = fmin(1,(step-1)/7.0);
                            feed(number,step,CGPointMake(round(ai.x+12+(target.x-ai.x-12)*f),
                                                      round(ai.y+(target.y-ai.y)*f)),release);
                        }
                    }
                }
            });
            if (imeContinuity25) {
                if (CGRectContainsPoint(chromeBox,imePoint))
                    ComposeJapanese(sky,source,chromePID,chromeWID,chromeBox,imePoint,^{
                        Log(@"phase25-ime-overlap", @{@"front":@(Front())});
                        dispatch_semaphore_signal(marked);
                        Pump(twoStrokes25 ? 3.65 : .22);
                        sampleHuman(@"before-return",0);
                    },twoStrokes25,sampleMarked,[mode containsString:@"-cancel-"],
                    [mode containsString:@"-kana-"],false,phase27,[mode containsString:@"-owned-"],phase28 ? mode : nil);
                sampleHuman(@"after-ime",0);
            } else dispatch_group_async(gestures,queue,^{
                CGPoint home = parked;
                Send(@"native",*route,source,chromePID,chromeWID,chromeBox,kCGEventMouseMoved,humanStart,home,home,Now());
                if (!humanOnly && offset25 >= 0) {
                    if (dispatch_semaphore_wait(started25,dispatch_time(DISPATCH_TIME_NOW,NSEC_PER_SEC))) return;
                    usleep(offset25*1000);
                } else usleep(25000);
                home = humanStart;
                for (int step = 0; step <= 10; ++step) {
                    double f = fmin(1,step/9.0);
                    CGPoint point = CGPointMake(round(humanStart.x+(humanEnd.x-humanStart.x)*f),
                                                round(humanStart.y+(humanEnd.y-humanStart.y)*f));
                    CGEventType type = step == 0 ? kCGEventLeftMouseDown :
                        step == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                    uint64_t sent = Now();
                    Send(@"native",*route,source,chromePID,chromeWID,chromeBox,type,point,home,home,sent);
                    home = point;
                    usleep(45000);
                    Log(@"comparison-human", @{@"step":@(step), @"type":@(type), @"point":XY(point),
                        @"client":XY(CGPointMake(point.x-origin.x,point.y-origin.y)), @"sendNs":@(sent),
                        @"system":XY(Pointer()), @"buttons":Phase25Buttons(), @"front":@(Front() == chromePID)});
                    if (humanEditor) CFRunLoopPerformBlock(CFRunLoopGetMain(),kCFRunLoopCommonModes,^{
                        sampleHuman(@"gesture",step);
                    });
                    usleep(90000);
                }
            });
            dispatch_group_notify(gestures,queue,^{ dispatch_semaphore_signal(done); });
        } else if (scheduled) {
            drive(0,411);
        } else if (native) {
            Send(@"native",sky,source,getpid(),panelWID,CGRectNull,kCGEventMouseMoved,ai,parked,parked,Now());
            Pump(.1);
            Send(@"native",sky,source,getpid(),panelWID,CGRectNull,kCGEventLeftMouseDown,ai,ai,ai,Now());
        } else {
            [NSApp postEvent:DragMouse(NSEventTypeLeftMouseDown,NSMakePoint(120,80),panelWID,411) atStart:NO];
        }
    }
    uint64_t till = Now()+5000000000;
    bool finished = false;
    while (Now() < till && !(finished = dispatch_semaphore_wait(done,DISPATCH_TIME_NOW) == 0)) Pump(.03);
    if (peer) {
        uint64_t peerDeadline = Now()+4000000000;
        while (peerTask.running && Now() < peerDeadline) Pump(.03);
        if (peerTask.running) [peerTask terminate];
    }
    view.startDrag = nil;
    Pump(.25);
    if (input) {
#if defined(PARACHUTE_DRAG_INPUT)
        SetDragButtonReader(nullptr);
#endif
        logicalDrag.active = false;
        Log(@"proxy-file-input-end", @{@"samples":@(logicalDrag.samples), @"buttonReads":@(logicalDrag.buttonReads),
            @"pointReads":@(logicalDrag.pointReads)});
    }
    NSString *copiedPath = [config[@"finderDestination"] stringByAppendingPathComponent:path.lastPathComponent];
    if (finderWindow)
        for (int i = 0; i < 40 && (!delegate.ended ||
            (delegate.operation == NSDragOperationCopy && ![NSFileManager.defaultManager fileExistsAtPath:copiedPath])); ++i)
            Pump(.1);
    NSString *value = editor ? ReadAX((__bridge AXUIElementRef)editor,kAXValueAttribute) : nil;
    BOOL pathInserted = [value containsString:path];
    BOOL fileCopied = [destination isEqual:@"finder"] &&
        [[NSFileManager.defaultManager contentsAtPath:copiedPath] isEqual:[NSData dataWithContentsOfFile:path]];
    if (finderWindow && phase21) {
        finderTrace.flush();
        NSMutableArray *files = [NSMutableArray array];
        NSString *folder = config[@"finderDestination"];
        NSData *bytes = [NSData dataWithContentsOfFile:path];
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:folder error:nil]) {
            if (![name hasPrefix:@"."]) [files addObject:@{@"name":name,
                @"exactBytes":@([bytes isEqual:[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:name]]])}];
        }
        Log(@"finder-file-readback", @{@"folder":folder, @"sourceExists":@(bytes != nil), @"files":files});
    }
    Log(@"proxy-file-result", @{@"finished":@(finished), @"sessionEnded":@(delegate.ended),
        @"operation":@(delegate.operation), @"pathInserted":@(pathInserted), @"fileCopied":@(fileCopied)});
    if (phase27 && [mode containsString:@"-refront-"] && delegate.ended &&
        delegate.operation == NSDragOperationCopy && Front() != chromePID) {
        int status = ReassertFront(chromeWID,FocusRequest::WithOptions);
        Log(@"phase27-refront", @{@"status":@(status), @"front":@(Front()), @"window":@(chromeWID)});
        Pump(.12);
    }
    if (!humanOnly && !sameThumb && !peerOnly && finished && (delegate.ended || semantic || ordinary25)) {
        NSInteger prior = view.count;
        [view mouseDown:DragMouse(NSEventTypeLeftMouseDown,NSMakePoint(120,80),panelWID,412)];
        [view mouseUp:DragMouse(NSEventTypeLeftMouseUp,NSMakePoint(120,80),panelWID,412)];
        Log(@"proxy-file-next", @{@"handled":@(view.count == prior+1)});
    }
    bool nextAllowed = finished && (phase26 || Front() == chromePID);
    if (!releaseToken && (humanOnly || overlap) && (!peer || separatePeer)) {
        if (delegate.sampleFront) delegate.sampleFront(@"before-next");
        Log(@"proxy-file-human-next", @{@"dispatched":@(nextAllowed),
            @"frontPID":@(Front()), @"chromePID":@(chromePID), @"shared":ButtonSample()});
    }
    if (releaseToken) sampleHuman(@"next",0);
    if (!releaseToken && (humanOnly || overlap) && (!peer || separatePeer) && nextAllowed) {
        for (CGEventType type : {kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp}) {
            Send(@"native",sky,source,chromePID,chromeWID,chromeBox,type,next,next,next,Now());
            Pump(.085);
        }
        sampleHuman(@"next",0);
        if (watchFocus) delegate.sampleFront(@"after-next");
        if (timing25 && !imeContinuity25 && CGRectContainsPoint(chromeBox,imePoint)) {
            ComposeJapanese(sky,source,chromePID,chromeWID,chromeBox,imePoint,nil,false,sampleMarked,false,false,phase26);
            sampleHuman(@"after-ime",0);
        }
    }
    if (finderWindow) {
        id button = ReadAX((__bridge AXUIElementRef)finderWindow,kAXCloseButtonAttribute);
        if (button) AXUIElementPerformAction((__bridge AXUIElementRef)button,kAXPressAction);
    }
    if (phase20 || phase21 || finderWindow) CGEventSourceSetUserData(source,0);
    if (caretObserver) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(caretObserver),kCFRunLoopCommonModes);
        CFRelease(caretObserver);
    }
    if (activation) [workspace removeObserver:activation];
    bool healthy = finished && (humanOnly || logicalOnly || sameThumb || ordinary25 ||
        (separatePeer ? peerTask.processIdentifier > 0 && !peerTask.running && peerTask.terminationStatus == 0 :
            peerOnly || delegate.ended) ||
        (semantic && (pathInserted || fileCopied)));
    Log(@"comparison-end", @{@"healthy":@(healthy)});
    return healthy;
}

static bool WarpRoundTrip(const Route &sky, CGEventSourceRef source, pid_t pid, CGWindowID wid,
                          CGRect box, CGRect primary, CGPoint home, CGPoint ai, StreamCapture &stream) {
    home = CGPointMake(round(home.x),round(home.y));
    NSArray *points = @[XY(CGPointMake(home.x+12,home.y)), XY(CGPointMake(home.x,home.y+80)),
        XY(CGPointMake(CGRectGetMaxX(box)+35,home.y)), XY(ai)];
    for (NSArray *coordinate in points) {
        CGPoint p = ReadPoint(coordinate);
        if (!CGRectContainsPoint(primary,p) && !CGRectContainsPoint(stream.targetBounds,p)) return false;
    }
    unsigned delays[] = {0, 250, 1000, 4000};
    for (unsigned delay : delays) {
        for (NSUInteger index = 0; index < points.count; ++index) {
            if (Front() != pid || WID(ChromeWindow(pid)) != wid) return false;
            Send(@"native",sky,source,pid,wid,box,kCGEventMouseMoved,home,home,home,Now());
            Pump(.15);
            stream.countMoves = true;
            stream.untaggedMoves = 0;
            Log(@"warp-roundtrip-request", @{@"target":points[index], @"home":XY(home),
                @"class":@[@"same-element",@"same-window",@"same-display",@"virtual"][index], @"delayUs":@(delay)});
            uint64_t wait = Now();
            struct pollfd fd = {STDIN_FILENO, POLLIN, 0};
            while (poll(&fd,1,0) == 0 && Now()-wait < 500000000) Pump(.002);
            if (!(fd.revents & POLLIN) || getchar() != '+') return false;
            Pump(.10);
            stream.countMoves = false;
            Log(@"warp-roundtrip-end", @{@"untaggedMoves":@(stream.untaggedMoves), @"system":XY(Pointer())});
        }
    }
    return !stream.disabled;
}

static bool CompareGesture(NSString *mode, NSDictionary *page, const Route &sky, CGEventSourceRef source,
                           pid_t pid, CGWindowID wid, CGRect box, CGPoint origin, CGPoint ai, Counter *counter, CGRect panel,
                           CGRect primary, StreamCapture &stream, NSDictionary *config) {
    BOOL hover = [mode containsString:@"-hover-"];
    BOOL capture = [mode containsString:@"-capture-"];
    BOOL scrollbar = [mode containsString:@"-scrollbar-"];
    BOOL idle = [mode containsString:@"-idle-"];
    BOOL human = ![mode containsString:@"-only-ai-"];
    BOOL proxy = ![mode hasSuffix:@"-human"];
    BOOL relay = [mode hasSuffix:@"-stream"];
    BOOL textGesture = [mode containsString:@"-textedit-"];
    BOOL finder = [mode hasPrefix:@"compare-finder-"];
    BOOL aiFile = [mode hasPrefix:@"compare-finder-ai-"];
    BOOL aiFileOnly = aiFile && [mode containsString:@"-only-ai-"];
    BOOL aiFileHID = aiFile && (aiFileOnly || [mode hasSuffix:@"-native"]);
    BOOL aiFileTargeted = aiFile && [mode hasSuffix:@"-targeted"];
    NSString *dropTitle = config[@"comparisonDropTitle"];
    BOOL drop = dropTitle != nil && !textGesture;
    BOOL crossApp = drop || finder;
    pid_t chromePID = pid;
    CGWindowID chromeWID = wid;
    CGRect chromeBox = box;
    auto global = [&](NSArray *p) { CGPoint q = ReadPoint(p); return CGPointMake(origin.x+q.x, origin.y+q.y); };
    CGPoint start = global(drop ? page[@"drag"][0] : capture ? page[@"capture"] :
        scrollbar ? page[@"scrollbar"] : page[@"start"]);
    CGPoint end = capture ? CGPointMake(CGRectGetMaxX(box)+35, start.y) :
        global(page[@"end"]);
    CGPoint next = global(page[@"recovery"]);
    if (scrollbar) end = CGPointMake(CGRectGetMaxX(box)+35, start.y+110);
    pid_t destinationPID = 0;
    id editor = nil;
    id scroller = nil;
    auto readEditor = [&]() {
        id value = editor ? ReadAX((__bridge AXUIElementRef)editor, kAXValueAttribute) : nil;
        return [value isKindOfClass:NSString.class] ? (NSString *)value : (NSString *)nil;
    };
    if (drop) {
        CGPoint location = finder ? CGPointMake(720,70) : CGPointMake(70,65);
        id window = DisposableWindow(@"com.apple.TextEdit",dropTitle,destinationPID,location,CGSizeMake(450,290));
        editor = FindAX(window, @"AXTextArea", 6);
        auto ax = (__bridge AXUIElementRef)editor;
        CGRect editorBox = AXBounds(editor);
        if (CGRectIsNull(editorBox) ||
            ![[readEditor() stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet]
                isEqual:@"Parachute drop destination"]) {
            Log(@"comparison-drop-gate", @{@"editor":@(editor != nil), @"readback":@(readEditor() != nil)});
            return false;
        }
        end = CGPointMake(editorBox.origin.x+fmin(180,editorBox.size.width/2),
            editorBox.origin.y+fmin(65,editorBox.size.height/2));
        AXUIElementRef target = AXUIElementCreateApplication(destinationPID), hit = nullptr;
        AXUIElementSetMessagingTimeout(target, .15);
        AXError hitStatus = AXUIElementCopyElementAtPosition(target, end.x, end.y, &hit);
        bool verified = hit && CFEqual(hit, ax);
        if (hit) CFRelease(hit);
        CFRelease(target);
        Log(@"comparison-drop-target", @{@"point":XY(end), @"verified":@(verified), @"status":@(hitStatus)});
        if (!verified || CGRectContainsPoint(box, end)) return false;
    }
    if (textGesture) {
        id window = DisposableWindow(@"com.apple.TextEdit",dropTitle,pid,CGPointMake(210,500),CGSizeMake(900,520));
        editor = FindAX(window,@"AXTextArea",6);
        NSString *fixture = @"前置き｜青い空に白い雲が流れる｜後書き";
        if (!editor || ![readEditor() hasPrefix:fixture]) return false;
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        [app activateWithOptions:0];
        Pump(.3);
        NSDictionary *inventory = ChromeWindow(pid);
        wid = WID(inventory);
        box = Bounds(inventory);
        CGRect glyph = TextGlyph(editor,4), last = TextGlyph(editor,14), area = AXBounds(editor);
        if (!wid || !CGRectContainsRect(primary,box) || CGRectIsNull(area)) return false;
        if (scrollbar) {
            id scrollArea = FindAX(window,@"AXScrollArea",6);
            if (scrollArea) scroller = ReadAX((__bridge AXUIElementRef)scrollArea,kAXVerticalScrollBarAttribute);
            CGRect track = AXBounds(scroller);
            if (CGRectIsNull(track) || track.size.height < 100 || track.size.width > 32) {
                Log(@"comparison-scrollbar-gate", @{@"scroller":@(scroller != nil),
                    @"track":CGRectIsNull(track) ? @[] : @[@(track.size.width),@(track.size.height)]});
                return false;
            }
            start = CGPointMake(CGRectGetMidX(track),CGRectGetMinY(track)+5);
            end = CGPointMake(CGRectGetMaxX(box)+35,start.y+125);
        } else {
            start = CGPointMake(CGRectGetMinX(glyph)+2,CGRectGetMidY(glyph));
            end = CGPointMake(CGRectGetMaxX(last)-2,CGRectGetMidY(last));
        }
        next = CGPointMake(CGRectGetMinX(area)+80,CGRectGetMinY(area)+50);
    }
    if (finder) {
        CGPoint windowPoint = aiFile ? CGPointMake(ai.x-282, ai.y-182) : CGPointMake(80,65);
        id window = DisposableWindow(@"com.apple.finder",config[@"finderTitle"],pid,windowPoint,CGSizeMake(565,365));
        id file = FindNamedAX(window,config[@"finderFile"],9);
        if (!file) file = FindNamedAX(window,[config[@"finderFile"] stringByDeletingPathExtension],9);
        CGRect frame = AXBounds(file);
        box = AXBounds(window);
        CGRect sourceScreen = aiFile ? stream.targetBounds : primary;
        if (CGRectIsNull(frame) || !CGRectContainsRect(box,frame) || !CGRectContainsRect(sourceScreen,box)) {
            Log(@"comparison-finder-gate", @{@"namedFile":@(file != nil), @"window":@(window != nil)});
            return false;
        }
        for (NSDictionary *row in CFBridgingRelease(CGWindowListCopyWindowInfo(
                 kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
            if ([row[(__bridge NSString *)kCGWindowOwnerPID] intValue] == pid && CGRectEqualToRect(box,Bounds(row))) {
                wid = WID(row);
                break;
            }
        }
        if (!wid || wid == chromeWID) return false;
        NSRunningApplication *sourceApp = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (!aiFile || aiFileHID) [sourceApp activateWithOptions:0];
        Pump(.25);
        start = CGPointMake(CGRectGetMidX(frame),CGRectGetMidY(frame));
        if (!drop) {
            end = global(page[@"fileDrop"]);
            destinationPID = chromePID;
        }
        Log(@"comparison-finder-source", @{@"window":@(wid), @"point":XY(start)});
    }
    if (aiFile) {
        if (!CGRectContainsPoint(chromeBox,end) || !CGRectContainsPoint(chromeBox,next) ||
            (aiFileTargeted && !sky.available())) return false;
        CGPoint hoverPoint = global(page[@"start"]);
        CGPoint current = Pointer();
        bool aiHeld = false;
        bool ok = true;
        int64_t group = Now();
        Log(@"comparison-begin", @{@"human":@(!aiFileOnly), @"proxy":@NO, @"relay":@NO});
        for (int step = 0; step < 11; ++step) {
            if (!CGRectEqualToRect(Bounds(ChromeWindow(chromePID)),chromeBox) ||
                (Front() != pid && Front() != chromePID)) { ok = false; break; }
            if (!aiFileOnly) {
                CGPoint p = CGPointMake(round(hoverPoint.x+step*6),round(hoverPoint.y));
                uint64_t sent = Now();
                Send(@"native",sky,source,chromePID,chromeWID,chromeBox,kCGEventMouseMoved,p,current,current,Now());
                current = p;
                Pump(.07);
                Log(@"comparison-human", @{@"step":@(step), @"type":@(kCGEventMouseMoved), @"point":XY(p),
                    @"client":XY(CGPointMake(p.x-origin.x,p.y-origin.y)), @"sendNs":@(sent),
                    @"system":XY(Pointer()), @"buttons":ButtonSample(), @"front":@(Front() == chromePID)});
            }
            if (!aiFileHID && !aiFileTargeted) { Pump(.085); continue; }
            CGEventType type = step == 0 ? kCGEventMouseMoved : step == 1 ? kCGEventLeftMouseDown :
                step == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
            double f = step >= 9 ? 1 : fmax(0,step-1)/9.0;
            CGPoint point = CGPointMake(round(start.x+(end.x-start.x)*f),round(start.y+(end.y-start.y)*f));
            if (!CGRectContainsPoint(primary,point) && !CGRectContainsPoint(stream.targetBounds,point)) {
                ok = false; break;
            }
            if (aiFileTargeted) {
                bool destination = CGRectContainsPoint(chromeBox,point);
                Send(@"sky-meta",sky,source,destination ? chromePID : pid,destination ? chromeWID : wid,
                    destination ? chromeBox : box,type,point,current,current,group);
            } else {
                Send(@"native",sky,source,pid,wid,box,type,point,current,current,group);
                current = point;
                aiHeld = step >= 1 && step < 10;
            }
            Pump(step == 9 ? .65 : .085);
            Log(@"comparison-ai-file", @{@"step":@(step), @"type":@(type), @"point":XY(point), @"targeted":@(aiFileTargeted),
                @"system":XY(Pointer()), @"buttons":ButtonSample(), @"front":@(Front())});
        }
        if (aiHeld) {
            Send(@"native",sky,source,pid,wid,box,kCGEventLeftMouseUp,current,current,current,Now());
            Pump(.15);
        }
        Pump(.4);
        NSRunningApplication *chrome = [NSRunningApplication runningApplicationWithProcessIdentifier:chromePID];
        if (!aiFileOnly && ok) {
            if (Front() != chromePID) [chrome activateWithOptions:0];
            Pump(.18);
            for (CGEventType type : {kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp}) {
                if (Front() != chromePID || WID(ChromeWindow(chromePID)) != chromeWID) { ok = false; break; }
                Send(@"native",sky,source,chromePID,chromeWID,chromeBox,type,next,current,current,Now());
                current = next;
                Pump(.085);
            }
        }
        Log(@"comparison-end", @{@"healthy":@(ok), @"buttons":ButtonSample()});
        return ok && !NSEvent.pressedMouseButtons;
    }
    CGRect nextBox = finder ? chromeBox : box;
    if (!CGRectContainsPoint(box, start) || !CGRectContainsPoint(nextBox, next) || !CGRectContainsPoint(primary, end))
        return false;
    CGPoint home = CGPointMake(round(start.x),round(start.y));
    BOOL releasedDrop = NO;
    BOOL reachedDestination = NO;
    auto valid = [&]() {
        if (finder) {
            pid_t front = Front();
            return front == pid || (reachedDestination && front == destinationPID) ||
                (releasedDrop && front == chromePID);
        }
        NSDictionary *window = ChromeWindow(pid);
        pid_t front = Front();
        return (front == pid || (drop && releasedDrop && front == destinationPID)) &&
            WID(window) == wid && CGRectEqualToRect(Bounds(window), box);
    };
    if (!valid() || CGWarpMouseCursorPosition(home) != kCGErrorSuccess) return false;
    Pump(.12);
    Log(@"comparison-begin", @{@"human":@(human), @"proxy":@(proxy), @"relay":@(relay)});
    BOOL humanHeld = NO, ownedHeld = NO, ok = YES;
    int64_t group = Now();
    auto sampleText = [&](int step, bool nextAction, NSString *phase) {
        if (!textGesture) return;
        uint64_t requested = Now();
        CFRange range = {};
        BOOL sampled = ReadAXValue(editor,kAXSelectedTextRangeAttribute,kAXValueTypeCFRange,range);
        id scroll = scroller ? ReadAX((__bridge AXUIElementRef)scroller,kAXValueAttribute) : nil;
        Log(@"comparison-textedit", @{@"step":@(step), @"range":sampled ? @[@(range.location),@(range.length)] : NSNull.null,
            @"scroll":scroll ?: NSNull.null, @"readMs":@((Now()-requested)/1e6), @"next":@(nextAction), @"phase":phase});
    };
    auto sendHuman = [&](CGEventType type, CGPoint p, int step, bool nextAction) {
        uint64_t sent = Now();
        if (finder && !nextAction && step >= 9) reachedDestination = YES;
        Send(@"native", sky, source, pid, wid, box, type, p, home, home, group);
        if (crossApp && type == kCGEventLeftMouseUp && !nextAction) releasedDrop = YES;
        home = p;
        humanHeld = type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged;
        Pump(.085);
        sampleText(step,nextAction,@"human");
        Log(@"comparison-human", @{@"step":@(step), @"type":@(type), @"point":XY(p),
            @"client":XY(CGPointMake(p.x-origin.x,p.y-origin.y)), @"sendNs":@(sent), @"next":@(nextAction),
            @"system":XY(Pointer()), @"buttons":ButtonSample(), @"front":@(valid())});
    };
    auto sendProxy = [&](CGEventType type, CGPoint p, int step, bool nextAction) {
        if (!CGRectContainsPoint(stream.targetBounds, p) ||
            (!CGRectContainsPoint(panel, p) && !ownedHeld)) return false;
        uint64_t began = Now();
        double displacement = 0;
        if (relay) {
            stream.home = home;
            unsigned drops = stream.drops;
            CGError association = kCGErrorSuccess;
            if (stream.disassociate) {
                association = CGAssociateMouseAndMouseCursorPosition(false);
                stream.associated = association != kCGErrorSuccess;
            }
            Log(@"ai-stream-request", @{@"type":@(type), @"target":XY(p)});
            while (stream.drops == drops && !stream.disabled && Now() - began < 650000000) {
                Pump(.002);
                CGPoint point = Pointer();
                if (CGRectContainsPoint(stream.targetBounds, point)) {
                    displacement = fmax(displacement, hypot(point.x-home.x,point.y-home.y));
                    if (!stream.tapOnly) CGWarpMouseCursorPosition(home);
                }
            }
            CGError reassociation = kCGErrorSuccess;
            if (!stream.associated) {
                reassociation = CGAssociateMouseAndMouseCursorPosition(true);
                stream.associated = reassociation == kCGErrorSuccess;
            }
            if (stream.disabled || stream.drops != drops + 1 || stream.kind != type ||
                !CGPointEqualToPoint(stream.target, p) || !stream.associated) {
                Log(@"ai-stream-missed", @{@"type":@(type), @"step":@(step), @"dropDelta":@(stream.drops-drops)});
                return false;
            }
            displacement = fmax(displacement, hypot(stream.observed.x-home.x,stream.observed.y-home.y));
            Log(@"comparison-restore", @{@"step":@(step), @"association":@(association),
                @"reassociation":@(reassociation), @"atTap":XY(stream.observed), @"home":XY(home),
                @"warpToTapMs":@((double)(stream.receipt-stream.originNs)/1e6),
                @"tapRestoreMs":@(stream.restoreNs/1e6), @"restoreStatus":@(stream.restoreStatus),
                @"restoredAtTap":@(stream.restoreNs != 0)});
        }
        if (type == kCGEventLeftMouseDown) ownedHeld = YES;
        if (type == kCGEventLeftMouseUp) ownedHeld = NO;
        NSPoint local = NSMakePoint(p.x-panel.origin.x, CGRectGetMaxY(panel)-p.y);
        NSEvent *event = [NSEvent mouseEventWithType:(NSEventType)type location:local
            modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:counter.window.windowNumber
            context:nil eventNumber:step clickCount:type == kCGEventMouseMoved ? 0 : 1 pressure:ownedHeld ? 1 : 0];
        NSInteger previous = counter.count;
        switch (type) {
            case kCGEventMouseMoved: [counter mouseMoved:event]; break;
            case kCGEventLeftMouseDown: [counter mouseDown:event]; break;
            case kCGEventLeftMouseDragged: [counter mouseDragged:event]; break;
            case kCGEventLeftMouseUp: [counter mouseUp:event]; break;
            default: return false;
        }
        BOOL handled = counter.held == ownedHeld && (type != kCGEventLeftMouseUp || counter.count == previous+1);
        Log(@"comparison-proxy", @{@"step":@(step), @"type":@(type), @"point":XY(p),
            @"local":XY(event.locationInWindow), @"outside":@(!CGRectContainsPoint(panel,p)), @"handled":@(handled),
            @"next":@(nextAction), @"held":@(ownedHeld), @"system":XY(Pointer()), @"home":XY(home),
            @"displacementPt":@(displacement), @"latencyMs":@((Now()-began)/1e6), @"buttons":ButtonSample()});
        Pump(.085);
        return handled;
    };
    for (int i = 0; i <= 10 && ok; ++i) {
        if (!valid()) {
            Log(@"comparison-focus-gate", @{@"step":@(i), @"frontPID":@(Front()),
                @"sourcePID":@(pid), @"destinationPID":@(destinationPID)});
            ok = false;
            break;
        }
        CGEventType type = i == 0 ? kCGEventMouseMoved : i == 1 ? kCGEventLeftMouseDown :
            i == 10 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
        double fraction = fmax(0, i-1)/9.0;
        CGPoint p = CGPointMake(round(start.x + (end.x-start.x)*fraction), round(start.y + (end.y-start.y)*fraction));
        if (crossApp && i == 9) p = end;
        if (hover) p.x = round(start.x+(end.x-start.x)*i/10.0);
        if (human && !idle) sendHuman(hover ? kCGEventMouseMoved : type, p, i, false);
        else Pump(.085);
        if (proxy) ok = sendProxy(type, CGPointMake(ai.x + round(fraction*(capture ? 165 : 72)), ai.y), i, false);
        else Pump(.085);
        if (human) sampleText(i,false,@"overlap");
        if (crossApp && i == 9) Pump(.55);
    }
    if (drop && human) {
        Pump(.4);
        NSString *text = readEditor();
        NSString *payload = finder ? @"Parachute synthetic file token" : @"Parachute synthetic drag";
        NSRange inserted = [text rangeOfString:payload];
        NSString *rest = text && inserted.location != NSNotFound
            ? [text stringByReplacingCharactersInRange:inserted withString:@""] : nil;
        Log(@"comparison-drop-readback", @{@"available":@(text != nil),
            @"exactPayload":@([[[rest componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]
                componentsJoinedByString:@""] isEqual:@"Parachute drop destination"]),
            @"filePath":@(finder && [text containsString:config[@"finderFile"]]),
            @"length":@(text.length)});
    }
    if (ok && valid()) {
        pid_t nextPID = finder ? chromePID : pid;
        if (crossApp && Front() != nextPID) {
            NSRunningApplication *chrome = [NSRunningApplication runningApplicationWithProcessIdentifier:nextPID];
            BOOL accepted = [chrome activateWithOptions:0];
            Pump(.18);
            Log(@"comparison-next-reactivation", @{@"accepted":@(accepted), @"front":@(Front() == nextPID)});
        }
        int step = 11;
        for (CGEventType type : {kCGEventMouseMoved,kCGEventLeftMouseDown,kCGEventLeftMouseUp}) {
            if (!valid() || Front() != nextPID) { ok = false; break; }
            if (human) sendHuman(type,next,step,true);
            else Pump(.085);
            if (proxy && !(ok = sendProxy(type,ai,step,true))) break;
            if (!proxy) Pump(.085);
            ++step;
        }
    }
    if (humanHeld && valid()) sendHuman(kCGEventLeftMouseUp, start, 14, false);
    Log(@"comparison-end", @{@"healthy":@(ok), @"ownedHeld":@(ownedHeld),
        @"buttons":ButtonSample(), @"front":@(valid())});
    return ok && !ownedHeld && !NSEvent.pressedMouseButtons && valid();
}

static void MotionMatrix(StreamCapture &stream, CGRect chrome, CGPoint target, BOOL zeroSuppression) {
    CGPoint home = CGPointMake(NSMinX(chrome) + 105, NSMaxY(chrome) - 85);
    stream.home = home;
    PointerFrames *frames = CGPreflightScreenCaptureAccess()
        ? CapturePointer(CGRectMake(home.x - 24, home.y - 24, 72, 72)) : nil;
    CGWarpMouseCursorPosition(home);
    Pump(.5);
    NSNumber *visible = frames.hashes.lastObject;
    CGWarpMouseCursorPosition(target);
    Pump(.2);
    NSNumber *absent = frames.hashes.lastObject;
    BOOL calibrated = visible && absent && ![visible isEqual:absent];
    for (NSString *policy in @[@"leave", @"tap-restore", @"disassociate", @"poll", @"bare", @"bare-disassociate"]) {
        CGWarpMouseCursorPosition(home);
        Pump(.15);
        BOOL frameReady = calibrated && [frames.hashes.lastObject isEqual:visible];
        NSUInteger first = frames.hashes.count;
        stream.restore = [policy isEqual:@"tap-restore"] || [policy isEqual:@"disassociate"];
        CGError association = kCGErrorSuccess, reassociation = kCGErrorSuccess;
        if ([policy containsString:@"disassociate"]) {
            association = CGAssociateMouseAndMouseCursorPosition(false);
            stream.associated = association != kCGErrorSuccess;
        }
        unsigned drops = stream.drops;
        uint64_t request = Now(), firstAway = 0;
        Log(@"ai-stream-request", @{@"type":@([policy hasPrefix:@"bare"] || [policy isEqual:@"poll"] ?
            kCGEventNull : kCGEventMouseMoved), @"target":XY(target)});
        double maxDistance = 0;
        while (Now() - request < 180000000) {
            Pump(.002);
            CGPoint p = Pointer();
            maxDistance = fmax(maxDistance, hypot(p.x-home.x, p.y-home.y));
            if (!firstAway && CGRectContainsPoint(stream.targetBounds, p)) {
                firstAway = Now() - request;
                if ([policy isEqual:@"poll"]) CGWarpMouseCursorPosition(home);
            }
        }
        if (!stream.associated) {
            reassociation = CGAssociateMouseAndMouseCursorPosition(true);
            stream.associated = reassociation == kCGErrorSuccess;
        }
        NSUInteger absentCount = 0;
        for (NSUInteger i = first; i < frames.hashes.count; ++i)
            absentCount += frameReady && [frames.hashes[i] isEqual:absent];
        Log(@"motion-trial", @{@"policy":policy, @"frames":@(frames.hashes.count - first),
            @"calibrated":@(frameReady), @"absentFrames":@(absentCount), @"dropped":@(stream.drops - drops),
            @"pollMaxPt":@(maxDistance), @"atTapPt":@(stream.drops > drops ?
                hypot(stream.observed.x-home.x, stream.observed.y-home.y) : 0),
            @"firstAwayMs":@(firstAway / 1e6), @"association":@(association), @"reassociation":@(reassociation),
            @"checkedMs":@((Now() - request) / 1e6),
            @"zeroSuppression":@(zeroSuppression)});
        if (!stream.associated || stream.disabled) break;
    }
    [frames.stream stopCaptureWithCompletionHandler:nil];
}

static int Run(NSDictionary *config) {
    if ([config[@"mode"] isEqual:@"phase31-live"]) return RunPhase31(config);
    if (!CGPreflightListenEventAccess() || !CGPreflightPostEventAccess()) return 2;
    NSString *mode = config[@"mode"];
    if ([mode isEqual:@"recover-comparison"]) {
        CGDirectDisplayID display = [config[@"display"] unsignedIntValue];
        CGPoint initial = ReadPoint(config[@"initial"]);
        if (!CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()),initial) ||
            !CGDisplayIsActive(display) || CGDisplayIsMain(display) || CGDisplayIsInMirrorSet(display)) return 3;
        if ([config[@"repairAssociation"] boolValue]) CGAssociateMouseAndMouseCursorPosition(true);
        if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft)) {
            CGRect bounds = CGDisplayBounds(display);
            CGPoint p = CGPointMake(CGRectGetMidX(bounds),CGRectGetMidY(bounds));
            CGEventRef up = CGEventCreateMouseEvent(nullptr,kCGEventLeftMouseUp,p,kCGMouseButtonLeft);
            if (!up) return 5;
            CGEventPost(kCGHIDEventTap,up);
            CFRelease(up);
            Pump(.12);
        }
        CGError restored = CGWarpMouseCursorPosition(initial);
        bool held = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft);
        Log(@"comparison-recovery", @{@"held":@(held), @"status":@(restored), @"system":XY(Pointer())});
        return held || restored ? 5 : 0;
    }
    if ([mode isEqual:@"recover"] && [config[@"repairAssociation"] boolValue])
        CGAssociateMouseAndMouseCursorPosition(true);
    pid_t pid = [config[@"pid"] intValue];
    CGDirectDisplayID did = [config[@"display"] unsignedIntValue];
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = [mode containsString:@"-phase24-background-"]
        ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyAccessory;
    [app finishLaunching];
    if ([mode isEqual:@"recover-shim"]) {
        CGRect main = CGDisplayBounds(CGMainDisplayID()), virtualBox = CGDisplayBounds(did);
        CGPoint initial = ReadPoint(config[@"initial"]), ai = ReadPoint(config[@"ai"]), current = Pointer();
        BOOL held = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
        if (!held && CGRectContainsPoint(main, initial) && CGPointEqualToPoint(initial, current)) {
            Log(@"shim-recovery", @{@"wasHeld":@NO, @"cleared":@YES, @"restoreStatus":@0,
                @"actual":XY(current), @"expected":XY(initial)});
            return 0;
        }
        if (!CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did) ||
            !CGRectContainsPoint(main, initial) || !CGRectContainsPoint(virtualBox, ai) ||
            !CGRectContainsPoint(virtualBox, current) || fabs(ai.x-current.x) > 65 || fabs(ai.y-current.y) > 25) {
            Log(@"shim-recovery-gate", @{@"system":XY(current), @"initial":XY(initial), @"ai":XY(ai), @"wasHeld":@(held)});
            return 3;
        }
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
    if (([config[@"target"] isEqual:@"firefox"] || [mode hasPrefix:@"compare-"]) && Front() != pid) {
        NSRunningApplication *target = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if ([target.bundleIdentifier isEqual:@"org.mozilla.firefox"] ||
            ([mode hasPrefix:@"compare-"] && [target.bundleIdentifier isEqual:ChromeBundle])) {
            BOOL activated = [target activateWithOptions:0];
            Log(@"target-activation", @{@"accepted":@(activated)});
        }
    }
    for (int i = 0; i < 30 && Front() != pid; ++i) Pump(0.1);
    NSDictionary *row = nil;
    CGWindowID ownedWindow = [config[@"target"] isEqual:@"text"] ? [config[@"page"][@"ownedWindow"] unsignedIntValue] : 0;
    if (ownedWindow) {
        for (int i = 0; i < 20 && !row; i++) {
            NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly,kCGNullWindowID));
            for (NSDictionary *candidate in rows) {
                if (WID(candidate) == ownedWindow && [candidate[(__bridge NSString *)kCGWindowOwnerPID] intValue] == pid) {
                    row = candidate;
                    break;
                }
            }
            if (!row) Pump(.08);
        }
    } else row = ChromeWindow(pid);
    CGRect box = Bounds(row), main = CGDisplayBounds(CGMainDisplayID()), virtualBox = CGDisplayBounds(did);
    CGWindowID wid = WID(row);
    BOOL generic = [config[@"generic"] boolValue];
    if ((!generic && !IsChrome(pid, [config[@"chromiumSnapshot"] boolValue])) || !wid || !CGRectContainsRect(main, box) ||
        Front() != pid || !CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did)) {
        Log(@"target-gate", @{@"hasWindow":@(wid != 0), @"onPrimary":@(CGRectContainsRect(main, box)),
            @"isFront":@(Front() == pid), @"virtualActive":@(CGDisplayIsActive(did))});
        return 3;
    }
    NSDictionary *page = config[@"page"];
    CGPoint viewport = ReadPoint(page[@"viewport"]), outer = ReadPoint(page[@"outer"]);
    BOOL reportedOrigin = [config[@"target"] isEqual:@"firefox"] && [page[@"viewportOrigin"] count] == 2;
    if (fabs(box.size.width - outer.x) > 2 || fabs(box.size.height - outer.y) > 2 ||
        outer.y - viewport.y < 0 || (!reportedOrigin && outer.y - viewport.y > 100)) {
        Log(@"bad-viewport", @{@"window":@[@(box.size.width),@(box.size.height)], @"page":page});
        return 3;
    }
    CGPoint origin = CGPointMake(box.origin.x + (outer.x - viewport.x) / 2,
        box.origin.y + outer.y - viewport.y + [config[@"shimScreenYOffset"] doubleValue]);
    if (reportedOrigin) {
        CGPoint reported = ReadPoint(page[@"viewportOrigin"]);
        CGRect viewportBox = CGRectMake(reported.x, reported.y, viewport.x, viewport.y);
        if (!CGRectContainsRect(CGRectInset(box, -2, -2), viewportBox)) return 3;
        origin = reported;
    }
    CGPoint (^global)(NSArray *) = ^CGPoint(NSArray *p) {
        CGPoint q = ReadPoint(p);
        return CGPointMake(origin.x + q.x, origin.y + q.y);
    };
    CGPoint recovery = global(page[@"recovery"]), start = global(page[@"start"]), end = global(page[@"end"]);
    if (!CGRectContainsPoint(box, recovery) || !CGRectContainsPoint(box, start) || !CGRectContainsPoint(box, end)) return 3;
    Route sky;
    if (([mode hasPrefix:@"sky"] || [mode hasPrefix:@"alternative"] ||
         [mode hasPrefix:@"broad-hover-sky"]) && !sky.available()) return 4;
    NSNumber *requestedSource = config[@"sourceState"];
    CGEventSourceStateID sourceState = [mode isEqual:@"hold"] || [mode isEqual:@"recover"]
        ? kCGEventSourceStateHIDSystemState : requestedSource ? (CGEventSourceStateID)requestedSource.intValue
        : kCGEventSourceStatePrivate;
    CGEventSourceRef source = CGEventSourceCreate(sourceState);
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
    if (NSEvent.pressedMouseButtons || !CGRectContainsPoint(main, initial)) {
        Log(@"input-gate", @{@"buttons":@(NSEvent.pressedMouseButtons), @"system":XY(initial)});
        return 3;
    }
    NSScreen *virtualScreen = nil;
    for (int i = 0; i < 15 && !virtualScreen; ++i) {
        for (NSScreen *screen in NSScreen.screens)
            if ([screen.deviceDescription[@"NSScreenNumber"] unsignedIntValue] == did) virtualScreen = screen;
        if (!virtualScreen) Pump(0.05);
    }
    if (!virtualScreen) return 3;
    CGRect vf = virtualScreen.frame;
    CGRect frame = CGRectMake(CGRectGetMidX(vf)-120, CGRectGetMidY(vf)-80, 240,160);
    Class panelClass = [mode containsString:@"-phase24-nonkey-"] ? Overlay.class : NSPanel.class;
    NSPanel *panel = [[panelClass alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskBorderless|NSWindowStyleMaskNonactivatingPanel backing:NSBackingStoreBuffered defer:NO];
    panel.level = NSFloatingWindowLevel;
    if ([mode containsString:@"-phase24-level-"]) panel.level = NSStatusWindowLevel;
    [panel setFrame:frame display:NO];
    Counter *counter = [[([mode hasPrefix:@"compare-proxy-file-"] ? FileDragSource.class : Counter.class)
        alloc] initWithFrame:CGRectMake(0,0,240,160)];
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
    BOOL comparison = [mode hasPrefix:@"compare-"];
    BOOL streamMode = [mode hasSuffix:@"-stream"];
    BOOL motionOnly = [mode isEqual:@"alternative-motion-stream"];
    BOOL handover = inverse && [mode hasSuffix:@"-handover"];
    BOOL logicalAI = [mode hasPrefix:@"sky-logical"];
    BOOL dual = [mode hasSuffix:@"-dual"];
    BOOL shim = [mode hasPrefix:@"shim-"];
    BOOL broadHover = [mode hasPrefix:@"broad-hover-"];
    BOOL broadPath = broadHover || [mode isEqual:@"alternative-hover-unobstructed"];
    BOOL hover = broadHover || [mode hasPrefix:@"shim-hover"] || [mode isEqual:@"sky-hover-dual"] ||
        [mode hasPrefix:@"alternative-hover"] || [mode isEqual:@"sky-logical-hover"];
    BOOL shimFault = [mode hasPrefix:@"shim-fault-"];
    BOOL wheel = [mode isEqual:@"shim-wheel-view"];
    BOOL cursorFixture = [mode hasPrefix:@"shim-cursor-"];
    BOOL nativeCursor = [mode isEqual:@"shim-cursor-native"];
    BOOL tooltip = [mode hasPrefix:@"shim-tooltip-"];
    BOOL targetedMenu = [mode isEqual:@"sky-menu"];
    BOOL menu = targetedMenu || [mode isEqual:@"native-menu"] || [mode isEqual:@"shim-menu-native"];
    BOOL nativeDnD = [mode isEqual:@"shim-dnd-native"] || [mode isEqual:@"native-dnd"];
    BOOL sequenceDnD = [mode isEqual:@"sky-dnd-sequence"];
    BOOL splitDnD = [mode isEqual:@"sky-dnd-after-native-start"];
    BOOL proxyDnD = [mode isEqual:@"sky-dnd-proxy"];
    BOOL targetedDnD = [mode isEqual:@"sky-dnd"] || sequenceDnD || splitDnD || proxyDnD;
    BOOL dnd = nativeDnD || targetedDnD || [mode isEqual:@"shim-dnd-view"] || [mode isEqual:@"cdp-dnd"];
    BOOL nativeTooltip = [mode isEqual:@"shim-tooltip-native"];
    BOOL native = [mode isEqual:@"native"] || [mode isEqual:@"hold"] || inverse || nativeDnD ||
        (broadHover && [mode containsString:@"native"]);
    BOOL hasAI = ![mode isEqual:@"native"] && ![mode isEqual:@"hold"];
    BOOL cdp = [mode hasPrefix:@"cdp"];
    CGPoint ai = CGPointMake(CGRectGetMidX(virtualBox), CGRectGetMidY(virtualBox));
    BOOL healthy = YES;
    CGPoint marker = global(page[@"marker"]);
    MarkerStream *capture = !comparison && CGPreflightScreenCaptureAccess()
        ? Capture(wid, CGPointMake(marker.x - box.origin.x, marker.y - box.origin.y), box.size) : nil;
    for (int i = 0; i < 15 && capture && !capture.baseline; i++) Pump(0.1);
    if (!OnDisplay(panel, did) || !panel.visible || Front() != pid) {
        Log(@"panel-gate", @{@"onVirtual":@(OnDisplay(panel, did)), @"visible":@(panel.visible),
            @"isFront":@(Front() == pid)});
        return 3;
    }
    CGWindowID panelID = (CGWindowID)panel.windowNumber;
    CGRect panelBounds = CGRectMake(ai.x - 120, ai.y - 80, 240, 160);
    StreamCapture stream;
    stream.targetBounds = virtualBox;
    if (streamMode) {
        stream.sender = [config[@"aiStreamPID"] intValue];
        stream.restore = ![config[@"streamPolicy"] isEqual:@"drop"];
        stream.disassociate = [config[@"streamPolicy"] isEqual:@"disassociate"];
        stream.tapOnly = stream.disassociate || [config[@"streamPolicy"] isEqual:@"tap"];
        if (stream.sender <= 0 || !stream.start()) return 4;
    }
    Log(@"setup", @{@"mode":mode, @"sourceState":@(sourceState), @"chromeWindow":@(wid), @"initial":XY(initial),
        @"chromeBounds":@[@(box.origin.x),@(box.origin.y),@(box.size.width),@(box.size.height)],
        @"chromeOrigin":XY(origin), @"page":page, @"ai":XY(ai), @"panelWindow":@(panelID), @"markerCalibrated":@(capture.baseline)});
    if (comparison) {
        BOOL ok = [mode hasPrefix:@"compare-finder-phase23-"] ? FinderNativeSource(config,sky,source,main)
            : [mode containsString:@"-phase29-"] ? CompareClickHistory(config,sky,source,counter,pid,wid,box,origin)
            : [mode hasPrefix:@"compare-proxy-file-"]
            ? CompareProxyFile(config,sky,source,(FileDragSource *)counter,pid,wid,box,origin,ai,main)
            : [mode isEqual:@"compare-geometry-stream"]
            ? WarpRoundTrip(sky,source,pid,wid,box,main,start,ai,stream)
            : CompareGesture(mode,page,sky,source,pid,wid,box,origin,ai,counter,panelBounds,main,stream,config);
        Pump(.25);
        if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft)) {
            CFRelease(source);
            return 5;
        }
        [capture.stream stopCaptureWithCompletionHandler:nil];
        CGError status = CGWarpMouseCursorPosition(initial);
        Log(@"restored", @{@"status":@(status), @"system":XY(Pointer()), @"initial":XY(initial)});
        CFRelease(source);
        return ok && status == kCGErrorSuccess ? 0 : 5;
    }
    if (motionOnly) {
        MotionMatrix(stream, box, ai, [config[@"streamPolicy"] isEqual:@"zero-suppression"]);
        [capture.stream stopCaptureWithCompletionHandler:nil];
        CGError status = CGWarpMouseCursorPosition(initial);
        Log(@"restored", @{@"status":@(status), @"system":XY(Pointer()), @"initial":XY(initial)});
        CFRelease(source);
        return stream.disabled || !stream.associated || status != kCGErrorSuccess ? 5 : 0;
    }
    if (!native && ![mode isEqual:@"cdp-dnd"] && !splitDnD) {
        Send(@"native", sky, source, getpid(), panelID, panelBounds, kCGEventMouseMoved, ai, ai, ai, group);
        Pump(0.13);
    }
    if (menu) {
        CGPoint target = start;
        if (!CGRectContainsPoint(box, target) || CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
            CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight)) return 3;
        uint64_t began = Now();
        if (!targetedMenu) {
            Send(@"native", sky, source, pid, wid, box, kCGEventMouseMoved, target, target, target, group);
            Pump(.06);
        }
        if (Front() != pid || WID(ChromeWindow(pid)) != wid) healthy = NO;
        for (CGEventType kind : {kCGEventRightMouseDown, kCGEventRightMouseUp}) {
            if (!healthy) break;
            CGEventRef event = CGEventCreateMouseEvent(source, kind, target, kCGMouseButtonRight);
            CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
            if (targetedMenu) PostTargeted(@"sky", sky, event, pid, wid,
                CGPointMake(target.x - box.origin.x, target.y - box.origin.y), group);
            else CGEventPost(kCGHIDEventTap, event);
            CFRelease(event);
        }
        uint64_t appeared = 0;
        for (int i = 0; healthy && i < 40 && !appeared; ++i) {
            for (NSDictionary *window in CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
                if ([window[(__bridge NSString *)kCGWindowOwnerPID] intValue] == pid &&
                    [window[(__bridge NSString *)kCGWindowLayer] intValue] >= NSMainMenuWindowLevel &&
                    CGRectContainsPoint(CGRectInset(Bounds(window), -5, -5), target)) {
                    appeared = Now();
                    break;
                }
            }
            if (!appeared) Pump(.02);
        }
        Log(@"menu-handover", @{@"appeared":@(appeared != 0), @"elapsedMs":@(appeared ? (appeared - began) / 1e6 : -1)});
        if (appeared && Front() == pid) {
            for (bool down : {true, false}) {
                CGEventRef key = CGEventCreateKeyboardEvent(source, 53, down);
                CGEventPost(kCGHIDEventTap, key);
                CFRelease(key);
            }
            Pump(.15);
        }
        CGWarpMouseCursorPosition(ai);
    }
    if (dnd) {
        start = global(page[@"drag"][0]);
        end = global(page[@"drag"][1]);
    }
    ProxyDrag *proxyDrag = nil;
    if (proxyDnD) {
        if (!CGRectContainsPoint(box, end) || !CGRectContainsPoint(virtualBox, Pointer()) ||
            NSEvent.pressedMouseButtons || Front() != pid) return 3;
        proxyDrag = [ProxyDrag new];
        NSPasteboardItem *payload = [NSPasteboardItem new];
        [payload setString:@"Parachute synthetic drag" forType:NSPasteboardTypeString];
        NSDraggingItem *item = [[NSDraggingItem alloc] initWithPasteboardWriter:payload];
        [item setDraggingFrame:NSMakeRect(120, 80, 24, 24) contents:NSCursor.arrowCursor.image];
        NSEvent *down = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(120, 80)
            modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:panel.windowNumber
            context:nil eventNumber:0 clickCount:1 pressure:1];
        NSDraggingSession *session = [counter beginDraggingSessionWithItems:@[item] event:down source:proxyDrag];
        if (session) group = session.draggingSequenceNumber;
        AXUIElementRef app = AXUIElementCreateApplication(pid), hit = nullptr;
        AXUIElementSetMessagingTimeout(app, .5);
        CFArrayRef actions = nullptr;
        AXError hitStatus = AXUIElementCopyElementAtPosition(app, end.x, end.y, &hit);
        AXError actionStatus = hit ? AXUIElementCopyActionNames(hit, &actions) : kAXErrorInvalidUIElement;
        Log(@"proxy-drag-session", @{@"created":@(session != nil), @"sequence":@(session.draggingSequenceNumber),
            @"hasTextType":@([session.draggingPasteboard availableTypeFromArray:@[NSPasteboardTypeString]] != nil),
            @"axHitStatus":@(hitStatus), @"axActionStatus":@(actionStatus),
            @"actions":actions ? (__bridge NSArray *)actions : @[]});
        if (actions) CFRelease(actions);
        if (hit) CFRelease(hit);
        CFRelease(app);
    }
    if (tooltip) {
        start = global(page[@"tooltip"]);
        if (!CGRectContainsPoint(box, start)) return 3;
    }
    if (hover && inverse && !broadPath) {
        NSArray *path = page[@"hover"];
        start = global(path[0]);
        end = global(path[1]);
    }
    CGPoint last = start;
    CGPoint aiLast = ai;
    NSString *aiRoute = inverse || logicalAI ? @"sky" : @"native";
    NSString *humanRoute = sequenceDnD || proxyDnD ? @"sky-meta" :
        logicalAI || targetedDnD || broadHover ? @"sky" : mode;
    NSPasteboard *dragBoard = dnd && !cdp && !proxyDnD ? [NSPasteboard pasteboardWithName:NSPasteboardNameDrag] : nil;
    NSInteger initialDragGeneration = dragBoard.changeCount;
    auto sendAI = [&](CGEventType type, CGPoint target, int64_t tag) {
        if (streamMode) {
            stream.home = last;
            unsigned before = stream.drops;
            CGError association = kCGErrorSuccess;
            if ([config[@"streamPolicy"] isEqual:@"disassociate"]) {
                association = CGAssociateMouseAndMouseCursorPosition(false);
                stream.associated = association != kCGErrorSuccess;
            }
            uint64_t request = Now();
            Log(@"ai-stream-request", @{@"type":@(type), @"target":XY(target)});
            while (stream.drops == before && !stream.disabled && Now() - request < 650000000) Pump(.002);
            if (!stream.associated) {
                stream.associated = CGAssociateMouseAndMouseCursorPosition(true) == kCGErrorSuccess;
            }
            if (stream.drops != before + 1 || stream.disabled || stream.kind != type ||
                !CGRectContainsPoint(panelBounds, stream.target) || !stream.associated) {
                healthy = NO;
                Log(@"ai-stream-missed", @{@"type":@(type), @"lastType":@(stream.kind),
                    @"dropDelta":@(stream.drops - before), @"disabled":@(stream.disabled)});
                return;
            }
            CGPoint after = Pointer();
            Log(@"ai-stream-sample", @{@"type":@(type), @"home":XY(stream.home), @"atTap":XY(stream.observed),
                @"afterTap":XY(after), @"association":@(association), @"restore":@(stream.restoreStatus),
                @"restoreMs":@(stream.restoreNs / 1e6), @"requestMs":@((stream.receipt - request) / 1e6)});
            if (CGRectContainsPoint(virtualBox, after)) CGWarpMouseCursorPosition(stream.home);
        }
        if (logicalAI || handover) CGWarpMouseCursorPosition(target);
        Send(aiRoute, sky, source, getpid(), panelID, panelBounds, type, target, aiLast, target, tag);
    };
    BOOL aiHeld = NO;
    BOOL held = NO;
    int seq = 0;
    uint64_t deferNs = 0;
    uint64_t releaseNs = 0;
    for (int i = proxyDnD ? 1 : wheel || cursorFixture ? 0 : -1;
         !menu && i <= (tooltip ? -1 : wheel ? 5 : cursorFixture ? 7 : 9); i++) {
        NSDictionary *current = ChromeWindow(pid);
        if (Front() != pid || WID(current) != wid || !CGRectEqualToRect(box, Bounds(current)) ||
            tapDisabled || !CGDisplayIsActive(did) || !CGRectEqualToRect(virtualBox, CGDisplayBounds(did))) {
            healthy = NO;
            break;
        }
        double fraction = hover && (inverse || broadHover) ? (i + 1) / 10.0 : fmax(0, fmin(i, 8)) / 8.0;
        CGPoint p = CGPointMake(round(start.x + (end.x - start.x) * fraction), round(start.y + (end.y - start.y) * fraction));
        CGEventType type = i == -1 || hover ? kCGEventMouseMoved : i == 0 ? kCGEventLeftMouseDown :
            i == 9 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
        if (wheel) {
            p = global(page[@"wheel"]);
            type = kCGEventScrollWheel;
        }
        if (cursorFixture) {
            p = global(page[@"cursors"][i / 2]);
            p.x += i % 2;
            type = kCGEventMouseMoved;
        }
        if (!native && !nativeCursor && !nativeTooltip && !dnd && !broadHover) {
            [overlay setContentSize:shape.image.size];
            [overlay setFrameTopLeftPoint:NSMakePoint(p.x-shape.hotSpot.x, CGRectGetMaxY(main)-p.y+shape.hotSpot.y)];
            [overlay orderFrontRegardless];
        }
        uint64_t sendNs = Now();
        CGPoint client = CGPointMake(p.x-origin.x, p.y-origin.y);
        if ((cdp || shim) && !nativeDnD) {
            if (nativeCursor || nativeTooltip) {
                if (!CGRectContainsPoint(box, p)) { healthy = NO; break; }
                Send(@"native", sky, source, pid, wid, box, type, p, p, p, group);
                Pump(.16);
            }
            struct pollfd input = {STDIN_FILENO, POLLIN, 0};
            Log(cdp ? @"cdp-command" : @"shim-command", @{@"type":@(nativeCursor || nativeTooltip ? kCGEventNull : type), @"client":XY(client),
                @"point":XY(p), @"window":@(wid),
                @"wheel":wheel ? @[@((i % 3 == 2) ? 0 : -24), @(i < 3 ? 1 << i : 0),
                    @(i < 3 ? 0 : i - 2)] : @[], @"cursorZone":@(cursorFixture ? i / 2 : -1)});
            if (poll(&input, 1, 1000) != 1 || getchar() != '+') { healthy = NO; break; }
            if (cursorFixture) {
                NSDictionary *asset = [NSDictionary dictionaryWithContentsOfFile:config[@"cursorAsset"]];
                NSImage *bitmap = [[NSImage alloc] initWithData:asset[@"image"]];
                if (bitmap && !nativeCursor) {
                    bitmap.size = NSMakeSize([asset[@"size"][0] doubleValue], [asset[@"size"][1] doubleValue]);
                    shape = [[NSCursor alloc] initWithImage:bitmap hotSpot:ReadPoint(asset[@"hotspot"])];
                    image.image = shape.image;
                    [image setFrameSize:shape.image.size];
                    [overlay setContentSize:shape.image.size];
                    [overlay setFrameTopLeftPoint:NSMakePoint(p.x-shape.hotSpot.x, CGRectGetMaxY(main)-p.y+shape.hotSpot.y)];
                }
            }
        } else {
            BOOL nativePhase = native || (splitDnD && i <= 1);
            if (proxyDnD) Log(@"proxy-drag-dispatch", @{@"type":@(type), @"point":XY(p), @"sequence":@(group)});
            Send(nativePhase ? @"native" : humanRoute, sky, source, pid, wid, box, type, p, last, ai, group,
                 [mode hasSuffix:@"-zero"]);
        }
        held = splitDnD ? (i >= 0 && i < 9) : type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged;
        last = p;
        Pump(0.13);
        NSRect overlayFrame = overlay.frame;
        CGPoint overlayHotspot = CGPointMake(NSMinX(overlayFrame) + shape.hotSpot.x,
            CGRectGetMaxY(main) - NSMaxY(overlayFrame) + shape.hotSpot.y);
        Log(wheel ? @"wheel" : @"human", @{@"seq":@(++seq), @"type":@(type), @"held":@(held), @"sendNs":@(sendNs), @"point":XY(p),
            @"client":XY(client), @"system":XY(Pointer()),
            @"overlay":native ? (id)NSNull.null : XY(overlayHotspot), @"front":@(Front() == pid),
            @"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft))});
        if (broadPath) {
            NSMutableArray *covering = [NSMutableArray array];
            for (NSDictionary *candidate in CFBridgingRelease(
                     CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID))) {
                if (WID(candidate) == wid) break;
                if (CGRectContainsPoint(Bounds(candidate), p))
                    [covering addObject:@{@"window":@(WID(candidate)),
                        @"layer":candidate[(__bridge NSString *)kCGWindowLayer] ?: @0,
                        @"pid":candidate[(__bridge NSString *)kCGWindowOwnerPID] ?: @0,
                        @"owner":candidate[(__bridge NSString *)kCGWindowOwnerName] ?: @"",
                        @"bounds":candidate[(__bridge NSString *)kCGWindowBounds] ?: @{}}];
            }
            Log(@"hover-route-point", @{@"seq":@(seq), @"windowsAbove":covering});
        }
        if (dragBoard && dnd && (i == 2 || i == 8)) {
            Log(@"drag-board", @{@"seq":@(seq), @"generationChanged":@(dragBoard.changeCount != initialDragGeneration),
                @"hasTextType":@([dragBoard availableTypeFromArray:@[NSPasteboardTypeString]] != nil)});
        }
        if (shimFault && i == 2) {
            Log(@"shim-fault-barrier", @{@"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft))});
            struct pollfd input = {STDIN_FILENO, POLLIN, 0};
            if (poll(&input, 1, 3000) != 1 || getchar() != '+' || Front() != pid ||
                WID(ChromeWindow(pid)) != wid || !CGRectEqualToRect(box, Bounds(ChromeWindow(pid)))) {
                healthy = NO;
                break;
            }
            uint64_t calibrationNs = Now();
            NSMutableArray *probes = [NSMutableArray array];
            for (int dx : {-12, -6, 0}) {
                CGPoint point = CGPointMake(recovery.x + dx, recovery.y);
                if (!CGRectContainsPoint(box, point)) continue;
                [probes addObject:XY(point)];
                Send(@"native", sky, source, pid, wid, box, kCGEventMouseMoved, point, point, point, group);
                Pump(.09);
            }
            Log(@"shim-recovery-calibrate", @{@"points":probes, @"beginNs":@(calibrationNs)});
            char response[96];
            CGPoint calibrated;
            if (poll(&input, 1, 3000) != 1 || !fgets(response, sizeof(response), stdin) ||
                sscanf(response, "+ %lf %lf", &calibrated.x, &calibrated.y) != 2 ||
                !isfinite(calibrated.x) || !isfinite(calibrated.y) || !CGRectContainsPoint(box, calibrated) ||
                Front() != pid || WID(ChromeWindow(pid)) != wid || !CGRectEqualToRect(box, Bounds(ChromeWindow(pid)))) {
                healthy = NO;
                break;
            }
            recovery = calibrated;
            for (CGEventType t : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
                Send(@"native", sky, source, pid, wid, box, t, recovery, recovery, recovery, group);
                Pump(.12);
            }
            Log(@"shim-native-after", @{@"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
                @"system":XY(Pointer()), @"expected":XY(recovery)});
            break;
        }
        if (tooltip) {
            Pump(1.5);
            Log(@"tooltip-dwell", @{@"point":XY(p), @"system":XY(Pointer())});
            struct pollfd input = {STDIN_FILENO, POLLIN, 0};
            if (poll(&input, 1, 3000) != 1 || getchar() != '+') healthy = NO;
        }
        if ((nativeDnD || targetedDnD) && i == 8) Pump(.6);
        if (wheel || shimFault || cursorFixture || tooltip || dnd || broadHover) continue;
        if (handover && !hover && i == 2 && held && NSEvent.pressedMouseButtons) {
            deferNs = Now();
            Log(@"handover-deferred", @{@"globalButtons":@(NSEvent.pressedMouseButtons)});
        }
        if (handover && i == 9 && !hover) releaseNs = sendNs;
        if ([mode isEqual:@"hold"] && i == 2) {
            Log(@"held-barrier", @{@"window":@(wid)});
            Pump(7);
            healthy = NO;
            break;
        }
        if (!handover && (dual || hover) && (i == -1 || i == 2 || i == 4 || i == 6 || i == 9)) {
            if (!OnDisplay(panel, did) || !panel.visible || Front() != pid) { healthy = NO; break; }
            CGEventType phase = i == -1 ? kCGEventLeftMouseDown : i == 9 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
            CGPoint target = CGPointMake(ai.x + (i == 9 ? 44 : i == -1 ? 0 : i * 7), ai.y);
            sendAI(phase, target, group + 100);
            if (!healthy) break;
            aiHeld = i != 9;
            aiLast = target;
            Pump(0.13);
            Log(@"overlap", @{@"humanSeq":@(seq), @"humanHeld":@(held), @"aiCount":@(counter.count),
                @"aiHeld":@(aiHeld), @"system":XY(Pointer()), @"target":XY(target), @"front":@(Front() == pid)});
        } else if (!handover && hasAI && !dual && !hover && (i == 2 || i == 4 || i == 6)) {
            if (!OnDisplay(panel, did) || !panel.visible || Front() != pid) { healthy = NO; break; }
            CGPoint target = CGPointMake(ai.x + (i-4)*22, ai.y);
            for (CGEventType t : {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp}) {
                sendAI(t, target, group + i);
                if (!healthy) break;
                Pump(0.09);
            }
            if (!healthy) break;
            Log(@"overlap", @{@"humanSeq":@(seq), @"humanHeld":@(held), @"aiCount":@(counter.count),
                @"system":XY(Pointer()), @"target":XY(target), @"front":@(Front() == pid)});
            if (i == 4 && config[@"snapshot"]) {
                CGRect crop = CGRectMake(p.x - 120, p.y - 35, 260, 80);
                if (CGRectContainsRect(box, crop)) Snapshot(CGMainDisplayID(), crop, config[@"snapshot"]);
            }
        }
    }
    if (handover && healthy && !held && !NSEvent.pressedMouseButtons &&
        OnDisplay(panel, did) && panel.visible && Front() == pid) {
        uint64_t requested = deferNs ?: Now();
        uint64_t granted = Now();
        CGPoint home = Pointer();
        CGError warp = CGWarpMouseCursorPosition(ai);
        uint64_t warped = Now();
        Log(@"handover-granted", @{@"waitMs":@((granted - requested) / 1e6),
            @"afterUpPostMs":@(releaseNs ? (warped - releaseNs) / 1e6 : 0),
            @"warpMs":@((warped - granted) / 1e6), @"status":@(warp), @"errorPt":@(hypot(Pointer().x-ai.x, Pointer().y-ai.y))});
        for (int step = 0; step < (hover ? 5 : 3); ++step) {
            CGPoint target = CGPointMake(ai.x + step * 11, ai.y);
            if (hover) {
                sendAI(step == 0 ? kCGEventLeftMouseDown : step == 4 ? kCGEventLeftMouseUp :
                    kCGEventLeftMouseDragged, target, group + 100);
                Pump(.13);
            } else {
                sendAI(kCGEventLeftMouseDown, target, group + 100 + step);
                Pump(.09);
                sendAI(kCGEventLeftMouseUp, target, group + 100 + step);
                Pump(.09);
            }
            aiLast = target;
        }
        Log(@"boundary-ai", @{@"system":XY(Pointer()), @"globalButtons":@(NSEvent.pressedMouseButtons)});
        if (Front() == pid && !NSEvent.pressedMouseButtons) CGWarpMouseCursorPosition(home);
    }
    CGPoint endPointer = Pointer();
    if (aiHeld && ((OnDisplay(panel, did) && panel.visible) ||
                  (!inverse && CGRectContainsPoint(virtualBox, endPointer) && hypot(aiLast.x-endPointer.x, aiLast.y-endPointer.y) < 2)))
        Send(aiRoute, sky, source, getpid(), panelID, panelBounds, kCGEventLeftMouseUp, aiLast, aiLast, aiLast, group + 100);
    if (splitDnD && CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) &&
        Front() == pid && WID(ChromeWindow(pid)) == wid) {
        CGPoint actual = Pointer();
        if (CGRectContainsPoint(box, actual))
            Send(@"native", sky, source, pid, wid, box, kCGEventLeftMouseUp, actual, actual, actual, group);
    } else if (held && !cdp && (!shim || nativeDnD) && Front() == pid && WID(ChromeWindow(pid)) == wid)
        Send(native ? @"native" : ([mode isEqual:@"rewrite"] ? @"native" : humanRoute), sky,
            source, pid, wid, box, kCGEventLeftMouseUp, last, last, ai, group);
    Pump(0.35);
    BOOL unreleasedAI = aiHeld && CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
    Log(@"finish", @{@"healthy":@(healthy), @"aiCount":@(counter.count), @"front":@(Front() == pid),
        @"globalHeld":@(CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft)),
        @"system":XY(Pointer())});
    if (proxyDrag) Log(@"proxy-drag-finish", @{@"ended":@(proxyDrag.ended)});
    if (tap) { CFMachPortInvalidate(tap); CFRelease(tap); }
    [overlay orderOut:nil];
    [panel orderOut:nil];
    [capture.stream stopCaptureWithCompletionHandler:nil];
    if (unreleasedAI) {
        Log(@"held-cleanup-gate", @{@"system":XY(Pointer()), @"ai":XY(ai)});
        CFRelease(source);
        return 5;
    }
    CGError restored = CGWarpMouseCursorPosition(initial);
    Log(@"restored", @{@"status":@(restored), @"system":XY(Pointer()), @"initial":XY(initial)});
    CFRelease(source);
    return healthy ? 0 : 5;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc == 3 && !strcmp(argv[1],"--phase31-textedit")) {
            auto configuration = NSWorkspaceOpenConfiguration.configuration;
            configuration.createsNewApplicationInstance = YES;
            NSURL *app = [NSURL fileURLWithPath:@"/System/Applications/TextEdit.app"];
            NSURL *doc = [NSURL fileURLWithPath:@(argv[2])];
            __block pid_t launched = 0;
            [NSWorkspace.sharedWorkspace openURLs:@[doc] withApplicationAtURL:app configuration:configuration
                completionHandler:^(NSRunningApplication *target, NSError *) {
                    launched = target ? target.processIdentifier : -1;
                }];
            for (int i=0; !launched && i<40; ++i) Pump(.1);
            if (launched <= 0) return 3;
            printf("%d\n",launched);
            fflush(stdout);
            while ([NSRunningApplication runningApplicationWithProcessIdentifier:launched]) Pump(.1);
            return 0;
        }
        if (argc == 3 && !strcmp(argv[1],"--mouse-peer")) {
            NSData *data = [@(argv[2]) dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *config = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            return config ? RunMousePeer(config) : 2;
        }
#if defined(PARACHUTE_DRAG_INPUT)
        if (argc == 3 && !strcmp(argv[1],"--drag-peer")) {
            NSData *data = [@(argv[2]) dataUsingEncoding:NSUTF8StringEncoding];
            NSDictionary *config = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            return config ? RunPeerDrag(config) : 2;
        }
#endif
        if (argc != 2) return 2;
        if (!strcmp(argv[1], "--ai-stream") || !strcmp(argv[1], "--ai-stream-zero"))
            return EmitAIStream(!strcmp(argv[1], "--ai-stream-zero"));
        if (!strcmp(argv[1], "--ai-stream-roundtrip")) return EmitAIStream(false,true);
        NSData *data = [NSData dataWithContentsOfFile:@(argv[1])];
        NSDictionary *config = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        return config ? Run(config) : 2;
    }
}
