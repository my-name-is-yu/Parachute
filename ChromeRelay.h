#import <Foundation/Foundation.h>

@interface ChromeRelay : NSObject
- (instancetype)initWithTargets:(NSArray<NSDictionary *> *(^)(void))targets;
- (void)stop;
- (void)removeTarget:(NSNumber *)window;
- (BOOL)transplant:(NSDictionary *)placement approveRecovery:(NSDictionary *(^)(void))approve
        completion:(void (^)(NSDictionary *result))completion;
@property(nonatomic, readonly) BOOL interruptedPlacement;
@property(nonatomic, readonly) NSString *pairing;
@end
