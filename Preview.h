#import <AppKit/AppKit.h>
#include "CameraState.h"

// The camera-off screen on a virtual display and behind preview video.
@interface CameraView : NSView
// Short explanation shown under the title while the camera is off.
@property(nonatomic, copy) NSString *detail;
@property(nonatomic, copy) NSString *sourceName;
@property(nonatomic) CameraState state;
@end

@interface Preview : NSObject
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone;
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other;
- (void)stopBoth:(id)sender;
- (BOOL)testPair:(Preview *)other;
- (BOOL)streaming;
- (CameraState)state;
- (NSString *)failureReason;
- (void)onChange:(void (^)(void))handler;
- (void)updateScreen:(NSScreen *)screen;
- (BOOL)testModes;
- (void)close;
@end
