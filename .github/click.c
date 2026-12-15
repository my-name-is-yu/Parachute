// Right-clicks the center of Parachute's floating preview and prints its bounds.
#include <ApplicationServices/ApplicationServices.h>
#include <stdio.h>
#include <unistd.h>
int main(int argc, char **argv) {
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly, kCGNullWindowID);
    CGRect best = CGRectNull;
    for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
        CFDictionaryRef w = CFArrayGetValueAtIndex(list, i);
        CFStringRef owner = CFDictionaryGetValue(w, kCGWindowOwnerName);
        int layer = 0; CFNumberGetValue(CFDictionaryGetValue(w, kCGWindowLayer), kCFNumberIntType, &layer);
        CGRect r; CGRectMakeWithDictionaryRepresentation(CFDictionaryGetValue(w, kCGWindowBounds), &r);
        char name[256] = ""; if (owner) CFStringGetCString(owner, name, sizeof name, kCFStringEncodingUTF8);
        fprintf(stderr, "%s layer %d %.0f %.0f %.0f %.0f\n", name, layer, r.origin.x, r.origin.y, r.size.width, r.size.height);
        if (owner && CFStringCompare(owner, CFSTR("Parachute"), 0) == 0 && layer == 3 && r.size.width < 700) best = r;
    }
    if (CGRectIsNull(best)) return 1;
    CGPoint p = CGPointMake(CGRectGetMidX(best), CGRectGetMidY(best));
    CGEventRef move = CGEventCreateMouseEvent(NULL, kCGEventMouseMoved, p, kCGMouseButtonLeft);
    CGEventPost(kCGHIDEventTap, move); usleep(600000);
    if (argc < 2) {
        CGEventRef down = CGEventCreateMouseEvent(NULL, kCGEventRightMouseDown, p, kCGMouseButtonRight);
        CGEventRef up = CGEventCreateMouseEvent(NULL, kCGEventRightMouseUp, p, kCGMouseButtonRight);
        CGEventPost(kCGHIDEventTap, down); usleep(80000); CGEventPost(kCGHIDEventTap, up);
    }
    printf("%.0f %.0f %.0f %.0f\n", best.origin.x, best.origin.y, best.size.width, best.size.height);
    return 0;
}
