#import <AppKit/AppKit.h>

@interface Camera : NSObject
- (instancetype)initWithDisplay:(NSView *)display preview:(NSView *)preview menu:(NSMenu *)menu phone:(BOOL)phone;
@property(copy) void (^changed)(void);
@property(readonly) BOOL streaming;
- (void)setPreviewVisible:(BOOL)visible;
- (void)startOnlyDevice;
- (void)stop;
- (BOOL)testRendering;
@end
