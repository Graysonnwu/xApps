// clang Sources/sample.c Tests/sample_test.c -framework IOKit -framework CoreFoundation -o /tmp/s && /tmp/s
#include "../Sources/sample.h"
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
static double ms(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e6; }
int main(void) {
    CPULoad c; Memory m; CPUDetail d; ProcessSample *p;
    sample_cpu(&c); double t = ms(); sample_cpu_detail(&d); printf("首次明细 %.0f ms\n", ms() - t); free((t = ms(), sample_processes(false, &p), printf("首次进程 %.0f ms\n", ms() - t), p));
    sleep(2);
    sample_cpu(&c); sample_memory(&m); t = ms(); sample_cpu_detail(&d); double a = ms() - t; t = ms(); int n = sample_processes(false, &p); printf("明细 %.1f ms，进程 %.1f ms\n", a, ms() - t);
    printf("CPU 用户 %.1f%% 系统 %.1f%%\n", c.user * 100, c.system * 100);
    printf("内存 已用 %.0f%% %.2f App %.2f 联动 %.2f 压缩 %.2f 可用 %.2f 缓存 %.2f 交换 %.2f/%.2f 压力 %.0f%% 级别 %d\n", 100.0 * m.used / m.total, m.used / 1073741824.0, m.app / 1073741824.0, m.wired / 1073741824.0, m.compressed / 1073741824.0, m.available / 1073741824.0, m.cached / 1073741824.0, m.swapUsed / 1073741824.0, m.swapTotal / 1073741824.0, m.pressure * 100, m.level);
    for (int i = 0; i < d.cores; i++) printf("核%d[%s] %.0f%%  ", i, d.name[d.cluster[i]], d.load[i] * 100);
    printf("\n"); for (int k = 0; k < d.clusters; k++) printf("%s %.0f%% %.2f GHz  ", d.name[k], d.clusterLoad[k] * 100, d.clusterGHz[k]);
    printf("总 %.2f GHz 温度 %.1f 最热 %.1f 负载 %.2f %.2f %.2f\n", d.GHz, d.celsius, d.hottest, d.average[0], d.average[1], d.average[2]);
    for (int r = 0; r < 6; r++) { int b = r; for (int i = r; i < n; i++) if (p[i].memory > p[b].memory) b = i; ProcessSample x = p[b]; p[b] = p[r]; p[r] = x; char path[1024], s[128]; process_describe(x.pid, path, 1024, s, 128); printf("%6d 归 %6d %7.0f MB %6.1f%% %s %s\n", x.pid, x.responsible, x.memory / 1048576.0, x.cpu * 100, strrchr(path, '/') ? strrchr(path, '/') + 1 : path, s); }
    pid_t child = fork(); if (!child) { for (;;) pause(); }
    free(p); n = sample_processes(false, &p); uint64_t started = 0; for (int i = 0; i < n; i++) if (p[i].pid == child) started = p[i].started;
    printf("%s 进程号对不上时不发信号\n", process_signal(child, started + 1, SIGTERM) && process_alive(child, started) ? "PASS" : "FAIL");
    process_signal(child, started, SIGTERM); usleep(200000); printf("%s 能结束指定进程\n", !process_alive(child, started) ? "PASS" : "FAIL");
}
