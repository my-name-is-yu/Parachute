#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>
#import <objc/runtime.h>

static id Read(id node, CFStringRef key) {
    CFTypeRef result = NULL;
    if (node) AXUIElementCopyAttributeValue((__bridge AXUIElementRef)node, key, &result);
    return CFBridgingRelease(result);
}

static void Print(id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
    fwrite(data.bytes, 1, data.length, stdout);
    puts("");
    fflush(stdout);
}

static id FindAX(id node, NSString *role, NSString *label, int depth) {
    if ([Read(node,kAXRoleAttribute) isEqual:role] &&
        (!label || [Read(node,kAXTitleAttribute) isEqual:label] || [Read(node,kAXDescriptionAttribute) isEqual:label]))
        return node;
    if (depth)
        for (id child in Read(node,kAXChildrenAttribute)) {
            id match=FindAX(child,role,label,depth-1);
            if (match) return match;
        }
    return nil;
}

static int SameAX(id app, id window, NSString *action) {
    AXError enhanced=AXUIElementSetAttributeValue((__bridge AXUIElementRef)window,CFSTR("AXEnhancedUserInterface"),kCFBooleanTrue);
    AXError appEnhanced=AXUIElementSetAttributeValue((__bridge AXUIElementRef)app,CFSTR("AXEnhancedUserInterface"),kCFBooleanTrue);
    id web=nil;
    for (int i=0;i<12 && !web;i++) {
        web=FindAX(window,@"AXWebArea",nil,12);
        if (!web) usleep(90000);
    }
    id field=FindAX(web,@"AXTextField",@"Synthetic draft",8);
    id button=FindAX(web,@"AXButton",@"Search synthetic",8);
    CFArrayRef webParams=NULL, fieldParams=NULL, fieldActions=NULL;
    if (web) AXUIElementCopyParameterizedAttributeNames((__bridge AXUIElementRef)web,&webParams);
    if (field) {
        AXUIElementCopyParameterizedAttributeNames((__bridge AXUIElementRef)field,&fieldParams);
        AXUIElementCopyActionNames((__bridge AXUIElementRef)field,&fieldActions);
    }
    NSArray *wp=CFBridgingRelease(webParams) ?: @[], *fp=CFBridgingRelease(fieldParams) ?: @[];
    NSArray *fa=CFBridgingRelease(fieldActions) ?: @[];
    AXError status=kAXErrorNoValue;
    id label=nil;
    if (web && field && [@[@"value",@"selected",@"replace",@"insert"] containsObject:action]) {
        AXUIElementRef element=(__bridge AXUIElementRef)field;
        if ([action isEqual:@"value"] || [action isEqual:@"selected"])
            status=AXUIElementSetAttributeValue(element,[action isEqual:@"value"] ? kAXValueAttribute : kAXSelectedTextAttribute,CFSTR("synthetic AX"));
        else {
            NSString *name=[action isEqual:@"replace"] ? @"AXReplaceRangeWithText" : @"AXInsertText";
            if (![fp containsObject:name] && [wp containsObject:name]) element=(__bridge AXUIElementRef)web;
            if ([fp containsObject:name] || [wp containsObject:name]) {
                CFTypeRef returned=NULL;
                CFRange range=CFRangeMake(0,0);
                id rangeValue=CFBridgingRelease(AXValueCreate(kAXValueCFRangeType,&range));
                id parameter=[action isEqual:@"replace"] ?
                    @{@"AXReplacementRange":rangeValue,@"AXReplacementText":@"synthetic AX"} : @"synthetic AX";
                status=AXUIElementCopyParameterizedAttributeValue(element,(__bridge CFStringRef)name,
                    (__bridge CFTypeRef)parameter,&returned);
                if (returned) CFRelease(returned);
            }
        }
    } else if ([action isEqual:@"submit"] && button) {
        status=AXUIElementPerformAction((__bridge AXUIElementRef)button,kAXPressAction);
    } else if ([action isEqual:@"reload"]) {
        id toolbar=FindAX(window,@"AXToolbar",nil,8);
        id reload=FindAX(toolbar,@"AXButton",@"Reload this page",8);
        if (reload) status=AXUIElementPerformAction((__bridge AXUIElementRef)reload,kAXPressAction);
        label=@(reload!=nil);
    } else if ([action isEqual:@"cancel"] && web) {
        status=AXUIElementPerformAction((__bridge AXUIElementRef)window,kAXCancelAction);
    }
    Print(@{@"windowEnhanced":@(enhanced),@"appEnhanced":@(appEnhanced),@"web":@(web!=nil),@"field":@(field!=nil),
        @"button":@(button!=nil),@"webParams":wp,@"fieldParams":fp,@"fieldActions":fa,
        @"status":@(status),@"labelFound":label ?: NSNull.null,
        @"token":@([Read(field,kAXValueAttribute) isEqual:@"synthetic AX"])});
    return 0;
}

static pid_t SLPSFront(int (*get)(ProcessSerialNumber *)) {
    ProcessSerialNumber front={0};
    pid_t pid=-1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    if (!get(&front)) GetProcessPID(&front,&pid);
#pragma clang diagnostic pop
    return pid;
}

static void ConnectionNotice(uint32_t type, void *data, size_t size, void *context, int cid) {
    uint64_t time=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    int (*get)(ProcessSerialNumber *)=dlsym(context,"_SLPSGetFrontProcess");
    uint32_t wid=0;
    if (type==808 && size>=sizeof(wid)) memcpy(&wid,data,sizeof(wid));
    Print(@{@"kind":@"connection", @"event":@(type), @"wid":@(wid), @"cid":@(cid),
            @"front":@(SLPSFront(get)), @"t":@(time)});
}

static int ChromeProbe(NSString *op, pid_t pid, uint32_t wid) {
    NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
    NSDictionary *window=[(NSArray *)CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,wid)) firstObject];
    if (![app.bundleIdentifier isEqual:@"com.google.Chrome"] || app.active ||
        ![window[(id)kCGWindowOwnerPID] isEqual:@(pid)] ||
        ![window[(id)kCGWindowName] hasPrefix:@"Parachute Lab B"]) return 3;
    if ([op isEqual:@"chrome-make"]) {
        NSAppleEventDescriptor *target=[NSAppleEventDescriptor descriptorWithProcessIdentifier:pid];
        OSStatus permission=AEDeterminePermissionToAutomateTarget(target.aeDesc,'core','crel',false);
        if (permission) {
            Print(@{@"permission":@(permission)});
            return 5;
        }
        NSAppleEventDescriptor *event=[NSAppleEventDescriptor appleEventWithEventClass:'core' eventID:'crel'
            targetDescriptor:target returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
        [event setParamDescriptor:[NSAppleEventDescriptor descriptorWithTypeCode:'cwin'] forKeyword:'kocl'];
        NSError *error=nil;
        NSAppleEventDescriptor *reply=[event sendEventWithOptions:NSAppleEventSendWaitForReply | NSAppleEventSendNeverInteract
            timeout:2 error:&error];
        int status=reply ? [reply paramDescriptorForKeyword:keyErrorNumber].int32Value : (int)error.code;
        Print(@{@"permission":@0, @"status":@(status), @"reply":@(reply!=nil)});
        return status || !reply;
    }
    CFStringRef *key=dlsym(RTLD_DEFAULT,"_kLSApplicationTypeKey");
    CFStringRef *value=dlsym(RTLD_DEFAULT,[op isEqual:@"chrome-agent"] ?
        "_kLSApplicationUIElementTypeKey" : "_kLSApplicationBackgroundOnlyTypeKey");
    OSStatus (*set)(int,CFTypeRef,CFStringRef,CFStringRef,CFDictionaryRef *)=
        dlsym(RTLD_DEFAULT,"_LSSetApplicationInformationItem");
    CFDictionaryRef (*copy)(int,CFTypeRef,CFArrayRef)=dlsym(RTLD_DEFAULT,"_LSCopyApplicationInformation");
    SEL sel=NSSelectorFromString(@"applicationSerialNumber");
    NSMethodSignature *sig=[app methodSignatureForSelector:sel];
    if (!key || !value || !set || !copy || !sig || strcmp(sig.methodReturnType,"^{__LSASN=}")) {
        Print(@{@"setAvailable":@(set!=NULL), @"copyAvailable":@(copy!=NULL),
                @"keyAvailable":@(key!=NULL), @"valueAvailable":@(value!=NULL),
                @"asnType":sig ? @(sig.methodReturnType) : NSNull.null});
        return 5;
    }
    CFTypeRef (*asnFor)(id,SEL)=(void *)[app methodForSelector:sel];
    CFTypeRef asn=asnFor(app,sel);
    if (!asn) return 5;
    NSArray *keys=@[(__bridge NSString *)*key];
    NSDictionary *before=CFBridgingRelease(copy(-2,asn,(__bridge CFArrayRef)keys));
    OSStatus status=set(-2,asn,*key,*value,NULL);
    NSDictionary *after=CFBridgingRelease(copy(-2,asn,(__bridge CFArrayRef)keys));
    NSString *name=(__bridge NSString *)*key;
    Print(@{@"status":@(status), @"requested":(__bridge NSString *)*value,
            @"before":before[name] ?: NSNull.null, @"after":after[name] ?: NSNull.null});
    return status!=0;
}

static int Watch(pid_t a, pid_t b, uint32_t wid, int policy) {
    void *sky=dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_LAZY);
    int (*get)(ProcessSerialNumber *)=dlsym(sky,"_SLPSGetFrontProcess");
    uint32_t (*connection)(void)=dlsym(sky,"CGSMainConnectionID");
    int (*owner)(uint32_t,uint32_t,uint32_t *)=dlsym(sky,"SLSGetWindowOwner");
    int (*psn)(uint32_t,ProcessSerialNumber *)=dlsym(sky,"SLSGetConnectionPSN");
    int (*set)(ProcessSerialNumber *,uint32_t,uint32_t)=dlsym(sky,"_SLPSSetFrontProcessWithOptions");
    int (*record)(ProcessSerialNumber *,const void *)=dlsym(sky,"SLPSPostEventRecordTo");
    uint32_t cid=0;
    ProcessSerialNumber human={0};
    if (!get || !connection || !owner || !psn || owner(connection(),wid,&cid) || psn(cid,&human) ||
        (policy && (!set || !record))) return 5;
    NSDictionary *row=[(NSArray *)CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow,wid)) firstObject];
    if (![row[(id)kCGWindowOwnerPID] isEqual:@(a)]) return 3;
    NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
    id observer=[workspace.notificationCenter addObserverForName:NSWorkspaceDidActivateApplicationNotification
        object:nil queue:nil usingBlock:^(NSNotification *note) {
            NSRunningApplication *app=note.userInfo[NSWorkspaceApplicationKey];
            Print(@{@"kind":@"activation",@"pid":@(app.processIdentifier),@"t":@(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
        }];
    if (policy==2) Print(@{@"kind":@"preassert",@"status":@(set(&human,wid,0x200)),
        @"t":@(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
    if (policy==3) {
        int (*notify)(uint32_t,typeof(ConnectionNotice) *,uint32_t,void *)=
            dlsym(sky,"SLSRegisterConnectionNotifyProc");
        if (!notify) return 5;
        for (NSNumber *event in @[@729,@730,@808,@1202])
            Print(@{@"kind":@"register",@"event":event,
                    @"status":@(notify(connection(),ConnectionNotice,event.unsignedIntValue,sky))});
    }
    Print(@{@"kind":@"ready"});
    pid_t prev=-2;
    for (int i=0;i<3300;i++) {
        @autoreleasepool {
            ProcessSerialNumber front={0};
            pid_t pid=-1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            if (!get(&front)) GetProcessPID(&front,&pid);
#pragma clang diagnostic pop
            if (prev!=pid) {
                Print(@{@"kind":@"slps",@"pid":@(pid),@"psn":@[@(front.highLongOfPSN),@(front.lowLongOfPSN)],
                    @"t":@(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
                prev=pid;
            }
            if (policy==1 && pid==b) {
                int status=set(&human,wid,0x200);
                uint8_t data[0xf8]={0};
                data[4]=0xf8; data[8]=0x0d; data[0x8a]=1;
                memcpy(data+0x3c,&wid,sizeof(wid));
                Print(@{@"kind":@"restore",@"status":@(status),@"record":@(record(&human,data)),
                    @"t":@(clock_gettime_nsec_np(CLOCK_UPTIME_RAW))});
                policy=0;
            }
            [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.002]];
        }
    }
    [workspace.notificationCenter removeObserver:observer];
    return 0;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 3 || !AXIsProcessTrusted()) return 2;
        pid_t pid = atoi(argv[2]);
        if (pid < 2) return 2;
        NSString *op = @(argv[1]);
        if ([op isEqual:@"quit-probe"] && argc==3) {
            NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (![app.bundleIdentifier isEqual:@"com.google.Chrome"]) return 3;
            id ax=CFBridgingRelease(AXUIElementCreateApplication(pid));
            for (id win in Read(ax,kAXWindowsAttribute))
                if ([Read(win,kAXTitleAttribute) hasPrefix:@"Parachute profile test"])
                    return ![app terminate];
            return 3;
        }
        if ([op isEqual:@"watch"] && argc==6) return Watch(pid,atoi(argv[3]),atoi(argv[4]),atoi(argv[5]));
        if (argc==4 && [@[@"chrome-make",@"chrome-agent",@"chrome-background"] containsObject:op])
            return ChromeProbe(op,pid,atoi(argv[3]));
        id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, .25);
        if ([op isEqual:@"menu-new"]) {
            for (id menu in Read(Read(app,kAXMenuBarAttribute),kAXChildrenAttribute))
                if ([Read(menu,kAXTitleAttribute) isEqual:@"File"])
                    for (id list in Read(menu,kAXChildrenAttribute))
                        for (id item in Read(list,kAXChildrenAttribute))
                            if ([Read(item,kAXTitleAttribute) isEqual:@"New Window"])
                                return AXUIElementPerformAction((__bridge AXUIElementRef)item,kAXPressAction)!=0;
            return 3;
        }
        if ([op isEqual:@"focused-value"]) {
            id node=Read(app,kAXFocusedUIElementAttribute);
            id value=Read(node,kAXValueAttribute);
            Print(@{@"role":Read(node,kAXRoleAttribute) ?: @"",
                @"agent":@([value isKindOfClass:NSString.class] && [value isEqual:@"agent"])});
            return 0;
        }
        NSArray *ax = Read(app, kAXWindowsAttribute);
        NSArray *cg = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
        if ([op isEqual:@"panel-name"] && argc==7) {
            CGPoint target=CGPointMake(atof(argv[4]),atof(argv[5]));
            NSString *title=@(argv[3]);
            NSMutableArray *pending=[NSMutableArray new];
            for (id win in ax)
                if (!title.length || [Read(win,kAXTitleAttribute) hasPrefix:title]) [pending addObject:win];
            NSMutableArray *fields=[NSMutableArray new];
            for (int i=0; pending.count && i<300; i++) {
                id item=pending.lastObject;
                [pending removeLastObject];
                if ([Read(item,kAXRoleAttribute) isEqual:@"AXTextField"]) {
                    id pos=Read(item,kAXPositionAttribute), size=Read(item,kAXSizeAttribute);
                    CGPoint p; CGSize s;
                    if (pos && size && AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&p) &&
                        AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s) &&
                        fabs(p.x+s.width/2-target.x)<2 && fabs(p.y+s.height/2-target.y)<2) [fields addObject:item];
                }
                NSArray *children=Read(item,kAXChildrenAttribute);
                if (children) [pending addObjectsFromArray:children];
            }
            if (fields.count!=1) return 3;
            id field=fields.firstObject;
            NSString *name=@(argv[6]);
            AXError e=AXUIElementSetAttributeValue((__bridge AXUIElementRef)field,kAXValueAttribute,
                                                  (__bridge CFStringRef)name);
            BOOL exact=[Read(field,kAXValueAttribute) isEqual:name];
            Print(@{@"status":@(e),@"exact":@(exact)});
            return e || !exact;
        }
        if ([op isEqual:@"state"] || [op isEqual:@"all"]) {
            NSMutableArray *rows = [NSMutableArray new];
            for (NSDictionary *r in cg)
                if ([op isEqual:@"all"] || ([r[(id)kCGWindowOwnerPID] isEqual:@(pid)] && [r[(id)kCGWindowLayer] isEqual:@0]))
                    [rows addObject:@{@"pid": r[(id)kCGWindowOwnerPID], @"wid": r[(id)kCGWindowNumber],
                        @"owner": r[(id)kCGWindowOwnerName] ?: @"", @"layer":r[(id)kCGWindowLayer],
                        @"title": r[(id)kCGWindowName] ?: @"", @"box": r[(id)kCGWindowBounds]}];
            NSMutableArray *sheets = [NSMutableArray new];
            for (id win in ax)
                for (id item in Read(win,kAXChildrenAttribute))
                    if ([Read(item,kAXRoleAttribute) isEqual:@"AXSheet"])
                        [sheets addObject:Read(win,kAXTitleAttribute) ?: @""];
            CGEventRef event = CGEventCreate(NULL);
            CGPoint p = CGEventGetLocation(event);
            CFRelease(event);
            Print(@{@"windows": rows, @"sheets": sheets, @"front": @(NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier),
                    @"focus": Read(Read(app,kAXFocusedWindowAttribute),kAXTitleAttribute) ?: @"",
                    @"pointer": @[@(p.x),@(p.y)]});
            return 0;
        }
        if (argc < 4) return 2;
        id match = nil;
        for (id win in ax) {
            if (![Read(win,kAXTitleAttribute) hasPrefix:@(argv[3])]) continue;
            if (match) return 3;
            match = win;
        }
        if (!match) return 3;
        if ([op isEqual:@"same-ax"] && argc==5 && [@(argv[3]) isEqual:@"Parachute Lab B"])
            return SameAX(app,match,@(argv[4]));
        if ([op isEqual:@"close-probe"] && [@(argv[3]) isEqual:@"Parachute Lab B"]) {
            id button=Read(match,kAXCloseButtonAttribute);
            return !button || AXUIElementPerformAction((__bridge AXUIElementRef)button,kAXPressAction)!=0;
        }
        if ([op isEqual:@"ax-probe"] && [@(argv[3]) hasPrefix:@"Parachute Lab B"]) {
            AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXManualAccessibility"), kCFBooleanTrue);
            usleep(250000);
            NSMutableArray *pending=[NSMutableArray arrayWithObject:match], *results=[NSMutableArray new];
            for (int i=0;pending.count && i<200;i++) {
                id node=pending.lastObject;
                [pending removeLastObject];
                AXUIElementRef element=(__bridge AXUIElementRef)node;
                NSString *role=Read(node,kAXRoleAttribute);
                if ([@[@"AXWebArea",@"AXTextField",@"AXButton"] containsObject:role ?: @""]) {
                    CFArrayRef parameterized=NULL, actions=NULL;
                    AXUIElementCopyParameterizedAttributeNames(element,&parameterized);
                    AXUIElementCopyActionNames(element,&actions);
                    NSMutableDictionary *item=[@{@"role":role,
                        @"parameterized":CFBridgingRelease(parameterized) ?: @[],
                        @"actions":CFBridgingRelease(actions) ?: @[]} mutableCopy];
                    if ([role isEqual:@"AXButton"] && [Read(node,kAXTitleAttribute) isEqual:@"Search synthetic"])
                        item[@"press"]=@(AXUIElementPerformAction(element,kAXPressAction));
                    [results addObject:item];
                }
                NSArray *children=Read(node,kAXChildrenAttribute);
                if (children) [pending addObjectsFromArray:children];
            }
            Print(results);
            return 0;
        }
        if ([op isEqual:@"place"] && argc == 6) {
            CGPoint point = CGPointMake(atof(argv[4]), atof(argv[5]));
            AXValueRef v = AXValueCreate(kAXValueCGPointType,&point);
            AXError error = AXUIElementSetAttributeValue((__bridge AXUIElementRef)match,kAXPositionAttribute,v);
            CFRelease(v);
            return error != 0;
        }
        if ([op isEqual:@"front"]) {
            ProcessSerialNumber psn;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
            if (GetProcessForPID(pid,&psn) || SetFrontProcess(&psn)) return 4;
#pragma clang diagnostic pop
            return AXUIElementPerformAction((__bridge AXUIElementRef)match,kAXRaiseAction) != 0;
        }
        if ([op isEqual:@"text-state"] || [op isEqual:@"panel"]) {
            NSMutableArray *pending = [NSMutableArray arrayWithObject:match];
            NSMutableArray *controls = [NSMutableArray new];
            for (int i = 0; pending.count && i < 200; i++) {
                id item = pending.lastObject;
                [pending removeLastObject];
                NSString *role=Read(item,kAXRoleAttribute);
                if ([op isEqual:@"panel"] && [@[@"AXTextField",@"AXButton",@"AXSheet"] containsObject:role]) {
                    id pos=Read(item,kAXPositionAttribute), size=Read(item,kAXSizeAttribute);
                    CGPoint p=CGPointZero; CGSize s=CGSizeZero;
                    if (pos) AXValueGetValue((__bridge AXValueRef)pos,kAXValueCGPointType,&p);
                    if (size) AXValueGetValue((__bridge AXValueRef)size,kAXValueCGSizeType,&s);
                    id value=Read(item,kAXValueAttribute);
                    [controls addObject:@{@"role":role,@"title":Read(item,kAXTitleAttribute) ?: @"",
                        @"xy":@[@(p.x+s.width/2),@(p.y+s.height/2)],
                        @"named":@([value isKindOfClass:NSString.class] && [value hasPrefix:@"parachute"]) }];
                }
                if ([op isEqual:@"text-state"] && [role isEqual:@"AXTextArea"]) {
                    NSString *s = Read(item,kAXValueAttribute);
                    NSString *selection = Read(item,kAXSelectedTextAttribute);
                    id rect = Read(item,kAXPositionAttribute);
                    CGPoint p = CGPointZero;
                    if (rect) AXValueGetValue((__bridge AXValueRef)rect,kAXValueCGPointType,&p);
                    Print(@{@"length": @(s.length), @"hasAgent": @([s containsString:@"agent"]), @"hasJapanese": @([s containsString:@"日本語"]),
                            @"selected": @(selection.length), @"xy": @[@(p.x),@(p.y)]});
                    return 0;
                }
                NSArray *c = Read(item,kAXChildrenAttribute);
                if (c) [pending addObjectsFromArray:c];
            }
            if ([op isEqual:@"panel"]) { Print(controls); return 0; }
        }
        return 2;
    }
}
