#import <Foundation/Foundation.h>

@interface ChromeRelay : NSObject
- (instancetype)initWithTargets:(NSArray<NSDictionary *> *(^)(void))targets;
- (void)stop;
- (void)removeTarget:(NSNumber *)window;
@property(nonatomic, readonly) NSString *pairing;
@end
