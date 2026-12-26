// Inserted into every process a watched command starts (its compilers too),
// so it links nothing but the system library: only in an app, one that has
// AppKit, it loads the helper itself.
#include <dlfcn.h>
#include <stdlib.h>

__attribute__((constructor)) static void load(void) {
    const char *helper = getenv("PEEK_HELPER");
    if (!helper) return;
    void *(*class_named)(const char *) = dlsym(RTLD_DEFAULT, "objc_getClass");
    if (class_named && class_named("NSApplication")) dlopen(helper, RTLD_NOW | RTLD_LOCAL);
}
