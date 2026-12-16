#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <IOSurface/IOSurface.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

static void Log(NSString *kind, NSDictionary *fields) {
    NSMutableDictionary *row = [fields mutableCopy];
    row[@"kind"] = kind;
    row[@"t"] = @(clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
    puts([[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:row options:0 error:NULL]
                                encoding:NSUTF8StringEncoding] UTF8String]);
    fflush(stdout);
}

static NSArray *Colors(const uint8_t *bytes, size_t w, size_t h, size_t stride, BOOL bgra) {
    const int palette[][3] = {{224,24,166},{24,190,76},{24,122,232},{245,142,27},{104,39,184},{24,174,178}};
    NSUInteger counts[6] = {};
    for (size_t y = 0; y < h; y += 3) for (size_t x = 0; x < w; x += 3) {
        const uint8_t *p = bytes + y * stride + x * 4;
        for (NSUInteger i = 0; i < 6; i++)
            if (abs(p[bgra ? 2 : 0] - palette[i][0]) < 11 && abs(p[1] - palette[i][1]) < 11 &&
                abs(p[bgra ? 0 : 2] - palette[i][2]) < 11) ++counts[i];
    }
    NSMutableArray *result = [NSMutableArray array];
    for (NSUInteger i = 0; i < 6; i++) [result addObject:@(counts[i])];
    return result;
}

static void Image(NSString *kind, CGImageRef image, NSInteger error, NSString *path) {
    if (!image) { Log(kind, @{@"error": @(error), @"available": @NO}); return; }
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!ctx) return;
    CGContextDrawImage(ctx, CGRectMake(0,0,w,h), image);
    Log(kind, @{@"colors": Colors(CGBitmapContextGetData(ctx), w, h, w * 4, NO), @"size": @[@(w), @(h)]});
    CGContextRelease(ctx);
    if (path) {
        NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
        [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
    }
}

@interface Sample : NSObject <SCStreamOutput>
@property(nonatomic) BOOL physical;
@end
@implementation Sample
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sample ofType:(SCStreamOutputType)type {
    CVImageBufferRef buffer = CMSampleBufferGetImageBuffer(sample);
    if (!buffer || CVPixelBufferLockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly)) return;
    const uint8_t *bytes = CVPixelBufferGetBaseAddress(buffer);
    NSArray *attachments = (__bridge NSArray *)CMSampleBufferGetSampleAttachmentsArray(sample, NO);
    NSDictionary *frame = attachments.firstObject;
    IOSurfaceRef surface = CVPixelBufferGetIOSurface(buffer);
    uint64_t displayTime = [frame[SCStreamFrameInfoDisplayTime] unsignedLongLongValue];
    mach_timebase_info_data_t timebase;
    mach_timebase_info(&timebase);
    uint64_t captureNs = (uint64_t)((long double)displayTime * timebase.numer / timebase.denom);
    if (bytes) Log(self.physical ? @"physical-frame" : @"stream", @{@"colors": Colors(bytes,CVPixelBufferGetWidth(buffer),CVPixelBufferGetHeight(buffer),
                                                CVPixelBufferGetBytesPerRow(buffer),YES),
                                @"status": frame[SCStreamFrameInfoStatus] ?: @(-1),
                                @"displayTime": frame[SCStreamFrameInfoDisplayTime] ?: @0,
                                @"captureNs": @(captureNs),
                                @"surface": @(surface ? IOSurfaceGetID(surface) : 0),
                                @"seed": @(surface ? IOSurfaceGetSeed(surface) : 0)});
    CVPixelBufferUnlockBaseAddress(buffer, kCVPixelBufferLock_ReadOnly);
}
@end

static void Physical(void) {
    CGDirectDisplayID main = CGMainDisplayID();
    [SCShareableContent getShareableContentExcludingDesktopWindows:NO onScreenWindowsOnly:YES
        completionHandler:^(SCShareableContent *content, NSError *error) {
        SCDisplay *display = nil;
        for (SCDisplay *candidate in content.displays)
            if (candidate.displayID == main) { display = candidate; break; }
        if (!display) { Log(@"physical-error", @{@"error":@(error.code)}); exit(3); }
        SCContentFilter *filter = [[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
        SCStreamConfiguration *config = [SCStreamConfiguration new];
        config.width = display.width;
        config.height = display.height;
        config.showsCursor = NO;
        config.minimumFrameInterval = CMTimeMake(1, 30);
        config.pixelFormat = kCVPixelFormatType_32BGRA;
        SCStream *stream = [[SCStream alloc] initWithFilter:filter configuration:config delegate:nil];
        Sample *output = [Sample new];
        output.physical = YES;
        NSError *addError = nil;
        if (![stream addStreamOutput:output type:SCStreamOutputTypeScreen
                     sampleHandlerQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0) error:&addError]) {
            Log(@"physical-error", @{@"error":@(addError.code)});
            exit(3);
        }
        [stream startCaptureWithCompletionHandler:^(NSError *startError) {
            Log(@"physical-ready", @{@"display":@(main), @"error":@(startError.code)});
            if (startError) exit(3);
            dispatch_source_t keepAlive = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0,
                                                                 dispatch_get_main_queue());
            signal(SIGTERM, SIG_IGN);
            dispatch_source_set_event_handler(keepAlive, ^{
                [stream stopCaptureWithCompletionHandler:^(NSError *stopError) {
                    Log(@"physical-stop", @{@"error":@(stopError.code)});
                    exit(0);
                }];
                (void)output;
                dispatch_source_cancel(keepAlive);
            });
            dispatch_resume(keepAlive);
        }];
    }];
    dispatch_main();
}

static void Capture(CGWindowID wid, double seconds, NSString *prefix, BOOL screenshotsOnly) {
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *content, NSError *error) {
        SCWindow *window = nil;
        for (SCWindow *item in content.windows) if (item.windowID == wid) window = item;
        Log(@"capture-ready", @{@"listed": @(window != nil), @"onScreen": @(window.onScreen), @"error": @(error.code)});
        SCContentFilter *filter = window ? [[SCContentFilter alloc] initWithDesktopIndependentWindow:window] : nil;
        SCStreamConfiguration *config = [SCStreamConfiguration new];
        config.width = 400;
        config.height = 300;
        config.showsCursor = NO;
        config.ignoreShadowsSingleWindow = YES;
        config.ignoreGlobalClipSingleWindow = YES;
        config.minimumFrameInterval = CMTimeMake(1, 15);
        config.pixelFormat = kCVPixelFormatType_32BGRA;
        SCStream *stream = filter && !screenshotsOnly ? [[SCStream alloc] initWithFilter:filter
            configuration:config delegate:nil] : nil;
        Sample *output = [Sample new];
        if (stream) {
            NSError *streamError = nil;
            [stream addStreamOutput:output type:SCStreamOutputTypeScreen
                 sampleHandlerQueue:dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0) error:&streamError];
            [stream startCaptureWithCompletionHandler:^(NSError *e) {
                Log(@"stream-start", @{@"error": @(e.code ?: streamError.code)});
            }];
        }
        dispatch_queue_t queue = dispatch_queue_create("video-screenshot", DISPATCH_QUEUE_SERIAL);
        dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER,0,0,queue);
        dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 180 * NSEC_PER_MSEC, 5 * NSEC_PER_MSEC);
        __block NSUInteger sample = 0;
        dispatch_source_set_event_handler(timer, ^{
            if (stream) (void)output;
            NSUInteger i = ++sample;
            if (!screenshotsOnly) {
                typedef CGImageRef (*Legacy)(CGRect,CGWindowListOption,CGWindowID,CGWindowImageOption);
                Legacy legacy = (Legacy)dlsym(RTLD_DEFAULT,"CGWindowListCreateImage");
                CGImageRef cg = legacy ? legacy(CGRectNull,kCGWindowListOptionIncludingWindow,wid,
                                                kCGWindowImageBoundsIgnoreFraming) : NULL;
                Image(@"cgwindow",cg,0,nil);
                if (cg) CGImageRelease(cg);
            }
            if (filter) [SCScreenshotManager captureImageWithFilter:filter configuration:config
                completionHandler:^(CGImageRef image, NSError *e) {
                    NSString *path = prefix ? [NSString stringWithFormat:@"%@-%03lu.png",prefix,i] : nil;
                    Image(@"screenshot",image,e.code,path);
                }];
        });
        dispatch_resume(timer);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, seconds * NSEC_PER_SEC),queue, ^{
            dispatch_source_cancel(timer);
            exit(0);
        });
    }];
    dispatch_main();
}

static void ReadCaptureRequests(SCWindow *window) {
    SCContentFilter *filter = [[SCContentFilter alloc] initWithDesktopIndependentWindow:window];
    SCStreamConfiguration *config = [SCStreamConfiguration new];
    config.width = lround(window.frame.size.width);
    config.height = lround(window.frame.size.height);
    config.showsCursor = NO;
    config.ignoreShadowsSingleWindow = YES;
    config.ignoreGlobalClipSingleWindow = YES;
    @autoreleasepool {
        Log(@"capture-ready", @{@"listed":@YES});
        char *line = NULL;
        size_t capacity = 0;
        while (getline(&line,&capacity,stdin)>0) @autoreleasepool {
            NSDictionary *row = [NSJSONSerialization JSONObjectWithData:
                [NSData dataWithBytes:line length:strlen(line)] options:0 error:nil];
            NSArray *rect = row[@"rect"];
            CGRect crop = CGRectMake([rect[0] doubleValue],[rect[1] doubleValue],
                                     [rect[2] doubleValue],[rect[3] doubleValue]);
            NSString *mode = row[@"mode"];
            dispatch_semaphore_t done = dispatch_semaphore_create(0);
            void (^finish)(CGImageRef,NSError *) = ^(CGImageRef image,NSError *e) {
                CGImageRef region = image && [mode isEqual:@"full"] ? CGImageCreateWithImageInRect(image,crop) : NULL;
                Image(@"capture-region",[mode isEqual:@"full"] ? region : image,e.code,nil);
                if (region) CGImageRelease(region);
                dispatch_semaphore_signal(done);
            };
            if ([mode isEqual:@"png"]) {
                NSData *bytes = [[NSData alloc] initWithBase64EncodedString:row[@"data"] options:0];
                NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:bytes];
                CGImageRef region = bitmap.CGImage ? CGImageCreateWithImageInRect(bitmap.CGImage,crop) : NULL;
                Image(@"capture-region",region,0,nil);
                if (region) CGImageRelease(region);
                continue;
            }
            if ([mode isEqual:@"partial"]) {
                if (@available(macOS 15.2, *)) {
                    [SCScreenshotManager captureImageInRect:CGRectOffset(crop,window.frame.origin.x,window.frame.origin.y)
                                         completionHandler:finish];
                } else {
                    Image(@"capture-region",NULL,0,nil);
                    continue;
                }
            } else {
                [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:finish];
            }
            if (dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC))) exit(4);
        }
        free(line);
        exit(0);
    }
}

static void CaptureRequests(CGWindowID wid) {
    [SCShareableContent getShareableContentExcludingDesktopWindows:YES onScreenWindowsOnly:NO
        completionHandler:^(SCShareableContent *content, NSError *error) {
        SCWindow *window = nil;
        for (SCWindow *item in content.windows) if (item.windowID == wid) window = item;
        if (!window) { Log(@"capture-ready", @{@"error":@(error.code), @"listed":@NO}); exit(3); }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ ReadCaptureRequests(window); });
    }];
    dispatch_main();
}

static NSBitmapImageRep *WindowImage(CGWindowID wid, NSString *path) {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    task.arguments = @[@"-x", @"-o", @"-l", [@(wid) stringValue], path];
    if (![task launchAndReturnError:NULL]) return nil;
    [task waitUntilExit];
    NSData *png = task.terminationStatus == 0 ? [NSData dataWithContentsOfFile:path] : nil;
    return png ? [NSBitmapImageRep imageRepWithData:png] : nil;
}

static int CaptureWindow(CGWindowID wid, double seconds, NSString *prefix) {
    uint64_t deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + seconds * NSEC_PER_SEC;
    for (NSUInteger i = 1; clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline; ++i) @autoreleasepool {
        NSString *path = [NSString stringWithFormat:@"%@-%03lu.png",prefix,i];
        NSBitmapImageRep *bitmap = WindowImage(wid,path);
        Image(@"screenshot", bitmap.CGImage, bitmap ? 0 : 1, nil);
        usleep(180000);
    }
    return 0;
}

static void Cursor(NSString *actor, NSString *stage) {
    CGEventRef current = CGEventCreate(NULL);
    if (!current) return;
    CGPoint cursor = CGEventGetLocation(current);
    CFRelease(current);
    Log(stage, @{@"actor":actor, @"x":@(cursor.x), @"y":@(cursor.y)});
}

static void Mouse(NSString *actor, pid_t pid, CGWindowID window, CGEventType type, CGPoint point) {
    CGEventRef event = CGEventCreateMouseEvent(NULL, type, point, kCGMouseButtonLeft);
    if (!event) exit(4);
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointer, window);
    CGEventSetIntegerValueField(event, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, window);
    Log(@"post", @{@"actor": actor, @"type": @(type), @"x": @(point.x), @"y": @(point.y)});
    Cursor(actor, @"pre-cursor");
    if (pid) CGEventPostToPid(pid, event);
    else CGEventPost(kCGHIDEventTap, event);
    CFRelease(event);
    if (!pid) usleep(20000);
    Cursor(actor, @"post-cursor");
}

static void Human(CGFloat x, CGFloat y, BOOL type) {
    CGPoint point = CGPointMake(x, y);
    Mouse(@"human", 0, 0, kCGEventMouseMoved, point);
    usleep(20000);
    Mouse(@"human", 0, 0, kCGEventLeftMouseDown, point);
    Mouse(@"human", 0, 0, kCGEventLeftMouseUp, point);
    if (type) for (int down = 1; down >= 0; down--) {
        CGEventRef key = CGEventCreateKeyboardEvent(NULL, 18, down);
        if (!key) exit(4);
        CGEventPost(kCGHIDEventTap, key);
        CFRelease(key);
    }
    usleep(20000);
}

static void HumanStep(CGPoint point, NSString *mode) {
    if ([mode isEqual:@"marked-move"]) {
        Mouse(@"human", 0, 0, kCGEventMouseMoved, point);
    } else {
        Human(point.x, point.y, !mode);
    }
}

static void Drive(pid_t pid, CGWindowID wid, CGRect content, CGPoint human, NSString *mode) {
    const CGFloat x[] = {.18,.21,.36,.52,.71,.91,1.08,1.13};
    const CGFloat y[] = {.28,.30,.35,.30,.42,.48,.54,.56};
    HumanStep(human, mode);
    for (NSUInteger i = 0; i < 8; i++) {
        if (i == 3 || i == 5) HumanStep(CGPointMake(human.x + ([mode isEqual:@"marked-click"] ? 0 : 8*i), human.y), mode);
        CGPoint point = CGPointMake(content.origin.x + x[i]*content.size.width,
                                    content.origin.y + y[i]*content.size.height);
        CGEventType type = i == 0 ? kCGEventMouseMoved : i == 1 ? kCGEventLeftMouseDown :
            i == 7 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
        Mouse(@"agent",pid,wid,type,point);
        usleep(230000);
    }
}

static CGPoint InRect(CGRect rect, CGFloat x, CGFloat y) {
    return CGPointMake(rect.origin.x + x * rect.size.width, rect.origin.y + y * rect.size.height);
}

static CGPoint PurpleTarget(NSBitmapImageRep *bitmap) {
    double sx = 0, sy = 0;
    NSUInteger count = 0;
    for (NSInteger y = bitmap.pixelsHigh/4; y < bitmap.pixelsHigh; y += 4)
        for (NSInteger x = bitmap.pixelsWide/3; x < bitmap.pixelsWide*9/10; x += 4) {
            NSUInteger rgba[5] = {};
            [bitmap getPixel:rgba atX:x y:y];
            if (labs((long)rgba[0]-104) < 12 && labs((long)rgba[1]-39) < 12 &&
                labs((long)rgba[2]-184) < 12) {
                sx += x; sy += y; ++count;
            }
        }
    return count >= 16 ? CGPointMake(sx/count/bitmap.pixelsWide,sy/count/bitmap.pixelsHigh)
                       : CGPointMake(-1,-1);
}

static void Stroke(pid_t pid, CGWindowID wid, CGRect frame, CGPoint from, CGPoint delta, NSString *phase) {
    Log(@"request", @{@"phase":phase});
    Mouse(@"agent",pid,wid,kCGEventLeftMouseDown,InRect(frame,from.x,from.y));
    for (int i = 1; i <= 3; ++i) {
        usleep(120000);
        Mouse(@"agent",pid,wid,kCGEventLeftMouseDragged,
              InRect(frame,from.x+delta.x*i/3,from.y+delta.y*i/3));
    }
    usleep(120000);
    Mouse(@"agent",pid,wid,kCGEventLeftMouseUp,InRect(frame,from.x+delta.x,from.y+delta.y));
}

static int Adaptive(pid_t pid, CGWindowID wid, CGRect frame, NSString *dir, BOOL queued) {
    NSString *stop = [dir stringByAppendingPathComponent:@"stop"];
    NSFileManager *files = NSFileManager.defaultManager;
    Stroke(pid,wid,frame,CGPointMake(.24,.47),CGPointMake(.13,.09),@"first");
    uint64_t deadline = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 8*NSEC_PER_SEC;
    for (NSUInteger i = 1; clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < deadline; ++i) @autoreleasepool {
        if ([files fileExistsAtPath:stop]) return 2;
        NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"agent-%03lu.png",i]];
        NSBitmapImageRep *bitmap = WindowImage(wid,path);
        if (!bitmap || bitmap.bitsPerSample != 8) continue;
        uint64_t sampled = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        CGPoint marker = PurpleTarget(bitmap);
        Log(@"agent-image", @{@"index":@(i), @"target":@(marker.x >= 0), @"sampled":@(sampled)});
        if (marker.x < 0) { usleep(90000); continue; }
        Log(@"decision", @{@"index":@(i), @"x":@(marker.x), @"y":@(marker.y)});
        if (queued) {
            Log(@"queued", @{@"phase":@"second"});
            WindowImage(wid,[dir stringByAppendingPathComponent:@"agent-queued.png"]);
            usleep(1100000);
        }
        if ([files fileExistsAtPath:stop]) {
            Log(@"discarded", @{@"phase":@"second"});
            return 0;
        }
        Stroke(pid,wid,frame,marker,CGPointMake(.10,0),@"second");
        return 0;
    }
    return 5;
}

static void HumanWork(NSString *mode, CGRect rect) {
    const int n = 28;
    BOOL drag = [mode isEqual:@"drag"];
    BOOL ime = [mode isEqual:@"ime"];
    CGPoint from = InRect(rect,.25,.41);
    if (drag) Mouse(@"human",0,0,kCGEventLeftMouseDown,from);
    for (int i = 0; i < n; ++i) {
        if (drag) {
            Mouse(@"human",0,0,kCGEventLeftMouseDragged,InRect(rect,.26+.015*i,.42+.05*(i%2)));
        } else for (int down = 1; down >= 0; --down) {
            CGKeyCode code = ime ? (i%2 ? 0 : 40) : 18;
            CGEventRef event = CGEventCreateKeyboardEvent(NULL,code,down);
            Log(@"human-key-post", @{@"code":@(code), @"down":@(down)});
            CGEventPost(kCGHIDEventTap,event);
            CFRelease(event);
        }
        usleep(115000);
    }
    if (drag) Mouse(@"human",0,0,kCGEventLeftMouseUp,InRect(rect,.69,.42));
}

static int HumanReplay(NSString *file) {
    NSArray *events = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:file]
                                                     options:0 error:nil];
    if (![events isKindOfClass:NSArray.class] || !events.count) return 2;
    uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    Log(@"replay-start", @{@"start":@(start)});
    for (NSDictionary *row in events) {
        uint64_t deadline = start + [row[@"offset"] unsignedLongLongValue];
        uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        if (deadline > now) usleep((useconds_t)((deadline-now)/1000));
        if (!row[@"code"]) {
            Log(@"select-ime", @{});
            continue;
        }
        CGKeyCode code = [row[@"code"] unsignedShortValue];
        if (code!=0 && code!=18 && code!=40) return 2;
        BOOL down = [row[@"down"] boolValue];
        CGEventRef event = CGEventCreateKeyboardEvent(NULL,code,down);
        if (!event) return 2;
        Log(@"human-key-post", @{@"code":@(code),@"down":@(down)});
        CGEventPost(kCGHIDEventTap,event);
        CFRelease(event);
    }
    return 0;
}

static void Preview(NSString *dir) {
    NSApplication *app = NSApplication.sharedApplication;
    [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSRect screen = NSScreen.screens.firstObject.visibleFrame;
    NSRect frame = NSMakeRect(NSMaxX(screen)-280,NSMinY(screen)+56,260,200);
    NSPanel *panel = [[NSPanel alloc] initWithContentRect:frame
        styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    panel.title = @"Parachute Read-only Preview";
    panel.ignoresMouseEvents = YES;
    panel.hidesOnDeactivate = NO;
    panel.level = NSFloatingWindowLevel;
    NSImageView *view = [[NSImageView alloc] initWithFrame:panel.contentView.bounds];
    panel.contentView = view;
    __block NSString *previous;
    [NSTimer scheduledTimerWithTimeInterval:.08 repeats:YES block:^(NSTimer *timer) {
        NSFileManager *files = NSFileManager.defaultManager;
        BOOL wanted = [files fileExistsAtPath:[dir stringByAppendingPathComponent:@"preview"]];
        if (wanted != panel.visible) {
            if (wanted) [panel orderFrontRegardless]; else [panel orderOut:nil];
            Log(@"preview", @{@"visible":@(panel.visible), @"key":@(panel.keyWindow), @"wid":@(panel.windowNumber)});
        }
        if (!wanted) return;
        NSArray *images = [[files contentsOfDirectoryAtPath:dir error:NULL]
            filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF LIKE %@", @"proxy-*.png"]];
        NSString *latest = [images sortedArrayUsingSelector:@selector(compare:)].lastObject;
        if (latest && ![latest isEqual:previous]) {
            NSImage *image = [[NSImage alloc] initWithContentsOfFile:[dir stringByAppendingPathComponent:latest]];
            if (image.valid) { view.image = image; previous = latest; }
        }
    }];
    [app run];
}

static void Dual(pid_t pid, CGWindowID wid, CGRect proxy, CGRect human, NSString *mode) {
    const CGFloat x[] = {.18,.21,.36,.52,.71,.91,1.08,1.13};
    const CGFloat y[] = {.28,.30,.35,.30,.42,.48,.54,.56};
    BOOL alone = [mode isEqual:@"a-only"];
    BOOL aFirst = ![mode isEqual:@"b-first"];
    CGPoint press = InRect(human,.29,.30);
    CGPoint release = InRect(human,1.06,.56);
    CGPoint next = InRect(human,.43,.74);
    Mouse(@"human",0,0,kCGEventMouseMoved,press);
    if (aFirst) Mouse(@"human",0,0,kCGEventLeftMouseDown,press);
    for (NSUInteger i = 0; i < 8; i++) {
        if (!aFirst && i == 2) Mouse(@"human",0,0,kCGEventLeftMouseDown,press);
        if (i >= 3 && i <= 5)
            Mouse(@"human",0,0,kCGEventLeftMouseDragged,InRect(human,.43 + .23*(i-3),.36 + .07*(i-3)));
        if (!aFirst && i == 6) Mouse(@"human",0,0,kCGEventLeftMouseUp,release);
        CGEventType type = i == 0 ? kCGEventMouseMoved : i == 1 ? kCGEventLeftMouseDown :
            i == 7 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
        if (!alone) Mouse(@"agent",pid,wid,type,InRect(proxy,x[i],y[i]));
        usleep(230000);
    }
    if (aFirst) Mouse(@"human",0,0,kCGEventLeftMouseUp,release);
    usleep(300000);
    Mouse(@"human",0,0,kCGEventMouseMoved,next);
    Mouse(@"human",0,0,kCGEventLeftMouseDown,next);
    Mouse(@"human",0,0,kCGEventLeftMouseUp,next);
    if (!alone) {
        CGPoint bNext = InRect(proxy,.43,.74);
        Mouse(@"agent",pid,wid,kCGEventLeftMouseDown,bNext);
        usleep(80000);
        Mouse(@"agent",pid,wid,kCGEventLeftMouseUp,bNext);
    }
}

static BOOL Place(pid_t pid, NSString *name, CGPoint p, CGSize size) {
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    CFArrayRef windows = NULL;
    AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, (CFTypeRef *)&windows);
    CFRelease(app);
    BOOL placed = NO;
    for (id item in CFBridgingRelease(windows)) {
        AXUIElementRef window = (__bridge AXUIElementRef)item;
        CFStringRef title = NULL;
        AXUIElementCopyAttributeValue(window, kAXTitleAttribute, (CFTypeRef *)&title);
        if (![CFBridgingRelease(title) hasPrefix:name]) continue;
        AXValueRef point = AXValueCreate(kAXValueCGPointType, &p);
        AXValueRef dimensions = AXValueCreate(kAXValueCGSizeType, &size);
        placed = AXUIElementSetAttributeValue(window, kAXSizeAttribute, dimensions) == kAXErrorSuccess &&
            AXUIElementSetAttributeValue(window, kAXPositionAttribute, point) == kAXErrorSuccess;
        CFRelease(point);
        CFRelease(dimensions);
        break;
    }
    return placed;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) return 2;
        (void)NSApplication.sharedApplication;
        NSString *mode = @(argv[1]);
        if ([mode isEqual:@"png"]) {
            for (int i = 2; i < argc; i++) {
                NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithData:[NSData dataWithContentsOfFile:@(argv[i])]];
                Image(@"cdp",bitmap.CGImage,0,nil);
            }
        } else if ([mode isEqual:@"stack-pixels"] && argc == 3) {
            NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@(argv[2])]];
            if (!bitmap || bitmap.bitsPerSample != 8) return 3;
            Image(@"marker", bitmap.CGImage, 0, nil);
            CGPoint target = PurpleTarget(bitmap);
            Log(@"target", @{@"x":@(target.x), @"y":@(target.y)});
        } else if ([mode isEqual:@"physical-frames"] && argc == 2) {
            if (!CGPreflightScreenCaptureAccess()) return 3;
            Physical();
        } else if ([mode isEqual:@"capture"] || [mode isEqual:@"proxy"]) {
            if (argc < 4 || !CGPreflightScreenCaptureAccess()) return 3;
            Capture((CGWindowID)atoi(argv[2]), atof(argv[3]), argc > 4 ? @(argv[4]) : nil, [mode isEqual:@"proxy"]);
        } else if ([mode isEqual:@"capture-requests"] && argc == 3) {
            CaptureRequests((CGWindowID)atoi(argv[2]));
        } else if ([mode isEqual:@"window-samples"] && argc == 5) {
            return CaptureWindow((CGWindowID)atoi(argv[2]), atof(argv[3]), @(argv[4]));
        } else if ([mode isEqual:@"adaptive"] && argc == 10) {
            return Adaptive(atoi(argv[2]),(CGWindowID)atoi(argv[3]),
                CGRectMake(atof(argv[4]),atof(argv[5]),atof(argv[6]),atof(argv[7])), @(argv[8]), atoi(argv[9]));
        } else if ([mode isEqual:@"human-work"] && argc == 7) {
            HumanWork(@(argv[2]), CGRectMake(atof(argv[3]),atof(argv[4]),atof(argv[5]),atof(argv[6])));
        } else if ([mode isEqual:@"human-replay"] && argc == 3) {
            return HumanReplay(@(argv[2]));
        } else if ([mode isEqual:@"preview-samples"] && argc == 3) {
            Preview(@(argv[2]));
        } else if ([mode isEqual:@"windows"]) {
            NSArray *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll,0));
            Log(@"windows", @{@"front": @(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),
                               @"rows": windows});
        } else if ([mode isEqual:@"place"] && argc == 8) {
            return !Place(atoi(argv[2]), @(argv[3]), CGPointMake(atof(argv[4]),atof(argv[5])),
                          CGSizeMake(atof(argv[6]),atof(argv[7])));
        } else if ([mode isEqual:@"drive"] && (argc == 10 || argc == 11)) {
            Drive(atoi(argv[2]),(CGWindowID)atoi(argv[3]),
                  CGRectMake(atof(argv[4]),atof(argv[5]),atof(argv[6]),atof(argv[7])),
                  CGPointMake(atof(argv[8]),atof(argv[9])), argc == 11 ? @(argv[10]) : nil);
        } else if ([mode isEqual:@"dual"] && argc == 13) {
            Dual(atoi(argv[2]),(CGWindowID)atoi(argv[3]),
                 CGRectMake(atof(argv[4]),atof(argv[5]),atof(argv[6]),atof(argv[7])),
                 CGRectMake(atof(argv[8]),atof(argv[9]),atof(argv[10]),atof(argv[11])), @(argv[12]));
        } else if ([mode isEqual:@"focus"] && argc == 4) {
            Human(atof(argv[2]),atof(argv[3]),NO);
        } else return 2;
    }
    return 0;
}
