// 后台部分：没有界面，不加载 AppKit。由 launchd 在登录时启动。
//
// 主线程只做改写鼠标事件和收快捷键。系统会等它返回才把点击交给 App，所以凡是可能变慢的
// （启停触控板、查权限、读设置）都放在 work 队列，绝不能让它们拖住点击。
#include "engine.h"
#include "windows.h"
#include "loop.h"
#include <libproc.h>
#include <spawn.h>
#include <sys/wait.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <dlfcn.h>
#include <notify.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <time.h>
#include <unistd.h>

extern char **environ;

typedef void *Device;
typedef int (*FrameCallback)(Device, const Touch *, int, double, int, void *);
static CFArrayRef (*DeviceCreateList)(void);
static int (*DeviceStart)(Device, int);
static int (*DeviceStop)(Device);
static bool (*DeviceIsRunning)(Device);
static void (*RegisterCallback)(Device, FrameCallback, void *);
static void (*UnregisterCallback)(Device, FrameCallback);

static dispatch_queue_t work;

// 只在主线程用
static CFMachPortRef tap;
static CFRunLoopSourceRef tapSource;
static double checkedAt;

// 只在 work 队列用
static CFArrayRef devices;
static int running;
static bool trackpadSupported, hadTrackpad;
static uint64_t restartGeneration; static bool restartPending;
static dispatch_source_t permissionTimer;

static atomic_bool tapActive;
static atomic_bool windowKeys, windowSnap;

/// 睡眠时也照走，睡前的旧触点醒来后不会被当成刚刚发生的。
static double now(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / 1e9; }

static void after(double delay, dispatch_block_t block) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), work, block);
}

/// 高位带上进程号：后台若意外死掉，设置窗口能看出状态已过期。
static void publish_status(Status status) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) notify_register_check(XSNAP_STATUS, &token);
    notify_set_state(token, (uint64_t)getpid() << 8 | status);
    notify_post(XSNAP_STATUS);
}

static void publish(void) {
    publish_status(!tapActive ? StatusNeedsPermission : !trackpadSupported ? StatusUnsupported : running ? StatusActive : StatusNoTrackpad);
}

// MARK: 触控板（work 队列）

static void post_middle(CGEventType type) {
    CGEventRef probe = CGEventCreate(NULL);
    if (!probe) return;
    CGEventRef event = CGEventCreateMouseEvent(NULL, type, CGEventGetLocation(probe), kCGMouseButtonCenter);
    CFRelease(probe);
    if (!event) return;
    CGEventSetFlags(event, CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState));
    CGEventSetIntegerValueField(event, kCGMouseEventClickState, 1);
    CGEventPost(kCGSessionEventTap, event);
    CFRelease(event);
}

/// 在框架自己的线程上调用。context 低 8 位是第几块触控板，其余是代次。
static int on_frame(Device device, const Touch *touches, int count, double timestamp, int frame, void *context) {
    uintptr_t tag = (uintptr_t)context;
    if (engine_frame((uint32_t)(tag >> 8), tag & 0xff, touches, count, now())) {
        dispatch_async(dispatch_get_main_queue(), ^{ if (tap) { post_middle(kCGEventOtherMouseDown); post_middle(kCGEventOtherMouseUp); } });
    }
    return 0;
}

static void restart_soon(double delay, int retries);

static bool started[8];         // 一直启动不了的那块不去管它，免得反复重启拖累好的

static void restart_devices(int retries) {
    if (!trackpadSupported) return;
    if (devices) {
        CFArrayRef old = devices;
        for (CFIndex i = 0; i < CFArrayGetCount(old); i++) {
            Device d = (Device)CFArrayGetValueAtIndex(old, i);
            DeviceStop(d);
            UnregisterCallback(d, on_frame);
        }
        after(1, ^{ CFRelease(old); });       // 回调线程可能还没退出，晚一点再释放
    }
    uint32_t epoch = engine_reset();
    devices = DeviceCreateList();
    running = 0;
    CFIndex count = devices ? CFArrayGetCount(devices) : 0;
    for (CFIndex i = 0; i < count && i < 8; i++) {
        Device d = (Device)CFArrayGetValueAtIndex(devices, i);
        RegisterCallback(d, on_frame, (void *)((uintptr_t)epoch << 8 | (uintptr_t)i));
        started[i] = DeviceStart(d, 0) == 0;
        if (started[i]) running++; else UnregisterCallback(d, on_frame);
    }
    if (running) hadTrackpad = true;
    if ((!count || running < count) && retries > 0) restart_soon(2, retries - 1);      // 刚唤醒或刚连上时可能还没就绪
    publish();
}

/// 合并短时间内的多次请求，只执行最后一次。
static void restart_soon(double delay, int retries) {
    uint64_t mine = ++restartGeneration;
    restartPending = true;
    after(delay, ^{
        if (mine != restartGeneration) return;
        restartPending = false;
        restart_devices(retries);
    });
}

static void check_devices(void) {
    if (restartPending || !trackpadSupported) return;
    if (!running && hadTrackpad) return restart_soon(0, 0);
    for (CFIndex i = 0; devices && i < CFArrayGetCount(devices) && i < 8; i++) {
        if (started[i] && !DeviceIsRunning((Device)CFArrayGetValueAtIndex(devices, i))) return restart_soon(0, 2);
    }
}

// MARK: 鼠标事件（主线程）

static void check_permission(void);

/// 拦截中断、入睡或漏掉了抬起时，若中键还算按着，就补一个抬起，免得 App 一直以为中键没松。
static void settle_held(void) {
    if (engine_held() == kCGEventNull) return;
    engine_clear_held();
    post_middle(kCGEventOtherMouseUp);
}

static void close_tap(void) {
    if (!tap) return;
    tapActive = false;
    settle_held();
    CFMachPortSetInvalidationCallBack(tap, NULL);
    CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, kCFRunLoopCommonModes);
    CFMachPortInvalidate(tap);
    CFRelease(tapSource); tapSource = NULL;
    CFRelease(tap); tap = NULL;
}

static CGEventRef on_event(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *context) {
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        settle_held();
        if (tap) CGEventTapEnable(tap, true);
        dispatch_async(work, ^{ check_permission(); });       // 若是权限被收回，马上彻底撤掉
        return event;
    }
    double t = now();
    if (type == engine_held()) settle_held();
    CGPoint at = CGEventGetLocation(event);
    if (!engine_mouse(type, event, t) && (type == kCGEventLeftMouseDown || type == kCGEventLeftMouseDragged || type == kCGEventLeftMouseUp)) windows_mouse(type, at);
    // 唤醒后偶尔会收不到触点。借着点击顺便看一眼，不为此常驻定时器
    if (type == kCGEventLeftMouseDown && t - checkedAt > 5) { checkedAt = t; dispatch_async(work, ^{ check_devices(); }); }
    return event;
}

static void on_tap_died(CFMachPortRef port, void *info) { dispatch_async(work, ^{ check_permission(); }); }

static void set_tap(bool trusted) {
    if (tap && (!trusted || !CFMachPortIsValid(tap) || !CGEventTapIsEnabled(tap))) close_tap();
    if (trusted && !tap) {
        CGEventMask mask = CGEventMaskBit(kCGEventLeftMouseDown) | CGEventMaskBit(kCGEventLeftMouseUp) | CGEventMaskBit(kCGEventLeftMouseDragged)
                         | CGEventMaskBit(kCGEventRightMouseDown) | CGEventMaskBit(kCGEventRightMouseUp) | CGEventMaskBit(kCGEventRightMouseDragged);
        tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, mask, on_event, NULL);
        if (tap) {
            CFMachPortSetInvalidationCallBack(tap, on_tap_died);
            tapSource = CFMachPortCreateRunLoopSource(NULL, tap, 0);
            CFRunLoopAddSource(CFRunLoopGetMain(), tapSource, kCFRunLoopCommonModes);
        }
    }
    tapActive = tap != NULL;
    windows_set(tapActive && windowKeys, tapActive && windowSnap);
}

// MARK: 权限（work 队列）

/// 没有“辅助功能”权限时每 2 秒看一次，拿到后立即生效，不用重启。
static void check_permission(void) {
    bool trusted = AXIsProcessTrusted();
    dispatch_async(dispatch_get_main_queue(), ^{
        set_tap(trusted);
        dispatch_async(work, ^{
            if (tapActive && permissionTimer) {
                dispatch_source_cancel(permissionTimer);
                dispatch_release(permissionTimer);
                permissionTimer = NULL;
            } else if (!tapActive && !permissionTimer) {
                permissionTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, work);
                dispatch_source_set_timer(permissionTimer, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), 2 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
                dispatch_source_set_event_handler(permissionTimer, ^{ check_permission(); });
                dispatch_resume(permissionTimer);
            }
            publish();
        });
    });
}

/// 系统在“辅助功能”名单变化时广播。通知到达时名单可能还没写完，稍等再查。
static void on_permission_changed(CFNotificationCenterRef center, void *observer, CFNotificationName name, const void *object, CFDictionaryRef info) {
    after(0.3, ^{ check_permission(); });
}

// MARK: 系统通知（work 队列）

static io_connect_t power;

static void on_power(void *context, io_service_t service, natural_t message, void *argument) {
    if (message == kIOMessageSystemWillSleep) {
        engine_reset();                                               // 旧触点作废，直到醒来重启触控板
        dispatch_async(dispatch_get_main_queue(), ^{ settle_held(); });
    }
    if (message == kIOMessageCanSystemSleep || message == kIOMessageSystemWillSleep) IOAllowPowerChange(power, (long)argument);
    if (message == kIOMessageSystemHasPoweredOn) restart_soon(1, 3);
}

static void drain(io_iterator_t iterator) {
    io_object_t object;
    while ((object = IOIteratorNext(iterator))) IOObjectRelease(object);
}

/// 妙控板连接或断开。
static void on_hardware(void *context, io_iterator_t iterator) { drain(iterator); restart_soon(1, 3); }

static bool option(CFStringRef key, bool fallback) {
    Boolean valid = false, value = CFPreferencesGetAppBooleanValue(key, XSNAP_DOMAIN, &valid);
    return valid ? value : fallback;
}

static void load_options(void) {
    CFPreferencesAppSynchronize(XSNAP_DOMAIN);
    windowKeys = option(CFSTR("windowKeys"), true);
    windowSnap = option(CFSTR("windowSnap"), true);
    dispatch_async(dispatch_get_main_queue(), ^{ windows_set(tapActive && windowKeys, tapActive && windowSnap); });
    Boolean valid = false;
    CFIndex fingers = CFPreferencesGetAppIntegerValue(CFSTR("fingers"), XSNAP_DOMAIN, &valid);
    engine_configure((Options){ valid && fingers == 4 ? 4 : 3, option(CFSTR("tap"), false) });
}

static bool load_trackpad(void) {
    void *lib = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    #define LOAD(var, name) if (!lib || !(*(void **)&var = dlsym(lib, name))) { fprintf(stderr, "缺少 %s\n", name); return false; }
    LOAD(DeviceCreateList, "MTDeviceCreateList")
    LOAD(DeviceStart, "MTDeviceStart")
    LOAD(DeviceStop, "MTDeviceStop")
    LOAD(DeviceIsRunning, "MTDeviceIsRunning")
    LOAD(RegisterCallback, "MTRegisterContactFrameCallbackWithRefcon")
    LOAD(UnregisterCallback, "MTUnregisterContactFrameCallback")
    return true;
}

// 收快捷键要用系统的事件循环，后台因此会被登记为“已打开的 App”。用户再双击 App 时系统不会另开一个，
// 而是通知这里，所以由后台把设置窗口叫出来。
static void open_settings(void) {
    static pid_t settings;
    if (settings) { notify_post("app.xsnap.mac.front"); return; }          // 已经开着：让它到前面来
    char path[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(getpid(), path, sizeof path) <= 0) return;
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    sigset_t signals; sigemptyset(&signals); sigaddset(&signals, SIGTERM); sigaddset(&signals, SIGPIPE);
    posix_spawnattr_setsigdefault(&attributes, &signals);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_CLOEXEC_DEFAULT);
    if (posix_spawn(&settings, path, NULL, &attributes, (char *[]){ path, NULL }, environ)) settings = 0;
    posix_spawnattr_destroy(&attributes);
    if (!settings) return;
    dispatch_source_t exited = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, settings, DISPATCH_PROC_EXIT, dispatch_get_main_queue());
    dispatch_source_set_event_handler(exited, ^{
        waitpid(settings, NULL, 0);
        settings = 0;
        dispatch_source_cancel(exited);
        dispatch_release(exited);
    });
    dispatch_resume(exited);
}

int agent_main(void) {
    trackpadSupported = load_trackpad();       // 系统更新后若缺接口，中键不可用，窗口功能照常

    work = dispatch_queue_create("app.xsnap.mac.work", DISPATCH_QUEUE_SERIAL);
    signal(SIGTERM, SIG_IGN);
    dispatch_source_t terminate = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, SIGTERM, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(terminate, ^{ close_tap(); windows_quit(); publish_status(StatusStopped); exit(0); });
    dispatch_resume(terminate);
    CFNotificationCenterAddObserver(CFNotificationCenterGetDistributedCenter(), NULL, on_permission_changed, CFSTR("com.apple.accessibility.api"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    dispatch_async(work, ^{
        load_options();
        int token;
        notify_register_dispatch(XSNAP_RELOAD, &token, work, ^(int t) { load_options(); });

        IONotificationPortRef port = IONotificationPortCreate(kIOMainPortDefault);
        IONotificationPortSetDispatchQueue(port, work);
        const char *events[] = { kIOFirstMatchNotification, kIOTerminatedNotification };
        for (int i = 0; i < 2; i++) {
            io_iterator_t iterator;
            if (IOServiceAddMatchingNotification(port, events[i], IOServiceMatching("AppleMultitouchDevice"), on_hardware, NULL, &iterator) == KERN_SUCCESS) drain(iterator);
        }
        IONotificationPortRef powerPort; io_object_t notifier;
        power = IORegisterForSystemPower(NULL, &powerPort, on_power, &notifier);
        if (power) IONotificationPortSetDispatchQueue(powerPort, work);

        restart_devices(3);
        check_permission();
    });
    run_app_loop(^{ open_settings(); });
    return 0;
}
