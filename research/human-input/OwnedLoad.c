#include <stdio.h>

__attribute__((constructor))
static void loaded(void) {
    puts("{\"kind\":\"owned-dylib-loaded\"}");
    fflush(stdout);
}
