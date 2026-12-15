#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

@interface VirtualWindows : NSObject <NSMenuDelegate>
- (instancetype)initWithDisplayFactory:(NSObject *(^)(CGDirectDisplayID *))factory
                          cameraDisplays:(NSArray<NSNumber *> *)cameraDisplays;
@property(nonatomic, readonly) NSMenu *menu;
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (BOOL)restoreAll;
@end
