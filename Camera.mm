#import "Camera.h"
#import <AVFoundation/AVFoundation.h>

static NSString *cameraName(AVCaptureDevice *device) {
    return device.isContinuityCamera ? [@"iPhone · " stringByAppendingString:device.localizedName]
                                     : @"Macの内蔵カメラ";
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
- (instancetype)initWithDisplay:(NSView *)display preview:(NSView *)preview menu:(NSMenu *)menu phone:(BOOL)phone {
    if (!(self = [super init])) return nil;
    queue = dispatch_queue_create("Parachute.capture", DISPATCH_QUEUE_SERIAL);
    screen = videoLayer(display);
    pip = videoLayer(preview);
    sourceMenu = menu;
    isPhone = phone;
    NSInteger index = menu.numberOfItems;
    message = [menu insertItemWithTitle:@"カメラはオフです" action:NULL keyEquivalent:@"" atIndex:index++];
    discovery = [AVCaptureDeviceDiscoverySession discoverySessionWithDeviceTypes:
        @[phone ? AVCaptureDeviceTypeContinuityCamera : AVCaptureDeviceTypeBuiltInWideAngleCamera]
        mediaType:AVMediaTypeVideo position:AVCaptureDevicePositionUnspecified];
    menu.delegate = self;
    stopItem = [menu insertItemWithTitle:@"カメラを停止" action:@selector(stopCamera:) keyEquivalent:@"" atIndex:index++];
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
    if (!found) [menu insertItemWithTitle:(isPhone ? @"iPhone（未検出）" : @"内蔵カメラ（未検出）") action:NULL keyEquivalent:@"" atIndex:index];
}
- (void)setPreviewVisible:(BOOL)visible {
    previewVisible = visible;
    if (!visible) {
        pip.hidden = YES;
        [pip.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    }
}
- (void)stopCamera:(id)sender { [self stop]; }
- (void)stop {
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
    for (AVSampleBufferDisplayLayer *layer in @[screen,pip]) {
        layer.hidden = YES;
        [layer.sampleBufferRenderer flushWithRemovalOfDisplayedImage:YES completionHandler:nil];
    }
    selected = nil;
    stopItem.hidden = YES;
    if (_changed) _changed();
    message.title = @"カメラはオフです";
}
- (void)fail:(NSString *)reason {
    [self stop];
    message.title = reason;
    NSLog(@"%@",reason);
}
- (void)interrupted:(NSNotification *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (notice.object == self->session) [self fail:@"カメラが中断されました。再選択してください"];
    });
}
- (void)disconnected:(NSNotification *)notice {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self->selected && notice.object == self->selected)
            [self fail:@"カメラの接続が切れました。再選択してください"];
    });
}
- (void)connect {
    AVCaptureDevice *device = selected;
    if (!device.connected) { [self fail:@"選択したカメラが見つかりません"]; return; }
    NSError *error = nil;
    AVCaptureDeviceInput *input = [AVCaptureDeviceInput deviceInputWithDevice:device error:&error];
    session = [AVCaptureSession new];
    if (!input || ![session canAddInput:input]) {
        [self fail:error.localizedDescription ?: @"カメラを開けません"]; return;
    }
    [session addInput:input];
    if ([session canSetSessionPreset:AVCaptureSessionPreset1280x720])
        session.sessionPreset = AVCaptureSessionPreset1280x720;
    output = [AVCaptureVideoDataOutput new];
    output.alwaysDiscardsLateVideoFrames = YES;
    if (![session canAddOutput:output]) { [self fail:@"映像出力を追加できません"]; return; }
    [session addOutput:output];
    [output setSampleBufferDelegate:self queue:dispatch_get_main_queue()];
    for (NSString *name in @[AVCaptureSessionRuntimeErrorNotification, AVCaptureSessionWasInterruptedNotification])
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interrupted:) name:name object:session];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(disconnected:)
        name:AVCaptureDeviceWasDisconnectedNotification object:device];
    AVCaptureSession *current = session;
    dispatch_async(queue, ^{ [current startRunning]; });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,15*NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (self->session == current && self->pending) [self fail:@"映像を取得できませんでした"];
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
        if (candidate) { message.title = @"使用するカメラを選んでください"; return; }
        candidate = entry;
    }
    if (candidate) [self start:candidate];
    else message.title = @"カメラが見つかりません";
}
- (void)start:(NSMenuItem *)sender {
    AVCaptureDevice *device = [self deviceForItem:sender];
    if (!device) { [self fail:@"選択したカメラが見つかりません"]; return; }
    if ([selected.uniqueID isEqual:device.uniqueID]) return;
    [self stop];
    selected = device;
    pending = YES;
    stopItem.hidden = NO;
    if (_changed) _changed();
    message.title = [cameraName(device) stringByAppendingString:@" を準備中…"];
    NSUInteger token = ++generation;
    [AVCaptureDevice requestAccessForMediaType:AVMediaTypeVideo completionHandler:^(BOOL allowed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (token != self->generation) return;
            if (allowed) [self connect];
            else [self fail:@"システム設定の「カメラ」でアクセスを許可してください"];
        });
    }];
}
- (void)render:(CMSampleBufferRef)sample {
    CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample,true);
    CFDictionarySetValue((CFMutableDictionaryRef)CFArrayGetValueAtIndex(attachments,0),
        kCMSampleAttachmentKey_DisplayImmediately,kCFBooleanTrue);
    for (AVSampleBufferDisplayLayer *layer in @[screen,pip]) {
        if (layer == pip && !previewVisible) continue;
        AVSampleBufferVideoRenderer *renderer = layer.sampleBufferRenderer;
        if (renderer.status == AVQueuedSampleBufferRenderingStatusFailed) {
            [self fail:@"映像の表示に失敗しました"]; return;
        }
        if (!renderer.readyForMoreMediaData) continue;
        [renderer enqueueSampleBuffer:sample];
        if (layer.hidden) layer.hidden = NO;
    }
}
- (void)captureOutput:(AVCaptureOutput *)source didOutputSampleBuffer:(CMSampleBufferRef)sample
       fromConnection:(AVCaptureConnection *)connection {
    if (source != output || !CMSampleBufferGetImageBuffer(sample)) return;
    lastFrame = CACurrentMediaTime();
    if (pending) {
        pending = NO;
        watchdog = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *) {
            if (CACurrentMediaTime() - self->lastFrame > 5)
                [self fail:@"映像が途切れました。再選択してください"];
        }];
        message.title = [cameraName(selected) stringByAppendingString:@" を表示中"];
        if (_changed) _changed();
    }
    [self render:sample];
}
- (BOOL)streaming { return session && !pending; }
- (BOOL)testRendering {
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
        [self setPreviewVisible:NO];
        [self render:frame];
        ok = !screen.hidden && pip.hidden;
        [self setPreviewVisible:YES];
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
