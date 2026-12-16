#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <mach/mach_vm.h>
#import <objc/runtime.h>
#import <ptrauth.h>

static uintptr_t CodeAddress(IMP imp) {
    return reinterpret_cast<uintptr_t>(ptrauth_strip(imp,ptrauth_key_function_pointer));
}

static bool ReadLocal(uintptr_t address, void *buffer, size_t count) {
    mach_vm_size_t read = 0;
    return mach_vm_read_overwrite(mach_task_self(),address,count,
        reinterpret_cast<mach_vm_address_t>(buffer),&read) == KERN_SUCCESS && read == count;
}

static void DumpWindowCode(uintptr_t address) {
#if defined(__arm64__)
    uint32_t code[1024];
    if (!ReadLocal(address,code,sizeof(code))) return;
    for (size_t i = 0; i < sizeof(code)/sizeof(*code); ++i) {
        uint32_t word = code[i];
        uintptr_t pc = address+4*i;
        fprintf(stderr,"drag-trace code %llx %08x\n",(unsigned long long)pc,word);
        if ((word & 0x7c000000) != 0x14000000) continue;
        intptr_t delta = static_cast<int32_t>(word << 6) >> 4;
        uintptr_t target = pc + delta;
        Dl_info image{};
        if (dladdr(reinterpret_cast<void *>(target),&image) && image.dli_sname &&
            image.dli_saddr == reinterpret_cast<void *>(target))
            fprintf(stderr,"drag-trace branch %llx %s\n",(unsigned long long)pc,image.dli_sname);
        uint32_t stub[3];
        if (!ReadLocal(target,stub,sizeof(stub))) continue;
        size_t j = stub[0] == 0xd503245f ? 1 : 0;
        uint32_t page = stub[j], slot = stub[j+1];
        if ((page & 0x9f00001f) != 0x90000001 || (slot & 0xffc003ff) != 0xf9400021) continue;
        int32_t imm = ((page >> 29) & 3) | ((page >> 3) & 0x1ffffc);
        intptr_t displacement = (static_cast<int32_t>(static_cast<uint32_t>(imm) << 11) >> 11)*4096L;
        uintptr_t ref = ((target+4*j) & ~uintptr_t(4095)) + displacement + ((slot >> 10) & 0xfff)*8;
        uintptr_t pointer;
        char selector[192];
        if (ReadLocal(ref,&pointer,sizeof(pointer)) && ReadLocal(pointer,selector,sizeof(selector)) &&
            memchr(selector,0,sizeof(selector)) && strspn(selector,"_abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789:") == strlen(selector))
            fprintf(stderr,"drag-trace selector %llx %s\n",(unsigned long long)pc,selector);
    }
#endif
}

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

static thread_local bool tracingMouseDown;

static void KeyTrace(const char *name, NSWindow *window) {
    NSEvent *event = NSApp.currentEvent;
    fprintf(stderr,"drag-key pid=%d t=%.9f method=%s window=%ld isKey=%d appActive=%d appKey=%ld current=%lu\n",
        getpid(),NSProcessInfo.processInfo.systemUptime,name,(long)window.windowNumber,
        window.isKeyWindow,NSApp.isActive,
        (long)NSApp.keyWindow.windowNumber,(unsigned long)event.type);
    if (strcmp(name,"resignKeyWindow") || event.type != 21) return;
    CGEventRef cg = event.CGEvent;
    fprintf(stderr,"drag-key-event pid=%d t=%.9f event=%.9f nsType=%lu cgType=%u flags=%llx source=%lld target=%lld\n",
        getpid(),NSProcessInfo.processInfo.systemUptime,event.timestamp,(unsigned long)event.type,
        cg ? CGEventGetType(cg) : UINT32_MAX,(unsigned long long)(cg ? CGEventGetFlags(cg) : 0),
        cg ? CGEventGetIntegerValueField(cg,kCGEventSourceUnixProcessID) : -1,
        cg ? CGEventGetIntegerValueField(cg,kCGEventTargetUnixProcessID) : -1);
    @try { fprintf(stderr,"drag-key-subtype subtype=%d\n",event.subtype); }
    @catch (NSException *) { fprintf(stderr,"drag-key-subtype unavailable\n"); }
    @try { fprintf(stderr,"drag-key-data data1=%ld data2=%ld\n",(long)event.data1,(long)event.data2); }
    @catch (NSException *) { fprintf(stderr,"drag-key-data unavailable\n"); }
    for (NSString *frame in [NSThread.callStackSymbols subarrayWithRange:NSMakeRange(0,
            MIN(NSThread.callStackReturnAddresses.count,14))])
        fprintf(stderr,"drag-key-stack %s\n",frame.UTF8String);
}

static void Trace(id self, Class cls, SEL selector, NSEvent *event, const char *stage) {
    NSPoint point = event.locationInWindow;
    fprintf(stderr,"drag-trace pid=%d event=%.9f number=%ld type=%lu point=%.0f,%.0f %s %s %s receiver=%s\n",
        getpid(),event.timestamp,(long)event.eventNumber,(unsigned long)event.type,point.x,point.y,
        class_getName(cls),sel_getName(selector),stage,object_getClassName(self));
}

static void Watch(Class cls, const char *name, bool returnsBool = false, bool delayedFlag = false) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method) != (delayedFlag ? 4 : 3)) return;
    char result[8];
    method_getReturnType(method,result,sizeof(result));
    if (result[0] != (returnsBool ? @encode(BOOL)[0] : 'v')) return;
    IMP original = method_getImplementation(method);
    uintptr_t address = CodeAddress(original);
    Dl_info image{};
    dladdr(reinterpret_cast<void *>(address),&image);
    fprintf(stderr,"drag-trace implementation %s %s %s %s\n",class_getName(cls),name,
        image.dli_fname ?: "?",image.dli_sname ?: "?");
    if (cls == NSWindow.class && (selector == @selector(sendEvent:) || delayedFlag) && getenv("PARACHUTE_WINDOW_CODE"))
        DumpWindowCode(address);
    IMP replacement;
    if (delayedFlag) {
        replacement = imp_implementationWithBlock(^(id self,NSEvent *event,BOOL delayed) {
            bool tagged = Tagged(event);
            if (tagged) Trace(self,cls,selector,event,"enter");
            bool previous = tracingMouseDown;
            if (selector == sel_registerName("_handleMouseDownEvent:isDelayedEvent:"))
                tracingMouseDown = tagged;
            reinterpret_cast<void (*)(id,SEL,NSEvent *,BOOL)>(original)(self,selector,event,delayed);
            tracingMouseDown = previous;
            if (tagged) Trace(self,cls,selector,event,"return");
        });
    } else if (returnsBool) {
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

static void WatchWindowBool(const char *name) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(NSWindow.class,selector);
    if (!method || method_getNumberOfArguments(method) != 2) return;
    IMP original = method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^BOOL(NSWindow *window) {
        BOOL value = reinterpret_cast<BOOL (*)(id,SEL)>(original)(window,selector);
        if (tracingMouseDown && NSApp.currentEvent.type == NSEventTypeLeftMouseDown)
            Trace(window,NSWindow.class,selector,NSApp.currentEvent,value ? "true" : "false");
        return value;
    }));
}

static void WatchKeyMethod(const char *name) {
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(NSWindow.class,selector);
    if (!method) return;
    char result[8];
    method_getReturnType(method,result,sizeof(result));
    if (result[0] != 'v') return;
    IMP original = method_getImplementation(method);
    NSUInteger args = method_getNumberOfArguments(method);
    if (args != 2 && args != 3) return;
    char argument[8] = {};
    if (args == 3) method_getArgumentType(method,2,argument,sizeof(argument));
    if (args == 3 && argument[0] != @encode(BOOL)[0]) return;
    IMP replacement = args == 2
        ? imp_implementationWithBlock(^(NSWindow *window) {
            KeyTrace(name,window);
            reinterpret_cast<void (*)(id,SEL)>(original)(window,selector);
        })
        : imp_implementationWithBlock(^(NSWindow *window,BOOL value) {
            KeyTrace(name,window);
            reinterpret_cast<void (*)(id,SEL,BOOL)>(original)(window,selector,value);
        });
    method_setImplementation(method,replacement);
    fprintf(stderr,"drag-trace key hook NSWindow %s\n",name);
}

static void KeyConnectionNotice(uint32_t type,void *,size_t size,void *,int cid) {
    fprintf(stderr,"drag-key-connection pid=%d t=%.9f type=%u bytes=%zu cid=%d\n",
        getpid(),NSProcessInfo.processInfo.systemUptime,type,size,cid);
}

static void ObserveKeyConnection() {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY);
    if (!sky) return;
    auto connection = reinterpret_cast<uint32_t (*)()>(dlsym(sky,"CGSMainConnectionID"));
    auto reg = reinterpret_cast<int (*)(uint32_t,decltype(&KeyConnectionNotice),uint32_t,void *)>(
        dlsym(sky,"SLSRegisterConnectionNotifyProc"));
    if (reg && connection)
        for (NSNumber *type in @[@729,@730,@808,@1202])
            fprintf(stderr,"drag-key register type=%u status=%d\n",type.unsignedIntValue,
                reg(connection(),KeyConnectionNotice,type.unsignedIntValue,nullptr));
}

static void WatchHitTest() {
    Class cls = NSWindow.class;
    SEL selector = sel_registerName("_hitTestWithHysteresisCheck:forEvent:allowWindowDragging:");
    Method method = class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method) != 5) return;
    IMP original = method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^id(NSWindow *window,NSPoint point,NSEvent *event,BOOL *allow) {
        id view = reinterpret_cast<id (*)(id,SEL,NSPoint,NSEvent *,BOOL *)>(original)(window,selector,point,event,allow);
        if (Tagged(event)) Trace(window,cls,selector,event,view ? object_getClassName(view) : "nil");
        return view;
    }));
    if (getenv("PARACHUTE_WINDOW_CODE")) {
        fprintf(stderr,"drag-trace implementation NSWindow %s\n",sel_getName(selector));
        DumpWindowCode(CodeAddress(original));
    }
}

static void WatchFirstMouse() {
    Class cls = NSWindow.class;
    SEL selector = sel_registerName("view:acceptsFirstMouseEvent:initialKeyWindow:");
    Method method = class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method) != 5) return;
    IMP original = method_getImplementation(method);
    method_setImplementation(method,imp_implementationWithBlock(^BOOL(NSWindow *window,NSView *view,NSEvent *event,NSWindow *key) {
        BOOL accepted = reinterpret_cast<BOOL (*)(id,SEL,NSView *,NSEvent *,NSWindow *)>(original)(window,selector,view,event,key);
        if (Tagged(event)) {
            bool force = !accepted && getenv("PARACHUTE_ACCEPT_FIRST_MOUSE");
            Trace(window,cls,selector,event,force ? "forced-true" : accepted ? "true" : "false");
            fprintf(stderr,"drag-trace first-mouse event=%.9f window=%ld initialKey=%ld currentKey=%ld appCurrent=%lu buttons=%lu\n",
                event.timestamp,(long)window.windowNumber,(long)key.windowNumber,(long)NSApp.keyWindow.windowNumber,
                (unsigned long)NSApp.currentEvent.type,(unsigned long)NSEvent.pressedMouseButtons);
            if (force) return YES;
        }
        return accepted;
    }));
    if (getenv("PARACHUTE_WINDOW_CODE")) {
        fprintf(stderr,"drag-trace implementation NSWindow %s\n",sel_getName(selector));
        DumpWindowCode(CodeAddress(original));
    }
}

static void WatchDrop(Class cls, const char *name, bool argument, bool result) {
    if (!cls) return;
    SEL selector = sel_registerName(name);
    Method method = class_getInstanceMethod(cls,selector);
    if (!method || method_getNumberOfArguments(method) != (argument ? 3 : 2)) return;
    char type[8];
    method_getReturnType(method,type,sizeof(type));
    if (type[0] != (result ? @encode(BOOL)[0] : 'v')) return;
    IMP original = method_getImplementation(method);
    void (^emit)(const char *) = ^(const char *stage) {
        fprintf(stderr,"drop-trace pid=%d t=%.9f cls=%s selector=%s phase=%s active=%d\n",
            getpid(),NSProcessInfo.processInfo.systemUptime,class_getName(cls),name,stage,NSApp.isActive);
        if (cls == NSApplication.class && !strcmp(stage,"enter") && !NSApp.isActive)
            fprintf(stderr,"drop-activation-stack %s\n",
                [NSThread.callStackSymbols componentsJoinedByString:@" <- "].UTF8String);
    };
    IMP replacement;
    if (result && argument) {
        replacement = imp_implementationWithBlock(^BOOL(id self,id sender) {
            emit("enter");
            BOOL accepted = reinterpret_cast<BOOL (*)(id,SEL,id)>(original)(self,selector,sender);
            emit(accepted ? "accepted" : "rejected");
            return accepted;
        });
    } else if (argument) {
        replacement = imp_implementationWithBlock(^(id self,BOOL flag) {
            emit("enter");
            reinterpret_cast<void (*)(id,SEL,BOOL)>(original)(self,selector,flag);
            emit("exit");
        });
    } else {
        replacement = imp_implementationWithBlock(^(id self) {
            emit("enter");
            reinterpret_cast<void (*)(id,SEL)>(original)(self,selector);
            emit("exit");
        });
    }
    if (!class_addMethod(cls,selector,replacement,method_getTypeEncoding(method)))
        method_setImplementation(method,replacement);
    fprintf(stderr,"drop-trace hook %s %s\n",class_getName(cls),name);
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
        Watch(NSWindow.class,"_tryWindowDragWithEvent:",true);
        Watch(NSWindow.class,"_reallySendEvent:isDelayedEvent:",false,true);
        Watch(NSWindow.class,"_handleMouseDownEvent:isDelayedEvent:",false,true);
        WatchHitTest();
        WatchFirstMouse();
        WatchWindowBool("_isKeyWindow");
        WatchWindowBool("_hostWindowIsKey");
        WatchWindowBool("_acceptsSecondaryKey");
        WatchWindowBool("canBecomeKeyWindow");
        Watch(NSWindow.class,"_shouldStartWindowDragForEvent:",true);
        WatchKeyMethod("becomeKeyWindow");
        WatchKeyMethod("resignKeyWindow");
        WatchKeyMethod("_changeKeyAndMainLimitedOK:");
        WatchKeyMethod("_setKeyWindow");
        ObserveKeyConnection();
        for (NSString *name in @[NSWindowDidBecomeKeyNotification,NSWindowDidResignKeyNotification,
                                 NSApplicationDidBecomeActiveNotification,NSApplicationDidResignActiveNotification]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:name object:nil queue:nil
                usingBlock:^(NSNotification *note) {
                    NSWindow *window = [note.object isKindOfClass:NSWindow.class] ? note.object : NSApp.keyWindow;
                    fprintf(stderr,"drag-key-notification pid=%d t=%.9f name=%s window=%ld isKey=%d appActive=%d appKey=%ld\n",
                        getpid(),NSProcessInfo.processInfo.systemUptime,name.UTF8String,(long)window.windowNumber,
                        window.isKeyWindow,NSApp.isActive,(long)NSApp.keyWindow.windowNumber);
                }];
        }
        Watch(NSClassFromString(@"ChromeEventProcessingWindow"),"sendEvent:");
        Watch(NSClassFromString(@"NativeWidgetMacNSWindow"),"sendEvent:");
        Watch(NSClassFromString(@"CommandDispatcher"),"preSendEvent:",true);
        Class view = NSClassFromString(@"RenderWidgetHostViewCocoa");
        if (getenv("PARACHUTE_DROP_TRACE")) {
            for (Class cls : @[NSApplication.class, NSClassFromString(@"BrowserCrApplication") ?: NSApplication.class]) {
                WatchDrop(cls,"activate",false,false);
                WatchDrop(cls,"activateIgnoringOtherApps:",true,false);
            }
            for (Class cls : @[NSWindow.class, NSView.class, view ?: NSView.class,
                    NSClassFromString(@"BridgedContentView") ?: NSView.class,
                    NSClassFromString(@"WebContentsViewCocoa") ?: NSView.class,
                    NSClassFromString(@"NativeWidgetMacNSWindow") ?: NSWindow.class])
                WatchDrop(cls,"performDragOperation:",true,true);
        }
        Watch(view,"mouseDown:");
        Watch(view,"acceptsFirstMouse:",true);
        Watch(view,"mouseDragged:");
        Watch(view,"mouseUp:");
        Watch(view,"mouseEvent:");
        Watch(view,"shouldIgnoreMouseEvent:",true);
    });
}
