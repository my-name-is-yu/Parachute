#import <AppKit/AppKit.h>
#include "CameraState.h"

@interface CameraView : NSView
@property(copy) NSString *sourceName;
@end

@interface Preview : NSObject
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone;
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other;
- (void)stopBoth:(id)sender;
- (BOOL)testPair:(Preview *)other;
- (BOOL)streaming;
- (CameraState)state;
- (void)onChange:(void (^)(void))handler;
- (void)updateScreen:(NSScreen *)screen;
- (BOOL)testModes;
- (void)close;
@end
