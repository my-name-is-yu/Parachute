#import <AppKit/AppKit.h>
#include "CameraState.h"

@interface CameraView : NSView
@property(copy) NSString *sourceName;
@end

@interface Preview : NSObject
- (instancetype)initWithDisplay:(CameraView *)display screen:(NSScreen *)screen menu:(NSMenu *)menu phone:(BOOL)phone;
- (void)addPairControls:(NSMenu *)menu other:(Preview *)other;
// Collapses both previews into one pile, for the menu's Collapse Previews item.
- (void)collapseBoth:(id)sender;
- (BOOL)testPair:(Preview *)other;
- (BOOL)streaming;
- (CameraState)state;
- (void)onChange:(void (^)(void))handler;
- (void)updateScreen:(NSScreen *)screen;
// Brings back the preview as it was when the app last quit.
- (void)restore;
- (BOOL)testModes;
- (BOOL)testDisplays;
// Parachute's own virtual displays, where a preview must never go.
+ (void)setPrivateDisplays:(NSArray<NSNumber *> *)displays;
+ (BOOL)testLayout;
- (void)close;
@end
