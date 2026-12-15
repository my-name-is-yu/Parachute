#import <AppKit/AppKit.h>

@interface ProxyVideo : NSObject
- (instancetype)initWithView:(NSView *)view window:(CGWindowID)wid owner:(pid_t)pid
                      report:(void (^)(NSString *, NSDictionary *))report;
- (void)start;
- (void)stop;
@end
