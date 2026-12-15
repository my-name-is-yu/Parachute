#import <AppKit/AppKit.h>
#include "CameraState.h"

@interface Camera : NSObject
- (instancetype)initWithDisplay:(NSView *)display menu:(NSMenu *)menu phone:(BOOL)phone;
@property(copy) void (^changed)(void);
@property(readonly) BOOL streaming;
@property(readonly) CameraState state;
// Why the camera last stopped on its own; nil after a manual stop or a new start.
@property(readonly, copy) NSString *failureReason;
@property(readonly) BOOL available;
- (void)showPreviewIn:(NSView *)view;
- (void)startPreferredDevice;
- (void)stop;
- (BOOL)testRenderingIn:(NSView *)host;
@end
