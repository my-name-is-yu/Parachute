#import <AppKit/AppKit.h>

@interface ParachuteDock : NSView
- (void)installInMenu:(NSMenu *)menu;
- (void)showCount:(int)count;
- (void)stop;
@end
