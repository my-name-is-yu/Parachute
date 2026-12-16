#import "../../../VirtualWindows.h"

int main(int argc, const char **argv) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app finishLaunching];
        VirtualWindows *workspace __attribute__((objc_precise_lifetime)) =
            [[VirtualWindows alloc] initWithDisplayFactory:^NSObject *(CGDirectDisplayID *) {
            return nil;
        } cameraDisplays:@[]];
        NSMenu *menuBar = [NSMenu new];
        NSMenuItem *virtualWindows = [menuBar addItemWithTitle:@"Virtual Windows" action:NULL keyEquivalent:@""];
        virtualWindows.submenu = workspace.menu;
        app.mainMenu = menuBar;
        NSRect frame = NSScreen.screens.firstObject.visibleFrame;
        NSWindow *window __attribute__((objc_precise_lifetime)) = [[NSWindow alloc]
            initWithContentRect:NSMakeRect(NSMaxX(frame) - 430, NSMinY(frame) + 120, 355, 195)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Parachute Research Activation";
        window.releasedWhenClosed = NO;
        window.hidesOnDeactivate = NO;
        if (argc == 2 && [@(argv[1]) isEqualToString:@"floating"]) window.level = NSFloatingWindowLevel;
        [window orderFrontRegardless];
        [app run];
    }
    return 0;
}
