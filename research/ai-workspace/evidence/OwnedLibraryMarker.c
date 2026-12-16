#include <stdio.h>

__attribute__((constructor))
static void mark_load(void) {
    fputs("owned library loaded\n", stderr);
}
