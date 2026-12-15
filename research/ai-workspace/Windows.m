#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <Carbon/Carbon.h>
#import <dlfcn.h>

static id Read(id node, CFStringRef key) {
    CFTypeRef result = NULL;
    if (node) AXUIElementCopyAttributeValue((__bridge AXUIElementRef)node, key, &result);
    return CFBridgingRelease(result);
}

static void Print(id value) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:0 error:NULL];
    fwrite(data.bytes, 1, data.length, stdout);
    puts("");
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc < 3 || !AXIsProcessTrusted()) return 2;
        pid_t pid = atoi(argv[2]);
        if (pid < 2) return 2;
        NSString *op = @(argv[1]);
        id app = CFBridgingRelease(AXUIElementCreateApplication(pid));
        AXUIElementSetMessagingTimeout((__bridge AXUIElementRef)app, .25);
        NSArray *ax = Read(app, kAXWindowsAttribute);
        NSArray *cg = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
        if ([op isEqual:@"state"]) {
            NSMutableArray *rows = [NSMutableArray new];
            for (NSDictionary *r in cg)
                if ([r[(id)kCGWindowOwnerPID] isEqual:@(pid)] && [r[(id)kCGWindowLayer] isEqual:@0])
                    [rows addObject:@{@"pid": @(pid), @"wid": r[(id)kCGWindowNumber],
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
        if ([op isEqual:@"text-state"]) {
            NSMutableArray *pending = [NSMutableArray arrayWithObject:match];
            for (int i = 0; pending.count && i < 200; i++) {
                id item = pending.lastObject;
                [pending removeLastObject];
                if ([Read(item,kAXRoleAttribute) isEqual:@"AXTextArea"]) {
                    NSString *s = Read(item,kAXValueAttribute);
                    NSString *selection = Read(item,kAXSelectedTextAttribute);
                    id rect = Read(item,kAXPositionAttribute);
                    CGPoint p = CGPointZero;
                    if (rect) AXValueGetValue((__bridge AXValueRef)rect,kAXValueCGPointType,&p);
                    Print(@{@"length": @(s.length), @"hasAgent": @([s containsString:@"agent"]),
                            @"selected": @(selection.length), @"xy": @[@(p.x),@(p.y)]});
                    return 0;
                }
                NSArray *c = Read(item,kAXChildrenAttribute);
                if (c) [pending addObjectsFromArray:c];
            }
        }
        return 2;
    }
}
