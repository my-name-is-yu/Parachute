#import "Video.h"
#import <AVFoundation/AVFoundation.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <mach/mach_time.h>

static NSNumber *SampleHash(CVPixelBufferRef pixels) {
    if (CVPixelBufferGetPixelFormatType(pixels) != kCVPixelFormatType_32BGRA ||
        CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly) != kCVReturnSuccess) return nil;
    const unsigned char *base = CVPixelBufferGetBaseAddress(pixels);
    size_t stride = CVPixelBufferGetBytesPerRow(pixels);
    size_t w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels);
    uint64_t hash = 14695981039346656037ULL;
    if (base) for (size_t y = 0; y < h; y += 8)
        for (size_t x = 0; x < w * 4; x += 32)
            for (size_t b = 0; b < 4; b++) hash = (hash ^ base[y * stride + x + b]) * 1099511628211ULL;
    CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
    return base ? @(hash) : nil;
}

@interface ProxyVideo () <SCStreamOutput, SCStreamDelegate>
@property(nonatomic, weak) NSView *view;
@property(nonatomic) CGWindowID wid;
@property(nonatomic) pid_t pid;
@property(nonatomic, copy) void (^report)(NSString *, NSDictionary *);
@property(nonatomic, strong) SCStream *stream;
@property(nonatomic, strong) AVSampleBufferDisplayLayer *layer;
@end

@implementation ProxyVideo
- (instancetype)initWithView:(NSView *)view window:(CGWindowID)wid owner:(pid_t)pid
                      report:(void (^)(NSString *, NSDictionary *))report {
    if ((self = [super init])) {
        _view = view;
        _wid = wid;
        _pid = pid;
        _report = [report copy];
    }
    return self;
}
- (void)start {
    if (!CGPreflightScreenCaptureAccess()) {
        _report(@"video-permission", @{});
        return;
    }
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *list, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSView *view = self.view;
            if (!view) return;
            SCWindow *target = nil;
            for (SCWindow *window in list.windows)
                if (window.windowID == self.wid && window.owningApplication.processID == self.pid) {
                    target = window;
                    break;
                }
            if (!target) {
                self.report(@"video-missing", @{@"error": @(error.code)});
                return;
            }
            SCStreamConfiguration *config = [SCStreamConfiguration new];
            CGFloat scale = MIN(1.0, 1280.0 / MAX(target.frame.size.width, target.frame.size.height));
            config.width = MAX(2, lround(target.frame.size.width * scale / 2) * 2);
            config.height = MAX(2, lround(target.frame.size.height * scale / 2) * 2);
            config.minimumFrameInterval = CMTimeMake(1, 30);
            config.queueDepth = 3;
            config.showsCursor = NO;
            config.ignoreShadowsSingleWindow = YES;
            config.ignoreGlobalClipSingleWindow = YES;
            config.pixelFormat = kCVPixelFormatType_32BGRA;
            SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:target];
            SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:self];
            NSError *addError = nil;
            if (![stream addStreamOutput:self type:SCStreamOutputTypeScreen
                         sampleHandlerQueue:dispatch_get_main_queue() error:&addError]) {
                self.report(@"video-error", @{@"error": @(addError.code)});
                return;
            }
            AVSampleBufferDisplayLayer *layer = [AVSampleBufferDisplayLayer layer];
            layer.videoGravity = AVLayerVideoGravityResize;
            layer.frame = view.bounds;
            layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            view.wantsLayer = YES;
            [view.layer addSublayer:layer];
            self.layer = layer;
            self.stream = stream;
            [stream startCaptureWithCompletionHandler:^(NSError *startError) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (self.stream != stream) return;
                    self.report(startError ? @"video-error" : @"video-start",
                                @{@"error": @(startError.code), @"width": @(config.width),
                                  @"height": @(config.height), @"onScreen": @(target.onScreen)});
                    if (startError) [self stop];
                });
            }];
        });
    }];
}
- (void)stop {
    _view = nil;
    SCStream *stream = _stream;
    _stream = nil;
    [stream removeStreamOutput:self type:SCStreamOutputTypeScreen error:NULL];
    [stream stopCaptureWithCompletionHandler:nil];
    [_layer removeFromSuperlayer];
    _layer = nil;
}
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.stream != stream) return;
        self.report(@"video-stopped", @{@"error": @(error.code)});
        [self stop];
    });
}
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    if (stream != _stream || type != SCStreamOutputTypeScreen || !CMSampleBufferIsValid(sample)) return;
    NSArray *rows = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, false);
    NSDictionary *frame = rows.firstObject;
    NSNumber *status = frame[SCStreamFrameInfoStatus];
    if (!status || status.integerValue != SCFrameStatusComplete || !CMSampleBufferGetImageBuffer(sample)) return;
    uint64_t now = mach_absolute_time(), display = [frame[SCStreamFrameInfoDisplayTime] unsignedLongLongValue];
    NSNumber *hash = self.freshnessMetrics ? SampleHash(CMSampleBufferGetImageBuffer(sample)) : nil;
    AVSampleBufferVideoRenderer *renderer = _layer.sampleBufferRenderer;
    BOOL queued = renderer.readyForMoreMediaData;
    uint64_t enqueued = 0;
    if (queued) {
        CFArrayRef entries = CMSampleBufferGetSampleAttachmentsArray(sample, true);
        if (CFArrayGetCount(entries)) {
            CFMutableDictionaryRef attachment = (CFMutableDictionaryRef)CFArrayGetValueAtIndex(entries, 0);
            CFDictionarySetValue(attachment, kCMSampleAttachmentKey_DisplayImmediately, kCFBooleanTrue);
        }
        [renderer enqueueSampleBuffer:sample];
        if (self.freshnessMetrics) enqueued = mach_absolute_time();
    }
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    double age = display && now >= display ? (double)(now - display) * timebase.numer / timebase.denom / 1e6 : -1;
    _report(@"video-frame", @{@"queued": @(queued), @"captureAgeMs": @(age)});
    if (self.freshnessMetrics) _report(@"video-freshness",
        @{@"sourceMachTime": @(display), @"callbackMachTime": @(now), @"hash": hash ?: NSNull.null,
          @"queued": @(queued), @"enqueueMachTime": enqueued ? @(enqueued) : NSNull.null});
}
@end
