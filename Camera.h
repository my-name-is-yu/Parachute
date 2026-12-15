#import <AppKit/AppKit.h>

typedef NS_ENUM(NSInteger, CameraState) { CameraOff, CameraStarting, CameraLive, CameraDisconnected };

@interface Camera : NSObject
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone;
@property(copy) void (^changed)(void);
@property(readonly) BOOL streaming;
@property(readonly) CameraState state;
- (void)showPreviewIn:(NSView *)view;
- (void)startOnlyDevice;
- (void)stop;
- (BOOL)testRenderingIn:(NSView *)host;
@end
