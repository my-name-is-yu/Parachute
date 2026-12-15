#import <AppKit/AppKit.h>

// A short note that appears near a point on screen and fades out on its own.
// Hovering keeps it open. It never takes keyboard focus.
@interface Toast : NSObject
// Shows one line of text, and a button when buttonTitle is not nil. Replaces any
// toast that is already open. Pass a point in screen coordinates.
+ (Toast *)showText:(NSString *)text button:(NSString *)buttonTitle action:(void (^)(void))action
                near:(NSPoint)point duration:(NSTimeInterval)duration;
+ (Toast *)current;
- (void)close;
@property(readonly) NSPanel *panel;
@property(readonly) NSButton *button;
@end
