#import <AppKit/AppKit.h>

// Previews and toasts are only for the person at the Mac, so they are left out
// of screen sharing and screenshots unless that is turned off from the menu.
// The virtual displays are what gets shared and are not affected.
static NSString *const HideFromCaptureKey = @"Preview.hideFromScreenSharing";

inline BOOL hideFromCapture() {
    id value = [NSUserDefaults.standardUserDefaults objectForKey:HideFromCaptureKey];
    return value ? [value boolValue] : YES;
}
inline NSWindowSharingType sharingType(BOOL hidden) {
    return hidden ? NSWindowSharingNone : NSWindowSharingReadOnly;
}
inline NSWindowSharingType localSharingType() { return sharingType(hideFromCapture()); }
