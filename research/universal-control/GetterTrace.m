#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_vm.h>
#import <objc/runtime.h>
#import <ptrauth.h>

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
