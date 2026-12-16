#include <CoreGraphics/CoreGraphics.h>
#include <dlfcn.h>
#include <pthread.h>
#include <string.h>

extern "C" bool SLEventSourceButtonState(CGEventSourceStateID, CGMouseButton);

static bool (*readLogicalButton)() = nullptr;

extern "C" void SetDragButtonReader(bool (*reader)()) {
    readLogicalButton = reader;
}

static bool DragButtonState(CGEventSourceStateID state, CGMouseButton button) {
    if (pthread_main_np() && readLogicalButton && button == kCGMouseButtonLeft) {
        Dl_info info = {};
        if (dladdr(__builtin_return_address(0), &info) &&
            !strcmp(strrchr(info.dli_fname,'/') ?: info.dli_fname,"/HIServices"))
            return readLogicalButton();
    }
    return SLEventSourceButtonState(state,button);
}

__attribute__((used, section("__DATA,__interpose")))
static const struct {
    decltype(&SLEventSourceButtonState) replacement, original;
} dragInterpose = {DragButtonState,SLEventSourceButtonState};
