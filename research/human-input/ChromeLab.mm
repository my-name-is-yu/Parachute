#import <AppKit/AppKit.h>
#import <objc/runtime.h>
#include <mach-o/dyld.h>
#include <dlfcn.h>
#include <pthread.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

static bool active;
static CGPoint location;
static NSUInteger buttons;
static unsigned reads[4];
static IMP originalLocation, originalButtons, originalOutside;
static bool (*realButtonState)(CGEventSourceStateID, CGMouseButton);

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

static NSDictionary *Deliver(unsigned int wid, unsigned int type, double x, double y, bool direct) {
    NSWindow *window = [NSApp windowWithWindowNumber:wid];
    if (!window || !window.keyWindow || !window.visible || !NSApp.active ||
        !CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()), CGPointMake(x,y))) return @{@"delivered":@NO, @"why":@"window gate"};
    NSEventType kind;
    switch (type) {
        case kCGEventMouseMoved: kind = NSEventTypeMouseMoved; break;
        case kCGEventLeftMouseDown: kind = NSEventTypeLeftMouseDown; break;
        case kCGEventLeftMouseDragged: kind = NSEventTypeLeftMouseDragged; break;
        case kCGEventLeftMouseUp: kind = NSEventTypeLeftMouseUp; break;
        default: return @{@"delivered":@NO, @"why":@"event gate"};
    }
    CGPoint point = {x,y};
    CGEventRef cg = CGEventCreateMouseEvent(NULL, (CGEventType)type, point, kCGMouseButtonLeft);
    if (!cg) return @{@"delivered":@NO, @"why":@"event allocation"};
    CGEventSetIntegerValueField(cg, kCGMouseEventClickState, kind == NSEventTypeMouseMoved ? 0 : 1);
    CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(cg, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    NSEvent *event = [NSEvent eventWithCGEvent:cg];
    CFRelease(cg);
    location = CGPointMake(x, CGRectGetMaxY(CGDisplayBounds(CGMainDisplayID())) - y);
    CGPoint local = [window convertPointFromScreen:location];
    buttons = kind == NSEventTypeLeftMouseDragged || kind == NSEventTypeLeftMouseDown;
    event = [NSEvent mouseEventWithType:kind location:local modifierFlags:event.modifierFlags
        timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:wid context:nil eventNumber:719
        clickCount:kind == NSEventTypeMouseMoved ? 0 : 1 pressure:buttons ? 1 : 0];
    if (!event) return @{@"delivered":@NO, @"why":@"AppKit event allocation"};
    NSView *view = direct ? WebView(window.contentView, local) : nil;
    if (direct && !view) return @{@"delivered":@NO, @"why":@"renderer view not found"};
    bool real = CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft);
    memset(reads, 0, sizeof(reads));
    active = true;
    @try {
        if (!direct) {
            [window sendEvent:event];
        } else if (kind == NSEventTypeMouseMoved) {
            [view mouseMoved:event];
        } else if (kind == NSEventTypeLeftMouseDown) {
            [view mouseDown:event];
        } else if (kind == NSEventTypeLeftMouseDragged) {
            [view mouseDragged:event];
        } else {
            [view mouseUp:event];
        }
    } @finally {
        active = false;
    }
    return @{@"delivered":@YES, @"real":@(real), @"logical":@(buttons), @"reads":@[@(reads[0]),@(reads[1]),@(reads[2]),@(reads[3])],
        @"view":view ? NSStringFromClass(view.class) : @"window", @"local":@[@(local.x),@(local.y)]};
}

static void Serve(const char *path) {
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
    dprintf(fd,"{\"ready\":true,\"pid\":%d}\n",getpid());
    char line[160];
    while (fgets(line,sizeof(line),stream)) {
        unsigned int wid, kind, direct;
        double x,y;
        if (sscanf(line,"%u %u %lf %lf %u",&wid,&kind,&x,&y,&direct) != 5 || !isfinite(x) || !isfinite(y)) break;
        @autoreleasepool {
            __block NSDictionary *reply;
            dispatch_sync(dispatch_get_main_queue(), ^{
                @try { reply = Deliver(wid,kind,x,y,direct); }
                @catch (NSException *exception) { reply = @{@"delivered":@NO,@"why":exception.reason ?: exception.name}; }
            });
            NSData *data = [NSJSONSerialization dataWithJSONObject:reply options:0 error:nil];
            if (!data || dprintf(fd,"%.*s\n",(int)data.length,(const char *)data.bytes) < 0) break;
        }
    }
    fclose(stream);
}

__attribute__((constructor)) static void LoadChromeLab() {
    const char *path = getenv("PARACHUTE_CHROME_LAB_CONTROL");
    const char *exe = getenv("PARACHUTE_CHROME_LAB_EXECUTABLE");
    char actual[1024] = {};
    uint32_t size = sizeof(actual);
    if (!path || !exe || _NSGetExecutablePath(actual,&size) || strcmp(exe,actual) ||
        (!strstr(actual,"/ChromeLab.app/Contents/MacOS/Google Chrome") &&
         !strstr(actual,"/chrome-mac/Chromium.app/Contents/MacOS/Chromium"))) return;
    char *controlPath = strdup(path);
    if (!controlPath) return;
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
        originalLocation = method_setImplementation(class_getClassMethod(NSEvent.class,@selector(mouseLocation)),(IMP)MouseLocation);
        originalButtons = method_setImplementation(class_getClassMethod(NSEvent.class,@selector(pressedMouseButtons)),(IMP)Pressed);
        originalOutside = method_setImplementation(class_getInstanceMethod(NSWindow.class,@selector(mouseLocationOutsideOfEventStream)),(IMP)Outside);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED,0), ^{ Serve(controlPath); free(controlPath); });
    });
}
