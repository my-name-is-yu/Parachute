#import <Foundation/Foundation.h>

@interface ChromeRelay : NSObject
- (instancetype)initWithTarget:(NSDictionary *(^)(void))target;
- (void)stop;
- (void)targetChanged;
@property(nonatomic, readonly) NSString *pairing;
@end
