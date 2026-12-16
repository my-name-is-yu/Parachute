#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <mach-o/dyld.h>
#import <objc/runtime.h>

static bool Tagged(NSEvent *event) {
    switch (event.type) {
        case NSEventTypeLeftMouseDown:
        case NSEventTypeLeftMouseDragged:
        case NSEventTypeLeftMouseUp:
            return event.CGEvent &&
                CGEventGetIntegerValueField(event.CGEvent,kCGEventSourceUserData) == 0x50413230;
        default:
            return false;
    }
}

static void Trace(id self, Class cls, SEL selector, NSEvent *event, const char *stage) {
    NSPoint point = event.locationInWindow;
    fprintf(stderr,"drag-trace pid=%d event=%.9f number=%ld type=%lu point=%.0f,%.0f %s %s %s receiver=%s\n",
        getpid(),event.timestamp,(long)event.eventNumber,(unsigned long)event.type,point.x,point.y,
        class_getName(cls),sel_getName(selector),stage,object_getClassName(self));
}

static void Watch(Class cls, const char *name, bool returnsBool = false) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method) != 3) return;
    char result[8];
    method_getReturnType(method,result,sizeof(result));
    if (result[0] != (returnsBool ? @encode(BOOL)[0] : 'v')) return;
    IMP original = method_getImplementation(method);
    IMP replacement;
    if (returnsBool) {
        replacement = imp_implementationWithBlock(^BOOL(id self,NSEvent *event) {
            BOOL outcome = reinterpret_cast<BOOL (*)(id,SEL,NSEvent *)>(original)(self,selector,event);
            if (Tagged(event)) Trace(self,cls,selector,event,outcome ? "true" : "false");
            return outcome;
        });
    } else {
        replacement = imp_implementationWithBlock(^(id self,NSEvent *event) {
            bool tagged = Tagged(event);
            if (tagged) Trace(self,cls,selector,event,"enter");
            reinterpret_cast<void (*)(id,SEL,NSEvent *)>(original)(self,selector,event);
            if (tagged) Trace(self,cls,selector,event,"return");
        });
    }
    if (!class_addMethod(cls,selector,replacement,method_getTypeEncoding(method)))
        method_setImplementation(method,replacement);
    fprintf(stderr,"drag-trace hook %s %s\n",class_getName(cls),name);
}

__attribute__((constructor)) static void LoadDragTrace() {
    char executable[1024];
    uint32_t length = sizeof(executable);
    if (_NSGetExecutablePath(executable,&length) ||
        !strstr(executable,"/chrome-mac/Chromium.app/Contents/MacOS/Chromium")) return;
    unsetenv("DYLD_INSERT_LIBRARIES");
    dispatch_async(dispatch_get_main_queue(), ^{
        Watch(NSApplication.class,"sendEvent:");
        Watch(NSClassFromString(@"BrowserCrApplication"),"sendEvent:");
        Watch(NSWindow.class,"sendEvent:");
        Watch(NSClassFromString(@"NativeWidgetMacNSWindow"),"sendEvent:");
        Watch(NSClassFromString(@"CommandDispatcher"),"preSendEvent:",true);
        Class view = NSClassFromString(@"RenderWidgetHostViewCocoa");
        Watch(view,"mouseDown:");
        Watch(view,"mouseDragged:");
        Watch(view,"mouseUp:");
        Watch(view,"mouseEvent:");
        Watch(view,"shouldIgnoreMouseEvent:",true);
    });
}
