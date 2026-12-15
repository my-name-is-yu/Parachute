#import <AppKit/AppKit.h>

// A small panel, shown once on first launch, that explains the cursor guard and that
// a hidden preview keeps streaming, and asks for camera access.
@interface Intro : NSObject
// True until the intro has been shown once.
+ (BOOL)firstLaunch;
- (void)show:(id)sender;
- (void)showOnReopen;
- (BOOL)testLayout;
@end
