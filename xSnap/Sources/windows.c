#include "windows.h"
#include <Carbon/Carbon.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <math.h>
#include <os/lock.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <sys/param.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

// 系统库里有、但 64 位头文件不再声明的接口
extern OSStatus HIWindowGetAvailablePositioningBounds(CGDirectDisplayID, UInt32, HIRect *);
extern AXError _AXUIElementGetWindow(AXUIElementRef, CGWindowID *);
extern char **environ;

// MARK: 规则

/// 位置用格子表示：横屏 24×12，竖屏 12×24。
typedef struct { uint8_t x, y, w, h; } Cells;
typedef enum { Place, NextDisplay, PreviousDisplay, Center, Restore } Action;
typedef struct {
    uint16_t key; bool command;             // 都带 ⌃⌥，command 表示再加 ⌘
    Action action;
    struct { Cells target, zones[2]; } wide, tall;     // zones：指针拖到哪里触发，w 为 0 表示没有
} Command;

static const Command commands[CommandCount] = {
    { kVK_LeftArrow,  0, Place, { { 0, 0,12,12}, {{ 0, 3, 1,6}} },               { { 0, 0, 6,24}, {{ 1,23, 5,1}} } },
    { kVK_RightArrow, 0, Place, { {12, 0,12,12}, {{23, 3, 1,6}} },               { { 6, 0, 6,24}, {{ 6,23, 5,1}} } },
    { kVK_UpArrow,    0, Place, { { 0, 0,24, 6}, {{ 0, 1, 1,2}, {23, 1,1,2}} },  { { 0, 0,12,12}, {{ 0, 1, 1,4}, {11, 1,1,4}} } },
    { kVK_DownArrow,  0, Place, { { 0, 6,24, 6}, {{ 0, 9, 1,2}, {23, 9,1,2}} },  { { 0,12,12,12}, {{ 0,19, 1,4}, {11,19,1,4}} } },
    { kVK_ANSI_U,     0, Place, { { 0, 0,12, 6}, {{ 0, 0, 1,1}} },               { { 0, 0, 6,12}, {{ 0, 0, 1,1}} } },
    { kVK_ANSI_I,     0, Place, { {12, 0,12, 6}, {{23, 0, 1,1}} },               { { 6, 0, 6,12}, {{11, 0, 1,1}} } },
    { kVK_ANSI_J,     0, Place, { { 0, 6,12, 6}, {{ 0,11, 1,1}} },               { { 0,12, 6,12}, {{ 0,23, 1,1}} } },
    { kVK_ANSI_K,     0, Place, { {12, 6,12, 6}, {{23,11, 1,1}} },               { { 6,12, 6,12}, {{11,23, 1,1}} } },
    { kVK_ANSI_D,     0, Place, { { 0, 0, 8,12}, {{ 1,11, 6,1}} },               { { 0, 0,12, 8}, {{ 0, 5, 1,3}, {11, 5,1,3}} } },
    { kVK_ANSI_F,     0, Place, { { 8, 0, 8,12}, {{ 9,11, 6,1}} },               { { 0, 8,12, 8}, {{ 0,10, 1,4}, {11,10,1,4}} } },
    { kVK_ANSI_G,     0, Place, { {16, 0, 8,12}, {{17,11, 6,1}} },               { { 0,16,12, 8}, {{ 0,16, 1,3}, {11,16,1,3}} } },
    { kVK_ANSI_E,     0, Place, { { 0, 0,16,12}, {{ 7,11, 2,1}} },               { { 0, 0,12,16}, {{ 0, 8, 1,2}, {11, 8,1,2}} } },
    { kVK_ANSI_R,     0, Place, { { 4, 0,16,12}, {{11,10, 2,1}} },               { { 0, 4,12,16}, {{ 1,11, 1,2}, {10,11,1,2}} } },
    { kVK_ANSI_T,     0, Place, { { 8, 0,16,12}, {{15,11, 2,1}} },               { { 0, 8,12,16}, {{ 0,14, 1,2}, {11,14,1,2}} } },
    { kVK_RightArrow, 1, NextDisplay,     {}, {} },
    { kVK_LeftArrow,  1, PreviousDisplay, {}, {} },
    { kVK_Return,     0, Place, { { 0, 0,24,12}, {{ 1, 0,22,1}} },               { { 0, 0,12,24}, {{ 1, 0,10,1}} } },
    { kVK_ANSI_C,     0, Center,  {}, {} },
    { kVK_Delete,     0, Restore, {}, {} },
};

static bool is_tall(CGRect area) { return area.size.height > area.size.width; }

/// 先算出两条边再取整，相邻的窗口才会严丝合缝。
static CGRect cells_rect(CGRect area, bool tall, Cells c) {
    double columns = tall ? 12 : 24, rows = tall ? 24 : 12;
    double left = round(area.origin.x + area.size.width * c.x / columns), right = round(area.origin.x + area.size.width * (c.x + c.w) / columns);
    double top = round(area.origin.y + area.size.height * c.y / rows), bottom = round(area.origin.y + area.size.height * (c.y + c.h) / rows);
    return CGRectMake(left, top, right - left, bottom - top);
}

/// 指针落在哪条规则的触发区，没有则为 -1。
static int zone_at(CGRect screen, CGPoint p) {
    bool tall = is_tall(screen);
    int columns = tall ? 12 : 24, rows = tall ? 24 : 12;
    int x = (int)floor((p.x - screen.origin.x) / screen.size.width * columns), y = (int)floor((p.y - screen.origin.y) / screen.size.height * rows);
    x = x < 0 ? 0 : x >= columns ? columns - 1 : x;
    y = y < 0 ? 0 : y >= rows ? rows - 1 : y;
    for (int i = 0; i < CommandCount; i++) {
        const Cells *zones = tall ? commands[i].tall.zones : commands[i].wide.zones;
        for (int k = 0; k < 2; k++) {
            Cells z = zones[k];
            if (z.w && x >= z.x && x < z.x + z.w && y >= z.y && y < z.y + z.h) return i;
        }
    }
    return -1;
}

static bool near(double a, double b, double slack) { return fabs(a - b) <= slack; }
static bool same_size(CGRect a, CGRect b) { return near(a.size.width, b.size.width, 3) && near(a.size.height, b.size.height, 3); }
static bool same_rect(CGRect a, CGRect b) { return same_size(a, b) && near(a.origin.x, b.origin.x, 3) && near(a.origin.y, b.origin.y, 3); }

/// 窗口是不是跟着指针在走。往屏幕顶上拖时系统会挡住窗口，所以纵向允许走得比指针少。
static bool follows(CGRect from, CGRect to, CGPoint start, CGPoint at) {
    double wx = to.origin.x - from.origin.x, wy = to.origin.y - from.origin.y, px = at.x - start.x, py = at.y - start.y;
    return same_size(from, to) && hypot(wx, wy) > 5 && near(wx, px, 40) && (near(wy, py, 40) || (fabs(wy) <= fabs(py) && wy * py >= 0));
}

// MARK: 屏幕

typedef struct { CGDirectDisplayID id; CGRect full, usable; } Screen;

static Screen screen_info(CGDirectDisplayID id) {
    Screen s = { id, CGDisplayBounds(id), CGRectZero };
    s.usable = s.full;
    HIRect available;
    if (HIWindowGetAvailablePositioningBounds(id, kHICoordSpaceScreenPixel, &available) == noErr && available.size.width > 100) s.usable = available;
    // 上面的接口会把菜单栏多算一点
    static CGError (*bar_height)(CGDirectDisplayID, uint32_t *); static bool looked;
    if (!looked) { looked = true; *(void **)&bar_height = dlsym(RTLD_DEFAULT, "SLSGetDisplayMenubarHeight"); }
    uint32_t bar = 0;
    if (bar_height && bar_height(id, &bar) == kCGErrorSuccess && bar) {
        double top = s.full.origin.y + bar;
        if (near(top, s.usable.origin.y, 4)) { s.usable.size.height += s.usable.origin.y - top; s.usable.origin.y = top; }
    }
    return s;
}

static int all_screens(Screen *out, int max) {
    CGDirectDisplayID ids[16]; uint32_t count = 0;
    CGGetActiveDisplayList(16, ids, &count);
    int n = 0;
    for (uint32_t i = 0; i < count && n < max; i++) out[n++] = screen_info(ids[i]);
    for (int i = 1; i < n; i++) for (int j = i; j > 0; j--) {      // 从左到右、从上到下
        CGPoint a = out[j - 1].full.origin, b = out[j].full.origin;
        if (a.x < b.x || (a.x == b.x && a.y <= b.y)) break;
        Screen t = out[j]; out[j] = out[j - 1]; out[j - 1] = t;
    }
    return n;
}

static int screen_of_point(const Screen *s, int n, CGPoint p) {
    for (int i = 0; i < n; i++) if (CGRectContainsPoint(s[i].full, p)) return i;
    return n ? 0 : -1;
}

static int screen_of_rect(const Screen *s, int n, CGRect r) {
    int best = n ? 0 : -1; double most = 0;
    for (int i = 0; i < n; i++) {
        CGRect c = CGRectIntersection(s[i].full, r);
        double area = CGRectIsNull(c) ? 0 : c.size.width * c.size.height;
        if (area > most) { most = area; best = i; }
    }
    return best;
}

// MARK: 窗口（queue 队列）

static dispatch_queue_t queue;

static bool get_frame(AXUIElementRef w, CGRect *out) {
    CFTypeRef p = NULL, s = NULL;
    bool ok = !AXUIElementCopyAttributeValue(w, kAXPositionAttribute, &p) && !AXUIElementCopyAttributeValue(w, kAXSizeAttribute, &s)
           && AXValueGetValue(p, kAXValueCGPointType, &out->origin) && AXValueGetValue(s, kAXValueCGSizeType, &out->size);
    if (p) CFRelease(p);
    if (s) CFRelease(s);
    return ok;
}

/// 返回 false 表示 App 没有响应，此时应当放弃，别让它拖住后面的操作。其他错误（如窗口不许改大小）不算。
static bool set_value(AXUIElementRef w, CFStringRef name, AXValueType type, const void *value) {
    AXValueRef v = AXValueCreate(type, value);
    AXError error = AXUIElementSetAttributeValue(w, name, v);
    CFRelease(v);
    return error != kAXErrorCannotComplete;
}
static bool set_position(AXUIElementRef w, CGPoint p) { return set_value(w, kAXPositionAttribute, kAXValueCGPointType, &p); }
static bool set_size(AXUIElementRef w, CGSize s) { return set_value(w, kAXSizeAttribute, kAXValueCGSizeType, &s); }

static bool bool_attribute(AXUIElementRef e, CFStringRef name) {
    CFTypeRef v = NULL;
    bool result = !AXUIElementCopyAttributeValue(e, name, &v) && v && CFEqual(v, kCFBooleanTrue);
    if (v) CFRelease(v);
    return result;
}

static pid_t owner(AXUIElementRef window) { pid_t pid = 0; AXUIElementGetPid(window, &pid); return pid; }

/// 浏览器等开着“增强界面”时，移动窗口会带动画、停在半路，改之前先关一下。
static bool enhanced_off(AXUIElementRef app) {
    return bool_attribute(app, CFSTR("AXEnhancedUserInterface")) && !AXUIElementSetAttributeValue(app, CFSTR("AXEnhancedUserInterface"), kCFBooleanFalse);
}
static void enhanced_on(AXUIElementRef app) { AXUIElementSetAttributeValue(app, CFSTR("AXEnhancedUserInterface"), kCFBooleanTrue); }

/// 改窗口位置和大小，把实际结果写进 out：有些窗口有最小尺寸，放不进目标时贴住靠边的那一侧，不让它伸出屏幕。
static bool set_frame(AXUIElementRef window, CGRect target, CGRect usable, CGRect *out) {
    AXUIElementRef app = AXUIElementCreateApplication(owner(window));
    bool restore = enhanced_off(app);
    // 先缩小，免得移动时被屏幕边缘挡住；换到更大的屏幕时，要移过去才能放大，所以最后再设一次大小
    CGRect actual = target;
    bool ok = set_size(window, target.size) && set_position(window, target.origin) && set_size(window, target.size) && get_frame(window, &actual);
    CGPoint fixed = actual.origin;
    if (CGRectGetMaxX(actual) > CGRectGetMaxX(usable) + 1) fixed.x = fmax(usable.origin.x, CGRectGetMaxX(usable) - actual.size.width);
    if (CGRectGetMaxY(actual) > CGRectGetMaxY(usable) + 1) fixed.y = fmax(usable.origin.y, CGRectGetMaxY(usable) - actual.size.height);
    if (ok && !CGPointEqualToPoint(fixed, actual.origin)) { set_position(window, fixed); actual.origin = fixed; }
    if (restore) enhanced_on(app);
    CFRelease(app);
    *out = actual;
    return ok;
}

/// 记住每个窗口被吸附前的样子。
typedef struct { CGWindowID id; pid_t pid; CGRect original, placed; uint64_t used; } Memory;
static Memory memories[64]; static uint64_t memoryClock;

static Memory *recall(CGWindowID id, pid_t pid) {
    for (int i = 0; id && i < 64; i++) if (memories[i].id == id && memories[i].pid == pid) return &memories[i];
    return NULL;
}

static void remember(CGWindowID id, pid_t pid, CGRect before, CGRect after) {
    if (!id) return;
    Memory *m = recall(id, pid);
    if (!m) {
        m = &memories[0];
        for (int i = 1; i < 64; i++) if (memories[i].used < m->used) m = &memories[i];
        *m = (Memory){ id, pid, before, after, 0 };
    } else if (!same_rect(m->placed, before)) m->original = before;       // 吸附后又被手动调过
    m->placed = after;
    m->used = ++memoryClock;
}

/// original 不为空时，用它作为“还原”要回到的样子。返回是否真的改了，结果写进 out。
static bool apply(int index, AXUIElementRef window, int onScreen, const CGRect *original, CGRect *out) {
    CGRect frame;
    if (!get_frame(window, &frame) || bool_attribute(window, CFSTR("AXFullScreen"))) return false;
    Screen screens[16];
    int count = all_screens(screens, 16), here = onScreen >= 0 ? onScreen : screen_of_rect(screens, count, frame);
    if (here < 0 || here >= count) return false;
    pid_t pid = owner(window);
    CGWindowID id = 0;
    _AXUIElementGetWindow(window, &id);
    const Command *c = &commands[index];
    CGRect usable = screens[here].usable, target = frame;
    switch (c->action) {
    case Place:
        target = cells_rect(usable, is_tall(screens[here].full), is_tall(screens[here].full) ? c->tall.target : c->wide.target);
        break;
    case Center:
        target.origin.x = round(CGRectGetMidX(usable) - frame.size.width / 2);
        target.origin.y = round(CGRectGetMidY(usable) - frame.size.height / 2);
        break;
    case NextDisplay: case PreviousDisplay: {
        if (count < 2) return false;
        CGRect to = screens[(here + (c->action == NextDisplay ? 1 : count - 1)) % count].usable;
        double sx = to.size.width / usable.size.width, sy = to.size.height / usable.size.height;
        target = CGRectMake(round(to.origin.x + (frame.origin.x - usable.origin.x) * sx), round(to.origin.y + (frame.origin.y - usable.origin.y) * sy),
                            round(frame.size.width * sx), round(frame.size.height * sy));
        usable = to;
        break;
    }
    case Restore: {
        Memory *m = recall(id, pid);
        if (!m) return false;
        target = m->original;
        if (!set_frame(window, target, screens[screen_of_rect(screens, count, target)].usable, out)) return false;
        m->id = 0; m->used = 0;
        return true;
    }
    }
    if (!set_frame(window, target, usable, out)) return false;
    Memory *known = recall(id, pid);
    if (original && known) { known->placed = *out; known->used = ++memoryClock; }         // 拖动吸附：最初的样子已经记着，别用半路的位置盖掉
    else remember(id, pid, original ? *original : frame, *out);
    return true;
}

static AXUIElementRef everything;

static AXUIElementRef copy_focused_window(void) {
    AXUIElementRef app = NULL, window = NULL;
    if (AXUIElementCopyAttributeValue(everything, kAXFocusedApplicationAttribute, (CFTypeRef *)&app) || !app) {
        // 有些 App 不报告焦点，退而取最前面的窗口所属的 App
        CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
        for (CFIndex i = 0; list && i < CFArrayGetCount(list) && !app; i++) {
            CFDictionaryRef d = CFArrayGetValueAtIndex(list, i);
            int layer = 1, pid = 0;
            CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowLayer), kCFNumberIntType, &layer);
            CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowOwnerPID), kCFNumberIntType, &pid);
            if (!layer) app = AXUIElementCreateApplication(pid);
        }
        if (list) CFRelease(list);
    }
    if (!app) return NULL;
    AXError error = AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute, (CFTypeRef *)&window);
    if (error && error != kAXErrorCannotComplete) AXUIElementCopyAttributeValue(app, kAXMainWindowAttribute, (CFTypeRef *)&window);
    CFRelease(app);
    return window;
}

static AXUIElementRef copy_window(pid_t pid, CGWindowID id) {
    AXUIElementRef app = AXUIElementCreateApplication(pid), found = NULL;
    CFArrayRef list = NULL;
    if (!AXUIElementCopyAttributeValue(app, kAXWindowsAttribute, (CFTypeRef *)&list) && list) {
        for (CFIndex i = 0; i < CFArrayGetCount(list) && !found; i++) {
            AXUIElementRef w = CFArrayGetValueAtIndex(list, i);
            CGWindowID candidate = 0;
            if (!_AXUIElementGetWindow(w, &candidate) && candidate == id) found = (AXUIElementRef)CFRetain(w);
        }
        CFRelease(list);
    }
    CFRelease(app);
    return found;
}

// MARK: 落点预览
// 由单独的小进程画，第一次拖动窗口时才启动，闲 15 秒后退出，后台因此不用加载界面库。

static int previewPipe = -1; static uint64_t previewUse; static pid_t previewProcess;

/// 关掉管道它就会退出；两秒后还在就结束它。
static void preview_close(void) {
    if (previewPipe < 0) return;
    close(previewPipe);
    previewPipe = -1;
    pid_t pid = previewProcess;
    if (pid) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), queue, ^{ if (previewProcess == pid) kill(pid, SIGKILL); });
}

static void preview_open(void) {
    previewUse++;
    if (previewPipe >= 0) return;
    char path[MAXPATHLEN]; uint32_t size = sizeof path;
    int ends[2];
    if (_NSGetExecutablePath(path, &size) || pipe(ends)) return;
    fcntl(ends[1], F_SETFL, O_NONBLOCK);
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, ends[0], 0);
    posix_spawnattr_t attributes;                   // 后台忽略了结束信号，别传给它
    posix_spawnattr_init(&attributes);
    sigset_t signals; sigemptyset(&signals); sigaddset(&signals, SIGTERM); sigaddset(&signals, SIGPIPE);
    posix_spawnattr_setsigdefault(&attributes, &signals);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT);
    pid_t pid = 0;
    int error = posix_spawn(&pid, path, &actions, &attributes, (char *[]){ path, "--preview", NULL }, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    close(ends[0]);
    if (error) { close(ends[1]); return; }
    previewPipe = ends[1];
    previewProcess = pid;
    dispatch_source_t exited = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, pid, DISPATCH_PROC_EXIT, queue);
    dispatch_source_set_event_handler(exited, ^{
        waitpid(pid, NULL, 0);
        if (previewProcess == pid) { previewProcess = 0; preview_close(); }
        dispatch_source_cancel(exited);
        dispatch_release(exited);
    });
    dispatch_resume(exited);
}

static void preview_send(CGRect r) {
    if (previewPipe < 0) return;
    char line[96];
    int n = snprintf(line, sizeof line, "%.0f %.0f %.0f %.0f\n", r.origin.x, r.origin.y, r.size.width, r.size.height);
    if (write(previewPipe, line, n) != n) preview_close();
    if (r.size.width > 0) return;
    uint64_t mine = ++previewUse;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC), queue, ^{ if (mine == previewUse) preview_close(); });
}

// MARK: 拖动窗口

typedef enum { Unknown, Dragging, Ignored } DragKind;
static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
static struct { bool down, moved, ticking; CGPoint start, at; uint32_t serial; } mouse;           // 主线程写，加锁读
static struct { uint32_t serial; DragKind kind; bool found; CGWindowID id; pid_t pid; CGRect from; CGPoint start; int zone, screen; } drag;     // 只在 queue 用
static bool snapping;
static uint64_t epoch;           // 只在 queue 用。每个新操作加一，之前排着的延迟动作随之作废

static bool still(uint32_t serial, uint64_t mine) {
    os_unfair_lock_lock(&lock); bool same = mouse.serial == serial; os_unfair_lock_unlock(&lock);
    return same && epoch == mine;
}

static bool window_info(CFDictionaryRef d, int *layer, pid_t *pid, CGWindowID *id, CGRect *bounds) {
    CFDictionaryRef b = CFDictionaryGetValue(d, kCGWindowBounds);
    return b && CGRectMakeWithDictionaryRepresentation(b, bounds)
        && CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowLayer), kCFNumberIntType, layer)
        && CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowOwnerPID), kCFNumberIntType, pid)
        && CFNumberGetValue(CFDictionaryGetValue(d, kCGWindowNumber), kCFNumberSInt32Type, id);
}

static bool find_window(CGPoint p) {
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID);
    bool found = false;
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        int layer; CGRect bounds; pid_t pid; CGWindowID id;
        if (!window_info(CFArrayGetValueAtIndex(list, i), &layer, &pid, &id, &bounds) || layer || !CGRectContainsPoint(bounds, p)) continue;
        if (bounds.size.width >= 120 && bounds.size.height >= 60) { drag.id = id; drag.pid = pid; drag.from = bounds; found = true; }
        break;
    }
    if (list) CFRelease(list);
    return found;
}

static bool window_bounds(CGWindowID id, CGRect *out) {
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, id);
    int layer; pid_t pid; CGWindowID same;
    bool ok = list && CFArrayGetCount(list) && window_info(CFArrayGetValueAtIndex(list, 0), &layer, &pid, &same, out);
    if (list) CFRelease(list);
    return ok;
}

/// 从吸附状态拖开时还原成原来的大小。指针若因此落到窗口外，把窗口挪到指针下面。
static void unsnap(CGRect now, CGPoint at) {
    Memory *m = recall(drag.id, drag.pid);
    if (!m) return;
    CGRect original = m->original;
    bool untouched = same_size(m->placed, now);
    if (!untouched || same_size(original, now)) { if (untouched) drag.from = original; m->id = 0; m->used = 0; return; }
    AXUIElementRef w = copy_window(drag.pid, drag.id);
    if (!w) return;                                      // App 没响应：记录留着，之后还能用快捷键还原
    AXUIElementRef app = AXUIElementCreateApplication(drag.pid);
    bool restore = enhanced_off(app);
    if (set_size(w, original.size)) {
        m->id = 0; m->used = 0;
        drag.from = original;                            // 不松手又拖进另一个区域时，“还原”仍回到最初的样子
        CGRect fresh;
        os_unfair_lock_lock(&lock); CGPoint pointer = mouse.at; os_unfair_lock_unlock(&lock);
        if (get_frame(w, &fresh) && pointer.x > CGRectGetMaxX(fresh) - 40) set_position(w, CGPointMake(pointer.x - fresh.size.width * (at.x - now.origin.x) / now.size.width, fresh.origin.y));
    }
    if (restore) enhanced_on(app);
    CFRelease(app);
    CFRelease(w);
}

static void track(uint32_t serial, CGPoint at) {
    if (drag.serial != serial) {
        drag.serial = serial; drag.zone = -1; drag.start = at;        // 窗口位置和指针位置要同时取，才对得上
        drag.kind = find_window(at) ? Unknown : Ignored;
    }
    if (drag.kind == Ignored) return;
    CGRect now;
    if (drag.kind == Unknown) {
        if (!window_bounds(drag.id, &now)) { drag.kind = Ignored; return; }
        if (!follows(drag.from, now, drag.start, at)) {
            if (hypot(at.x - drag.start.x, at.y - drag.start.y) > 80) drag.kind = Ignored;         // 指针走远了窗口还没动：是在选文字、画图
            return;
        }
        drag.kind = Dragging;
        preview_open();
        unsnap(now, at);
    }
    Screen screens[16];
    int count = all_screens(screens, 16), s = screen_of_point(screens, count, at);
    int zone = s < 0 ? -1 : zone_at(screens[s].full, at);
    if (zone == drag.zone && s == drag.screen) return;
    drag.zone = zone; drag.screen = s;
    bool tall = s >= 0 && is_tall(screens[s].full);
    if (zone >= 0) preview_open();          // 拖着犹豫超过 15 秒，小进程可能已经退出了
    preview_send(zone < 0 ? CGRectZero : cells_rect(screens[s].usable, tall, tall ? commands[zone].tall.target : commands[zone].wide.target));
}

static void finish(uint32_t serial, CGPoint at) {
    track(serial, at);
    if (drag.kind != Dragging) return;
    drag.kind = Ignored;
    preview_send(CGRectZero);
    if (drag.zone < 0) return;
    int zone = drag.zone, screen = drag.screen; CGWindowID id = drag.id; pid_t pid = drag.pid; CGRect from = drag.from;
    uint64_t mine = ++epoch;
    // 等 App 处理完松手再动，否则它会把窗口放回指针处
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_MSEC), queue, ^{
        AXUIElementRef w = still(serial, mine) ? copy_window(pid, id) : NULL;
        if (!w) return;
        CGRect placed;
        if (apply(zone, w, screen, &from, &placed)) {        // 还原时应回到拖动之前的位置，而不是屏幕边上
            // 有的 App 慢一拍才处理松手，又把窗口放了回去：再看一眼，不对就重放一次
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), queue, ^{
                CGRect now, again;
                if (still(serial, mine) && window_bounds(id, &now) && !same_rect(now, placed)) apply(zone, w, screen, &from, &again);
                CFRelease(w);
            });
        } else CFRelease(w);
    });
}

void windows_mouse(CGEventType type, CGPoint at) {
    if (!snapping) return;
    os_unfair_lock_lock(&lock);
    bool go = false, first = false;
    if (type == kCGEventLeftMouseDown) { mouse.down = true; mouse.moved = false; mouse.start = mouse.at = at; mouse.serial++; }
    else {
        mouse.at = at;
        if (type == kCGEventLeftMouseUp) { go = mouse.down && mouse.moved; mouse.down = false; }
        else if (mouse.down && !mouse.ticking) { go = mouse.ticking = true; first = !mouse.moved; mouse.moved = true; }
    }
    uint32_t serial = mouse.serial;
    os_unfair_lock_unlock(&lock);
    if (!go) return;
    if (type == kCGEventLeftMouseUp) { dispatch_async(queue, ^{ finish(serial, at); }); return; }
    // 刚开始拖就记下窗口原来的位置，之后每 40 毫秒最多看一次最新位置
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, first ? 0 : 40 * NSEC_PER_MSEC), queue, ^{
        os_unfair_lock_lock(&lock);
        mouse.ticking = false;
        bool current = mouse.down && mouse.serial == serial; CGPoint latest = mouse.at;
        os_unfair_lock_unlock(&lock);
        if (current) track(serial, latest);
    });
}

// MARK: 快捷键（主线程）

static EventHotKeyRef keys[CommandCount];

static OSStatus on_key(EventHandlerCallRef next, EventRef event, void *context) {
    EventHotKeyID id;
    if (GetEventParameter(event, kEventParamDirectObject, typeEventHotKeyID, NULL, sizeof id, NULL, &id) || id.id >= CommandCount) return eventNotHandledErr;
    int index = id.id;
    dispatch_async(queue, ^{
        epoch++;
        AXUIElementRef w = copy_focused_window();
        CGRect placed;
        if (w) { apply(index, w, -1, NULL, &placed); CFRelease(w); }
    });
    return noErr;
}

void windows_set(bool hotkeys, bool snap) {
    if (!queue) {
        queue = dispatch_queue_create("app.xsnap.mac.windows", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
        signal(SIGPIPE, SIG_IGN);
        everything = AXUIElementCreateSystemWide();
        AXUIElementSetMessagingTimeout(everything, 0.5);             // 所有请求的默认时限，原本是 6 秒
    }
    snapping = snap;
    if (!snap) {
        os_unfair_lock_lock(&lock); mouse.down = false; mouse.serial++; os_unfair_lock_unlock(&lock);         // 拖到一半关掉的，作废
        dispatch_async(queue, ^{ preview_close(); });
    }
    static bool installed;
    if (hotkeys && !installed) {
        EventTypeSpec type = { kEventClassKeyboard, kEventHotKeyPressed };
        installed = InstallApplicationEventHandler(on_key, 1, &type, NULL, NULL) == noErr;
    }
    for (int i = 0; i < CommandCount; i++) {
        if (hotkeys && !keys[i]) {
            EventHotKeyID id = { 'xsnp', (UInt32)i };
            RegisterEventHotKey(commands[i].key, controlKey | optionKey | (commands[i].command ? cmdKey : 0), id, GetApplicationEventTarget(), 0, &keys[i]);
        } else if (!hotkeys && keys[i]) { UnregisterEventHotKey(keys[i]); keys[i] = NULL; }
    }
}

void windows_quit(void) { windows_set(false, false); }
