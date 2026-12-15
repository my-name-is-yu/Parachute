#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>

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

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 3 || !AXIsProcessTrusted()) return 2;
        NSString *mode = @(argv[1]), *target = @(argv[2]);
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
        if ([mode isEqual:@"find-origin"] && argc == 6) {
            for (id candidate in windows) if (Named(candidate, @(argv[3]))) window = candidate;
            BOOL found = Find(window, @(argv[4]), @(argv[5])) != nil;
            puts(found ? "found" : "not found");
            return found ? 0 : 4;
        }
        for (id candidate in windows) if (Named(candidate, @"Parachute AX Proxy")) window = candidate;
        if (!window || argc < 5) return 3;
        id node = Find(window, @(argv[3]), @(argv[4]));
        if (!node) { puts("not found"); return 4; }
        if ([mode isEqual:@"find"]) { puts("found"); return 0; }
        if ([mode isEqual:@"hit"] || [mode isEqual:@"hit-below"]) {
            CGPoint p;
            CGSize size;
            id position = Read(node, @"AXPosition"), dimensions = Read(node, @"AXSize");
            if (!position || !dimensions ||
                !AXValueGetValue((__bridge AXValueRef)position, kAXValueCGPointType, &p) ||
                !AXValueGetValue((__bridge AXValueRef)dimensions, kAXValueCGSizeType, &size)) return 5;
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
