#include "sample.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <dlfcn.h>
#include <errno.h>
#include <libgen.h>
#include <libproc.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

extern char **environ;
static mach_port_t host(void) { static mach_port_t h; return h ? h : (h = mach_host_self()); }

// MARK: 总负载

bool sample_cpu(CPULoad *out) {
    static host_cpu_load_info_data_t last; static bool primed;
    host_cpu_load_info_data_t now;
    mach_msg_type_number_t count = HOST_CPU_LOAD_INFO_COUNT;
    if (host_statistics(host(), HOST_CPU_LOAD_INFO, (host_info_t)&now, &count)) return false;
    uint32_t d[CPU_STATE_MAX]; uint64_t total = 0;                 // 计数会回绕，用无符号相减
    for (int i = 0; i < CPU_STATE_MAX; i++) { d[i] = now.cpu_ticks[i] - last.cpu_ticks[i]; total += d[i]; }
    bool valid = primed && total > 0;
    last = now; primed = true;
    if (valid) *out = (CPULoad){ (double)((uint64_t)d[CPU_STATE_USER] + d[CPU_STATE_NICE]) / total, (double)d[CPU_STATE_SYSTEM] / total };
    return valid;
}

// MARK: 内存

static uint64_t physical_memory(void) {
    static uint64_t bytes;
    if (!bytes) { size_t size = sizeof bytes; sysctlbyname("hw.memsize", &bytes, &size, NULL, 0); }
    return bytes;
}

bool sample_memory(Memory *out) {
    vm_statistics64_data_t v;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    if (host_statistics64(host(), HOST_VM_INFO64, (host_info64_t)&v, &count)) return false;
    uint64_t page = vm_kernel_page_size, total = physical_memory();
    uint64_t cached = ((uint64_t)v.purgeable_count + v.external_page_count) * page;
    uint64_t busy = ((uint64_t)v.active_count + v.inactive_count + v.speculative_count + v.wire_count + v.compressor_page_count) * page;
    Memory m = { .total = total, .cached = cached, .wired = (uint64_t)v.wire_count * page, .compressed = (uint64_t)v.compressor_page_count * page };
    m.used = busy > cached ? busy - cached : 0;
    if (m.used > total) m.used = total;
    m.app = m.used > m.wired + m.compressed ? m.used - m.wired - m.compressed : 0;
    m.available = total - m.used;
    struct xsw_usage swap; size_t size = sizeof swap;
    if (!sysctlbyname("vm.swapusage", &swap, &size, NULL, 0)) { m.swapUsed = swap.xsu_used; m.swapTotal = swap.xsu_total; }
    int level = 0, freePercent = 0;
    size = sizeof level; if (sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, NULL, 0) || !level) level = 1;
    size = sizeof freePercent; if (!sysctlbyname("kern.memorystatus_level", &freePercent, &size, NULL, 0)) m.pressure = 1 - freePercent / 100.0;
    m.level = level;
    *out = m;
    return true;
}

// MARK: 核心

static void core_loads(CPUDetail *d) {
    static uint32_t last[MaxCores][CPU_STATE_MAX];
    natural_t cores = 0; processor_info_array_t info; mach_msg_type_number_t count;
    if (host_processor_info(host(), PROCESSOR_CPU_LOAD_INFO, &cores, &info, &count)) return;
    d->cores = cores < MaxCores ? cores : MaxCores;
    for (int c = 0; c < d->cores; c++) {
        uint32_t *t = (uint32_t *)info + c * CPU_STATE_MAX; uint64_t total = 0; uint32_t idle = t[CPU_STATE_IDLE] - last[c][CPU_STATE_IDLE];
        for (int i = 0; i < CPU_STATE_MAX; i++) { total += (uint32_t)(t[i] - last[c][i]); last[c][i] = t[i]; }
        d->load[c] = total ? 1 - (double)idle / total : 0;
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, count * sizeof(integer_t));
}

/// 每个核心属于哪一类：设备树里每个 cpu 节点写着 cluster-type（E 为能效，其余为性能）。
static void clusters(CPUDetail *d) {
    static int of[MaxCores], levels; static char names[MaxClusters][24];
    if (!levels) {
        size_t size = sizeof levels;
        if (sysctlbyname("hw.nperflevels", &levels, &size, NULL, 0) || levels < 1) levels = 1;
        if (levels > MaxClusters) levels = MaxClusters;
        int counts[MaxClusters] = {0};
        for (int i = 0; i < levels; i++) {
            char key[48];
            snprintf(key, sizeof key, "hw.perflevel%d.name", i); size = sizeof names[i]; sysctlbyname(key, names[i], &size, NULL, 0);
            snprintf(key, sizeof key, "hw.perflevel%d.logicalcpu", i); size = sizeof counts[i]; sysctlbyname(key, &counts[i], &size, NULL, 0);
        }
        for (int c = 0; c < MaxCores; c++) of[c] = -1;
        io_iterator_t it = 0;
        IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOPlatformDevice"), &it);
        for (io_object_t o; (o = IOIteratorNext(it)); IOObjectRelease(o)) {
            CFTypeRef type = IORegistryEntryCreateCFProperty(o, CFSTR("cluster-type"), NULL, 0), cpu = IORegistryEntryCreateCFProperty(o, CFSTR("logical-cpu-id"), NULL, 0);
            if (type && cpu && CFGetTypeID(type) == CFDataGetTypeID() && CFDataGetLength(type) >= 1) {
                int id = -1;
                if (CFGetTypeID(cpu) == CFNumberGetTypeID()) CFNumberGetValue(cpu, kCFNumberIntType, &id);
                else if (CFGetTypeID(cpu) == CFDataGetTypeID() && CFDataGetLength(cpu) >= 4) memcpy(&id, CFDataGetBytePtr(cpu), 4);
                if (id >= 0 && id < MaxCores) of[id] = CFDataGetBytePtr(type)[0] == 'E' ? levels - 1 : 0;
            }
            if (type) CFRelease(type);
            if (cpu) CFRelease(cpu);
        }
        if (it) IOObjectRelease(it);
        // 查不到时按 Apple 芯片的编号习惯：能效核心在前
        int next = 0;
        for (int level = levels - 1; level >= 0; level--) for (int k = 0; k < counts[level] && next < MaxCores; k++, next++) if (of[next] < 0) of[next] = level;
    }
    d->clusters = levels;
    memcpy(d->name, names, sizeof names);
    int n[MaxClusters] = {0};
    for (int c = 0; c < d->cores; c++) {
        int k = of[c] < 0 ? 0 : of[c];
        d->cluster[c] = k; d->clusterLoad[k] += d->load[c]; n[k]++;
    }
    for (int k = 0; k < levels; k++) if (n[k]) d->clusterLoad[k] /= n[k];
}

// MARK: 频率
// 系统记录每个核心在各档频率停留了多久，乘上频率表求平均（只算没有闲置的时间）。

typedef const void *Channels;
static struct {
    CFDictionaryRef (*samples)(void *, CFMutableDictionaryRef, CFTypeRef);
    CFDictionaryRef (*delta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    CFStringRef (*name)(CFDictionaryRef);
    int (*count)(CFDictionaryRef);
    CFStringRef (*state)(CFDictionaryRef, int);
    int64_t (*residency)(CFDictionaryRef, int);
    void *subscription; CFMutableDictionaryRef channels; CFDictionaryRef last;
    double table[2][64]; int steps[2];          // 0 性能，1 能效；GHz
} report;

static int load_table(io_object_t pmgr, CFStringRef key, double *out) {
    CFDataRef data = IORegistryEntryCreateCFProperty(pmgr, key, NULL, 0);
    if (!data) return 0;
    int n = 0;
    for (CFIndex i = 0; i + 8 <= CFDataGetLength(data) && n < 64; i += 8) {
        uint32_t raw; memcpy(&raw, CFDataGetBytePtr(data) + i, 4);
        if (raw) out[n++] = raw > 100000000 ? raw / 1e9 : raw / 1e6;        // 新芯片以 kHz 记，旧的以 Hz 记
    }
    CFRelease(data);
    return n;
}

static bool open_report(void) {
    static int state;
    if (state) return state > 0;
    state = -1;
    void *lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW);
    CFDictionaryRef (*copy)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t) = lib ? dlsym(lib, "IOReportCopyChannelsInGroup") : NULL;
    void *(*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef) = lib ? dlsym(lib, "IOReportCreateSubscription") : NULL;
    #define LOAD(field, symbol) if (!lib || !(*(void **)&report.field = dlsym(lib, symbol))) return false;
    LOAD(samples, "IOReportCreateSamples") LOAD(delta, "IOReportCreateSamplesDelta") LOAD(name, "IOReportChannelGetChannelName")
    LOAD(count, "IOReportStateGetCount") LOAD(state, "IOReportStateGetNameForIndex") LOAD(residency, "IOReportStateGetResidency")
    if (!copy || !subscribe) return false;
    CFDictionaryRef channels = copy(CFSTR("CPU Stats"), CFSTR("CPU Core Performance States"), 0, 0, 0);
    if (!channels) return false;
    CFMutableDictionaryRef wanted = CFDictionaryCreateMutableCopy(NULL, 0, channels);
    CFRelease(channels);
    report.subscription = subscribe(NULL, wanted, &report.channels, 0, NULL);
    CFRelease(wanted);
    if (!report.subscription || !report.channels) return false;
    io_iterator_t it = 0;
    IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &it);
    for (io_object_t o; (o = IOIteratorNext(it)); IOObjectRelease(o)) {
        io_name_t name;
        if (IORegistryEntryGetName(o, name) || strcmp(name, "pmgr")) continue;
        report.steps[0] = load_table(o, CFSTR("voltage-states5-sram"), report.table[0]);
        report.steps[1] = load_table(o, CFSTR("voltage-states1-sram"), report.table[1]);
    }
    if (it) IOObjectRelease(it);
    if (!report.steps[0] || !report.steps[1]) return false;
    state = 1;
    return true;
}

static void frequencies(CPUDetail *d) {
    if (!open_report()) return;
    CFDictionaryRef now = report.samples(report.subscription, report.channels, NULL);
    if (!now) return;
    CFDictionaryRef delta = report.last ? report.delta(report.last, now, NULL) : NULL;
    if (report.last) CFRelease(report.last);
    report.last = now;
    if (!delta) return;
    double weighted[2] = {0}, busy[2] = {0};
    CFArrayRef list = CFDictionaryGetValue(delta, CFSTR("IOReportChannels"));
    for (CFIndex i = 0; list && i < CFArrayGetCount(list); i++) {
        CFDictionaryRef channel = CFArrayGetValueAtIndex(list, i);
        char name[32] = "";
        CFStringRef n = report.name(channel);
        if (n) CFStringGetCString(n, name, sizeof name, kCFStringEncodingUTF8);
        int kind = name[0] == 'E' ? 1 : 0, step = 0, count = report.count(channel);
        for (int s = 0; s < count; s++) {
            CFStringRef state = report.state(channel, s);
            if (!state || CFStringHasPrefix(state, CFSTR("IDLE")) || CFStringHasPrefix(state, CFSTR("DOWN")) || CFStringHasPrefix(state, CFSTR("OFF"))) continue;
            if (step >= report.steps[kind]) break;
            int64_t time = report.residency(channel, s);
            double GHz = report.table[kind][step++];
            if (time <= 0) continue;                                     // 跨过睡眠时可能是负数
            weighted[kind] += time * GHz;
            busy[kind] += time;
        }
    }
    CFRelease(delta);
    if (busy[0] > 0) d->clusterGHz[0] = weighted[0] / busy[0];
    if (d->clusters > 1 && busy[1] > 0) d->clusterGHz[d->clusters - 1] = weighted[1] / busy[1];
    if (busy[0] + busy[1] > 0) d->GHz = (weighted[0] + weighted[1]) / (busy[0] + busy[1]);
}

// MARK: 温度
// 系统管理控制器里以 Tp、Te 开头的是各核心旁边的传感器。

typedef struct {
    uint32_t key; struct { uint8_t major, minor, build, reserved; uint16_t release; } version;
    struct { uint16_t version, length; uint32_t cpu, gpu, memory; } limits;
    struct { uint32_t size, type; uint8_t attributes; } info;
    uint8_t result, status, command; uint32_t index; uint8_t bytes[32];
} SMCMessage;
static io_connect_t smc;

static bool smc_call(SMCMessage *in, SMCMessage *out) {
    size_t size = sizeof *out;
    memset(out, 0, sizeof *out);
    return IOConnectCallStructMethod(smc, 2, in, sizeof *in, out, &size) == kIOReturnSuccess && out->result == 0;
}

static bool smc_float(uint32_t key, float *value) {
    SMCMessage in = { .key = key, .info.size = 4, .command = 5 }, out;
    if (!smc_call(&in, &out)) return false;
    memcpy(value, out.bytes, 4);
    return *value > 5 && *value < 130;
}

static void temperatures(CPUDetail *d) {
    static uint32_t keys[64]; static int count = -1;
    if (count < 0) {
        count = 0;
        io_service_t service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
        if (!service || IOServiceOpen(service, mach_task_self(), 0, &smc)) { if (service) IOObjectRelease(service); return; }
        IOObjectRelease(service);
        SMCMessage in = { .key = '#KEY', .info.size = 4, .command = 5 }, out;
        if (!smc_call(&in, &out)) return;
        uint32_t total = (uint32_t)out.bytes[0] << 24 | out.bytes[1] << 16 | out.bytes[2] << 8 | out.bytes[3];
        // 键按字母排序：二分找到 Te 的起点，不必问遍两千多个
        uint32_t low = 0, high = total;
        while (low < high) {
            uint32_t middle = (low + high) / 2;
            in = (SMCMessage){ .command = 8, .index = middle };
            if (!smc_call(&in, &out)) break;
            if (out.key < 'Te00') low = middle + 1; else high = middle;
        }
        for (uint32_t i = low; i < total && count < 64; i++) {
            in = (SMCMessage){ .command = 8, .index = i };
            if (!smc_call(&in, &out)) break;
            uint32_t key = out.key, kind = key >> 16;
            if (kind > 'Tp') break;
            if (kind != 'Te' && kind != 'Tp') continue;
            in = (SMCMessage){ .key = key, .command = 9 };
            float value;
            if (smc_call(&in, &out) && out.info.type == 'flt ' && out.info.size == 4 && smc_float(key, &value)) keys[count++] = key;
        }
    }
    double sum = 0; int n = 0;
    for (int i = 0; i < count; i++) {
        float value;
        if (!smc_float(keys[i], &value)) continue;
        sum += value; n++;
        if (value > d->hottest) d->hottest = value;
    }
    if (n) d->celsius = sum / n;
}

void sample_cpu_detail(CPUDetail *out) {
    memset(out, 0, sizeof *out);
    core_loads(out);
    clusters(out);
    frequencies(out);
    temperatures(out);
    getloadavg(out->average, 3);
    struct timeval boot = {0}; size_t size = sizeof boot;
    sysctlbyname("kern.boottime", &boot, &size, NULL, 0);
    out->boot = boot.tv_sec;
}

// MARK: 进程

/// 运行系统自带的命令，逐行读输出。
static void each_line(char *const argv[], void (^line)(char *)) {
    int ends[2]; pid_t pid;
    if (pipe(ends)) return;
    posix_spawn_file_actions_t actions;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, ends[1], 1);
    posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", 0, 0);
    posix_spawn_file_actions_addopen(&actions, 2, "/dev/null", 1, 0);
    posix_spawnattr_t attributes;
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_CLOEXEC_DEFAULT);
    int error = posix_spawn(&pid, argv[0], &actions, &attributes, argv, (char *[]){ "LC_ALL=C", NULL });
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    close(ends[1]);
    if (error) { close(ends[0]); return; }
    FILE *f = fdopen(ends[0], "r");
    char text[512];
    while (f && fgets(text, sizeof text, f)) line(text);
    if (f) fclose(f); else close(ends[0]);
    while (waitpid(pid, NULL, 0) < 0 && errno == EINTR) {}
}

typedef struct { pid_t pid; uint64_t started, time; } Previous;            // 上次的累计 CPU 时间
typedef struct { pid_t pid; uint64_t memory; } Foreign;
static int by_pid(const void *a, const void *b) { pid_t x = *(const pid_t *)a, y = *(const pid_t *)b; return (x > y) - (x < y); }

int sample_processes(bool quick, ProcessSample **out) {
    static Previous *previous; static int previousCount; static uint64_t previousAt;
    static Foreign *foreign; static int foreignCount; static uint64_t foreignAt;
    static int (*responsible)(pid_t); static bool looked;
    if (!looked) { looked = true; *(void **)&responsible = dlsym(RTLD_DEFAULT, "responsibility_get_pid_responsible_for_pid"); }
    static mach_timebase_info_data_t base;
    if (!base.denom) mach_timebase_info(&base);

    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!quick && (!foreignAt || now - foreignAt > 12 * NSEC_PER_SEC)) {               // top 较费，系统进程的内存变化也慢，十几秒看一次
        foreignAt = now;
        __block Foreign *list = NULL; __block int count = 0, capacity = 0; __block bool body = false;
        each_line((char *[]){ "/usr/bin/top", "-l", "1", "-stats", "pid,mem", NULL }, ^(char *text) {
            if (!strncmp(text, "PID", 3)) { body = true; return; }
            char *end; long pid = strtol(text, &end, 10);
            if (!body || end == text) return;
            double value = strtod(end, &end);
            uint64_t unit = *end == 'K' ? 1ull << 10 : *end == 'M' ? 1ull << 20 : *end == 'G' ? 1ull << 30 : 1;
            if (count == capacity) list = reallocf(list, (capacity = capacity ? capacity * 2 : 1024) * sizeof *list);
            if (list) list[count++] = (Foreign){ (pid_t)pid, value * unit };
        });
        free(foreign);
        foreign = list; foreignCount = list ? count : 0;
        qsort(foreign, foreignCount, sizeof *foreign, by_pid);
    }

    int bytes = proc_listallpids(NULL, 0);
    int capacity = bytes + 256;
    pid_t *pids = malloc(capacity * sizeof *pids);
    int total = proc_listallpids(pids, capacity * sizeof *pids);
    if (total <= 0) { free(pids); *out = NULL; return 0; }
    ProcessSample *list = calloc(total + 1, sizeof *list);
    Previous *next = calloc(total + 1, sizeof *next);
    __block int n = 0; int kept = 0;
    now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    for (int i = 0; i < total; i++) {
        struct rusage_info_v4 r;
        if (pids[i] <= 0 || proc_pid_rusage(pids[i], RUSAGE_INFO_V4, (rusage_info_t *)&r)) continue;
        uint64_t time = (r.ri_user_time + r.ri_system_time) * base.numer / base.denom;
        ProcessSample p = { .pid = pids[i], .uid = getuid(), .memory = r.ri_phys_footprint, .cpu = -1, .started = r.ri_proc_start_abstime };
        Previous *old = bsearch(&pids[i], previous, previousCount, sizeof *previous, by_pid);
        if (old && old->started == p.started && now > previousAt && time >= old->time) p.cpu = (double)(time - old->time) / (now - previousAt);
        next[kept++] = (Previous){ pids[i], p.started, time };
        list[n++] = p;
    }
    free(pids);
    qsort(next, kept, sizeof *next, by_pid);
    free(previous);
    previous = next; previousCount = kept; previousAt = now;

    int room = total;
    __block bool header = true;
    if (!quick) each_line((char *[]){ "/bin/ps", "-axo", "pid,ppid,uid,pcpu", NULL }, ^(char *text) {
        if (header) { header = false; return; }
        int pid, parent; unsigned uid; float cpu;
        if (sscanf(text, "%d %d %u %f", &pid, &parent, &uid, &cpu) != 4) return;
        Previous *mine = bsearch(&pid, previous, previousCount, sizeof *previous, by_pid);
        if (mine) {
            for (int i = 0; i < n; i++) if (list[i].pid == pid) { list[i].parent = parent; list[i].uid = uid; break; }
        } else if (n < room) {
            Foreign *f = bsearch(&pid, foreign, foreignCount, sizeof *foreign, by_pid);
            if (f || pid == 0) list[n++] = (ProcessSample){ .pid = pid, .parent = parent, .uid = uid, .cpu = cpu / 100, .memory = f ? f->memory : 0 };
        }
    });
    for (int i = 0; i < n; i++) {
        int r = responsible && list[i].pid > 0 ? responsible(list[i].pid) : 0;
        list[i].responsible = r > 0 ? r : list[i].pid;
    }
    *out = list;
    return n;
}

bool process_describe(pid_t pid, char *path, int pathSize, char *script, int scriptSize) {
    script[0] = path[0] = 0;
    if (pid == 0) { strlcpy(path, "kernel_task", pathSize); return true; }
    char full[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath(pid, full, sizeof full) <= 0) {
        if (proc_name(pid, full, sizeof full) <= 0) return false;
    }
    strlcpy(path, full, pathSize);
    const char *name = strrchr(full, '/'); name = name ? name + 1 : full;
    static const char *hosts[] = { "python", "node", "ruby", "perl", "java", "bun", "deno", "bash", "zsh", "sh", "uv", NULL };
    bool interpreter = false;
    for (int i = 0; hosts[i]; i++) interpreter |= i < 7 ? !strncasecmp(name, hosts[i], strlen(hosts[i])) : !strcmp(name, hosts[i]);
    if (!interpreter) return true;
    int mib[3] = { CTL_KERN, KERN_PROCARGS2, pid }; size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) || size < 8) return true;
    char *buffer = calloc(1, size + 1);
    if (!sysctl(mib, 3, buffer, &size, NULL, 0) && size > sizeof(int)) {
        int argc; memcpy(&argc, buffer, sizeof argc);
        char *p = buffer + sizeof argc, *end = buffer + size;
        p += strnlen(p, end - p); while (p < end && !*p) p++;               // 跳过可执行文件路径和填充
        for (int i = 0; i < argc && p < end; i++, p += strnlen(p, end - p) + 1) {
            if (!i) continue;
            // 只取脚本名或模块名，不显示其余参数，里面可能有密钥
            if (!strcmp(p, "-m") && i + 1 < argc) { char *module = p + 3; if (module < end) strlcpy(script, module, scriptSize); break; }
            if (!strcmp(p, "-c") || !strcmp(p, "-e") || !strcmp(p, "-lc")) break;
            if (*p == '-') continue;
            const char *slash = strrchr(p, '/');
            strlcpy(script, slash ? slash + 1 : p, scriptSize);
            break;
        }
    }
    free(buffer);
    return true;
}

bool process_alive(pid_t pid, uint64_t started) {
    struct rusage_info_v4 r;
    return pid > 1 && !proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&r) && r.ri_proc_start_abstime == started && r.ri_proc_exit_abstime == 0;
}

int process_signal(pid_t pid, uint64_t started, int signal) { return process_alive(pid, started) ? kill(pid, signal) : ESRCH; }
