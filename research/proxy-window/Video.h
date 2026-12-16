#import <AppKit/AppKit.h>

@interface ProxyVideo : NSObject
@property(nonatomic) BOOL freshnessMetrics;
- (instancetype)initWithView:(NSView *)view window:(CGWindowID)wid owner:(pid_t)pid
                      report:(void (^)(NSString *, NSDictionary *))report;
- (void)start;
- (void)stop;
@end
