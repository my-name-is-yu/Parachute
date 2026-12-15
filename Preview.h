#import <AppKit/AppKit.h>
#include "CameraState.h"

@interface CameraView : NSView
@property(copy) NSString *sourceName;
@end

@interface Preview : NSObject
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone;
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other;
- (BOOL)testPair:(Preview *)other;
- (BOOL)streaming;
- (CameraState)state;
- (void)onChange:(void (^)(void))handler;
- (void)updateScreen:(NSScreen *)screen;
// Brings back the preview as it was when the app last quit.
- (void)restore;
- (BOOL)testModes;
+ (BOOL)testLayout;
- (void)close;
@end
