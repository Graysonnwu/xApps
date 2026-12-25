// 后台部分：没有界面，不加载 AppKit。由 launchd 在登录时启动。
//
// 条件满足时（默认是插着电）保持在线：不闲置睡眠、不启动屏保、合盖不睡眠。条件和行为都可在设置窗口里改。
// 合盖时只把内建屏的背光调到 0，绝不让显示器“睡眠”——显示器一睡，系统就会按
// “显示器关闭后需要密码”锁屏，远程控制便无法操作桌面。
#include "agent.h"
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOMessage.h>
#include <IOKit/ps/IOPSKeys.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/pwr_mgt/IOPM.h>
#include <IOKit/pwr_mgt/IOPMLib.h>
#include <IOKit/pwr_mgt/IOPMLibDefs.h>
#include <dlfcn.h>
#include <libproc.h>
#include <math.h>
#include <limits.h>
#include <notify.h>
#include <os/log.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

#ifndef GRACE
#define GRACE 30          // 条件不满足后先等这么多秒，免得插头松一下就睡眠并锁屏。这是默认值
#endif
#ifndef PATROL
#define PATROL 60         // 保持在线期间的巡检间隔
#endif

#ifdef TESTHOOK
enum { DimUnit = 1, SleepSettle = 1 };             // 测试里“分钟”按秒算
#else
enum { DimUnit = 60, SleepSettle = 20 };
#endif

static io_service_t root;
static io_connect_t rootConnection, wake;
static IOPMAssertionID systemHold, displayHold;
static dispatch_source_t patrol;
static os_log_t logger;
static int statusToken = NOTIFY_TOKEN_INVALID;
static bool holding, closed, locked, dark, lidBlocked, sleeping;
static bool dimmed;                                // 开着盖，因为闲置而调暗
static double activeSince;                         // 刚开盖、刚开始保持时也算有人在，从这时起重新计闲置
static bool lidDirty = true;                       // 上次若被强杀，“合盖不睡眠”可能还开着，要主动清一次
static Reason reason;
static double sleptAt, graceSince; static int graceWait;          // graceSince 为 0 表示不在宽限期
static bool sleepPower;                            // 睡着期间最近一次看到的电源
static uint64_t restoreGeneration; static bool restoring;

// MARK: 设置

enum { MaxApps = 16 };
static struct {
    bool battery, lid, screen, schedule;           // 用电池也保持；合盖不睡；不关屏不锁屏；只在指定时段
    int floor, dim, grace, from, to;               // 电量下限 %；闲置几分钟调暗，0 为从不；宽限秒数；时段起止，按当天第几分钟
    double pausedUntil;
    int appCount; char apps[MaxApps][PATH_MAX];    // 只在这些程序运行时保持，空为不限
} options;

static bool option_bool(CFStringRef key, bool fallback) {
    Boolean valid = false, value = CFPreferencesGetAppBooleanValue(key, LID_DOMAIN, &valid);
    return valid ? value : fallback;
}

static int option_int(CFStringRef key, int fallback, int low, int high) {
    Boolean valid = false; CFIndex value = CFPreferencesGetAppIntegerValue(key, LID_DOMAIN, &valid);
    return valid && value >= low && value <= high ? (int)value : fallback;
}

static void load_options(void) {
    CFPreferencesAppSynchronize(LID_DOMAIN);
    options.battery = option_bool(CFSTR("battery"), false);
    options.lid = option_bool(CFSTR("lid"), true);
    options.screen = option_bool(CFSTR("screen"), true);
    options.schedule = option_bool(CFSTR("schedule"), false);
    options.floor = option_int(CFSTR("batteryFloor"), 20, 0, 100);
    options.dim = option_int(CFSTR("dimAfter"), 0, 0, 24 * 60);
    options.grace = option_int(CFSTR("grace"), GRACE, 0, 3600);
    options.from = option_int(CFSTR("from"), 8 * 60, 0, 24 * 60 - 1);
    options.to = option_int(CFSTR("to"), 23 * 60, 0, 24 * 60 - 1);
    options.pausedUntil = 0;
    CFTypeRef until = CFPreferencesCopyAppValue(CFSTR("pausedUntil"), LID_DOMAIN);
    if (until && CFGetTypeID(until) == CFDateGetTypeID()) options.pausedUntil = CFDateGetAbsoluteTime(until);
    if (until) CFRelease(until);
    options.appCount = 0;
    CFTypeRef apps = CFPreferencesCopyAppValue(CFSTR("apps"), LID_DOMAIN);
    if (apps && CFGetTypeID(apps) == CFArrayGetTypeID())
        for (CFIndex i = 0; i < CFArrayGetCount(apps) && options.appCount < MaxApps; i++) {
            CFTypeRef path = CFArrayGetValueAtIndex(apps, i);
            char raw[PATH_MAX], *into = options.apps[options.appCount];
            if (CFGetTypeID(path) != CFStringGetTypeID() || !CFStringGetFileSystemRepresentation(path, raw, sizeof raw)) continue;
            if (!realpath(raw, into)) strlcpy(into, raw, PATH_MAX);       // 进程路径不含符号链接，这里也要解开
            for (size_t n = strlen(into); n > 1 && into[n - 1] == '/'; n--) into[n - 1] = 0;
            options.appCount++;
        }
    if (apps) CFRelease(apps);
}

// MARK: 读系统状态

#ifdef TESTHOOK
static double test_value(const char *file, double fallback) {
    FILE *f = fopen(file, "r"); double v = fallback;
    if (f) { if (fscanf(f, "%lf", &v) != 1) v = fallback; fclose(f); }
    return v;
}
#endif

static bool root_flag(CFStringRef key) {
    CFTypeRef value = IORegistryEntryCreateCFProperty(root, key, kCFAllocatorDefault, 0);
    bool result = value && CFEqual(value, kCFBooleanTrue);
    if (value) CFRelease(value);
    return result;
}

static bool lid_closed(void) {
#ifdef TESTHOOK
    return access("lid", F_OK) == 0;
#endif
    return root_flag(CFSTR("AppleClamshellState"));
}

static bool on_ac(void) {
#ifdef TESTHOOK
    return access("ac", F_OK) == 0;
#endif
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    if (!info) return false;
    CFStringRef source = IOPSGetProvidingPowerSourceType(info);
    bool result = source && CFEqual(source, CFSTR(kIOPSACPowerValue));
    CFRelease(info);
    return result;
}

/// 剩余电量，读不到时当作 0：宁可早点放开。
static int battery_percent(void) {
#ifdef TESTHOOK
    return (int)test_value("percent", 0);
#endif
    int percent = 0;
    CFTypeRef info = IOPSCopyPowerSourcesInfo();
    CFArrayRef list = info ? IOPSCopyPowerSourcesList(info) : NULL;
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        CFDictionaryRef d = IOPSGetPowerSourceDescription(info, CFArrayGetValueAtIndex(list, i));
        CFStringRef type = d ? CFDictionaryGetValue(d, CFSTR(kIOPSTypeKey)) : NULL;
        CFNumberRef now = d ? CFDictionaryGetValue(d, CFSTR(kIOPSCurrentCapacityKey)) : NULL, max = d ? CFDictionaryGetValue(d, CFSTR(kIOPSMaxCapacityKey)) : NULL;
        int a = 0, b = 0;
        if (type && CFEqual(type, CFSTR(kIOPSInternalBatteryType)) && now && max && CFNumberGetValue(now, kCFNumberIntType, &a) && CFNumberGetValue(max, kCFNumberIntType, &b) && b > 0) percent = a * 100 / b;
    }
    if (list) CFRelease(list);
    if (info) CFRelease(info);
    return percent;
}

static bool in_schedule(void) {
    if (options.from == options.to) return true;
    time_t t = time(NULL); struct tm now;
    tzset();                                       // 带着电脑换了时区
    localtime_r(&t, &now);
    int m = now.tm_hour * 60 + now.tm_min;
#ifdef TESTHOOK
    m = (int)test_value("clock", m);
#endif
    return options.from < options.to ? m >= options.from && m < options.to : m >= options.from || m < options.to;       // 后者跨过午夜
}

static bool app_running(void) {
    static pid_t pids[8192];
    int count = proc_listallpids(pids, sizeof pids);
    char path[PROC_PIDPATHINFO_MAXSIZE];
    for (int i = 0; i < count; i++) {
        if (proc_pidpath(pids[i], path, sizeof path) <= 0) continue;
        for (int k = 0; k < options.appCount; k++) {
            size_t n = strlen(options.apps[k]);
            // App 只认主程序，访达扩展之类的附属进程不算
            if (!strncmp(path, options.apps[k], n) && (!path[n] || !strncmp(path + n, "/Contents/MacOS/", 16))) return true;
        }
    }
    return false;
}

/// 多久没有键鼠操作。
static double idle_seconds(void) {
#ifdef TESTHOOK
    return test_value("idle", 0);
#endif
    return CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGAnyInputEventType);
}

/// 别的程序正要求屏幕亮着，例如在放视频。
static bool screen_wanted(void) {
#ifdef TESTHOOK
    return access("video", F_OK) == 0;
#endif
    CFDictionaryRef all = NULL;
    if (IOPMCopyAssertionsByProcess(&all) || !all) return false;
    bool wanted = false;
    CFIndex n = CFDictionaryGetCount(all);
    const void **keys = calloc(n + 1, sizeof *keys), **values = calloc(n + 1, sizeof *values);
    if (!keys || !values) { free(keys); free(values); CFRelease(all); return false; }
    CFDictionaryGetKeysAndValues(all, keys, values);
    for (CFIndex i = 0; i < n && !wanted; i++) {
        int pid = 0;
        CFNumberGetValue(keys[i], kCFNumberIntType, &pid);
        if (pid == getpid()) continue;
        for (CFIndex k = 0; k < CFArrayGetCount(values[i]) && !wanted; k++) {
            CFDictionaryRef one = CFArrayGetValueAtIndex(values[i], k);
            CFStringRef type = CFDictionaryGetValue(one, kIOPMAssertionTypeKey);
            CFNumberRef level = CFDictionaryGetValue(one, kIOPMAssertionLevelKey); int on = 0;
            if (level) CFNumberGetValue(level, kCFNumberIntType, &on);
            wanted = on && type && (CFEqual(type, kIOPMAssertPreventUserIdleDisplaySleep) || CFEqual(type, kIOPMAssertionTypeNoDisplaySleep));
        }
    }
    free(keys); free(values); CFRelease(all);
    return wanted;
}

static Reason why_not(bool power) {
    if (options.pausedUntil > CFAbsoluteTimeGetCurrent()) return ReasonPaused;
    if (!power && !options.battery) return ReasonBattery;
    if (!power && battery_percent() <= options.floor) return ReasonLowBattery;
    if (options.schedule && !in_schedule()) return ReasonSchedule;
    if (options.appCount && !app_running()) return ReasonApp;
    return ReasonNone;
}

static bool screen_locked(bool fallback) {
#ifdef FAKE
    return false;
#endif
    CFDictionaryRef session = CGSessionCopyCurrentDictionary();
    if (!session) return fallback;
    bool result = CFDictionaryGetValue(session, CFSTR("CGSSessionScreenIsLocked")) == kCFBooleanTrue;
    CFRelease(session);
    return result;
}

static double seconds(clockid_t clock) { return clock_gettime_nsec_np(clock) / 1e9; }

// MARK: 背光

static double closedUptime, closedTotal; static CFAbsoluteTime closedAt; static bool lockedWhileClosed;

static int (*GetBrightness)(CGDirectDisplayID, float *);
static int (*SetBrightness)(CGDirectDisplayID, float);

#ifdef FAKE                                         // 乱序测试：背光和合盖开关都只写文件，不动真的
static int fake_get(CGDirectDisplayID id, float *v) { *v = test_value("bright", 0.5); return 0; }
static int fake_set(CGDirectDisplayID id, float v) { FILE *f = fopen("bright", "w"); fprintf(f, "%.2f", v); fclose(f); return 0; }
#endif

static bool load_brightness(void) {
#ifdef FAKE
    GetBrightness = fake_get; SetBrightness = fake_set;
    return true;
#endif
    static bool tried;
    if (!tried) {
        tried = true;
        void *lib = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
        if (lib) {
            *(void **)&GetBrightness = dlsym(lib, "DisplayServicesGetBrightness");
            *(void **)&SetBrightness = dlsym(lib, "DisplayServicesSetBrightness");
        }
        if (!GetBrightness || !SetBrightness) os_log_error(logger, "找不到亮度接口，合盖时无法关闭背光");
    }
    return GetBrightness && SetBrightness;
}

static CGDirectDisplayID builtin(void) {
    CGDirectDisplayID ids[16]; uint32_t count = 0;
    if (CGGetOnlineDisplayList(16, ids, &count) != kCGErrorSuccess) return kCGNullDirectDisplay;
    for (uint32_t i = 0; i < count; i++) if (CGDisplayIsBuiltin(ids[i])) return ids[i];
    return kCGNullDirectDisplay;
}

/// 合盖前的亮度存进偏好设置：后台若中途被杀，重启后仍能还原。
static void save_brightness(float value) {
    CFNumberRef number = value < 0 ? NULL : CFNumberCreate(NULL, kCFNumberFloatType, &value);
    CFPreferencesSetAppValue(CFSTR("savedBrightness"), number, LID_DOMAIN);
    CFPreferencesAppSynchronize(LID_DOMAIN);
    if (number) CFRelease(number);
}

static float saved_brightness(void) {
    float value = -1;
    CFTypeRef number = CFPreferencesCopyAppValue(CFSTR("savedBrightness"), LID_DOMAIN);
    if (number && CFGetTypeID(number) == CFNumberGetTypeID()) CFNumberGetValue(number, kCFNumberFloatType, &value);
    if (number) CFRelease(number);
    return value > 0.001f && value <= 1 ? value : -1;          // 被人改坏了的值（含 NaN）当作没有
}

static bool external_online(void) {
    CGDirectDisplayID ids[16]; uint32_t count = 0;
    if (CGGetOnlineDisplayList(16, ids, &count) != kCGErrorSuccess) return false;
    for (uint32_t i = 0; i < count; i++) if (!CGDisplayIsBuiltin(ids[i])) return true;
    return false;
}

static void go_dark(void) {
    CGDirectDisplayID id = builtin();
    float now = 0;
    // 接着外接屏合盖时系统会自己停用内建屏，等它停用完再说，别去干扰
    if (!id || !CGDisplayIsActive(id) || (closed && external_online() && seconds(CLOCK_MONOTONIC_RAW) - closedTotal < 1.5)) return;
    if (!load_brightness() || GetBrightness(id, &now)) return;
    restoreGeneration++; restoring = false;              // 作废还没做完的恢复
    if (now > 0.001f) {
        bool fresh = saved_brightness() < 0;                   // 已经存过的不能覆盖：可能是被系统自动调亮了
        if (fresh) save_brightness(now);                       // 先存再关：中途被杀也能还原
        int error = SetBrightness(id, 0);
        if (error && fresh) save_brightness(-1);
        os_log(logger, "%{public}s，关闭背光（原亮度 %.2f，返回 %d）", closed ? "合盖" : "闲置", now, error);
        dark = !error;
    } else dark = true;
}

/// 恢复一次，读回来核对。没有要恢复的也算成功。
static bool restore_once(void) {
    float want = saved_brightness(), now = -1;
    if (want >= 0) {
        CGDirectDisplayID id = builtin();
        if (!id || !load_brightness() || SetBrightness(id, want) || GetBrightness(id, &now) || now < want / 2) return false;
        os_log(logger, "恢复亮度 %.2f", want);
        save_brightness(-1);
    }
    dark = false;
    return true;
}

static void retry_restore(int attempt) {
    if (restore_once()) { restoring = false; return; }
    uint64_t mine = restoreGeneration;
    double delay = attempt < 8 ? (attempt + 1) * 0.5 : 5;       // 屏幕可能很久才就绪，不能放弃，否则会一直黑着
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (mine == restoreGeneration) retry_restore(attempt + 1);
    });
}

/// 只在开着盖时调用。
static void restore_brightness(void) {
    restoreGeneration++;                                 // 之前若在慢慢重试，作废它，现在就试
    restoring = true;
    retry_restore(0);
}

// MARK: 合盖记录，给设置窗口看


static void begin_record(void) {
    closedAt = CFAbsoluteTimeGetCurrent();
    closedUptime = seconds(CLOCK_UPTIME_RAW);          // 睡眠时停走
    closedTotal = seconds(CLOCK_MONOTONIC_RAW);        // 睡眠时照走
    lockedWhileClosed = locked;
}

static void end_record(void) {
    if (!closedAt) return;
    double total = seconds(CLOCK_MONOTONIC_RAW) - closedTotal, slept = total - (seconds(CLOCK_UPTIME_RAW) - closedUptime);
    const void *keys[] = { CFSTR("closed"), CFSTR("seconds"), CFSTR("slept"), CFSTR("locked") };
    const void *values[] = { CFDateCreate(NULL, closedAt), CFNumberCreate(NULL, kCFNumberDoubleType, &total),
                             CFNumberCreate(NULL, kCFNumberDoubleType, &slept), CFRetain(lockedWhileClosed ? kCFBooleanTrue : kCFBooleanFalse) };
    CFDictionaryRef record = CFDictionaryCreate(NULL, keys, values, 4, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFPreferencesSetAppValue(CFSTR("lastClosed"), record, LID_DOMAIN);
    CFPreferencesAppSynchronize(LID_DOMAIN);
    CFRelease(record);
    for (int i = 0; i < 4; i++) CFRelease(values[i]);
    os_log(logger, "开盖：合盖 %.0f 秒，其中睡眠 %.0f 秒，期间锁屏 %d", total, slept, lockedWhileClosed);
    closedAt = 0;
}

// MARK: 保持在线

/// 返回系统是否接受。没有办法读回当前值：注册表里的 AppleClamshellCausesSleep 只在开合盖时刷新。
static bool block_lid_sleep(bool block) {
#ifdef FAKE
    FILE *f = fopen("blocked", "w"); fprintf(f, "%d", block); fclose(f);
    return true;
#endif
    uint64_t value = block;
    IOReturn error = IOConnectCallScalarMethod(rootConnection, kPMSetClamshellSleepState, &value, 1, NULL, NULL);
    if (error) os_log_error(logger, "设置合盖睡眠失败 0x%x", error);
    return !error;
}

static void hold(IOPMAssertionID *id, CFStringRef type, CFStringRef name, bool on) {
    if (on && !*id) {
        IOReturn error = IOPMAssertionCreateWithName(type, kIOPMAssertionLevelOn, name, id);
        if (error) { *id = 0; os_log_error(logger, "申请保持在线失败 0x%x", error); }
    } else if (!on && *id) {
        IOPMAssertionRelease(*id);
        *id = 0;
    }
}

static void publish(void) {
    uint64_t flags = FlagRunning | (on_ac() ? FlagPower : 0) | (holding ? FlagHolding : 0) | (closed ? FlagClosed : 0)
                   | (locked ? FlagLocked : 0) | (dark ? FlagDark : 0) | (lidBlocked ? FlagLidSleepBlocked : 0) | (dimmed ? FlagDimmed : 0) | reason << 8;
    static uint64_t last;
    if (flags == last) return;
    last = flags;
    if (statusToken == NOTIFY_TOKEN_INVALID) notify_register_check(LID_STATUS, &statusToken);
    notify_set_state(statusToken, (uint64_t)getpid() << 16 | flags);     // 高位带进程号，后台死掉时设置窗口能看出来
    notify_post(LID_STATUS);
}

static void evaluate_soon(double delay);

static void allow_lid_sleep(void) { if (lidBlocked || lidDirty) lidBlocked = lidDirty = !block_lid_sleep(false); }

static void release_all(void) {
    holding = false; graceSince = 0;
    hold(&displayHold, NULL, NULL, false);
    hold(&systemHold, NULL, NULL, false);
    allow_lid_sleep();       // 若还合着盖，系统会马上睡眠
}

/// 闲置够久就关背光，一有操作马上恢复。只碰背光，不会锁屏。
static void watch_idle(void) {
    static dispatch_source_t timer;
    double next = 0;
    if (holding && options.dim && !closed && !sleeping) {
        double limit = options.dim * DimUnit, idle = fmin(idle_seconds(), seconds(CLOCK_MONOTONIC_RAW) - activeSince);
        if (idle < limit) next = limit - idle;
        else if (!dimmed && screen_wanted()) next = 30;
        else {
            if (!dimmed) { go_dark(); dimmed = dark; publish(); }
            next = dimmed ? 0.3 : 30;                            // 暗着的时候勤看，好让屏幕一碰就亮；没关成（例如没有内建屏）就过会儿再试
        }
        if (idle < limit && dimmed) { dimmed = false; restore_brightness(); publish(); }
    } else if (dimmed) { dimmed = false; if (!closed) restore_brightness(); publish(); }
    if (!timer) {
        if (!next) return;
        timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(timer, ^{ watch_idle(); });
        dispatch_resume(timer);
    }
    dispatch_source_set_timer(timer, next ? dispatch_time(DISPATCH_TIME_NOW, (int64_t)(next * NSEC_PER_SEC)) : DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, next < 1 ? 50 * NSEC_PER_MSEC : NSEC_PER_SEC);
}

static void evaluate(void) {
    if (sleeping) return;                                        // 正在入睡，别又把刚放开的拉回来
    bool power = on_ac(), wasClosed = closed, wasHolding = holding;
    double t = seconds(CLOCK_MONOTONIC_RAW);                     // 睡眠时也照走，宽限期不会跨睡眠延长
    closed = lid_closed();
    // 锁屏状态以系统为准，通知只负责提醒：漏一次通知就可能导致该防锁屏时没防
    bool wasLocked = locked;
    locked = screen_locked(locked);

    if (closed && !wasClosed) begin_record();
    if (closed && locked && !wasLocked) { lockedWhileClosed = true; os_log(logger, "合盖期间锁屏了"); }

    reason = why_not(power);
    if (reason == ReasonNone) { holding = true; graceSince = 0; }
    else if (holding) {
        int wait = reason == ReasonPaused ? 0 : options.grace;             // 用户自己点了暂停，不用等
        if (!graceSince) { graceSince = t; graceWait = -1; }
        if (t - graceSince >= wait) holding = false;
        else if (wait != graceWait) {                                      // 刚开始等，或者等的途中改了时长
            graceWait = wait;
            os_log(logger, "条件不再满足（%d），%d 秒后恢复正常睡眠", reason, wait);
            evaluate_soon(graceSince + wait - t + 0.1);
        }
    }

    if (holding) {
        hold(&systemHold, kIOPMAssertPreventUserIdleSystemSleep, CFSTR("xAwake: stay awake"), true);
        // 用户自己锁了屏，就没有必要再让屏幕一直亮着
        hold(&displayHold, kIOPMAssertPreventUserIdleDisplaySleep, CFSTR("xAwake: no screen lock"), options.screen && !locked);
        // 这个开关是全系统共用的一位，电源或显示器变化时 powerd 可能改掉它，所以每次都重设（值没变时系统不做事）
        if (options.lid) { if (block_lid_sleep(true)) { lidBlocked = true; lidDirty = false; } }            // 偶尔失败时保留原值，否则之后就不会去解除了
        else allow_lid_sleep();
    }
    if ((holding && !wasHolding) || (wasClosed && !closed)) activeSince = t;
    if (holding != wasHolding) os_log(logger, "%{public}s", holding ? "开始保持在线" : "恢复系统默认的睡眠");

    // 合着盖时绝不点亮背光，等真正开盖再恢复
    if (closed) {
        if (!wasClosed) { restoreGeneration++; restoring = false; }      // 作废还没做完的恢复
        dimmed = false;                                          // 从这里起由合盖接管，开盖时恢复
        if (holding && options.lid) go_dark();
    }
    else if (dimmed && holding) go_dark();                       // 可能被系统自动调亮了
    else if (dark || wasClosed) restore_brightness();
    if (!closed && wasClosed) end_record();

    if (!holding) release_all();
    static bool retrying;
    if ((lidBlocked || lidDirty) && !(holding && options.lid) && !retrying) {         // 没解除成功就一直重试，否则放进包里也不睡
        retrying = true;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ retrying = false; evaluate(); });
    }
    watch_idle();

    // 时段、程序、暂停到期都没有通知可等，只能定时看；用着电池又不打算保持在线时不看，省电
    bool watch = holding || reason == ReasonPaused || reason == ReasonSchedule || reason == ReasonApp;
    if (watch && !patrol) {
        patrol = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_timer(patrol, dispatch_time(DISPATCH_TIME_NOW, PATROL * NSEC_PER_SEC), PATROL * NSEC_PER_SEC, PATROL * NSEC_PER_SEC / 6);
        dispatch_source_set_event_handler(patrol, ^{ evaluate(); });
        dispatch_resume(patrol);
    } else if (!watch && patrol) {
        dispatch_source_cancel(patrol);
        dispatch_release(patrol);
        patrol = NULL;
    }
    publish();
}

static void evaluate_soon(double delay) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ evaluate(); });
}

// MARK: 系统通知

static void on_root(void *context, io_service_t service, natural_t message, void *argument) {
    if (message != kIOPMMessageClamshellStateChange) return;
    evaluate();
    evaluate_soon(2);        // powerd 和 WindowServer 处理完合盖后再核对一次
}

static void on_power_source(void *context) {
    if (sleeping) {
        // 睡着时电量变化也会来这里，不能当作醒了：用户点了“睡眠”再装包，半路又撑着不睡就会发热。
        // 只有合着盖、从电池变成插电才算数——这时系统只是半醒，不会发唤醒消息。
        bool power = on_ac(), plugged = power && !sleepPower && lid_closed();
        double wait = sleptAt + SleepSettle - seconds(CLOCK_MONOTONIC_RAW);
        if (!plugged) { sleepPower = power; return; }
        if (wait > 0) {                                          // 还在入睡途中，等睡稳了再看
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((wait + 0.1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (sleeping) on_power_source(NULL); });
            return;
        }
        sleeping = false;
        activeSince = seconds(CLOCK_MONOTONIC_RAW);
    }
    evaluate();
    evaluate_soon(2);
}

/// 真要睡了（例如用户选了“睡眠”）：先全部放开，免得睡着后拔电装包，中途醒来又不肯睡。
static void will_sleep(void) {
    sleeping = true; sleptAt = seconds(CLOCK_MONOTONIC_RAW); sleepPower = on_ac();
    restoreGeneration++; restoring = false;                      // 背光留到醒来再恢复，别在入睡前亮一下
    dimmed = false; watch_idle();
    release_all();
    for (int i = 0; i < 4 && lidBlocked; i++) { usleep(100000); allow_lid_sleep(); }
    publish();
}

static void woke(void) { sleeping = false; activeSince = seconds(CLOCK_MONOTONIC_RAW); evaluate(); }

static void on_sleep(void *context, io_service_t service, natural_t message, void *argument) {
    if (message == kIOMessageSystemWillSleep) will_sleep();
    if (message == kIOMessageCanSystemSleep || message == kIOMessageSystemWillSleep) IOAllowPowerChange(wake, (long)argument);
    if (message == kIOMessageSystemWillPowerOn) woke();
    if (message == kIOMessageSystemHasPoweredOn) { sleeping = false; evaluate_soon(1); }
}

static void on_display(CGDirectDisplayID display, CGDisplayChangeSummaryFlags flags, void *context) {
    if (flags & (kCGDisplayAddFlag | kCGDisplayRemoveFlag | kCGDisplayEnabledFlag | kCGDisplayDisabledFlag)) { evaluate_soon(0); evaluate_soon(2); }
}

static void set_status(uint64_t value) {
    if (statusToken == NOTIFY_TOKEN_INVALID) notify_register_check(LID_STATUS, &statusToken);
    notify_set_state(statusToken, value);
    notify_post(LID_STATUS);
}

static bool open_root(void) {
    logger = os_log_create("app.xawake.mac", "agent");
    root = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    return root && !IOServiceOpen(root, mach_task_self(), 0, &rootConnection);
}

/// 把系统恢复原样。正常退出时调用；停用时设置窗口也会另外跑一次，因为后台可能早已被强杀，
/// 而“合盖不睡眠”是内核里的全局开关，不会随进程消失。
static void restore_system(void) {
    for (int i = 0; i < 4 && !restore_once(); i++) usleep(150000);      // 先恢复亮度：放开后若还合着盖，马上就睡了
    release_all();
    block_lid_sleep(false);
    set_status(0);
}

int agent_cleanup(void) {
    if (!open_root()) return 1;
    restore_system();
    return 0;
}

int agent_main(void) {
    if (!open_root()) return 1;

    IONotificationPortRef port = IONotificationPortCreate(kIOMainPortDefault), wakePort;
    IONotificationPortSetDispatchQueue(port, dispatch_get_main_queue());
    io_object_t interest, notifier;
    if (IOServiceAddInterestNotification(port, root, kIOGeneralInterest, on_root, NULL, &interest)) return 1;
    wake = IORegisterForSystemPower(NULL, &wakePort, on_sleep, &notifier);
    if (wake) IONotificationPortSetDispatchQueue(wakePort, dispatch_get_main_queue());
    CFRunLoopSourceRef power = IOPSNotificationCreateRunLoopSource(on_power_source, NULL);
    if (power) { CFRunLoopAddSource(CFRunLoopGetMain(), power, kCFRunLoopCommonModes); CFRelease(power); }

    CGDisplayRegisterReconfigurationCallback(on_display, NULL);

    int token;
    notify_register_dispatch(LID_RELOAD, &token, dispatch_get_main_queue(), ^(int t) { load_options(); evaluate(); });
    notify_register_dispatch("com.apple.sessionagent.screenIsLocked", &token, dispatch_get_main_queue(), ^(int t) { evaluate(); });
    notify_register_dispatch("com.apple.sessionagent.screenIsUnlocked", &token, dispatch_get_main_queue(), ^(int t) { evaluate(); });
#ifdef TESTHOOK
    notify_register_dispatch(LID_NAME ".poke", &token, dispatch_get_main_queue(), ^(int t) { evaluate(); });
    notify_register_dispatch(LID_NAME ".power", &token, dispatch_get_main_queue(), ^(int t) { on_power_source(NULL); });
    notify_register_dispatch(LID_NAME ".sleep", &token, dispatch_get_main_queue(), ^(int t) { will_sleep(); });
    notify_register_dispatch(LID_NAME ".wake", &token, dispatch_get_main_queue(), ^(int t) { woke(); });
#endif

    int signals[] = { SIGTERM, SIGINT };
    for (int i = 0; i < 2; i++) {
        signal(signals[i], SIG_IGN);
        dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, signals[i], 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(source, ^{ restore_system(); exit(0); });
        dispatch_resume(source);
    }

    load_options();
    activeSince = seconds(CLOCK_MONOTONIC_RAW);
    locked = screen_locked(false);
    dark = lid_closed() && saved_brightness() >= 0;      // 上次合盖途中被终止
    if (!lid_closed()) restore_brightness();             // 上次调暗途中被终止
    evaluate();
    CFRunLoopRun();
    return 0;
}
