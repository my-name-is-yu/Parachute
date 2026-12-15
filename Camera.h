#import <AppKit/AppKit.h>

@interface Camera : NSObject
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone;
@property(copy) void (^changed)(void);
@property(readonly) BOOL streaming;
- (void)showPreviewIn:(NSView *)view;
- (void)startOnlyDevice;
- (void)stop;
- (BOOL)testRenderingIn:(NSView *)host;
@end
