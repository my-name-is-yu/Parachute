#import <AppKit/AppKit.h>

@protocol WorkspaceProxy <NSObject>
- (void)close;
@end

int RunWorkspace(id<WorkspaceProxy> (^openProxy)(CGWindowID, NSScreen *, BOOL));
void WorkspaceRecord(NSDictionary *row);
BOOL WorkspaceIsRunning(void);
