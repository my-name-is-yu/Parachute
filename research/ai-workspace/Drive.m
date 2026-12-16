#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

static CGRect Target(pid_t pid, CGWindowID wid, NSString *title) {
    NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid));
    for (int pass=0; pass<2; pass++) {
        for (NSDictionary *row in rows) {
            if (![row[(id)kCGWindowNumber] isEqual:@(wid)] || ![row[(id)kCGWindowOwnerPID] isEqual:@(pid)] ||
                ![(row[(id)kCGWindowName] ?: @"") isEqual:title]) continue;
            CGRect bounds;
            if (CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)row[(id)kCGWindowBounds], &bounds))
                return bounds;
        }
        if (!pass && ([title isEqual:@"Save"] || [title isEqual:@"Save As"] || [title isEqual:@"Open"]))
            rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll,kCGNullWindowID));
        else break;
    }
    return CGRectNull;
}

static pid_t Front(void) { return NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier; }
static void *Sky(void) {
    return dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
}
static int WindowPSN(void *sky, pid_t pid, CGWindowID wid, ProcessSerialNumber *psn) {
    uint32_t (*connection)(void) = dlsym(sky, "CGSMainConnectionID");
    int (*owner)(uint32_t, uint32_t, uint32_t *) = dlsym(sky, "SLSGetWindowOwner");
    int (*getPSN)(uint32_t, ProcessSerialNumber *) = dlsym(sky, "SLSGetConnectionPSN");
    uint32_t ownerID = 0;
    if (!connection || !owner || !getPSN ||
        owner(connection(), wid, &ownerID) || !ownerID || getPSN(ownerID, psn)) return -1;
    pid_t resolved=-1;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return GetProcessPID(psn,&resolved) == noErr && resolved == pid ? 0 : -2;
#pragma clang diagnostic pop
}
static int Focus(void *sky, pid_t pid, CGWindowID wid, BOOL windowOnly) {
    int (*record)(ProcessSerialNumber *, const void *) = dlsym(sky, "SLPSPostEventRecordTo");
    ProcessSerialNumber psn = {0};
    if (!record) return -1;
    int status = WindowPSN(sky, pid, wid, &psn);
    if (status) return status;
    uint8_t bytes[0xf8] = {0};
    bytes[4] = 0xf8;
    memcpy(bytes + 0x3c, &wid, sizeof(wid));
    if (windowOnly) {
        bytes[0x3a] = 0x10;
        memset(bytes + 0x20, 0xff, 16);
        bytes[8] = 1;
        status = record(&psn,bytes);
        if (status) return status;
        bytes[8] = 2;
    } else {
        bytes[8] = 0x0d;
        bytes[0x8a] = 1;
    }
    return record(&psn, bytes);
}
static CGPoint Pointer(void) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}

static BOOL ParseCombo(NSString *combo, CGKeyCode *key, CGEventFlags *flags) {
    NSArray<NSString *> *parts=[combo.lowercaseString componentsSeparatedByString:@"+"];
    NSDictionary *modifiers=@{@"cmd":@(kCGEventFlagMaskCommand),@"shift":@(kCGEventFlagMaskShift),
        @"alt":@(kCGEventFlagMaskAlternate),@"ctrl":@(kCGEventFlagMaskControl)};
    for (NSUInteger i=0;i+1<parts.count;i++) {
        NSNumber *bit=modifiers[parts[i]];
        if (!bit || (*flags & bit.unsignedLongLongValue)) return NO;
        *flags |= bit.unsignedLongLongValue;
    }
    NSString *letters=@"abcdefghijklmnopqrstuvwxyz0123456789";
    const CGKeyCode codes[]={0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,
        29,18,19,20,21,23,22,26,28,25};
    NSString *name=parts.lastObject;
    NSRange i=[letters rangeOfString:name];
    if (name.length==1 && i.location!=NSNotFound) {
        *key=codes[i.location];
        return YES;
    }
    NSNumber *code=@{@"return":@(kVK_Return),@"escape":@(kVK_Escape),@"space":@(kVK_Space),
        @"tab":@(kVK_Tab),@"delete":@(kVK_Delete),@"left":@(kVK_LeftArrow),@"right":@(kVK_RightArrow),
        @"up":@(kVK_UpArrow),@"down":@(kVK_DownArrow)}[name];
    *key=code.unsignedShortValue;
    return code!=nil;
}

static void Event(void *sky, CGEventRef e, pid_t pid, CGWindowID wid, int mode, CGPoint local, NSInteger phase,
                  NSInteger clicks, int64_t group, BOOL compareDragFields) {
    if (mode == 0) {
        CGEventPost(kCGHIDEventTap, e);
        return;
    }
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointer, wid);
    CGEventSetIntegerValueField(e, kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent, wid);
    if (mode >= 2) {
        void (*post)(pid_t, CGEventRef) = dlsym(sky, "SLEventPostToPid");
        void (*location)(CGEventRef, double, double) = dlsym(sky, "CGEventSetWindowLocation");
        void (*stamp)(CGEventRef, uint32_t, int64_t) = dlsym(sky, "SLEventSetIntegerValueField");
        if ((!post && mode != 8) || !location) exit(5);
        if (mode >= 3) {
            if (!stamp) exit(5);
            const uint32_t fields[] = {0, 1, 3, 7, 40, 51, 58, 91, 92};
            const int64_t values[] = {phase, clicks, 0,
                CGEventGetIntegerValueField(e,kCGMouseEventSubtype)==kCGEventMouseSubtypeTabletPoint ? 1 : 3,
                pid, wid, group, wid, wid};
            for (NSUInteger i = 0; i < sizeof(fields)/sizeof(fields[0]); i++) stamp(e, fields[i], values[i]);
        }
        location(e, local.x, local.y);
        if (compareDragFields) {
            CGEventType type = CGEventGetType(e);
            CGEventSetIntegerValueField(e, kCGMouseEventNumber, 0);
            CGEventSetIntegerValueField(e, kCGMouseEventClickState, 1);
            CGEventSetDoubleValueField(e, kCGMouseEventPressure, type == kCGEventLeftMouseUp ? 0 : 1);
            CGEventSetIntegerValueField(e, kCGMouseEventButtonNumber, kCGMouseButtonLeft);
            CGEventSetIntegerValueField(e, kCGMouseEventSubtype, kCGEventMouseSubtypeDefault);
            const CGEventFlags observedSessionTapFlags = 0x20000000;
            CGEventSetFlags(e, observedSessionTapFlags | (CGEventGetFlags(e) & kCGEventFlagMaskCommand));
            printf("{\"type\":%u,\"number\":%lld,\"clickState\":%lld,\"pressure\":%.1f,"
                   "\"button\":%lld,\"dx\":%lld,\"dy\":%lld,\"instant\":%lld,\"subtype\":%lld,"
                   "\"window\":%lld,\"handlingWindow\":%lld,\"flags\":%llu,"
                   "\"hidLeft\":%s,\"sessionLeft\":%s}\n", type,
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventNumber),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventClickState),
                   CGEventGetDoubleValueField(e,kCGMouseEventPressure),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventButtonNumber),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventDeltaX),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventDeltaY),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventInstantMouser),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventSubtype),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventWindowUnderMousePointer),
                   (long long)CGEventGetIntegerValueField(e,kCGMouseEventWindowUnderMousePointerThatCanHandleThisEvent),
                   (unsigned long long)CGEventGetFlags(e),
                   CGEventSourceButtonState(kCGEventSourceStateHIDSystemState,kCGMouseButtonLeft) ? "true" : "false",
                   CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState,kCGMouseButtonLeft) ? "true" : "false");
        }
        if (mode == 8) {
            int (*getRecord)(CGEventRef, void *, uint32_t) = dlsym(sky, "SLEventGetEventRecord");
            int (*postRecord)(ProcessSerialNumber *, const void *) = dlsym(sky, "SLPSPostEventRecordTo");
            uint32_t (*recordLength)(void) = dlsym(sky, "SLSEventRecordLength");
            ProcessSerialNumber psn = {0};
            uint8_t record[0xf8] = {0};
            if (!getRecord || !postRecord || !recordLength || recordLength() != sizeof(record) ||
                WindowPSN(sky, pid, wid, &psn)) exit(5);
            int copied = getRecord(e, record, sizeof(record));
            int posted = copied ? -1 : postRecord(&psn, record);
            printf("{\"type\":%u,\"recordCopy\":%d,\"recordPost\":%d,\"eventUserData\":%lld}\n",
                   CGEventGetType(e), copied, posted, (long long)CGEventGetIntegerValueField(e, kCGEventSourceUserData));
            if (copied || posted) exit(6);
        } else {
            post(pid, e);
        }
    } else {
        CGEventPostToPid(pid, e);
    }
}

static id AXRead(AXUIElementRef node, CFStringRef attribute) {
    CFTypeRef result = NULL;
    return AXUIElementCopyAttributeValue(node, attribute, &result) == kAXErrorSuccess
        ? CFBridgingRelease(result) : nil;
}

static AXUIElementRef AXNode(id value) {
    return value && CFGetTypeID((__bridge CFTypeRef)value) == AXUIElementGetTypeID()
        ? (__bridge AXUIElementRef)value : NULL;
}

static BOOL AXInWindow(AXUIElementRef node, pid_t pid, CGWindowID wid) {
    pid_t owner = 0;
    CGWindowID actual = 0;
    AXError (*windowID)(AXUIElementRef, CGWindowID *) = dlsym(RTLD_DEFAULT, "_AXUIElementGetWindow");
    __attribute__((objc_precise_lifetime)) id window = AXRead(node, kAXWindowAttribute);
    AXUIElementRef ref = AXNode(window);
    return windowID && ref && AXUIElementGetPid(node, &owner) == kAXErrorSuccess && owner == pid &&
        windowID(ref, &actual) == kAXErrorSuccess && actual == wid;
}

static AXUIElementRef AXWindow(id windows, CGWindowID wid) {
    AXError (*windowID)(AXUIElementRef, CGWindowID *) = dlsym(RTLD_DEFAULT,"_AXUIElementGetWindow");
    if (windowID && [windows isKindOfClass:NSArray.class]) {
        for (id element in windows) {
            CGWindowID number = 0;
            AXUIElementRef node = AXNode(element);
            if (node && windowID(node,&number) == kAXErrorSuccess && number == wid) return node;
        }
    }
    return NULL;
}

static BOOL AXContains(AXUIElementRef node, CGPoint point) {
    __attribute__((objc_precise_lifetime)) id position = AXRead(node,kAXPositionAttribute);
    __attribute__((objc_precise_lifetime)) id size = AXRead(node,kAXSizeAttribute);
    CGPoint origin;
    CGSize extent;
    return position && size &&
        CFGetTypeID((__bridge CFTypeRef)position) == AXValueGetTypeID() &&
        CFGetTypeID((__bridge CFTypeRef)size) == AXValueGetTypeID() &&
        AXValueGetValue((__bridge AXValueRef)position,kAXValueTypeCGPoint,&origin) &&
        AXValueGetValue((__bridge AXValueRef)size,kAXValueTypeCGSize,&extent) &&
        CGRectContainsPoint((CGRect){origin,extent},point);
}

static id AXFixtureNode(AXUIElementRef window, BOOL canvas, CGPoint point) {
    if (!window) return nil;
    NSMutableArray *pending = [NSMutableArray arrayWithObject:(__bridge id)window];
    NSMutableSet *visited = [NSMutableSet set];
    id selection = nil;
    while (pending.count && visited.count < 256) {
        id item = pending.lastObject;
        [pending removeLastObject];
        if ([visited containsObject:item]) continue;
        [visited addObject:item];
        AXUIElementRef node = AXNode(item);
        if (!node) continue;
        id role = AXRead(node,kAXRoleAttribute);
        id title = AXRead(node,kAXTitleAttribute);
        id description = AXRead(node,kAXDescriptionAttribute);
        if (canvas ? ([role isEqual:@"AXImage"] || [role isEqual:@"AXCanvas"]) &&
                         ([title isEqual:@"Parachute fixture canvas"] || [description isEqual:@"Parachute fixture canvas"])
                   : [role isEqual:@"AXTextField"] &&
                         ([title isEqual:@"Fixture text"] || [description isEqual:@"Fixture text"])) {
            if (selection) return nil;
            selection = item;
        }
        id children = AXRead(node,kAXChildrenAttribute);
        if ([children isKindOfClass:NSArray.class]) [pending addObjectsFromArray:children];
    }
    return !pending.count && selection && AXContains(AXNode(selection),point) ? selection : nil;
}

static int RelayAX(pid_t pid, CGWindowID wid, pid_t front, NSString *title, CGRect box,
                   CGPoint local, NSString *op, NSString *argument) {
    if (!AXIsProcessTrusted()) return 7;
    AXUIElementRef app = AXUIElementCreateApplication(pid);
    AXUIElementSetMessagingTimeout(app, 0.25);
    CGPoint position = CGPointMake(box.origin.x + local.x, box.origin.y + local.y);
    BOOL fixtureCanvas = [op isEqual:@"relay-fixture-canvas"];
    BOOL fixtureValue = [op isEqual:@"relay-fixture-value"];
    __attribute__((objc_precise_lifetime)) id windows = nil;
    AXUIElementRef window = NULL;
    if (fixtureCanvas || fixtureValue || ![op isEqual:@"relay-click"]) {
        windows = AXRead(app,kAXWindowsAttribute);
        window = AXWindow(windows,wid);
    }
    int result = 7;
    if (fixtureCanvas) {
        __attribute__((objc_precise_lifetime)) id candidate = AXFixtureNode(window,YES,position);
        AXUIElementRef canvas = AXNode(candidate);
        if (canvas && AXInWindow(canvas,pid,wid)) result = 9;
    } else if ([op isEqual:@"relay-click"]) {
        AXUIElementRef hit = NULL;
        AXError hitStatus = AXUIElementCopyElementAtPosition(app, position.x, position.y, &hit);
        BOOL owned = hit && AXInWindow(hit, pid, wid);
        if (hitStatus == kAXErrorSuccess && owned &&
            [AXRead(hit, kAXRoleAttribute) isEqual:(__bridge NSString *)kAXButtonRole] &&
            [AXRead(hit, kAXTitleAttribute) isEqual:@"Fixture increment"] &&
            [AXRead(hit, kAXEnabledAttribute) isEqual:@YES]) {
            CFArrayRef names = NULL;
            AXUIElementCopyActionNames(hit, &names);
            BOOL pressable = [CFBridgingRelease(names) containsObject:(__bridge NSString *)kAXPressAction];
            if (pressable && Front() == front && CGRectEqualToRect(Target(pid,wid,title),box) && AXInWindow(hit,pid,wid)) {
                AXError status = AXUIElementPerformAction(hit, kAXPressAction);
                printf("{\"route\":\"AXPress\",\"axStatus\":%d}\n", status);
                result = status == kAXErrorSuccess ? 0 : 8;
            }
        }
        if (result == 7 && [argument isEqual:@"canvas"] &&
            (hitStatus == kAXErrorNoValue || (hitStatus == kAXErrorSuccess && owned &&
             [@[@"AXCanvas", @"AXGroup", @"AXWebArea", @"AXUnknown"] containsObject:AXRead(hit,kAXRoleAttribute) ?: @""]))) {
            result = 9;
        }
        if (hit) CFRelease(hit);
    } else {
        __attribute__((objc_precise_lifetime)) id candidate = nil;
        if (fixtureValue) {
            candidate = AXFixtureNode(window,NO,position);
        } else {
            if (window) candidate = AXRead(window,kAXFocusedUIElementAttribute);
            candidate = candidate ?: AXRead(app,kAXFocusedUIElementAttribute);
        }
        AXUIElementRef editor = AXNode(candidate);
        CFStringRef property = ([op isEqual:@"relay-value"] || fixtureValue) ? kAXValueAttribute : kAXSelectedTextAttribute;
        Boolean settable = false;
        if (editor && AXInWindow(editor,pid,wid) &&
            [@[@"AXTextField",@"AXTextArea"] containsObject:AXRead(editor,kAXRoleAttribute) ?: @""] &&
            ![AXRead(editor,kAXSubroleAttribute) isEqual:@"AXSecureTextField"] &&
            AXUIElementIsAttributeSettable(editor,property,&settable) == kAXErrorSuccess && settable &&
            Front() == front && CGRectEqualToRect(Target(pid,wid,title),box) && AXInWindow(editor,pid,wid)) {
            AXError status = AXUIElementSetAttributeValue(editor,property,(__bridge CFStringRef)argument);
            printf("{\"route\":\"%s\",\"axStatus\":%d,\"exactReadback\":%s}\n",
                   [(__bridge NSString *)property UTF8String],status,
                   [AXRead(editor,property) isEqual:argument] ? "true" : "false");
            result = status == kAXErrorSuccess ? 0 : 8;
        }
    }
    CFRelease(app);
    return result;
}

static int TitleDrag(int argc, const char **argv) {
    if (argc != 11 || !CGPreflightPostEventAccess()) return 2;
    int mode = atoi(argv[1]);
    pid_t pid = atoi(argv[3]);
    CGWindowID wid = atoi(argv[4]);
    if ((mode != 7 && mode != 8) || pid < 2 || Front() != pid ||
        CGEventSourceButtonState(kCGEventSourceStateHIDSystemState, kCGMouseButtonLeft)) return 2;
    CGPoint points[3];
    for (int i = 0; i < 6; i++) {
        char *end;
        double v = strtod(argv[5+i], &end);
        if (end == argv[5+i] || *end || !isfinite(v) || fabs(v) > 10000) return 2;
        if (i % 2) points[i/2].y = v;
        else points[i/2].x = v;
    }
    NSString *title = @"Parachute Takeover B";
    CGRect box = Target(pid, wid, title);
    CGPoint local = CGPointMake(points[0].x-box.origin.x, points[0].y-box.origin.y);
    if (CGRectIsNull(box) || local.x < 100 || local.x > box.size.width-80 ||
        local.y < 6 || local.y > 24 || !CGRectContainsPoint(CGDisplayBounds(CGMainDisplayID()), points[0])) return 3;
    void *sky = Sky();
    CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStatePrivate);
    ProcessSerialNumber psn = {0};
    if (!sky || !source || WindowPSN(sky, pid, wid, &psn)) {
        if (source) CFRelease(source);
        if (sky) dlclose(sky);
        return 5;
    }
    const NSInteger n = 12, releaseStep = n + 2;
    int64_t group = (int64_t)clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    int status = 3;
    CGPoint previous = points[0];
    for (NSInteger i = 0; i <= releaseStep; i++) {
        CGEventType type = i == 0 ? kCGEventLeftMouseDown : i < releaseStep ? kCGEventLeftMouseDragged : kCGEventLeftMouseUp;
        double f = (double)i/n;
        CGPoint p = i > n ? points[2] : CGPointMake(points[0].x+f*(points[1].x-points[0].x),
                                                   points[0].y+f*(points[1].y-points[0].y));
        CGRect current = Target(pid, wid, title);
        if (CGRectIsNull(current) || Front() != pid) break;
        CGPoint inWindow = CGPointMake(p.x-current.origin.x, p.y-current.origin.y);
        CGEventRef e = CGEventCreateMouseEvent(source, type, p, kCGMouseButtonLeft);
        if (!e) break;
        CGEventSetFlags(e, kCGEventFlagMaskCommand);
        CGEventSetIntegerValueField(e, kCGMouseEventClickState, 1);
        CGEventSetDoubleValueField(e, kCGMouseEventPressure, type == kCGEventLeftMouseUp ? 0 : 1);
        CGEventSetIntegerValueField(e, kCGMouseEventDeltaX, llround(p.x-previous.x));
        CGEventSetIntegerValueField(e, kCGMouseEventDeltaY, llround(p.y-previous.y));
        previous = p;
        CGPoint before = Pointer();
        uint64_t postedAt = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        Event(sky, e, pid, wid, mode, inWindow, i == 0 ? 2 : 3, 1, group, NO);
        CFRelease(e);
        usleep(i == n ? 200000 : 50000);
        CGPoint after = Pointer();
        printf("{\"kind\":\"title-event\",\"step\":%ld,\"type\":%u,\"point\":[%.1f,%.1f],"
               "\"frameBefore\":[%.1f,%.1f],\"cursorBefore\":[%.1f,%.1f],\"cursorAfter\":[%.1f,%.1f],\"postedNs\":%llu}\n",
               (long)i, type, p.x, p.y, current.origin.x, current.origin.y, before.x, before.y, after.x, after.y,
               (unsigned long long)postedAt);
        fflush(stdout);
        if (i == releaseStep) status = 0;
    }
    CFRelease(source);
    dlclose(sky);
    return status;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc > 2 && !strcmp(argv[2], "fixture-title-drag")) return TitleDrag(argc, argv);
        if ((argc != 6 && argc != 9 && argc != 10) || !CGPreflightPostEventAccess()) return 2;
        NSInteger mode = atoi(argv[1]);
        NSString *op = @(argv[2]);
        pid_t pid = atoi(argv[3]), front = atoi(argv[5]);
        CGWindowID wid = atoi(argv[4]);
        BOOL human = [op isEqual:@"human"];
        BOOL routeProbe=[op isEqual:@"route-probe"] && (argc==9 || argc==10) &&
            [@[@"Parachute Route B",@"Parachute IME B"] containsObject:@(argv[6])];
        BOOL sameMouse=[op hasPrefix:@"same-"] && argc==10 &&
            [@[@"Parachute Lab B",@"Parachute Route B",@"Parachute IME B"] containsObject:@(argv[6])];
        BOOL fixture = argc == 10 && [@"Parachute Takeover B" isEqual:@(argv[6])];
        BOOL experiment = mode == 7 && argc == 10 &&
            [@[@"Parachute Takeover B",@"Parachute Relay B",@"Parachute Relay B.txt",
               @"Parachute Command B"] containsObject:@(argv[6])] &&
            [@[@"probe-command-click",@"probe-command-double",@"probe-right"] containsObject:op];
        BOOL relay = mode == 7 && fixture && [op hasPrefix:@"relay-"];
        NSString *argument = argc == 10 ? @(argv[9]) : @"";
        NSString *focusVariant = mode == 7 && fixture && [op isEqual:@"same-focus-probe"] ? @(argv[9]) : @"";
        BOOL focusProbe = focusVariant.length > 0;
        BOOL commandDrag = [focusVariant isEqual:@"command-down-drag"];
        BOOL sameDrag = mode == 7 && fixture && [op isEqual:@"same-window-drag"];
        BOOL sameText = fixture && [op isEqual:@"same-window-unicode"] && (mode == 1 || mode == 2);
        BOOL sameScroll = mode == 7 && argc == 10 && [op isEqual:@"same-window-scroll"] &&
            [@[@"Parachute Takeover B", @"Parachute IME B", @"Parachute Relay B"] containsObject:@(argv[6])];
        BOOL sameClick = mode == 7 && argc == 9 && [@"Parachute Takeover B" isEqual:@(argv[6])] &&
            [op isEqual:@"same-window-click"];
        BOOL directDrag = fixture && mode == 8 &&
            [@[@"drag-record",@"drag-record-hid",@"drag-record-session",@"drag-record-tag"] containsObject:op];
        NSString *recordVariant = directDrag ? op : @"";
        BOOL compareDragFields = (fixture && [op isEqual:@"drag-fields"] && mode == 7) || directDrag || sameDrag || commandDrag;
        if (sameText) op = @"unicode";
        if (sameScroll) op = @"scroll";
        if (sameClick) op = @"click";
        if (focusProbe) op = @"click";
        if (compareDragFields) op = @"drag";
        if (mode < 0 || (mode > 7 && !directDrag) || pid < 2 || front < 2 ||
            (!experiment && !relay && (mode == 0 || routeProbe || sameMouse || sameText || sameClick || sameScroll || focusProbe || sameDrag ? pid != front : pid == front)) ||
            (human && mode != 0 && argc != 9)) return 2;
        if ([op isEqual:@"route-probe"] && (!routeProbe || mode>3)) return 2;
        NSString *variant = (sameMouse || (routeProbe && argc==10)) ? @(argv[9]) : @"";
        if (sameMouse) {
            if (mode<1 || mode>3 || ![@[@"plain",@"move",@"hover",@"tablet",@"hid-source",@"session-source",@"enter-tablet",@"wheel-phase"] containsObject:variant]) return 2;
            op=[op substringFromIndex:5];
            if (![@[@"click",@"drag",@"scroll",@"right"] containsObject:op]) return 2;
            if ([variant isEqual:@"wheel-phase"] && ![op isEqual:@"scroll"]) return 2;
        }
        if (routeProbe && variant.length && (mode!=3 || ![variant isEqual:@"window-focus"])) return 2;
        NSString *title = argc >= 9 ? @(argv[6]) : human ? @"Parachute Workspace Human Fixture" : @"Parachute Workspace Agent Fixture";
        CGRect box = Target(pid, wid, title);
        if (CGRectIsNull(box) || front != Front()) {
            printf("{\"targetMatched\":%s,\"front\":%d,\"expectedFront\":%d}\n",
                   CGRectIsNull(box) ? "false" : "true", Front(), front);
            return 3;
        }
        CGPoint pointer = Pointer();
        void *sky = mode >= 2 ? Sky() : NULL;
        if (mode >= 2 && !sky) return 5;
        CGWindowID focusWindow = wid;
        BOOL focusOnly = [focusVariant isEqual:@"record-only"];
        BOOL omitFocus = [focusVariant isEqual:@"no-record"] || [focusVariant isEqual:@"command-no-record"];
        BOOL commandClick = [focusVariant isEqual:@"command"] || [focusVariant isEqual:@"command-no-record"];
        BOOL commandHID = [focusVariant isEqual:@"command-down-hid"];
        BOOL commandSession = [focusVariant isEqual:@"command-down-session"];
        BOOL commandDown = commandDrag || commandHID || commandSession || [focusVariant isEqual:@"command-down"];
        BOOL commandChange = [focusVariant isEqual:@"command-change"];
        BOOL modifierProbe = commandDown || commandChange;
        if (focusProbe && !focusOnly && !omitFocus && !commandClick && !modifierProbe && ![focusVariant isEqual:@"record"]) {
            char tail;
            if (sscanf(argv[9],"alternate:%u%c",&focusWindow,&tail) != 1 || focusWindow == wid ||
                (CGRectIsNull(Target(pid,focusWindow,@"Parachute Takeover A")) &&
                 CGRectIsNull(Target(pid,focusWindow,@"Parachute Takeover B")))) return 2;
        }
        if ([op isEqual:@"key-order"] && mode==7) {
            uint32_t (*connection)(void)=dlsym(sky,"CGSMainConnectionID");
            int (*order)(uint32_t,uint32_t,int,uint32_t)=dlsym(sky,"SLSOrderWindow");
            if (!connection || !order) return 5;
            int focused=Focus(sky,pid,wid,YES);
            if (Front()!=front || !CGRectEqualToRect(Target(pid,wid,title),box)) return 3;
            int ordered=order(connection(),wid,1,0);
            printf("{\"focusStatus\":%d,\"orderStatus\":%d,\"front\":%d}\n",focused,ordered,Front());
            return focused || ordered;
        }
        CGPoint local = CGPointMake(90, [op isEqual:@"field"] ? 300 : 120);
        if (argc >= 9) local = CGPointMake(atof(argv[7]), atof(argv[8]));
        if (relay || experiment) {
            for (int index = 7; index <= 8; index++) {
                char *end;
                double value = strtod(argv[index], &end);
                if (end == argv[index] || *end || !isfinite(value)) return 2;
            }
            if (!CGRectContainsPoint((CGRect){CGPointZero,box.size},local)) return 3;
            if (relay && [@[@"relay-click",@"relay-value",@"relay-selected-text",@"relay-fixture-canvas",
                            @"relay-fixture-value"] containsObject:op]) {
                if ([op isEqual:@"relay-click"] ? ![@[@"ax",@"canvas"] containsObject:argument] :
                    [op isEqual:@"relay-fixture-canvas"] ? ![argument isEqual:@"approve"] : argument.length > 256)
                    return 2;
                int routed = RelayAX(pid,wid,front,title,box,local,op,argument);
                if (routed != 9) {
                    if (routed == 7) puts("{\"route\":\"refused\",\"reason\":\"no validated AX target\"}");
                    return routed;
                }
                op = @"click";
                commandDown = YES;
            } else if (relay) {
                if ([op isEqual:@"relay-drag"]) {
                    op = @"drag";
                    commandDown = YES;
                } else if ([op isEqual:@"relay-scroll"]) op = @"scroll";
                else return 2;
            } else {
                commandDown = ![op isEqual:@"probe-right"];
                op = [op isEqual:@"probe-command-double"] ? @"double" : commandDown ? @"click" : @"right";
            }
            modifierProbe = commandDown;
        }
        CGEventType mouse[] = {kCGEventMouseMoved, kCGEventLeftMouseDown, kCGEventLeftMouseUp,
            kCGEventLeftMouseDown, kCGEventLeftMouseUp};
        NSUInteger count = 0;
        double dx=135,dy=0;
        int scroll=-80;
        CGEventFlags flags = 0;
        CGKeyCode keys[48] = {0};
        NSString *unicode = nil;
        if (routeProbe) {
            keys[0]=kVK_ANSI_Q;
            count=1;
        } else if (human) {
            CGKeyCode alphabet[] = {18, 19, 20, 21, 23, 22};
            count = 48;
            for (NSUInteger i = 0; i < count; i++) keys[i] = alphabet[i % 6];
        } else if ([op isEqual:@"unicode"]) {
            unicode = argc==10 ? @(argv[9]) : @"日本語";
            if (!unicode.length || unicode.length>256) return 2;
            count = 1;
        } else if ([op isEqual:@"combo"] && argc==10) {
            if (!ParseCombo(@(argv[9]),keys,&flags)) return 2;
            count=1;
        } else if (commandDrag) {
            dx=100;
            dy=10;
            if (!CGRectContainsPoint((CGRect){CGPointZero,box.size},CGPointMake(local.x+dx,local.y+dy))) return 3;
        } else if ([op isEqual:@"drag"] && argc==10 && !sameMouse) {
            char tail;
            if (sscanf(argv[9],"%lf,%lf%c",&dx,&dy,&tail)!=2 || !isfinite(dx) || !isfinite(dy)) return 2;
            if (!CGRectContainsPoint((CGRect){CGPointZero,box.size},CGPointMake(local.x+dx,local.y+dy))) return 3;
        } else if ([op isEqual:@"scroll"] && argc==10 && !sameMouse) {
            char tail;
            if (sscanf(argv[9],"%d%c",&scroll,&tail)!=1 || scroll < -2000 || scroll > 2000 || !scroll) return 2;
        } else if ([op isEqual:@"ascii"] && argc == 10) {
            NSString *name = @(argv[9]);
            const char alphabet[] = "abcdefghijklmnopqrstuvwxyz0123456789";
            const CGKeyCode codes[] = {0,11,8,2,14,3,5,4,34,38,40,37,46,45,31,35,12,15,1,17,32,9,13,7,16,6,
                                       29,18,19,20,21,23,22,26,28,25};
            if (!name.length || name.length > sizeof(keys)/sizeof(keys[0])) return 2;
            for (NSUInteger i=0;i<name.length;i++) {
                unichar c=[name characterAtIndex:i];
                const char *position = c>0 && c<128 ? strchr(alphabet,(char)c) : NULL;
                if (!position) return 2;
                keys[count++]=codes[position-alphabet];
            }
        } else if ([op isEqual:@"text"]) {
            CGKeyCode letters[] = {0, 5, 14, 45, 17};
            memcpy(keys, letters, sizeof(letters));
            count = 5;
        } else if ([op isEqual:@"compose"]) {
            keys[0] = kVK_ANSI_K;
            keys[1] = kVK_ANSI_A;
            count = 2;
        } else if ([op isEqual:@"undo"] || [op isEqual:@"save"] || [op isEqual:@"new"] || [op isEqual:@"escape"] ||
                   [op isEqual:@"select"] || [op isEqual:@"return"] || [op isEqual:@"location"]) {
            keys[0] = [op isEqual:@"undo"] ? kVK_ANSI_Z : [op isEqual:@"save"] ? kVK_ANSI_S :
                      [op isEqual:@"new"] ? kVK_ANSI_N : [op isEqual:@"select"] ? kVK_ANSI_A :
                      [op isEqual:@"return"] ? kVK_Return :
                      [op isEqual:@"location"] ? kVK_ANSI_L : kVK_Escape;
            flags = [op isEqual:@"escape"] || [op isEqual:@"return"] ? 0 : kCGEventFlagMaskCommand;
            count = 1;
        }
        if (!count && ![@[@"click", @"field", @"double", @"right", @"drag", @"scroll"] containsObject:op]) return 2;
        CGEventSourceStateID sourceID = (commandHID || [variant isEqual:@"hid-source"] || [recordVariant isEqual:@"drag-record-hid"])
            ? kCGEventSourceStateHIDSystemState :
            (commandSession || [variant isEqual:@"session-source"] || [recordVariant isEqual:@"drag-record-session"])
            ? kCGEventSourceStateCombinedSessionState : kCGEventSourceStatePrivate;
        CGEventSourceRef source = CGEventSourceCreate(sourceID);
        if (!source) return 4;
        if ([recordVariant isEqual:@"drag-record-tag"]) CGEventSourceSetUserData(source, 0x50415241);
        if (directDrag) printf("{\"sourceStateID\":%d,\"sourceUserData\":%lld}\n",
                               sourceID, (long long)CGEventSourceGetUserData(source));
        int focusStatus = -999;
        if (routeProbe && variant.length) {
            focusStatus = Focus(sky,pid,wid,YES);
            usleep(50000);
        }
        BOOL left = [op isEqual:@"click"] || [op isEqual:@"drag"] || (argc >= 9 && [op isEqual:@"field"]);
        BOOL prime = (mode == 4 || mode == 6) && left;
        if (!omitFocus && (mode == 4 || mode == 5 || mode == 7) && (left || experiment || (argc >= 9 && count && !human))) {
            focusStatus = Focus(sky, pid, focusWindow, mode==7);
            if ((relay || experiment) && focusStatus) { CFRelease(source); dlclose(sky); return 5; }
            usleep(50000);
        }
        int64_t group = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) % 1000000000;
        CGPoint origin = CGPointMake(box.origin.x + local.x, box.origin.y + local.y);
        CGEventRef modifier = commandChange ? CGEventCreateKeyboardEvent(source,kVK_Command,true) : NULL;
        if (commandChange && !modifier) { CFRelease(source); dlclose(sky); return 4; }
        if (modifier) {
            CGEventSetType(modifier,kCGEventFlagsChanged);
            CGEventSetLocation(modifier,origin);
            CGEventSetFlags(modifier,kCGEventFlagMaskCommand);
            Event(sky,modifier,pid,wid,(int)mode,local,3,0,group,NO);
            usleep(50000);
        }
        if (modifierProbe) printf("{\"sourceStateID\":%d,\"appKitCommandBeforeDown\":%s,\"hidCommandBeforeDown\":%s,\"sessionCommandBeforeDown\":%s}\n",
            sourceID, (NSEvent.modifierFlags & NSEventModifierFlagCommand) ? "true" : "false",
            (CGEventSourceFlagsState(kCGEventSourceStateHIDSystemState) & kCGEventFlagMaskCommand) ? "true" : "false",
            (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskCommand) ? "true" : "false");
        BOOL phasedWheel = [variant isEqual:@"wheel-phase"];
        NSUInteger steps = count ? count * 2 : [op isEqual:@"double"] ? 5 : [op isEqual:@"drag"] ? 5 :
                           [op isEqual:@"scroll"] && !phasedWheel ? 2 : 3;
        int status = 0;
        for (NSUInteger i = 0; !focusOnly && i < steps; i++) {
            if ((compareDragFields || focusProbe || ((relay || experiment) && ![op isEqual:@"scroll"])) && !i) continue;
            if (sameMouse && i==0 && !phasedWheel && ![@[@"move",@"hover",@"enter-tablet"] containsObject:variant]) continue;
            if (Front() != front || !CGRectEqualToRect(Target(pid, wid, title), box)) { status = 3; break; }
            CGEventRef e;
            CGPoint p = local;
            if ([op isEqual:@"drag"] && i > 1) {
                p.x += (i-1)*dx/3;
                p.y += (i-1)*dy/3;
            }
            if (!count && !CGRectContainsPoint((CGRect){CGPointZero, box.size}, p)) { status = 3; break; }
            CGPoint global = CGPointMake(box.origin.x + p.x, box.origin.y + p.y);
            if (count) {
                e = CGEventCreateKeyboardEvent(source, keys[i / 2], !(i % 2));
                CGEventSetFlags(e, flags);
                if (routeProbe) CGEventSetIntegerValueField(e,kCGKeyboardEventKeyboardType,40);
                if (unicode) {
                    UniChar chars[1024];
                    [unicode getCharacters:chars range:NSMakeRange(0,unicode.length)];
                    CGEventKeyboardSetUnicodeString(e,unicode.length,chars);
                }
            } else if (phasedWheel || ([op isEqual:@"scroll"] && i == 1)) {
                e = CGEventCreateScrollWheelEvent(source, kCGScrollEventUnitPixel, 1, phasedWheel && i==2 ? 0 : scroll);
                CGEventSetLocation(e, global);
                if (phasedWheel) {
                    CGEventSetIntegerValueField(e,kCGScrollWheelEventIsContinuous,1);
                    CGEventSetIntegerValueField(e,kCGScrollWheelEventScrollPhase,1<<i);
                }
            } else {
                BOOL right = [op isEqual:@"right"];
                CGEventType type = mouse[i];
                if (right && i) type = i == 1 ? kCGEventRightMouseDown : kCGEventRightMouseUp;
                if ([op isEqual:@"drag"] && i > 1) type = i == 4 ? kCGEventLeftMouseUp : kCGEventLeftMouseDragged;
                e = CGEventCreateMouseEvent(source, type, global, right ? kCGMouseButtonRight : kCGMouseButtonLeft);
                CGEventSetIntegerValueField(e, kCGMouseEventClickState, [op isEqual:@"double"] && i >= 3 ? 2 : 1);
                if (commandClick) CGEventSetFlags(e, CGEventGetFlags(e) | kCGEventFlagMaskCommand);
                if (modifierProbe || experiment) CGEventSetFlags(e,
                    commandDown && (type == kCGEventLeftMouseDown) ? kCGEventFlagMaskCommand : 0);
            }
            if (!e) { status = 4; break; }
            if ([variant isEqual:@"tablet"] || ([variant isEqual:@"enter-tablet"] && i>0))
                CGEventSetIntegerValueField(e,kCGMouseEventSubtype,kCGEventMouseSubtypeTabletPoint);
            BOOL pointerEvent = !count;
            BOOL rawKey = [op isEqual:@"unicode"] || argc == 10 || routeProbe;
            Event(sky, e, pid, wid, (int)(pointerEvent || rawKey ? mode : MIN(mode, 2)), p,
                  i == 0 ? 2 : 3, [op isEqual:@"double"] && i >= 3 ? 2 : 1, group, compareDragFields);
            CFRelease(e);
            if ([variant isEqual:@"enter-tablet"] && !i) {
                NSEvent *enter=[NSEvent enterExitEventWithType:NSEventTypeMouseEntered
                    location:NSMakePoint(p.x,box.size.height-p.y) modifierFlags:0
                    timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:wid
                    context:nil eventNumber:(NSInteger)group trackingNumber:0 userData:NULL];
                if (enter.CGEvent) Event(sky,enter.CGEvent,pid,wid,(int)mode,p,2,0,group,NO);
                else fprintf(stderr,"MouseEntered not convertible to CGEvent\n");
                usleep(160000);
            }
            if (sameMouse && i==0 && [variant isEqual:@"hover"]) usleep(160000);
            if (prime && !i) {
                CGPoint off = CGPointMake(-1, -1);
                for (NSUInteger j = 0; j < 2 && Front() == front && CGRectEqualToRect(Target(pid, wid, title), box); j++) {
                    CGEventRef primer = CGEventCreateMouseEvent(source, j ? kCGEventLeftMouseUp : kCGEventLeftMouseDown,
                                                               off, kCGMouseButtonLeft);
                    if (!primer) break;
                    Event(sky, primer, pid, wid, (int)mode, off, j ? 2 : 1, 1, group, NO);
                    CFRelease(primer);
                    usleep(j ? 100000 : 1000);
                }
            }
            usleep(human && (i % 2) ? 63000 : 15000);
        }
        if (modifier) {
            CGEventSetFlags(modifier,0);
            CGEventSetTimestamp(modifier,clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
            Event(sky,modifier,pid,wid,(int)mode,local,3,0,group,NO);
            CFRelease(modifier);
        }
        CFRelease(source);
        if (sky) dlclose(sky);
        if (relay) printf("{\"route\":\"%s\"}\n",commandDown ? "command-down" : "scroll");
        printf("{\"status\":%d,\"focusStatus\":%d,\"front\":%d,\"pointerChanged\":%s}\n", status, focusStatus, Front(),
               CGPointEqualToPoint(pointer, Pointer()) ? "false" : "true");
        return status;
    }
}
