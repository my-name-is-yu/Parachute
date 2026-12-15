#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <dlfcn.h>

static id Read(id element, NSString *name) {
    CFTypeRef result = NULL;
    if (!element || AXUIElementCopyAttributeValue((__bridge AXUIElementRef)element, (__bridge CFStringRef)name, &result)) return nil;
    return CFBridgingRelease(result);
}

static BOOL Named(id element, NSString *name) {
    return [Read(element, @"AXTitle") isEqual:name] || [Read(element, @"AXDescription") isEqual:name];
}

static id Find(id element, NSString *role, NSString *name) {
    NSMutableArray *pending = element ? [NSMutableArray arrayWithObject:element] : [NSMutableArray array];
    for (NSUInteger n = 0; pending.count && n < 1024; n++) {
        id item = pending.lastObject;
        [pending removeLastObject];
        if ([Read(item, @"AXRole") isEqual:role] && (!name.length || Named(item, name))) return item;
        NSArray *children = Read(item, @"AXChildren");
        for (id child in children.reverseObjectEnumerator) [pending addObject:child];
    }
    return nil;
}

static AXError Write(id node, NSString *name, id value) {
    AXError status = AXUIElementSetAttributeValue((__bridge AXUIElementRef)node, (__bridge CFStringRef)name, (__bridge CFTypeRef)value);
    printf("%s status=%d\n", name.UTF8String, status);
    return status;
}

static id Parameter(id node, NSString *name, id value) {
    CFTypeRef output = NULL;
    AXError status = AXUIElementCopyParameterizedAttributeValue((__bridge AXUIElementRef)node,
        (__bridge CFStringRef)name, (__bridge CFTypeRef)value, &output);
    printf("%s status=%d\n", name.UTF8String, status);
    return CFBridgingRelease(output);
}

static int TextProbe(id node, NSString *method, pid_t front) {
    if (!node || front != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) return 4;
    if ([method hasPrefix:@"focus-"]) {
        if (Write(node, @"AXFocused", @YES) != kAXErrorSuccess ||
            front != NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier) return 5;
        method = [method substringFromIndex:6];
    }
    if ([method isEqual:@"value"]) return !!Write(node, @"AXValue", @"172");
    if ([method isEqual:@"selected"]) {
        CFRange zero = CFRangeMake(0, 0);
        id range = CFBridgingRelease(AXValueCreate(kAXValueCFRangeType, &zero));
        return !!(Write(node, @"AXSelectedTextRange", range) || Write(node, @"AXSelectedText", @"172"));
    }
    if ([method isEqual:@"insert"]) {
        CFArrayRef actions = NULL;
        AXUIElementCopyActionNames((__bridge AXUIElementRef)node, &actions);
        NSArray *names = CFBridgingRelease(actions);
        printf("AXInsertText action advertised=%d\n", [names containsObject:@"AXInsertText"]);
        return !!Write(node, @"AXInsertText", @"172");
    }
    if ([method isEqual:@"webkit"]) {
        NSString *operation = @"AXTextOperation";
        CFArrayRef parameters = NULL;
        AXUIElementCopyParameterizedAttributeNames((__bridge AXUIElementRef)node, &parameters);
        NSArray *names = CFBridgingRelease(parameters);
        id range = [names containsObject:@"AXTextMarkerRangeForUIElement"] ? Parameter(node, @"AXTextMarkerRangeForUIElement", node) : nil;
        printf("WebKit operation advertised=%d markerRange=%d\n", [names containsObject:operation], !!range);
        if (![names containsObject:operation]) return 6;
        if (!range) return 7;
        return !Parameter(node, operation, @{@"AXTextOperationMarkerRanges": @[range],
                                             @"AXTextOperationType": @"TextOperationReplace",
                                             @"AXTextOperationReplacementString": @"172"});
    }
    return 2;
}

static int SpaceProbe(CGWindowID wid) {
    void *sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY | RTLD_LOCAL);
    if (!sky) return 3;
    int (*connection)(void) = dlsym(sky, "CGSMainConnectionID");
    CFArrayRef (*spaces)(int, uint32_t, CFArrayRef) = dlsym(sky, "SLSCopySpacesForWindows");
    if (!connection || !spaces) { dlclose(sky); return 3; }
    NSArray *assigned = CFBridgingRelease(spaces(connection(), 7, (__bridge CFArrayRef)@[@(wid)]));
    NSArray *onScreen = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID));
    BOOL visible = NO;
    for (NSDictionary *row in onScreen)
        if ([row[(__bridge NSString *)kCGWindowNumber] isEqual:@(wid)]) { visible = YES; break; }
    NSData *result = [NSJSONSerialization dataWithJSONObject:@{@"spaces": assigned ?: @[], @"onScreen": @(visible)} options:0 error:NULL];
    dlclose(sky);
    printf("%s\n", [[NSString alloc] initWithData:result encoding:NSUTF8StringEncoding].UTF8String);
    return assigned.count ? 0 : 4;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 3 || !AXIsProcessTrusted()) return 2;
        NSString *mode = @(argv[1]), *target = @(argv[2]);
        if ([mode isEqual:@"space-state"] && argc == 3)
            return SpaceProbe((CGWindowID)strtoul(argv[2], NULL, 10));
        if ([mode isEqual:@"wid"]) {
            if (argc != 4) return 2;
            NSString *title = @(argv[3]);
            NSArray *rows = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
            NSMutableArray *matches = [NSMutableArray array];
            for (NSDictionary *row in rows) {
                if (![row[(__bridge NSString *)kCGWindowOwnerPID] isEqual:@(target.intValue)] ||
                    ![row[(__bridge NSString *)kCGWindowLayer] isEqual:@0]) continue;
                NSString *name = row[(__bridge NSString *)kCGWindowName];
                if ([name isEqual:title] || [name hasPrefix:[title stringByAppendingString:@" - "]])
                    [matches addObject:row[(__bridge NSString *)kCGWindowNumber]];
            }
            if (matches.count != 1) return 3;
            printf("%u\n", [matches.firstObject unsignedIntValue]);
            return 0;
        }
        id app = CFBridgingRelease(AXUIElementCreateApplication(target.intValue));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, 1);
        if ([mode isEqual:@"enable"]) {
            AXError status = AXUIElementSetAttributeValue((__bridge AXUIElementRef)app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue);
            printf("enable status=%d\n", status);
            return 0;
        }
        if ([mode isEqual:@"raise"] && argc == 4) {
            for (id window in Read(app, @"AXWindows")) {
                if (Named(window, @(argv[3])))
                    return !!AXUIElementPerformAction((__bridge AXUIElementRef)window, CFSTR("AXRaise"));
            }
            return 3;
        }
        if ([mode isEqual:@"native-save"] && argc == 4) {
            id window = Read(app, @"AXFocusedWindow");
            if (!Named(window, @(argv[3]))) return 3;
            id menu = Find(Read(app, @"AXMenuBar"), @"AXMenuItem", @"Save");
            if (!menu) return 4;
            AXError status = AXUIElementPerformAction((__bridge AXUIElementRef)menu, CFSTR("AXPress"));
            printf("save status=%d\n", status);
            return !!status;
        }
        NSArray *windows = Read(app, @"AXWindows");
        id window = nil;
        if ([mode isEqual:@"video-place"] && argc >= 4 &&
            [[NSRunningApplication runningApplicationWithProcessIdentifier:target.intValue].bundleIdentifier isEqual:@"com.google.Chrome"]) {
            NSString *placement = @(argv[3]);
            BOOL fullscreen = [placement isEqual:@"enter-space"] || [placement isEqual:@"exit-space"];
            NSString *fixture = fullscreen ? @"Parachute Takeover A" : @"Parachute Takeover B";
            for (id item in windows) {
                NSString *title = Read(item, @"AXTitle");
                if (![title isEqual:fixture] && ![title hasPrefix:[fixture stringByAppendingString:@" - "]]) continue;
                if (window) return 3;
                window = item;
            }
            if (!window) return 3;
            if (fullscreen && argc == 4) return !!Write(window, @"AXFullScreen", @([placement isEqual:@"enter-space"]));
            if ([placement isEqual:@"front"] && argc == 4)
                return !!AXUIElementPerformAction((__bridge AXUIElementRef)window, CFSTR("AXRaise"));
            if ([placement isEqual:@"minimize"] && argc == 4) return !!Write(window, @"AXMinimized", @YES);
            if ([placement isEqual:@"display"] && argc == 5) {
                CGDirectDisplayID did = (CGDirectDisplayID)strtoul(argv[4], NULL, 10);
                if (!CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did)) return 4;
                CGRect bounds = CGDisplayBounds(did);
                CGPoint position = CGPointMake(CGRectGetMinX(bounds) + 20, CGRectGetMinY(bounds) + 60);
                return !!Write(window, @"AXPosition", CFBridgingRelease(AXValueCreate(kAXValueCGPointType, &position)));
            }
            return 2;
        }
        if ([mode isEqual:@"find-origin"] && argc == 6) {
            for (id candidate in windows) if (Named(candidate, @(argv[3]))) window = candidate;
            BOOL found = Find(window, @(argv[4]), @(argv[5])) != nil;
            puts(found ? "found" : "not found");
            return found ? 0 : 4;
        }
        if ([mode isEqual:@"safari-text"] && argc == 5 && target.intValue != atoi(argv[4]) &&
            [[NSRunningApplication runningApplicationWithProcessIdentifier:target.intValue].bundleIdentifier isEqual:@"com.apple.Safari"]) {
            for (id candidate in windows) if (Named(candidate, @"Parachute Takeover B")) window = candidate;
            return TextProbe(Find(window, @"AXTextField", @"Shipment weight"), @(argv[3]), atoi(argv[4]));
        }
        NSString *title = [mode isEqual:@"origin-point"] ? @"Parachute Takeover B" : @"Parachute AX Proxy";
        for (id candidate in windows) {
            NSString *actual = Read(candidate, @"AXTitle");
            if (Named(candidate, title) || ([mode isEqual:@"origin-point"] &&
                [actual hasPrefix:[title stringByAppendingString:@" - "]])) {
                if (window) return 3;
                window = candidate;
            }
        }
        if (!window || argc < 5) return 3;
        id node = Find(window, @(argv[3]), @(argv[4]));
        if (!node) { puts("not found"); return 4; }
        if ([mode isEqual:@"find"]) { puts("found"); return 0; }
        if ([mode isEqual:@"hit"] || [mode isEqual:@"hit-below"] || [mode isEqual:@"point"] || [mode isEqual:@"origin-point"]) {
            CGPoint p;
            CGSize size;
            id position = Read(node, @"AXPosition"), dimensions = Read(node, @"AXSize");
            if (!position || !dimensions ||
                !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &p) ||
                !AXValueGetValue((__bridge AXValueRef)dimensions, kAXValueCGSizeType, &size)) return 5;
            if ([mode hasSuffix:@"point"]) { printf("%g %g\n", p.x + size.width / 2, p.y + size.height / 2); return 0; }
            AXUIElementRef hit = NULL;
            AXError status = AXUIElementCopyElementAtPosition((__bridge AXUIElementRef)app,
                p.x + size.width / 2, p.y + ([mode isEqual:@"hit"] ? size.height / 2 : size.height + 4), &hit);
            BOOL matched = hit && CFEqual(hit, (__bridge AXUIElementRef)node);
            if (hit) CFRelease(hit);
            printf("hit status=%d matched=%d\n", status, matched);
            if (!matched) return 6;
        }
        AXError status;
        if ([mode isEqual:@"set"] && argc == 6) {
            status = AXUIElementSetAttributeValue((__bridge AXUIElementRef)node, CFSTR("AXValue"), (__bridge CFStringRef)@(argv[5]));
        } else if ([mode isEqual:@"press"] || [mode isEqual:@"hit"]) {
            status = AXUIElementPerformAction((__bridge AXUIElementRef)node, CFSTR("AXPress"));
        } else return 2;
        printf("client status=%d\n", status);
        return !!status;
    }
}
