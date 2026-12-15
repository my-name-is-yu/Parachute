#import <AppKit/AppKit.h>
#import <ScreenCaptureKit/ScreenCaptureKit.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <signal.h>

static void Finish(NSString *message, int status) {
    fprintf(status ? stderr : stdout,"%s\n",message.UTF8String);
    exit(status);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc>=3 && !strcmp(argv[1],"launch")) {
            NSString *app=@(argv[2]);
            NSWorkspace *workspace=NSWorkspace.sharedWorkspace;
            NSURL *url=[app.pathExtension isEqual:@"app"] ? [NSURL fileURLWithPath:app.stringByStandardizingPath] :
                [workspace URLForApplicationWithBundleIdentifier:app];
            if (!url) Finish(@"Application bundle not found",2);
            NSString *identifier=[NSBundle bundleWithURL:url].bundleIdentifier;
            if (!identifier) return 2;
            NSArray *existing=[NSRunningApplication runningApplicationsWithBundleIdentifier:identifier];
            NSWorkspaceOpenConfiguration *config=[NSWorkspaceOpenConfiguration configuration];
            config.createsNewApplicationInstance=YES;
            config.activates=NO;
            NSMutableArray *args=[NSMutableArray new];
            for (int i=3;i<argc;i++) [args addObject:@(argv[i])];
            config.arguments=args;
            [workspace openApplicationAtURL:url configuration:config completionHandler:^(NSRunningApplication *running, NSError *error) {
                if (error || !running || [existing containsObject:running])
                    Finish(error.localizedDescription ?: @"Launch did not return a separate instance",3);
                Finish([NSString stringWithFormat:@"%d %.6f",running.processIdentifier,
                    running.launchDate.timeIntervalSinceReferenceDate],0);
            }];
        } else if (argc==4 && !strcmp(argv[1],"terminate")) {
            pid_t pid=atoi(argv[2]);
            if (pid<2) return 2;
            NSRunningApplication *app=[NSRunningApplication runningApplicationWithProcessIdentifier:pid];
            if (!app || app.terminated) return 0;
            if (!app.launchDate || fabs(app.launchDate.timeIntervalSinceReferenceDate-atof(argv[3]))>1e-6)
                return 3;
            return kill(pid,SIGTERM) && errno!=ESRCH;
        } else if (argc==4 && !strcmp(argv[1],"capture")) {
            if (!CGPreflightScreenCaptureAccess()) return 4;
            CGDirectDisplayID did=(uint32_t)strtoul(argv[2],NULL,10);
            if (!CGDisplayIsActive(did) || CGDisplayIsMain(did) || CGDisplayIsInMirrorSet(did)) return 3;
            NSURL *output=[NSURL fileURLWithPath:@(argv[3])];
            [SCShareableContent getShareableContentWithCompletionHandler:^(SCShareableContent *content, NSError *error) {
                SCDisplay *display=nil;
                for (SCDisplay *item in content.displays) if (item.displayID==did) display=item;
                if (!display) Finish(error.localizedDescription ?: @"Display not visible to ScreenCaptureKit",3);
                SCContentFilter *filter=[[SCContentFilter alloc] initWithDisplay:display excludingWindows:@[]];
                SCStreamConfiguration *config=[SCStreamConfiguration new];
                config.width=display.width;
                config.height=display.height;
                config.showsCursor=NO;
                [SCScreenshotManager captureImageWithFilter:filter configuration:config completionHandler:^(CGImageRef image, NSError *failure) {
                    if (!image) Finish(failure.localizedDescription ?: @"Empty image",3);
                    CGImageDestinationRef png=CGImageDestinationCreateWithURL((__bridge CFURLRef)output,
                        (__bridge CFStringRef)UTTypePNG.identifier,1,NULL);
                    if (!png) Finish(@"Could not write PNG",3);
                    CGImageDestinationAddImage(png,image,NULL);
                    BOOL ok=CGImageDestinationFinalize(png);
                    CFRelease(png);
                    Finish(ok ? @"captured" : @"Could not finalize PNG",ok ? 0 : 3);
                }];
            }];
        } else return 2;
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:8]];
        return 5;
    }
}
