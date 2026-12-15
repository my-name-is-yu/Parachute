#import "Camera.h"
#import <AVFoundation/AVFoundation.h>

static NSString *cameraName(AVCaptureDevice *device) {
    return device.isContinuityCamera ? [@"iPhone · " stringByAppendingString:device.localizedName]
                                     : @"Built-in Mac Camera";
}

static AVSampleBufferDisplayLayer *videoLayer(NSView *host) {
    host.wantsLayer = YES;
    AVSampleBufferDisplayLayer *layer = [AVSampleBufferDisplayLayer layer];
    layer.frame = host.bounds;
    layer.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
    layer.videoGravity = AVLayerVideoGravityResizeAspect;
    layer.backgroundColor = NSColor.blackColor.CGColor;
    layer.opacity = 0;
    [host.layer addSublayer:layer];
    return layer;
}

static BOOL visible(CALayer *layer) { return layer && layer.opacity > 0; }

// Fade video over the placeholder underneath. The last image is removed only
// after it has faded out, and only if nothing has shown it again meanwhile.
static void fade(AVSampleBufferDisplayLayer *layer, BOOL show, double duration) {
    if (!layer || visible(layer) == show) return;
    [CATransaction begin];
    [CATransaction setAnimationDuration:duration];
    [CATransaction setAnimationTimingFunction:[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    if (!show) [CATransaction setCompletionBlock:^{
        if (!visible(layer)) [layer.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    }];
    layer.opacity = show;
    [CATransaction commit];
}

@interface Camera () <AVCaptureVideoDataOutputSampleBufferDelegate, NSMenuDelegate>
@end

@implementation Camera {
    AVSampleBufferDisplayLayer *screen, *pip;
    NSMenu *sourceMenu;
    BOOL isPhone;
    NSMenuItem *stopItem, *message;
    AVCaptureDeviceDiscoverySession *discovery;
    AVCaptureDevice *selected;
    AVCaptureSession *session;
    AVCaptureVideoDataOutput *output;
    dispatch_queue_t queue;
    BOOL previewVisible, pending;
    NSUInteger generation;
    NSTimer *watchdog;
    double lastFrame;
}
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone {
    if (!(self = [super init])) return nil;
    queue = dispatch_queue_create("Parachute.capture", DISPATCH_QUEUE_SERIAL);
    screen = videoLayer(display);
    sourceMenu = menu;
    isPhone = phone;
    NSInteger index = menu.numberOfItems;
    message = [menu insertItemWithTitle:@"Camera is off" action:NULL keyEquivalent:@"" atIndex:index++];
    discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:
        @[phone ? AVCaptureDeviceTypeContinuityCamera : AVCaptureDeviceTypeBuiltInWideAngleCamera]
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
    menu.delegate = self;
    stopItem = [menu insertItemWithTitle:@"Stop Camera" action:@selector(stopCamera:) keyEquivalent:@"" atIndex:index++];
    stopItem.target = self;
    stopItem.hidden = YES;

    return self;
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    NSInteger index = [menu indexOfItem:message]+1;
    while ([menu itemAtIndex:index] != stopItem) [menu removeItemAtIndex:index];
    BOOL found = NO;
    for (AVCaptureDevice *device in discovery.devices) {
        if (!device.connected) continue;
        found = YES;
        NSMenuItem *entry = [menu insertItemWithTitle:cameraName(device) action:@selector(start:)
            keyEquivalent:@"" atIndex:index++];
        entry.target = self;
        entry.representedObject = device.uniqueID;
        entry.state = [device.uniqueID isEqual:selected.uniqueID] ? NSControlStateValueOn : NSControlStateValueOff;
    }
    if (!found) [menu insertItemWithTitle:(isPhone ? @"iPhone (not detected)" : @"Built-in Camera (not detected)") action:NULL keyEquivalent:@"" atIndex:index];
}
- (void)showPreviewIn:(NSView *)view {
    previewVisible = view != nil;
    if (view && !pip) pip = videoLayer(view);
    if (!view && pip) {
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        pip.opacity = 0;
        [CATransaction commit];
        [pip.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    }
}
- (void)stopCamera:(id)sender { [self stop]; }
- (void)stop {
    _failureReason = nil;
    generation++;
    [watchdog invalidate];
    watchdog = nil;
    pending = NO;
    [NSNotificationCenter.defaultCenter removeObserver:self];
    AVCaptureSession *old = session;
    [output setSampleBufferDelegate:nil queue:NULL];
    output = nil;
    session = nil;
    if (old) dispatch_async(queue, ^{ [old stopRunning]; });
    fade(screen, NO, .2);
    fade(pip, NO, .2);
    selected = nil;
    stopItem.hidden = YES;
    if (_changed) _changed();
    message.title = @"Camera is off";
}
- (void)fail:(NSString *)reason {
    [self stop];
    _failureReason = [reason copy];
    if (_changed) _changed();
    message.title = reason;
    NSLog(@"%@",reason);
}
- (void)interrupted:(NSNotification *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (notice.object == self->session) [self fail:@"Camera was interrupted. Please select it again."];
    });
}
- (void)disconnected:(NSNotification *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->selected && notice.object == self->selected)
            [self fail:@"Camera disconnected. Please select it again."];
    });
}
- (void)connect {
    AVCaptureDevice *device = selected;
    if (!device.connected) { [self fail:@"Selected camera not found"]; return; }
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    session = [AVCaptureSession new];
    if (!input || ![session canAddInput:input]) {
        [self fail:error.localizedDescription ?: @"Cannot open the camera"]; return;
    }
    [session addInput:input];
    if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720])
        session.sessionPreset = AVCaptureSessionPreset1280x720;
    output = [AVCaptureVideoDataOutput new];
    output.alwaysDiscardsLateVideoFrames = YES;
    if (![session canAddOutput:output]) { [self fail:@"Cannot add video output"]; return; }
    [session addOutput:output];
    // Preserve native 420v on Mac and Continuity cameras. Without explicit dimensions
    // macOS can deliver 1080p even with the 720p session preset.
    if ([session.sessionPreset isEqual:AVCaptureSessionPreset1280x720] &&
        CMFormatDescriptionGetMediaSubType(device.activeFormat.formatDescription) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange &&
        [output.availableVideoCVPixelFormatTypes containsObject:@(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)]) {
        output.videoSettings = @{
            (id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange),
            (id)kCVPixelBufferWidthKey: @1280,
            (id)kCVPixelBufferHeightKey: @720
        };
    }
    [output setSampleBufferDelegate:self queue:dispatch_get_main_queue()];
    for (NSString *name in @[AVCaptureSessionRuntimeErrorNotification, AVCaptureSessionWasInterruptedNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interrupted:) name:name object:session];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(disconnected:)
        name:AVCaptureDeviceWasDisconnectedNotification object:device];
    AVCaptureSession *current = session;
    dispatch_async(queue, ^{ [current startRunning]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self->session == current && self->pending) [self fail:@"No video received"];
    });
}
- (AVCaptureDevice *)deviceForItem:(NSMenuItem *)item {
    for (AVCaptureDevice *device in discovery.devices)
        if (device.connected && [device.uniqueID isEqual:item.representedObject]) return device;
    return nil;
}
- (void)startOnlyDevice {
    if (pending || session) return;
    [self menuNeedsUpdate:sourceMenu];
    NSMenuItem *candidate = nil;
    for (NSMenuItem *entry in sourceMenu.itemArray) {
        if (entry.action != @selector(start:)) continue;
        if (candidate) { message.title = @"Choose a camera to use"; return; }
        candidate = entry;
    }
    if (candidate) [self start:candidate];
    else message.title = @"No camera found";
}
- (void)start:(NSMenuItem *)sender {
    AVCaptureDevice *device = [self deviceForItem:sender];
    if (!device) { [self fail:@"Selected camera not found"]; return; }
    if ([selected.uniqueID isEqual:device.uniqueID]) return;
    [self stop];
    selected = device;
    pending = YES;
    stopItem.hidden = NO;
    if (_changed) _changed();
    message.title = [cameraName(device) stringByAppendingString:@" — starting…"];
    NSUInteger token = ++generation;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL allowed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != self->generation) return;
            if (allowed) [self connect];
            else [self fail:@"Allow camera access in System Settings > Privacy & Security > Camera"];
        });
    }];
}
- (void)render:(CMSampleBufferRef)sample {
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample,true);
    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments,0),
        kCMSampleAttachmentKey_DisplayImmediately,kCFBooleanTrue);
    auto enqueue = [&](AVSampleBufferDisplayLayer *layer) {
        AVSampleBufferVideoRenderer *renderer = layer.sampleBufferRenderer;
        if (renderer.status == AVQueuedSampleBufferRenderingStatusFailed) return false;
        if (renderer.readyForMoreMediaData) {
            [renderer enqueueSampleBuffer:sample];
            fade(layer, YES, .15);
        }
        return true;
    };
    if (!enqueue(screen) || (previewVisible && !enqueue(pip)))
        [self fail:@"Failed to display video"];
}
- (void)captureOutput:(AVCaptureOutput *)source didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    if (source != output || !CMSampleBufferGetImageBuffer(sample)) return;
    lastFrame = CACurrentMediaTime();
    if (pending) {
        pending = NO;
        watchdog = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {
            if (CACurrentMediaTime() - self->lastFrame > 5)
                [self fail:@"Video stopped. Please select the camera again."];
        }];
        message.title = [cameraName(selected) stringByAppendingString:@" — live"];
        if (_changed) _changed();
    }
    [self render:sample];
}
- (BOOL)streaming { return session && !pending; }
- (CameraState)state {
    if (selected) return pending ? CameraState::Starting : CameraState::Live;
    return _failureReason ? CameraState::Failed : CameraState::Off;
}
- (BOOL)testRenderingIn:(NSView *)host {
    // Rebuild twice to check that reopening the menu does not duplicate entries.
    [self menuNeedsUpdate:sourceMenu];
    [self menuNeedsUpdate:sourceMenu];
    NSMutableSet *ids = [NSMutableSet set];
    for (NSMenuItem *entry in sourceMenu.itemArray) {
        if (entry.action != @selector(start:)) continue;
        AVCaptureDevice *device = [self deviceForItem:entry];
        if (!device || device.isContinuityCamera != isPhone || ![entry.title isEqual:cameraName(device)] || [ids containsObject:device.uniqueID]) return NO;
        [ids addObject:device.uniqueID];
        NSLog(@"Camera menu: %@ (%@)",entry.title,device.deviceType);
    }
    for (AVCaptureDevice *device in discovery.devices)
        if (device.connected && ![ids containsObject:device.uniqueID]) return NO;
    CVPixelBufferRef pixel = nullptr;
    CMVideoFormatDescriptionRef format = nullptr;
    CMSampleBufferRef frame = nullptr;
    CMSampleTimingInfo timing = {CMTimeMake(1,30),kCMTimeZero,kCMTimeInvalid};
    NSDictionary *attrs = @{(id)kCVPixelBufferIOSurfacePropertiesKey:@{}};
    BOOL ok = !CVPixelBufferCreate(NULL,320,180,kCVPixelFormatType_32BGRA,(__bridge CFDictionaryRef)attrs,&pixel)
        && !CMVideoFormatDescriptionCreateForImageBuffer(NULL,pixel,&format)
        && !CMSampleBufferCreateReadyWithImageBuffer(NULL,pixel,format,&timing,&frame);
    if (ok) {
        [self showPreviewIn:nil];
        [self render:frame];
        ok = visible(screen) && !visible(pip);
        [self showPreviewIn:host];
        [self render:frame];
        NSDate *end = [NSDate dateWithTimeIntervalSinceNow:2];
        while ((!screen.readyForDisplay || !pip.readyForDisplay) && end.timeIntervalSinceNow>0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
        ok = ok && screen.readyForDisplay && pip.readyForDisplay && visible(pip);
        [self stop];
        ok = ok && !visible(screen) && !visible(pip) && self.state == CameraState::Off;
    }
    if (frame) CFRelease(frame);
    if (format) CFRelease(format);
    if (pixel) CFRelease(pixel);
    return ok;
}
@end
