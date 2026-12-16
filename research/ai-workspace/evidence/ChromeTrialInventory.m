#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <ScriptingBridge/ScriptingBridge.h>

static NSString *Title(NSString *title) {
    NSString *suffix = @" - Google Chrome";
    return [title hasSuffix:suffix] ? [title substringToIndex:title.length - suffix.length] : title;
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc != 2 || !CGPreflightScreenCaptureAccess()) return 2;
        pid_t pid = atoi(argv[1]);
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:pid];
        if (![app.bundleIdentifier isEqual:@"com.google.Chrome"]) return 2;
        NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithProcessIdentifier:pid];
        if (AEDeterminePermissionToAutomateTarget(target.aeDesc, kAECoreSuite, kAEGetData, false)) return 3;
        SBApplication *chrome = [SBApplication applicationWithProcessIdentifier:pid];
        chrome.timeout = 120;
        chrome.sendMode = kAEWaitReply | kAENeverInteract | kAEDontReconnect;
        @try {
            NSArray *native = CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
            NSMutableArray *rows = [NSMutableArray array];
            for (id window in [chrome valueForKey:@"windows"]) {
                id tab = [window valueForKey:@"activeTab"];
                NSString *title = Title([tab valueForKey:@"title"]);
                NSString *url = [tab valueForKey:@"URL"];
                NSNumber *chromeID = [window valueForKey:@"id"];
                if (!title.length || !url.length || ![chromeID isKindOfClass:NSNumber.class]) continue;
                NSMutableArray *matches = [NSMutableArray array];
                for (NSDictionary *entry in native) {
                    if ([entry[(id)kCGWindowOwnerPID] isEqual:@(pid)] &&
                        [entry[(id)kCGWindowLayer] isEqual:@0] &&
                        [Title(entry[(id)kCGWindowName]) isEqual:title])
                        [matches addObject:entry[(id)kCGWindowNumber]];
                }
                if (matches.count == 1)
                    [rows addObject:@{@"chrome_id":chromeID, @"windowserver_id":matches[0],
                                      @"title":title, @"url":url}];
            }
            NSData *output = [NSJSONSerialization dataWithJSONObject:rows options:0 error:nil];
            if (!output) return 4;
            fwrite(output.bytes, 1, output.length, stdout);
        } @catch (NSException *exception) {
            return 4;
        }
    }
    return 0;
}
