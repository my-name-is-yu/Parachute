#import "../../../VirtualWindows.h"

int main() {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyRegular];
        [app finishLaunching];
        VirtualWindows *workspace = [[VirtualWindows alloc] initWithDisplayFactory:^NSObject *(CGDirectDisplayID *) {
            return nil;
        } cameraDisplays:@[]];
        NSMenu *menuBar = [NSMenu new];
        NSMenuItem *virtualWindows = [menuBar addItemWithTitle:@"Virtual Windows" action:NULL keyEquivalent:@""];
        virtualWindows.submenu = workspace.menu;
        app.mainMenu = menuBar;
        NSRect frame = NSScreen.screens.firstObject.visibleFrame;
        NSWindow *window = [[NSWindow alloc]
            initWithContentRect:NSMakeRect(NSMaxX(frame) - 430, NSMinY(frame) + 120, 355, 195)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
            backing:NSBackingStoreBuffered defer:NO];
        window.title = @"Parachute Research Activation";
        window.releasedWhenClosed = NO;
        [window orderFrontRegardless];
        [app run];
    }
    return 0;
}
