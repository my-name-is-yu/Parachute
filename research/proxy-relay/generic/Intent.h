typedef NS_ENUM(NSUInteger, RelayIntentKind) {
    RelayPointerDown, RelayClick, RelayDrag, RelayScroll, RelayKeyDown, RelayKeyUp, RelayTextWrite,
    RelayPointerHover, RelayPointerMove
};

@interface RelayIntent : NSObject
@property(nonatomic) RelayIntentKind kind;
@property(nonatomic) NSPoint proxyPoint;
@property(nonatomic) NSPoint targetPoint;
@property(nonatomic, copy) NSArray<NSValue *> *dragPath;
@property(nonatomic) CGFloat scrollDelta;
@property(nonatomic) CGFloat scrollDeltaX;
@property(nonatomic) NSEventModifierFlags modifiers;
@property(nonatomic) unsigned short keyCode;
@property(nonatomic) NSInteger clickCount;
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *attribute;
@property(nonatomic, copy) NSString *elementIdentifier;
@property(nonatomic, strong) id value;
@property(nonatomic) int64_t sender;
@property(nonatomic) uint64_t timestamp;
@end

@protocol RelayExecutor <NSObject>
- (BOOL)executeIntent:(RelayIntent *)intent;
@end
