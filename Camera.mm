#import "Camera.h"
#import "Glyphs.h"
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
    layer.hidden = YES;
    [host.layer addSublayer:layer];
    return layer;
}

// "Mac — Live": the state after an em dash, in a dimmer color.
static NSAttributedString *rowTitle(NSString *name, NSString *status) {
    NSFont *font = [NSFont menuFontOfSize:0];
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:name
        attributes:@{NSFontAttributeName:font}];
    [title appendAttributedString:[[NSAttributedString alloc] initWithString:[@" — " stringByAppendingString:status]
        attributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:NSColor.secondaryLabelColor}]];
    return title;
}

static NSImage *stateDot(CameraState state) {
    return [NSImage imageWithSize:NSMakeSize(10,10) flipped:NO drawingHandler:^BOOL(NSRect) {
        [cameraStateColor(state) setFill];
        glyph::dot(NSMakePoint(5,5), 7);
        return YES;
    }];
}

@interface Camera () <AVCaptureVideoDataOutputSampleBufferDelegate>
@end

@implementation Camera {
    AVSampleBufferDisplayLayer *screen, *pip;
    BOOL isPhone;
    NSMenuItem *row, *message;
    NSString *note;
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
    isPhone = phone;
    row = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    row.target = self;
    message = [menu addItemWithTitle:@"" action:NULL keyEquivalent:@""];
    message.indentationLevel = 1;
    message.hidden = YES;
    // Discovery runs from launch and its device list is observed, so the rows are
    // current when the menu opens and change while it is open.
    discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:
        @[phone ? AVCaptureDeviceTypeContinuityCamera : AVCaptureDeviceTypeBuiltInWideAngleCamera]
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
    [discovery addObserver:self forKeyPath:@"devices" options:0 context:nil];
    [self refresh];
    return self;
}
- (void)dealloc {
    [discovery removeObserver:self forKeyPath:@"devices"];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    __weak Camera *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh]; });
}
- (NSArray<AVCaptureDevice *> *)candidates {
    NSMutableArray *list = [NSMutableArray array];
    for (AVCaptureDevice *device in discovery.devices)
        if (device.connected) [list addObject:device];
    return list;
}
- (NSString *)lastCameraKey { return isPhone ? @"LastCamera.iPhone" : @"LastCamera.Mac"; }
// The only candidate, or else the camera used last time if it is connected.
- (AVCaptureDevice *)preferredIn:(NSArray<AVCaptureDevice *> *)list {
    if (list.count == 1) return list.firstObject;
    NSString *last = [NSUserDefaults.standardUserDefaults stringForKey:self.lastCameraKey];
    for (AVCaptureDevice *device in list)
        if ([device.uniqueID isEqual:last]) return device;
    return nil;
}
// One row per camera. Clicking it starts or stops the camera. A submenu to
// choose a device appears only when there are two or more candidates; choosing
// the checked device again stops it.
- (void)refresh {
    NSArray<AVCaptureDevice *> *list = self.candidates;
    AVCaptureDevice *shown = selected ?: [self preferredIn:list];
    CameraState state = self.state;
    // After a failure the row reads "Off" in orange, with the reason on the line below.
    NSString *status = cameraStateTitle(state == CameraState::Failed ? CameraState::Off : state);
    row.attributedTitle = rowTitle(isPhone ? @"iPhone" : @"Mac", status);
    row.image = stateDot(state);
    row.toolTip = shown ? cameraName(shown) : nil;
    if (list.count > 1) {
        NSMenu *choices = [NSMenu new];
        for (AVCaptureDevice *device in list) {
            NSMenuItem *entry = [choices addItemWithTitle:cameraName(device) action:@selector(start:) keyEquivalent:@""];
            entry.target = self;
            entry.representedObject = device.uniqueID;
            entry.state = [device.uniqueID isEqual:selected.uniqueID] ? NSControlStateValueOn : NSControlStateValueOff;
        }
        row.submenu = choices;
        row.action = NULL;
    } else {
        row.submenu = nil;
        row.action = selected || list.count ? @selector(toggle:) : NULL;
    }
    // A failure reason, or a hint after Start Both Cameras could not pick a camera.
    NSString *detail = _failureReason ?: note;
    message.title = detail ?: @"";
    message.hidden = detail == nil;
}
- (void)notify {
    [self refresh];
    if (_changed) _changed();
}
- (void)toggle:(id)sender {
    if (selected) [self stop];
    else [self startPreferredDevice];
}
- (void)showPreviewIn:(NSView *)view {
    previewVisible = view != nil;
    if (view && !pip) pip = videoLayer(view);
    if (!view && pip) {
        pip.hidden = YES;
        [pip.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    }
}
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
    screen.hidden = pip.hidden = YES;
    [screen.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    [pip.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    selected = nil;
    note = nil;
    [self notify];
}
- (void)fail:(NSString *)reason {
    [self stop];
    _failureReason = [reason copy];
    [self notify];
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
- (void)startPreferredDevice {
    if (selected) return;
    NSArray<AVCaptureDevice *> *list = self.candidates;
    AVCaptureDevice *device = [self preferredIn:list];
    if (device) { [self startDevice:device]; return; }
    note = list.count ? @"Choose a camera to use" : @"No camera found";
    [self refresh];
}
- (void)start:(NSMenuItem *)sender {
    AVCaptureDevice *device = [self deviceForItem:sender];
    if (device && [selected.uniqueID isEqual:device.uniqueID]) [self stop];
    else [self startDevice:device];
}
- (void)startDevice:(AVCaptureDevice *)device {
    if (!device) { [self fail:@"Selected camera not found"]; return; }
    if ([selected.uniqueID isEqual:device.uniqueID]) return;
    [self stop];
    selected = device;
    pending = YES;
    [NSUserDefaults.standardUserDefaults setObject:device.uniqueID forKey:self.lastCameraKey];
    [self notify];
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
            if (layer.hidden) layer.hidden = NO;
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
        [self notify];
    }
    [self render:sample];
}
- (BOOL)streaming { return session && !pending; }
- (CameraState)state {
    if (selected) return pending ? CameraState::Starting : CameraState::Live;
    if (_failureReason) return CameraState::Failed;
    return self.available ? CameraState::Off : CameraState::NotFound;
}
- (BOOL)available { return self.candidates.count > 0; }
- (BOOL)testMenu {
    // Refresh twice to check that rebuilding does not duplicate entries.
    [self refresh];
    [self refresh];
    NSArray<AVCaptureDevice *> *list = self.candidates;
    for (AVCaptureDevice *device in list)
        if (device.isContinuityCamera != isPhone) return NO;
    NSLog(@"Camera row: %@",row.attributedTitle.string);
    NSString *expected = [NSString stringWithFormat:@"%@ — %@", isPhone ? @"iPhone" : @"Mac", list.count ? @"Off" : @"Not Found"];
    if (![row.attributedTitle.string isEqual:expected] || !message.hidden) return NO;
    if (list.count == 0) return !row.submenu && !row.action;
    if (list.count == 1) return !row.submenu && row.action == @selector(toggle:)
        && [row.toolTip isEqual:cameraName(list.firstObject)];
    NSMutableSet *ids = [NSMutableSet set];
    for (NSMenuItem *entry in row.submenu.itemArray) {
        AVCaptureDevice *device = [self deviceForItem:entry];
        if (entry.action != @selector(start:) || !device || ![entry.title isEqual:cameraName(device)] || [ids containsObject:device.uniqueID]) return NO;
        [ids addObject:device.uniqueID];
    }
    return !row.action && ids.count == list.count;
}
- (BOOL)testRenderingIn:(NSView *)host {
    if (![self testMenu]) return NO;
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
        ok = !screen.hidden && pip.hidden;
        [self showPreviewIn:host];
        [self render:frame];
        NSDate *end = [NSDate dateWithTimeIntervalSinceNow:2];
        while ((!screen.readyForDisplay || !pip.readyForDisplay) && end.timeIntervalSinceNow>0)
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.02]];
        ok = ok && screen.readyForDisplay && pip.readyForDisplay && !pip.hidden;
        [self stop];
        ok = ok && screen.hidden && pip.hidden;
    }
    if (frame) CFRelease(frame);
    if (format) CFRelease(format);
    if (pixel) CFRelease(pixel);
    return ok;
}
@end
