// The helper in a tested app. `nsh test` runs apps where nobody can bring
// them forward: they may not become active, and headless their windows lie
// below the desktop picture. From inside, the app can: "front" shows its
// windows and activates it, "back" puts everything as it was. And it tells
// Peek the layers its windows are drawn with, which Peek shows live as they
// are: no recording, no copy.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#include <dlfcn.h>
#import <objc/runtime.h>
#include <sys/socket.h>
#include <sys/un.h>

// AppKit's own ways to place a window. A headless app replaces them to keep
// its windows below the desktop (after this library loads: these are the
// originals), so in front they are AppKit's again, for the menus and alerts
// it opens there too.
static const char *const kPlacing[] = {
    "setLevel:", "orderWindow:relativeTo:", "orderFrontRegardless",
    "initWithContentRect:styleMask:backing:defer:",
};
enum { kPlacings = sizeof kPlacing / sizeof *kPlacing };
static IMP gOriginal[kPlacings], gReplaced[kPlacings];

@interface CAContext : NSObject
@property(readonly) uint32_t contextId;
@end
@interface CALayer (Context)
- (CAContext *)context;
@end

static BOOL gFront;
// Peek's own tests: only told. The windows stay where they are, below the
// desktop, and nothing comes over what the person works in.
static BOOL gStay;
// And as if the display slept.
static BOOL gBlind;
static NSApplicationActivationPolicy gPolicy;
static int gSocket = -1;

static Method placing(int i) {
    return class_getInstanceMethod(NSWindow.class, sel_getUid(kPlacing[i]));
}

static void path_in(char *out, size_t size, const char *name) {
    const char *dir = getenv("PEEK_DIR"), *home = getenv("HOME");
    if (dir) snprintf(out, size, "%s/%s", dir, name);
    else snprintf(out, size, "%s/.peek/%s", home ? home : "", name);
}

static struct sockaddr_un address(const char *name) {
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    path_in(a.sun_path, sizeof a.sun_path, name);
    return a;
}

static void tell(NSDictionary *message) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:nil];
    struct sockaddr_un to = address("peek.sock");
    sendto(gSocket, data.bytes, data.length, MSG_DONTWAIT, (struct sockaddr *)&to, sizeof to);
}

// Its windows a person would see, the front one first.
static NSArray<NSWindow *> *windows(void) {
    NSMutableArray *found = [NSMutableArray array];
    // Not `orderedWindows`, which leaves panels out: an overlay opened from
    // another would count as the one behind.
    for (NSNumber *number in [NSWindow windowNumbersWithOptions:0]) {
        NSWindow *w = [NSApp windowWithWindowNumber:number.integerValue];
        if (w.isVisible && w.frame.size.width > 1) [found addObject:w];
    }
    for (NSWindow *w in NSApp.windows)
        if (w.isVisible && w.frame.size.width > 1 && ![found containsObject:w]) [found addObject:w];
    return found;
}

static NSWindow *main_window(void) {
    NSWindow *largest = nil;
    CGFloat most = 0;
    for (NSWindow *w in windows()) {
        CGFloat area = w.frame.size.width * w.frame.size.height;
        if (w.canBecomeKeyWindow && area > most) { most = area; largest = w; }
    }
    return largest;
}

// The level a headless window stands for (nsh_platform_apple::headless).
static NSInteger shown_level(NSInteger level) {
    static const NSInteger bands[] = {0, 0, 3, 8, 20, 21, 25, 101, 1000};
    NSInteger band = level - CGWindowLevelForKey(kCGMinimumWindowLevelKey) - 1;
    return band >= 0 && band < 9 ? bands[band] : level;
}

static void front(void) {
    NSWindow *window = main_window();
    if (!window) return;
    if (gStay) {
        gFront = YES;
    } else if (!gFront) {
        gFront = YES;
        gPolicy = NSApp.activationPolicy;
        for (int i = 0; i < kPlacings; i++)
            gReplaced[i] = method_setImplementation(placing(i), gOriginal[i]);
        if (gPolicy == NSApplicationActivationPolicyProhibited)
            [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        // A window comes to the front of the level it is given: the hindmost
        // one first, or they would end up the other way round.
        for (NSWindow *w in windows().reverseObjectEnumerator) w.level = shown_level(w.level);
    }
    if (!gStay) {
        [NSApp activateIgnoringOtherApps:YES];
        [window makeKeyAndOrderFront:nil];
    }
    tell(@{@"kind": @"front", @"pid": @(getpid()), @"front": @YES});
}

// `next`: the app that was in front before, which gets the front back.
static void back(pid_t next) {
    if (!gFront) return;
    gFront = NO;
    if (gStay) return tell(@{@"kind": @"front", @"pid": @(getpid()), @"front": @NO});
    NSArray<NSWindow *> *shown = windows();
    NSWindow *key = NSApp.keyWindow ?: main_window();
    for (int i = 0; i < kPlacings; i++) method_setImplementation(placing(i), gReplaced[i]);
    // Below the desktop again when headless.
    for (NSWindow *w in shown) w.level = w.level;
    BOOL background = gPolicy == NSApplicationActivationPolicyProhibited;
    NSRunningApplication *before = next && NSApp.isActive
        ? [NSRunningApplication runningApplicationWithProcessIdentifier:next] : nil;
    if (before) {
        [NSApp yieldActivationToApplication:before];
        [before activateFromApplication:NSRunningApplication.currentApplication options:0];
    }
    if (background) {
        [NSApp deactivate];
        [NSApp setActivationPolicy:gPolicy];
    }
    // The system takes an app's windows off the screen as it leaves the
    // front for good; a test goes on in them, behind the others.
    void (^place)(void) = ^{
        if (gFront) return;
        for (NSWindow *w in shown) [w orderBack:nil];
        // It has the keyboard as far as the app knows: the test's keys go
        // to it.
        if (background && [key.delegate respondsToSelector:@selector(windowDidBecomeKey:)])
            [key.delegate windowDidBecomeKey:[NSNotification
                notificationWithName:NSWindowDidBecomeKeyNotification object:key]];
    };
    place();
    for (int ms = 50; ms <= 400; ms *= 2)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            if (!key.isVisible || !(key.occlusionState & NSWindowOcclusionStateVisible)) place();
        });
    tell(@{@"kind": @"front", @"pid": @(getpid()), @"front": @NO});
}

static NSDictionary *gScene;
// The window Peek shows.
static __weak NSWindow *gMain;
static BOOL gAnnounced;
static void announce(void);
static void film(NSString *folder);

static void listen_to_peek(void) {
    char name[32];
    snprintf(name, sizeof name, "apps/%d.sock", getpid());
    struct sockaddr_un here = address(name);
    unlink(here.sun_path);
    gSocket = socket(AF_UNIX, SOCK_DGRAM, 0);
    fcntl(gSocket, F_SETFD, FD_CLOEXEC);
    if (bind(gSocket, (struct sockaddr *)&here, sizeof here) != 0) return;
    atexit_b(^{ unlink(here.sun_path); });
    static dispatch_source_t source;
    source = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, gSocket, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(source, ^{
        char text[1100] = {0};
        if (recv(gSocket, text, sizeof text - 1, MSG_DONTWAIT) <= 0) return;
        if (!strcmp(text, "front")) front();
        else if (!strncmp(text, "back", 4)) back(atoi(text + 4));
        else if (!strncmp(text, "film ", 5)) film(@(text + 5));
        else if (!strcmp(text, "hello")) { gAnnounced = NO; announce(); }
    });
    dispatch_resume(source);
}

static uint32_t context_of(NSWindow *window) {
    CALayer *layer = window.contentView.superview.layer ?: window.contentView.layer;
    while (layer.superlayer) layer = layer.superlayer;
    return layer.context.contextId;
}

static NSArray *numbers(NSRect r) {
    return @[@(r.origin.x), @(r.origin.y), @(r.size.width), @(r.size.height)];
}

// The app's windows as Peek draws them: the main one's place on the screen,
// and each window's layer and place in it, the hindmost first.
static NSDictionary *scene(NSWindow *main) {
    NSMutableArray *parts = [NSMutableArray array];
    NSRect all = main.frame;
    for (NSWindow *w in windows().reverseObjectEnumerator) {
        uint32_t context = w.alphaValue > 0 ? context_of(w) : 0;
        if (!context || w == main || !NSIntersectsRect(w.frame, all)) continue;
        NSRect r = NSOffsetRect(w.frame, -all.origin.x, -all.origin.y);
        [parts addObject:@[@(context), numbers(r)]];
    }
    uint32_t context = context_of(main);
    if (!context) return nil;
    [parts insertObject:@[@(context), numbers(NSMakeRect(0, 0, all.size.width, all.size.height))] atIndex:0];
    return @{@"frame": numbers(all), @"parts": parts};
}

// Tells Peek once a window shows, and whenever the windows change.
static void announce(void) {
    NSWindow *main = main_window();
    NSDictionary *now = main ? scene(main) : nil;
    if (!now || (gAnnounced && [now isEqual:gScene])) return;
    gScene = now;
    gMain = main;
    if (gAnnounced) return tell(@{@"kind": @"scene", @"pid": @(getpid()), @"scene": now});
    gAnnounced = YES;
    const char *run = getenv("PEEK_RUN"), *title = getenv("PEEK_TITLE");
    tell(@{@"kind": @"app", @"run": @(run ? atoi(run) : 0), @"pid": @(getpid()),
           @"title": title ? @(title) : NSProcessInfo.processInfo.processName,
           @"front": @(gFront), @"scene": now});
}

static void write_picture(CGImageRef picture, NSURL *file, CFStringRef type) {
    CGImageDestinationRef out = CGImageDestinationCreateWithURL((__bridge CFURLRef)file, type, 1, NULL);
    if (!out) return;
    CGImageDestinationAddImage(out, picture, (__bridge CFDictionaryRef)@{(__bridge id)kCGImageDestinationLossyCompressionQuality: @0.7});
    CGImageDestinationFinalize(out);
    CFRelease(out);
}

static CGImageRef picture_of(NSWindow *window) CF_RETURNS_RETAINED {
    CGImageRef (*image)(CGRect, uint32_t, uint32_t, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    NSRect r = window.frame;
    CGRect on_screen = CGRectMake(r.origin.x, NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(r), r.size.width, r.size.height);
    return image ? image(on_screen, kCGWindowListOptionIncludingWindow, (uint32_t)window.windowNumber,
                         kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution) : NULL;
}

// What Electron shows is another process's, which the usual way leaves out,
// and it empties its window before it says that it closes: there the last
// picture is one taken another way, a moment ago. The system gives it only
// to those that may record the screen; never ask for that here.
static CGImageRef gKept;
static CGImageRef picture_of_electron(uint32_t window) CF_RETURNS_RETAINED {
    int (*connection)(void) = dlsym(RTLD_DEFAULT, "CGSMainConnectionID");
    CFArrayRef (*capture)(int, uint32_t *, int, uint32_t) = dlsym(RTLD_DEFAULT, "CGSHWCaptureWindowList");
    if (!connection || !capture || !CGPreflightScreenCaptureAccess()) return NULL;
    CFArrayRef now = capture(connection(), &window, 1, 1 << 11 | 1 << 8);
    CGImageRef picture = now && CFArrayGetCount(now) ? CGImageRetain((CGImageRef)CFArrayGetValueAtIndex(now, 0)) : NULL;
    if (now) CFRelease(now);
    return picture;
}

static void keep_pictures(void) {
    if (!NSClassFromString(@"AtomApplication")) return;
    static dispatch_source_t timer;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(timer, ^{
        if (!gAnnounced || !gMain) return;
        CGImageRef now = picture_of_electron((uint32_t)gMain.windowNumber);
        if (!now) return;
        if (gKept) CGImageRelease(gKept);
        gKept = now;
    });
    dispatch_resume(timer);
}

// While the display sleeps or is locked, the window server's pictures of
// windows have nothing in them: one colour, or none.
static BOOL is_empty(CGImageRef picture) {
    enum { side = 48 };
    static const size_t row = side * 4;
    uint8_t pixels[side * side * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(pixels, side, side, 8, row, space, (uint32_t)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextDrawImage(context, CGRectMake(0, 0, side, side), picture);
    CGContextRelease(context);
    const uint8_t *middle = pixels + (side / 2 * side + side / 2) * 4;
    for (int i = 0; i < side * side; i++) {
        const uint8_t *p = pixels + i * 4;
        // The window's round corners.
        if (p[3] < 250 && middle[3] >= 250) continue;
        for (int c = 0; c < 4; c++) if (abs(p[c] - middle[c]) > 6) return NO;
    }
    return YES;
}

// On the screen a layer with one of these cuts the group it is in; drawn
// in process it erases all that was drawn before it.
static void leave_out(CALayer *layer, NSMutableArray<CALayer *> *out) {
    static NSSet *cutting;
    if (!cutting) cutting = [NSSet setWithObjects:@"destIn", @"sourceIn", @"sourceOut", @"destAtop", @"copy", @"clear", nil];
    for (CALayer *l in layer.sublayers) {
        if (l.hidden) continue;
        if ([(id)l.compositingFilter isKindOfClass:NSString.class] && [cutting containsObject:(id)l.compositingFilter]) [out addObject:l];
        else leave_out(l, out);
    }
}

// The last one drawn here: as it closes, a window may be empty already.
static CGImageRef gDrawing;

// The same picture, drawn here: without glass, blur and what other processes
// draw, but with all else. On the main thread, as it is the app's layers.
static CGImageRef drawn(NSRect r) {
    CGFloat scale = 2;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context = CGBitmapContextCreate(NULL, (size_t)(r.size.width * scale), (size_t)(r.size.height * scale), 8, 0, space,
                                                 (uint32_t)kCGImageAlphaPremultipliedFirst | (uint32_t)kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!context) return NULL;
    CGContextScaleCTM(context, scale, scale);
    [CATransaction begin];
    CATransaction.disableActions = YES;
    for (NSWindow *w in windows().reverseObjectEnumerator) {
        if (w.alphaValue <= 0 || !NSIntersectsRect(w.frame, r)) continue;
        CALayer *layer = w.contentView.superview.layer ?: w.contentView.layer;
        if (!layer) continue;
        [layer layoutIfNeeded];
        NSMutableArray<CALayer *> *out = [NSMutableArray array];
        leave_out(layer, out);
        for (CALayer *l in out) l.hidden = YES;
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, w.frame.origin.x - r.origin.x, w.frame.origin.y - r.origin.y);
        CGContextSetAlpha(context, w.alphaValue);
        [layer renderInContext:context];
        CGContextRestoreGState(context);
        for (CALayer *l in out) l.hidden = NO;
    }
    [CATransaction commit];
    CGImageRef picture = CGBitmapContextCreateImage(context);
    CGContextRelease(context);
    if (picture && is_empty(picture)) { CGImageRelease(picture); picture = NULL; }
    if (picture) {
        if (gDrawing) CGImageRelease(gDrawing);
        gDrawing = picture;
    }
    return picture;
}

// A few pictures a second, of all its windows, for as long as they change:
// each a file, named by when it was. Taken and written beside the app's own
// work.
static void film(NSString *folder) {
    static NSString *gFolder;
    static dispatch_source_t timer;
    static dispatch_queue_t queue;
    static BOOL gBusy;
    // The window server has none: until when they are drawn here, and when
    // the next one may be, for the app has its own work to do there.
    static CFTimeInterval gDrawn, gNext;
    gFolder = [folder copy];
    if (timer) return;
    queue = dispatch_queue_create("peek.film", dispatch_queue_attr_make_with_qos_class(NULL, QOS_CLASS_UTILITY, 0));
    CGImageRef (*image)(CGRect, CFArrayRef, uint32_t) = dlsym(RTLD_DEFAULT, "CGWindowListCreateImageFromArray");
    BOOL electron = NSClassFromString(@"AtomApplication") != nil;
    timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 6, NSEC_PER_SEC / 50);
    dispatch_source_set_event_handler(timer, ^{
        NSWindow *main = gMain;
        if (gBusy || !main || !image) return;
        NSRect r = main.frame;
        NSString *into = gFolder;
        void (^keep)(CGImageRef) = ^(CGImageRef now) {
            static CFDataRef gLast;
            CFDataRef bytes = CGDataProviderCopyData(CGImageGetDataProvider(now));
            if (bytes && !(gLast && CFEqual(bytes, gLast))) {
                long long ms = (long long)(NSDate.date.timeIntervalSince1970 * 1000);
                NSString *part = [into stringByAppendingFormat:@"/%lld.part", ms];
                write_picture(now, [NSURL fileURLWithPath:part], CFSTR("public.jpeg"));
                rename(part.fileSystemRepresentation, [into stringByAppendingFormat:@"/%lld.jpg", ms].fileSystemRepresentation);
                if (gLast) CFRelease(gLast);
                gLast = (CFDataRef)CFRetain(bytes);
            }
            if (bytes) CFRelease(bytes);
        };
        gBusy = YES;
        // The window server's has nothing in it: drawn here, unless there is
        // nothing to see in the app either.
        void (^draw)(CGImageRef) = ^(CGImageRef server) {
            CFTimeInterval begun = CACurrentMediaTime();
            CGImageRef now = drawn(r);
            CFTimeInterval took = CACurrentMediaTime() - begun;
            gNext = begun + MAX(took * 10, 0.15);
            if (now && server) gDrawn = begun + 5;
            now = CGImageRetain(now ?: server);
            dispatch_async(queue, ^{
                if (now) keep(now);
                CGImageRelease(now);
                dispatch_async(dispatch_get_main_queue(), ^{ gBusy = NO; });
            });
        };
        CFTimeInterval begun = CACurrentMediaTime();
        if (begun < gDrawn) {
            if (begun < gNext) gBusy = NO;
            else draw(NULL);
            return;
        }
        CGRect on_screen = CGRectMake(r.origin.x, NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(r), r.size.width, r.size.height);
        uint32_t number = (uint32_t)main.windowNumber;
        CFMutableArrayRef list = CFArrayCreateMutable(NULL, 0, NULL);
        for (NSWindow *w in windows())
            if (NSIntersectsRect(w.frame, r)) CFArrayAppendValue(list, (void *)(uintptr_t)w.windowNumber);
        dispatch_async(queue, ^{
            CGImageRef now = electron ? picture_of_electron(number)
                : image(on_screen, list, kCGWindowImageBoundsIgnoreFraming | kCGWindowImageBestResolution);
            CFRelease(list);
            BOOL empty = now && !electron && (gBlind || is_empty(now));
            if (now && !empty) keep(now);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (empty) draw(now);
                else gBusy = NO;
                CGImageRelease(now);
            });
        });
    });
    dispatch_resume(timer);
}

// The layers go with the app: what its window showed last is left to Peek
// as a picture, taken before the window empties (it may be off the screen
// by then; the window server has it still).
static void leave(NSWindow *window) {
    if (!gAnnounced || !window || window != gMain) return;
    gMain = nil;
    CGImageRef last = gKept ?: picture_of(window);
    gKept = NULL;
    if (gDrawing && (gBlind || !last || is_empty(last))) {
        if (last) CGImageRelease(last);
        last = CGImageRetain(gDrawing);
    }
    if (!last) return;
    char path[PATH_MAX], name[32];
    snprintf(name, sizeof name, "apps/%d.tiff", getpid());
    path_in(path, sizeof path, name);
    NSURL *file = [NSURL fileURLWithPath:@(path)];
    write_picture(last, file, CFSTR("public.tiff"));
    tell(@{@"kind": @"last", @"pid": @(getpid()), @"file": @(path)});
    CGImageRelease(last);
}

static void watch(void) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserverForName:NSWindowWillCloseNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { leave(note.object); }];
    [center addObserverForName:NSApplicationWillTerminateNotification object:nil queue:nil
                    usingBlock:^(NSNotification *note) { leave(gMain); }];
    // After what a turn of the run loop did is on the screen.
    CFRunLoopObserverRef turn = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopBeforeWaiting, true, 3000000,
        ^(CFRunLoopObserverRef observer, CFRunLoopActivity activity) { announce(); });
    CFRunLoopAddObserver(CFRunLoopGetMain(), turn, kCFRunLoopCommonModes);
    announce();
    keep_pictures();
}

__attribute__((constructor)) static void start(void) {
    gStay = getenv("PEEK_NO_ACTIVATE") != NULL;
    gBlind = getenv("PEEK_BLIND") != NULL;
    for (int i = 0; i < kPlacings; i++) gOriginal[i] = method_getImplementation(placing(i));
    // What the app starts itself is its own business.
    unsetenv("PEEK_HELPER");
    // Once the app's run loop runs.
    dispatch_async(dispatch_get_main_queue(), ^{ listen_to_peek(); watch(); });
}
