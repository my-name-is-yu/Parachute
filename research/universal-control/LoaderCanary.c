#include <unistd.h>

#ifdef LOAD_CONTROL
int main(void) {
    return 0;
}
#else
__attribute__((constructor))
static void loaded(void) {
    const char marker[] = "Parachute experimental loader marker\n";
    (void)write(STDERR_FILENO, marker, sizeof(marker) - 1);
}
#endif
