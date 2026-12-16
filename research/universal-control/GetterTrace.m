#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <objc/runtime.h>
#import <ptrauth.h>
#import <unistd.h>

static BOOL readSelf(uintptr_t address, void *value, size_t length) {
    mach_vm_size_t read = 0;
    return address && mach_vm_read_overwrite(mach_task_self(), address, length,
                        (mach_vm_address_t)value, &read) == KERN_SUCCESS && read == length;
}

static void region(const char *name, uintptr_t pointer) {
    if (!pointer) return;
    mach_vm_address_t start = pointer;
    mach_vm_size_t size = 0;
    natural_t depth = 0;
    vm_region_submap_info_data_64_t info;
    do {
        mach_msg_type_number_t count = VM_REGION_SUBMAP_INFO_COUNT_64;
        if (mach_vm_region_recurse(mach_task_self(), &start, &size, &depth,
                                  (vm_region_recurse_info_t)&info, &count) != KERN_SUCCESS ||
            pointer < start || pointer - start >= size) return;
        if (info.is_submap) depth++;
    } while (info.is_submap);
    printf("%s pointer=%llx region=%llx size=%llx object=%llx offset=%llx share=%u prot=%d max=%d\n",
           name, (unsigned long long)pointer, (unsigned long long)start, (unsigned long long)size,
           (unsigned long long)info.object_id_full, (unsigned long long)(info.offset + pointer - start),
           info.share_mode, info.protection, info.max_protection);
}

static int scoreboard(const char *slot) {
    char *end = NULL;
    uintptr_t offset = strtoull(slot, &end, 16);
    if (!offset || *end) return 64;
    Dl_info image = {0};
    if (!dladdr(ptrauth_strip(dlsym(RTLD_DEFAULT, "SLSCurrentInputPointerPosition"),
                              ptrauth_key_function_pointer), &image)) return 1;
    int (*connection)(void) = dlsym(RTLD_DEFAULT, "SLSMainConnectionID");
    if (!connection) return 1;
    int cid = connection();
    NSPoint cursor = NSEvent.mouseLocation;
    NSUInteger buttons = NSEvent.pressedMouseButtons;
    uintptr_t board = 0, pointers[2] = {0}, buttonBytes = 0;
    if (!readSelf((uintptr_t)image.dli_fbase + offset, &board, sizeof(board)) ||
        !readSelf(board, pointers, sizeof(pointers)) ||
        !readSelf(pointers[1], &buttonBytes, sizeof(buttonBytes))) return 1;
    printf("pid=%d connection=%d cursor=(%.0f,%.0f) buttons=%lu\n",
           getpid(), cid, cursor.x, cursor.y, (unsigned long)buttons);
    region("scoreboard", board);
    region("pointer", pointers[0]);
    region("button", buttonBytes + 0x194);
    fflush(stdout);
    [NSThread sleepForTimeInterval:1];
    return 0;
}

static void dump(const char *name, const void *pointer, unsigned count) {
    uintptr_t address = (uintptr_t)ptrauth_strip(pointer, ptrauth_key_function_pointer);
    if (!address) return;
    Dl_info info = {0};
    dladdr((void *)address, &info);
    unsigned char bytes[512];
    mach_vm_size_t size = 0;
    if (mach_vm_read_overwrite(mach_task_self(), address, count,
                               (mach_vm_address_t)bytes, &size) != KERN_SUCCESS) return;
    printf("%s\t%llx\t%llx\t%s\t", name, (unsigned long long)address,
           (unsigned long long)(address - (uintptr_t)info.dli_fbase), info.dli_sname ?: (info.dli_fname ?: ""));
    for (mach_vm_size_t i = 0; i < size; i++) printf("%02x", bytes[i]);
    putchar('\n');
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        if (argc == 3 && !strcmp(argv[1], "--scoreboard")) return scoreboard(argv[2]);
        IMP mouseLocation = method_getImplementation(class_getClassMethod(NSEvent.class, @selector(mouseLocation)));
        dump("+[NSEvent mouseLocation]", mouseLocation, 256);
        dump("-[NSWindow mouseLocationOutsideOfEventStream]", method_getImplementation(class_getInstanceMethod(NSWindow.class, @selector(mouseLocationOutsideOfEventStream))), 448);
        dump("+[NSEvent pressedMouseButtons]", method_getImplementation(class_getClassMethod(NSEvent.class, @selector(pressedMouseButtons))), 448);
        Dl_info appKit = {0}, skyLight = {0};
        dladdr(ptrauth_strip(mouseLocation, ptrauth_key_function_pointer), &appKit);
        dladdr(ptrauth_strip(dlsym(RTLD_DEFAULT, "SLSGetCurrentCursorLocation"),
                             ptrauth_key_function_pointer), &skyLight);
        for (int i = 1; i < argc; i++) {
            const char *name = argv[i];
            if ((name[0] == 'A' || name[0] == 'S') && (name[1] == '+' || name[1] == '*')) {
                const Dl_info image = name[0] == 'A' ? appKit : skyLight;
                uintptr_t offset = strtoull(name + 2, NULL, 16);
                uintptr_t address = (uintptr_t)image.dli_fbase + offset;
                if (name[1] == '*') {
                    uintptr_t target = 0;
                    mach_vm_size_t count = 0;
                    if (mach_vm_read_overwrite(mach_task_self(), address, sizeof(target),
                                               (mach_vm_address_t)&target, &count) != KERN_SUCCESS) continue;
                    address = target;
                }
                dump(name, (void *)address, 512);
            } else {
                dump(name, dlsym(RTLD_DEFAULT, name), 512);
            }
        }
    }
}
