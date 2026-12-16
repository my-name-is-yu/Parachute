#import <AppKit/AppKit.h>

id CreateWorkspaceDisplay(void);
id CreateSizedWorkspaceDisplay(unsigned width, unsigned height);
CGDirectDisplayID WorkspaceDisplayID(id display);
NSScreen *WorkspaceScreen(CGDirectDisplayID display);
