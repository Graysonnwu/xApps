#include "devices.h"
#include "smc.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <net/if_types.h>
#include <string.h>
#include <sys/mount.h>
#include <sys/sysctl.h>
#include <time.h>

typedef struct { uint64_t id, in, out; } Counter;
enum { MaxCounters = 64 };

/// 两次读数相减。每个网卡、每块盘分开算：拔掉一个，总数不会倒退出一个大得离谱的速度。
static bool rates(Counter *last, int *lastCount, uint64_t *lastTime, const Counter *now, int count, Rates *out) {
    uint64_t time = clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW);
    double seconds = *lastTime ? (time - *lastTime) / 1e9 : 0;
    Rates r = {0};
    for (int i = 0; i < count; i++) for (int k = 0; k < *lastCount; k++) if (last[k].id == now[i].id) {
        if (now[i].in >= last[k].in) r.in += now[i].in - last[k].in;
        if (now[i].out >= last[k].out) r.out += now[i].out - last[k].out;
        break;
    }
    memcpy(last, now, count * sizeof *now); *lastCount = count; *lastTime = time;
    if (seconds <= 0.05 || seconds > 20) return false;
    *out = (Rates){ r.in / seconds, r.out / seconds };
    return true;
}

// MARK: 网络

/// 只算真正的网卡（en 开头）。VPN 和代理的流量最后也从这里出去，另算就重复了。
static int interfaces(Counter *out) {
    int mib[] = { CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, 0, IFDATA_GENERAL }, count = 0, n = 0;
    size_t size = sizeof count;
    if (sysctl((int[]){ CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT }, 5, &count, &size, NULL, 0)) return 0;
    for (mib[4] = 1; mib[4] <= count && n < MaxCounters; mib[4]++) {
        struct ifmibdata d; size = sizeof d;
        if (sysctl(mib, 6, &d, &size, NULL, 0) || d.ifmd_data.ifi_type != IFT_ETHER || strncmp(d.ifmd_name, "en", 2)) continue;
        if (d.ifmd_data.ifi_ibytes || d.ifmd_data.ifi_obytes) out[n++] = (Counter){ mib[4], d.ifmd_data.ifi_ibytes, d.ifmd_data.ifi_obytes };
    }
    return n;
}

bool sample_network(Rates *out) {
    static Counter last[MaxCounters]; static int count; static uint64_t time;
    Counter now[MaxCounters];
    return rates(last, &count, &time, now, interfaces(now), out);
}

Traffic network_traffic(void) {
    Counter now[MaxCounters]; Traffic t = {0};
    for (int i = interfaces(now); i-- > 0;) { t.in += now[i].in; t.out += now[i].out; }
    return t;
}

// MARK: 硬盘

static int64_t number(CFDictionaryRef d, CFStringRef key) {
    int64_t v = 0; CFTypeRef n = d ? CFDictionaryGetValue(d, key) : NULL;
    if (n && CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberSInt64Type, &v);
    else if (n && CFGetTypeID(n) == CFBooleanGetTypeID()) v = CFBooleanGetValue(n);
    return v;
}

/// 打开的安装包也是一块“盘”，它的读写最后都落在真的盘上，不算。
static bool is_image(io_object_t driver, uint64_t id) {
    static struct { uint64_t id; bool image; } known[MaxCounters]; static int used;
    for (int i = 0; i < used; i++) if (known[i].id == id) return known[i].image;
    bool image = false;
    CFDictionaryRef d = IORegistryEntrySearchCFProperty(driver, kIOServicePlane, CFSTR("Protocol Characteristics"), NULL, kIORegistryIterateRecursively | kIORegistryIterateParents);
    if (d) {
        CFStringRef link = CFDictionaryGetValue(d, CFSTR("Physical Interconnect"));
        image = link && CFGetTypeID(link) == CFStringGetTypeID() && CFStringHasPrefix(link, CFSTR("Virtual"));
        CFRelease(d);
    }
    if (used == MaxCounters) used = 0;
    known[used].id = id; known[used++].image = image;
    return image;
}

bool sample_disk(Rates *out) {
    static Counter last[MaxCounters]; static int count; static uint64_t time;
    Counter now[MaxCounters]; int n = 0;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &it)) return false;
    for (io_object_t o; (o = IOIteratorNext(it)); IOObjectRelease(o)) {
        uint64_t id = 0;
        if (n == MaxCounters || IORegistryEntryGetRegistryEntryID(o, &id) || is_image(o, id)) continue;
        CFDictionaryRef d = IORegistryEntryCreateCFProperty(o, CFSTR("Statistics"), NULL, 0);
        if (!d) continue;
        now[n++] = (Counter){ id, number(d, CFSTR("Bytes (Read)")), number(d, CFSTR("Bytes (Write)")) };
        CFRelease(d);
    }
    IOObjectRelease(it);
    return rates(last, &count, &time, now, n, out);
}

bool disk_space(double *left, double *total) {
    struct statfs s;
    if (statfs("/System/Volumes/Data", &s) && statfs("/", &s)) return false;
    *left = (double)s.f_bavail * s.f_bsize; *total = (double)s.f_blocks * s.f_bsize;
    return *total > 0;
}

int external_volumes(Volume *out, int room) {
    struct statfs list[64];          // MNT_NOWAIT：不去叫醒睡着的盘
    int count = getfsstat(list, sizeof list, MNT_NOWAIT), n = 0;
    for (int i = 0; i < count && n < room; i++) {
        struct statfs *s = &list[i];
        if (strncmp(s->f_mntonname, "/Volumes/", 9) || (s->f_flags & (MNT_RDONLY | MNT_DONTBROWSE)) || !(s->f_flags & MNT_LOCAL) || !s->f_blocks) continue;
        strlcpy(out[n].path, s->f_mntonname, sizeof out[n].path);
        out[n].left = (double)s->f_bavail * s->f_bsize; out[n++].total = (double)s->f_blocks * s->f_bsize;
    }
    return n;
}

// MARK: GPU 和风扇

bool sample_gpu(double *share) {
    static io_object_t gpu;
    if (!gpu) gpu = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOAccelerator"));
    CFDictionaryRef d = gpu ? IORegistryEntryCreateCFProperty(gpu, CFSTR("PerformanceStatistics"), NULL, 0) : NULL;
    if (!d) return false;
    bool known = CFDictionaryContainsKey(d, CFSTR("Device Utilization %"));
    *share = number(d, CFSTR("Device Utilization %")) / 100.0;
    CFRelease(d);
    return known;
}

bool sample_fans(Fans *out) {
    static int count = -1;
    *out = (Fans){0};
    if (count < 0 && (!smc_byte('FNum', &count) || count > 4)) count = 0;
    for (int i = 0; i < count; i++) {
        uint32_t which = (uint32_t)('0' + i) << 16;
        if (!smc_read('F\0Ac' | which, &out->rpm[out->count])) continue;
        if (!smc_read('F\0Mx' | which, &out->most[out->count])) out->most[out->count] = 0;
        out->count++;
    }
    return out->count > 0;
}

bool system_power(double *watts) { return smc_read('PSTR', watts) && *watts > 0 && *watts < 1000; }

// MARK: 电池

static io_object_t battery(void) {
    static io_object_t found; static bool looked;
    if (!looked) { looked = true; found = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery")); }
    return found;
}

static int64_t property(io_object_t o, CFStringRef key) {
    int64_t v = 0; CFTypeRef p = IORegistryEntryCreateCFProperty(o, key, NULL, 0);
    if (!p) return 0;
    if (CFGetTypeID(p) == CFNumberGetTypeID()) CFNumberGetValue(p, kCFNumberSInt64Type, &v);
    else if (CFGetTypeID(p) == CFBooleanGetTypeID()) v = CFBooleanGetValue(p);
    CFRelease(p);
    return v;
}

bool has_battery(void) { return battery() && property(battery(), CFSTR("BatteryInstalled")); }

bool battery_level(double *share) {
    io_object_t b = battery();
    double most = b ? property(b, CFSTR("MaxCapacity")) : 0;
    if (most <= 0) return false;
    *share = fmin(1, property(b, CFSTR("CurrentCapacity")) / most);
    return true;
}

bool battery_detail(Battery *out) {
    *out = (Battery){ .minutes = -1 };
    io_object_t b = battery();
    if (!b || !battery_level(&out->level)) return false;
    double design = property(b, CFSTR("DesignCapacity")), now = property(b, CFSTR("NominalChargeCapacity"));
    CFDictionaryRef inner = IORegistryEntryCreateCFProperty(b, CFSTR("BatteryData"), NULL, 0);          // 新系统把这两个数挪到了里面
    if (inner) {
        if (CFGetTypeID(inner) == CFDictionaryGetTypeID()) { if (design <= 0) design = number(inner, CFSTR("DesignCapacity")); if (now <= 0) now = number(inner, CFSTR("NominalChargeCapacity")); }
        CFRelease(inner);
    }
    if (design > 0 && now > 0) out->health = fmin(1, now / design);
    out->cycles = (int)property(b, CFSTR("CycleCount"));
    out->external = property(b, CFSTR("ExternalConnected")); out->charging = property(b, CFSTR("IsCharging")); out->full = property(b, CFSTR("FullyCharged"));
    int64_t minutes = property(b, CFSTR("TimeRemaining"));
    if (minutes > 0 && minutes < 65535 && (out->charging || !out->external)) out->minutes = (int)minutes;
    out->flow = property(b, CFSTR("Voltage")) / 1e3 * (double)property(b, CFSTR("Amperage")) / 1e3;
    if (!smc_read('PDTR', &out->input) || out->input < 0) out->input = 0;
    if (!smc_read('TB0T', &out->celsius) || out->celsius < -20 || out->celsius > 100) out->celsius = 0;
    CFDictionaryRef adapter = IORegistryEntryCreateCFProperty(b, CFSTR("AdapterDetails"), NULL, 0);
    if (adapter) { if (out->external && CFGetTypeID(adapter) == CFDictionaryGetTypeID()) out->adapter = (int)number(adapter, CFSTR("Watts")); CFRelease(adapter); }
    return true;
}
