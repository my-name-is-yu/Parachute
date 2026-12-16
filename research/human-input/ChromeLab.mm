#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include <poll.h>
#include <pthread.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static bool active;
static CGPoint location;
static NSUInteger buttons;
static unsigned reads[4];
static IMP originalLocation, originalButtons, originalOutside;
static IMP originalCursorSet, originalCursorPush;
static IMP originalAppNextEvent, originalWindowNextEvent, originalInternalNextEvent, originalSendEvent;
static IMP originalKeyWindow, originalAppActive;
static __weak NSWindow *logicalKeyWindow;
static bool (*realButtonState)(CGEventSourceStateID, CGMouseButton);
static NSCursor *reportedCursor;
static __weak NSView *hitCapture;
static unsigned int trackingWindow;
static NSInteger queuedEventNumber;
static unsigned int queuedWindow;
static const char consumedTag = 0;
static unsigned int filteredEvents, trackedEvents;
static unsigned int sendDepth;

static BOOL IsMouseEvent(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeMouseMoved:
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeLeftMouseUp:
        case NSEventTypeRightMouseDown:
        case NSEventTypeRightMouseDragged:
        case NSEventTypeRightMouseUp:
        case NSEventTypeOtherMouseDown:
        case NSEventTypeOtherMouseDragged:
        case NSEventTypeOtherMouseUp:
        case NSEventTypeScrollWheel:
            return YES;
        default:
            return NO;
    }
}
static BOOL IsQueued(NSEvent *event) {
    if (!queuedWindow || event.windowNumber != queuedWindow) return NO;
    switch (event.type) {
        case NSEventTypeMouseMoved:
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeLeftMouseUp:
            return event.eventNumber == queuedEventNumber;
        default:
            return NO;
    }
}

static void QueuedState(NSEvent *event) {
    location = [event.window convertPointToScreen:event.locationInWindow];
    buttons = event.type == NSEventTypeLeftMouseDown || event.type == NSEventTypeLeftMouseDragged;
    if (event.type == NSEventTypeLeftMouseDown) trackingWindow = (unsigned int)event.windowNumber;
    if (event.type == NSEventTypeLeftMouseUp) trackingWindow = 0;
    active = true;
}

static NSEvent *NextEvent(IMP original, id self, SEL cmd, NSEventMask mask, NSDate *date, NSRunLoopMode mode, BOOL dequeue) {
    auto next = reinterpret_cast<NSEvent *(*)(id, SEL, NSEventMask, NSDate *, NSRunLoopMode, BOOL)>(original);
    for (;;) {
        NSEvent *event = next(self, cmd, mask, date, mode, dequeue);
        if (!pthread_main_np() || !event || !trackingWindow || event.windowNumber != trackingWindow || !IsMouseEvent(event))
            return event;
        if (IsQueued(event)) {
            if (dequeue && sendDepth && !objc_getAssociatedObject(event, &consumedTag)) {
                objc_setAssociatedObject(event, &consumedTag, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                QueuedState(event);
                ++trackedEvents;
            }
            return event;
        }
        if (!dequeue) return nil;
        ++filteredEvents;
    }
}

static NSEvent *NextApp(NSApplication *self, SEL cmd, NSEventMask mask, NSDate *date, NSRunLoopMode mode, BOOL dequeue) {
    return NextEvent(originalAppNextEvent, self, cmd, mask, date, mode, dequeue);
}

static NSEvent *NextWindow(NSWindow *self, SEL cmd, NSEventMask mask, NSDate *date, NSRunLoopMode mode, BOOL dequeue) {
    return NextEvent(originalWindowNextEvent, self, cmd, mask, date, mode, dequeue);
}

static NSEvent *NextInternal(NSApplication *self, SEL cmd, NSEventMask mask, NSDate *date, NSRunLoopMode mode, BOOL dequeue) {
    return NextEvent(originalInternalNextEvent, self, cmd, mask, date, mode, dequeue);
}

static void SendEvent(NSApplication *self, SEL cmd, NSEvent *event) {
    BOOL owned = IsQueued(event);
    bool wasActive = active;
    if (owned) {
        QueuedState(event);
        ++sendDepth;
    } else if (!sendDepth) {
        active = false;
    }
    @try {
        reinterpret_cast<void (*)(id, SEL, NSEvent *)>(originalSendEvent)(self, cmd, event);
    } @finally {
        if (owned) --sendDepth;
        active = wasActive;
    }
}

static BOOL KeyWindow(NSWindow *window, SEL cmd) {
    return (pthread_main_np() && window == logicalKeyWindow) ||
        reinterpret_cast<BOOL (*)(id, SEL)>(originalKeyWindow)(window, cmd);
}

static BOOL AppActive(NSApplication *app, SEL cmd) {
    return (pthread_main_np() && logicalKeyWindow != nil) ||
        reinterpret_cast<BOOL (*)(id, SEL)>(originalAppActive)(app, cmd);
}

static CGPoint MouseLocation(id self, SEL cmd) {
    if (!pthread_main_np() || !active) return ((CGPoint (*)(id, SEL))originalLocation)(self,cmd);
    ++reads[0];
    return location;
}
static NSUInteger Pressed(id self, SEL cmd) {
    if (!pthread_main_np() || !active) return ((NSUInteger (*)(id,SEL))originalButtons)(self,cmd);
    ++reads[1];
    return buttons;
}
static CGPoint Outside(NSWindow *self, SEL cmd) {
    if (!pthread_main_np() || !active) return ((CGPoint (*)(id,SEL))originalOutside)(self,cmd);
    ++reads[2];
    return [self convertPointFromScreen:location];
}
static bool ButtonState(CGEventSourceStateID state, CGMouseButton button) {
    if (pthread_main_np() && active && button == kCGMouseButtonLeft) {
        ++reads[3];
        return !!buttons;
    }
    return realButtonState ? realButtonState(state, button) : false;
}
static void CursorSet(NSCursor *self, SEL cmd) {
    if (pthread_main_np()) reportedCursor = self;
    ((void (*)(id, SEL))originalCursorSet)(self, cmd);
}
static void CursorPush(NSCursor *self, SEL cmd) {
    if (pthread_main_np()) reportedCursor = self;
    ((void (*)(id, SEL))originalCursorPush)(self, cmd);
}
static NSDictionary *CursorInfo(bool includeImage) {
    NSCursor *cursor = reportedCursor;
    if (!cursor) return @{@"reported":@NO};
    NSImage *image = cursor.image;
    NSMutableArray *scales = [NSMutableArray array];
    for (NSImageRep *rep in image.representations)
        if (rep.pixelsWide > 0 && rep.size.width > 0) [scales addObject:@(rep.pixelsWide / rep.size.width)];
    return @{@"reported":@YES, @"image":includeImage ? [image.TIFFRepresentation base64EncodedStringWithOptions:0] ?: @"" : @"",
             @"size":@[@(image.size.width),@(image.size.height)],
             @"hotspot":@[@(cursor.hotSpot.x),@(cursor.hotSpot.y)], @"scales":scales};
}
__attribute__((used, section("__DATA,__interpose")))
static const struct { const void *replacement; const void *original; } interposeButton = {
    (const void *)ButtonState, (const void *)CGEventSourceButtonState
};
static NSView *WebView(NSView *root, NSPoint point) {
    if (!root || root.hiddenOrHasHiddenAncestor) return nil;
    if ([NSStringFromClass(root.class) containsString:@"RenderWidgetHostViewCocoa"] &&
        NSPointInRect([root convertPoint:point fromView:nil], root.bounds)) return root;
    for (NSView *sub in root.subviews.reverseObjectEnumerator) {
        NSView *match = WebView(sub, point);
        if (match) return match;
    }
    return nil;
}

static NSDictionary *Deliver(unsigned int wid, unsigned int type, double x, double y, unsigned int route,
                             int delta = 0, int phase = 0, int momentum = 0, bool cursorImage = false) {
    NSWindow *window = [NSApp windowWithWindowNumber:wid];
    bool release = route == 8 && trackingWindow == wid && type == kCGEventLeftMouseUp;
    bool logicalFocus = route == 12;
    if (release && !window) {
        trackingWindow = queuedWindow = 0;
        active = false;
    }
    if (!window || (!release && (!window.visible || (!logicalFocus && (!window.keyWindow || !NSApp.active)))) ||
        !CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()), CGPointMake(x,y))) return @{@"delivered":@NO, @"why":@"window gate"};
    if (type == kCGEventNull) return @{@"delivered":@YES, @"cursor":CursorInfo(cursorImage)};
    NSEventType kind;
    switch (type) {
        case kCGEventMouseMoved: kind = NSEventTypeMouseMoved; break;
        case kCGEventLeftMouseDown: kind = NSEventTypeLeftMouseDown; break;
        case kCGEventLeftMouseDragged: kind = NSEventTypeLeftMouseDragged; break;
        case kCGEventLeftMouseUp: kind = NSEventTypeLeftMouseUp; break;
        case kCGEventScrollWheel:
            if (route == 8) return @{@"delivered":@NO, @"why":@"queued scroll not supported"};
            kind = NSEventTypeScrollWheel;
            break;
        default: return @{@"delivered":@NO, @"why":@"event gate"};
    }
    double screenHeight = CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID()));
    CGPoint screen = CGPointMake(x, screenHeight - y);
    CGPoint local = [window convertPointFromScreen:screen];
    CGPoint point = {x,y};
    CGEventRef cg = type == kCGEventScrollWheel
        ? CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, delta)
        : CGEventCreateMouseEvent(NULL, (CGEventType)type, point, kCGMouseButtonLeft);
    if (!cg) return @{@"delivered":@NO, @"why":@"event allocation"};
    if (type == kCGEventScrollWheel) {
        CGEventSetLocation(cg, CGPointMake(local.x, screenHeight - local.y));
        CGEventSetIntegerValueField(cg, kCGScrollWheelEventScrollPhase, phase);
        CGEventSetIntegerValueField(cg, kCGScrollWheelEventMomentumPhase, momentum);
    } else {
        CGEventSetIntegerValueField(cg, kCGMouseEventClickState, kind == NSEventTypeMouseMoved ? 0 : 1);
    }
    CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    bool pressed = kind == NSEventTypeLeftMouseDragged || kind == NSEventTypeLeftMouseDown;
    if (kind != NSEventTypeScrollWheel) event = [NSEvent mouseEventWithType:kind location:local modifierFlags:event.modifierFlags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:wid context:nil eventNumber:route == 8 ? queuedEventNumber : 719
        clickCount:kind == NSEventTypeMouseMoved ? 0 : 1 pressure:pressed ? 1 : 0];
    if (!event) return @{@"delivered":@NO, @"why":@"AppKit event allocation"};
    if (route == 8) {
        queuedWindow = wid;
        [NSApp postEvent:event atStart:NO];
        return @{@"delivered":@YES, @"queued":@YES, @"eventNumber":@(queuedEventNumber),
                 @"tracked":@(trackedEvents), @"filtered":@(filteredEvents),
                 @"cursor":CursorInfo(cursorImage)};
    }
    location = screen;
    buttons = pressed;
    NSView *view = nil;
    if (route == 4 || logicalFocus) {
        NSView *root = window.contentView;
        view = kind == NSEventTypeLeftMouseDragged || kind == NSEventTypeLeftMouseUp
            ? hitCapture : [root hitTest:[root.superview convertPoint:local fromView:nil]];
        if (!view || view.window != window || view.hiddenOrHasHiddenAncestor)
            return @{@"delivered":@NO, @"why":@"hit-test target unavailable"};
    } else if (route == 1) {
        view = WebView(window.contentView, local);
        if (!view) return @{@"delivered":@NO, @"why":@"renderer view not found"};
    }
    bool real = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
    memset(reads, 0, sizeof(reads));
    active = true;
    if (logicalFocus) logicalKeyWindow = window;
    @try {
        if (!route) {
            [window sendEvent:event];
        } else if (kind == NSEventTypeScrollWheel) {
            [view scrollWheel:event];
        } else if (kind == NSEventTypeMouseMoved) {
            [view mouseMoved:event];
        } else if (kind == NSEventTypeLeftMouseDown) {
            [view mouseDown:event];
            if (route == 4 || logicalFocus) hitCapture = view;
        } else if (kind == NSEventTypeLeftMouseDragged) {
            [view mouseDragged:event];
        } else {
            [view mouseUp:event];
        }
    } @finally {
        active = false;
        logicalKeyWindow = nil;
        if ((route == 4 || logicalFocus) && kind == NSEventTypeLeftMouseUp) hitCapture = nil;
    }
    return @{@"delivered":@YES, @"real":@(real), @"logical":@(buttons), @"reads":@[@(reads[0]),@(reads[1]),@(reads[2]),@(reads[3])],
        @"cursor":CursorInfo(cursorImage),
        @"wheel":kind == NSEventTypeScrollWheel ? @[@(event.scrollingDeltaY),@(event.phase),@(event.momentumPhase)] : @[],
        @"eventLocation":@[@(event.locationInWindow.x),@(event.locationInWindow.y)],
        @"view":view ? NSStringFromClass(view.class) : @"window", @"local":@[@(local.x),@(local.y)]};
}

static void PerformInTrackingModes(dispatch_block_t block) {
    CFRunLoopRef loop = CFRunLoopGetMain();
    CFRunLoopPerformBlock(loop, (__bridge CFArrayRef)@[NSDefaultRunLoopMode, NSEventTrackingRunLoopMode,
        NSModalPanelRunLoopMode, (__bridge NSString *)kCFRunLoopCommonModes], block);
    CFRunLoopWakeUp(loop);
}

static void Serve(const char *path, bool firefox) {
    sockaddr_un address = {};
    address.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof(address.sun_path)) return;
    strlcpy(address.sun_path,path,sizeof(address.sun_path));
    int fd = socket(AF_UNIX,SOCK_STREAM,0);
    if (fd < 0) return;
    int enabled = 1;
    setsockopt(fd,SOL_SOCKET,SO_NOSIGPIPE,&enabled,sizeof(enabled));
    if (connect(fd,(struct sockaddr *)&address,sizeof(address))) { close(fd); return; }
    FILE *stream = fdopen(fd,"r");
    if (!stream) { close(fd); return; }
    setvbuf(stream, nullptr, _IONBF, 0);
    dprintf(fd,"{\"ready\":true,\"pid\":%d}\n",getpid());
    char line[160];
    bool held = false;
    unsigned int capture = 0, route = 0;
    double lastX = 0, lastY = 0;
    struct pollfd input = {fd, POLLIN, 0};
    while (poll(&input, 1, held ? 1500 : -1) > 0) {
        struct timeval receiveTimeout = {1, 500000};
        if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &receiveTimeout, sizeof(receiveTimeout)) ||
            !fgets(line,sizeof(line),stream) || !strchr(line,'\n')) break;
        unsigned int wid, kind, direct;
        double x,y;
        int delta = 0, phase = 0, momentum = 0;
        int fields = sscanf(line,"%u %u %lf %lf %u %d %d %d",&wid,&kind,&x,&y,&direct,&delta,&phase,&momentum);
        if ((fields != 5 && fields != 8) ||
            (direct != 0 && direct != 1 && direct != 2 && direct != 3 && direct != 4 && direct != 8 &&
             !(firefox && direct == 12)) ||
            !isfinite(x) || !isfinite(y) ||
            (held && (wid != capture || direct != route))) break;
        @autoreleasepool {
            __block NSDictionary *reply;
            void (^deliver)(void) = ^{
                @try { reply = Deliver(wid,kind,x,y,direct & ~2U,delta,phase,momentum,direct & 2); }
                @catch (NSException *exception) { reply = @{@"delivered":@NO,@"why":exception.reason ?: exception.name}; }
            };
            if (direct == 8) {
                dispatch_semaphore_t finished = dispatch_semaphore_create(0);
                PerformInTrackingModes(^{
                    deliver();
                    dispatch_semaphore_signal(finished);
                });
                dispatch_semaphore_wait(finished, DISPATCH_TIME_FOREVER);
            } else {
                dispatch_sync(dispatch_get_main_queue(), deliver);
            }
            if ([reply[@"delivered"] boolValue] &&
                (kind == kCGEventLeftMouseDown || kind == kCGEventLeftMouseDragged || kind == kCGEventLeftMouseUp)) {
                held = kind != kCGEventLeftMouseUp;
                capture = wid; route = direct; lastX = x; lastY = y;
            }
            NSData *data = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
            if (!data || dprintf(fd,"%.*s\n",(int)data.length,(const char *)data.bytes) < 0) break;
        }
    }
    fclose(stream);
    if (held) {
        void (^release)(void) = ^{
            bool released = false;
            @try {
                released = [Deliver(capture,kCGEventLeftMouseUp,lastX,lastY,route & ~2U)[@"delivered"] boolValue];
            } @catch (NSException *exception) {}
            fprintf(stderr, "chrome-lab: controller loss release=%d realButtons=%lu\n",
                    released, (unsigned long)((NSUInteger (*)(id,SEL))originalButtons)(NSEvent.class,@selector(pressedMouseButtons)));
        };
        if (route == 8) {
            PerformInTrackingModes(release);
        } else {
            dispatch_async(dispatch_get_main_queue(), release);
        }
    }
}

__attribute__((constructor)) static void LoadChromeLab() {
    const char *path = getenv("PARACHUTE_CHROME_LAB_CONTROL");
    const char *exe = getenv("PARACHUTE_CHROME_LAB_EXECUTABLE");
    char actual[1024] = {};
    uint32_t size = sizeof(actual);
    if (!path || !exe || _NSGetExecutablePath(actual,&size) || strcmp(exe,actual) ||
        (!strstr(actual,"/ChromeLab.app/Contents/MacOS/Google Chrome") &&
         !strstr(actual,"/chrome-mac/Chromium.app/Contents/MacOS/Chromium") &&
         !strstr(actual,"/electron-lab/Contents/MacOS/Electron") &&
         !strstr(actual,"/FirefoxLab.app/Contents/MacOS/firefox") &&
         !strstr(actual,"/human-input/.work/text-lab"))) return;
    char *controlPath = strdup(path);
    if (!controlPath) return;
    bool firefox = strstr(actual,"/FirefoxLab.app/Contents/MacOS/firefox") != nullptr;
    unsetenv("DYLD_INSERT_LIBRARIES");
    unsetenv("PARACHUTE_CHROME_LAB_CONTROL");
    unsetenv("PARACHUTE_CHROME_LAB_EXECUTABLE");
    void *graphics = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics",
                            RTLD_LAZY | RTLD_LOCAL);
    if (graphics) {
        realButtonState = reinterpret_cast<decltype(realButtonState)>(
            dlsym(graphics, "CGEventSourceButtonState"));
        if (realButtonState == &ButtonState) realButtonState = nullptr;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        queuedEventNumber = 0x4000 + arc4random_uniform(0x4000);
        originalLocation = method_setImplementation(class_getClassMethod(NSEvent.class,@selector(mouseLocation)),(IMP)MouseLocation);
        originalButtons = method_setImplementation(class_getClassMethod(NSEvent.class,@selector(pressedMouseButtons)),(IMP)Pressed);
        originalOutside = method_setImplementation(class_getInstanceMethod(NSWindow.class,@selector(mouseLocationOutsideOfEventStream)),(IMP)Outside);
        originalCursorSet = method_setImplementation(class_getInstanceMethod(NSCursor.class,@selector(set)),(IMP)CursorSet);
        originalCursorPush = method_setImplementation(class_getInstanceMethod(NSCursor.class,@selector(push)),(IMP)CursorPush);
        originalAppNextEvent = method_setImplementation(class_getInstanceMethod(NSApplication.class,
            @selector(nextEventMatchingMask:untilDate:inMode:dequeue:)),(IMP)NextApp);
        originalWindowNextEvent = method_setImplementation(class_getInstanceMethod(NSWindow.class,
            @selector(nextEventMatchingMask:untilDate:inMode:dequeue:)),(IMP)NextWindow);
        originalSendEvent = method_setImplementation(class_getInstanceMethod(NSApplication.class,
            @selector(sendEvent:)),(IMP)SendEvent);
        Method internal = class_getInstanceMethod(NSApplication.class,
            NSSelectorFromString(@"_nextEventMatchingEventMask:untilDate:inMode:dequeue:"));
        if (internal) originalInternalNextEvent = method_setImplementation(internal,(IMP)NextInternal);
        if (firefox) {
            originalKeyWindow = method_setImplementation(class_getInstanceMethod(NSWindow.class,@selector(isKeyWindow)),(IMP)KeyWindow);
            originalAppActive = method_setImplementation(class_getInstanceMethod(NSApplication.class,@selector(isActive)),(IMP)AppActive);
        }
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ Serve(controlPath,firefox); free(controlPath); });
    });
}
