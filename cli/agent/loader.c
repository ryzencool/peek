// Inserted into every process a watched command starts (its compilers too),
// so it links nothing but the system library. In an app, one that has
// AppKit, it loads the helper. In any other, a test may be held for a while
// (`cli/src/hold.rs`): there the time it was held is none, so that what it
// waits for does not run out meanwhile.
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>

// The file `peek` keeps of what it held, and for how long.
typedef struct { _Atomic int32_t pid; int32_t unused; _Atomic uint64_t held; } Slot;
enum { kSlots = 64 };
static const Slot *gSlots;
static _Atomic(const Slot *) gMine;
static mach_timebase_info_data_t gBase;

static uint64_t held(void) {
    const Slot *mine = atomic_load_explicit(&gMine, memory_order_relaxed);
    if (mine) return atomic_load_explicit(&mine->held, memory_order_acquire);
    // Slots are taken in order: with none taken, none is held.
    pid_t me = 0;
    for (int i = 0; i < kSlots; i++) {
        int32_t pid = atomic_load_explicit(&gSlots[i].pid, memory_order_acquire);
        if (!pid) break;
        if (!me) me = getpid();
        if (pid != me) continue;
        atomic_store(&gMine, &gSlots[i]);
        return atomic_load_explicit(&gSlots[i].held, memory_order_acquire);
    }
    return 0;
}

static void forked(void) { atomic_store(&gMine, NULL); }

static uint64_t ticks(void) { return held() * gBase.denom / gBase.numer; }
static uint64_t absolute(void) { return mach_absolute_time() - ticks(); }
static uint64_t continuous(void) { return mach_continuous_time() - ticks(); }
static uint64_t near_absolute(void) { return mach_approximate_time() - ticks(); }
static uint64_t near_continuous(void) { return mach_continuous_approximate_time() - ticks(); }

// The time of day stays what it is.
static int runs(clockid_t clock) {
    return clock == CLOCK_MONOTONIC || clock == CLOCK_MONOTONIC_RAW || clock == CLOCK_MONOTONIC_RAW_APPROX
        || clock == CLOCK_UPTIME_RAW || clock == CLOCK_UPTIME_RAW_APPROX;
}

static uint64_t nanoseconds(clockid_t clock) {
    uint64_t now = clock_gettime_nsec_np(clock);
    return now && runs(clock) ? now - held() : now;
}

static int gettime(clockid_t clock, struct timespec *out) {
    int failed = clock_gettime(clock, out);
    if (failed || !runs(clock)) return failed;
    uint64_t now = (uint64_t)out->tv_sec * NSEC_PER_SEC + (uint64_t)out->tv_nsec - held();
    out->tv_sec = (time_t)(now / NSEC_PER_SEC);
    out->tv_nsec = (long)(now % NSEC_PER_SEC);
    return 0;
}

static const struct { const char *name; void *ours; } kClocks[] = {
    {"_mach_absolute_time", absolute}, {"_mach_continuous_time", continuous},
    {"_mach_approximate_time", near_absolute}, {"_mach_continuous_approximate_time", near_continuous},
    {"_clock_gettime", gettime}, {"_clock_gettime_nsec_np", nanoseconds},
};

// The program's own calls go through a table of addresses: ours in place of
// the system's. What the system's libraries ask stays as it is.
static void replace_clocks(void) {
    // The inserted libraries come before it.
    uint32_t image = 0;
    while (image < _dyld_image_count() && _dyld_get_image_header(image)->filetype != MH_EXECUTE) image++;
    const struct mach_header_64 *program = (const void *)_dyld_get_image_header(image);
    if (!program) return;
    // Signed pointers are the system's own programs.
    if (program->magic != MH_MAGIC_64 || (program->cpusubtype & ~CPU_SUBTYPE_MASK) == CPU_SUBTYPE_ARM64E) return;
    intptr_t slide = _dyld_get_image_vmaddr_slide(image);
    const struct symtab_command *names = NULL;
    const struct dysymtab_command *indirect = NULL;
    uintptr_t base = 0;
    const struct load_command *c = (const void *)(program + 1);
    for (uint32_t i = 0; i < program->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        if (c->cmd == LC_SYMTAB) names = (const void *)c;
        if (c->cmd == LC_DYSYMTAB) indirect = (const void *)c;
        const struct segment_command_64 *s = (const void *)c;
        if (c->cmd == LC_SEGMENT_64 && !strcmp(s->segname, SEG_LINKEDIT)) base = slide + s->vmaddr - s->fileoff;
    }
    if (!names || !indirect || !base) return;
    const struct nlist_64 *symbols = (const void *)(base + names->symoff);
    const char *strings = (const void *)(base + names->stroff);
    const uint32_t *table = (const void *)(base + indirect->indirectsymoff);
    c = (const void *)(program + 1);
    for (uint32_t i = 0; i < program->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command_64 *s = (const void *)c;
        if (c->cmd != LC_SEGMENT_64 || strncmp(s->segname, "__DATA", 6)) continue;
        const struct section_64 *section = (const void *)(s + 1);
        for (uint32_t k = 0; k < s->nsects; k++, section++) {
            uint32_t type = section->flags & SECTION_TYPE;
            if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **pointers = (void **)(slide + section->addr);
            for (uint64_t p = 0; p < section->size / sizeof(void *); p++) {
                uint32_t symbol = table[section->reserved1 + p];
                if (symbol & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS)) continue;
                const char *name = strings + symbols[symbol].n_un.n_strx;
                for (size_t n = 0; n < sizeof kClocks / sizeof *kClocks; n++) {
                    if (strcmp(name, kClocks[n].name)) continue;
                    vm_address_t at = (vm_address_t)&pointers[p];
                    if (vm_protect(mach_task_self(), at, sizeof(void *), 0, VM_PROT_READ | VM_PROT_WRITE | VM_PROT_COPY)) return;
                    pointers[p] = kClocks[n].ours;
                    if (!strncmp(s->segname, "__DATA_CONST", 16)) vm_protect(mach_task_self(), at, sizeof(void *), 0, VM_PROT_READ);
                }
            }
        }
    }
}

__attribute__((constructor)) static void load(void) {
    void *(*class_named)(const char *) = dlsym(RTLD_DEFAULT, "objc_getClass");
    if (class_named && class_named("NSApplication")) {
        const char *helper = getenv("PEEK_HELPER");
        if (helper) dlopen(helper, RTLD_NOW | RTLD_LOCAL);
        return;
    }
    const char *holds = getenv("PEEK_HOLDS");
    int file = holds ? open(holds, O_RDONLY | O_CLOEXEC) : -1;
    if (file < 0) return;
    void *slots = mmap(NULL, kSlots * sizeof(Slot), PROT_READ, MAP_SHARED, file, 0);
    close(file);
    if (slots == MAP_FAILED) return;
    gSlots = slots;
    mach_timebase_info(&gBase);
    pthread_atfork(NULL, NULL, forked);
    replace_clocks();
}
