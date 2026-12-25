#pragma once
#include <stdbool.h>
#include <stdint.h>
#include <sys/types.h>

// 读取 CPU、内存和进程的各项数据。后台只用前两个函数，其余在面板打开时才调用。

typedef struct { double user, system; } CPULoad;        // 占比 0–1
/// 距上次调用以来的平均负载。第一次返回 false。
bool sample_cpu(CPULoad *out);

typedef struct {
    uint64_t total, used, app, wired, compressed, available, cached, swapUsed, swapTotal;
    double pressure;         // 0–1，系统给出的内存压力
    int level;               // 1 正常，2 偏紧，4 告急
} Memory;
bool sample_memory(Memory *out);

enum { MaxCores = 64, MaxClusters = 4 };
typedef struct {
    int cores;
    double load[MaxCores];              // 各核心负载 0–1，按系统编号
    int cluster[MaxCores];              // 属于哪一类
    int clusters;
    char name[MaxClusters][24];         // 系统给的名字，如 Super、Efficiency
    double clusterLoad[MaxClusters], clusterGHz[MaxClusters];      // 频率读不到时为 0
    double GHz;
    double celsius, hottest;            // 核心平均和最热的一个，读不到时为 0
    double average[3];                  // 1、5、15 分钟平均负载
    time_t boot;
} CPUDetail;
void sample_cpu_detail(CPUDetail *out);

typedef struct {
    pid_t pid, responsible, parent;
    uid_t uid;
    uint64_t memory;         // 字节，与“活动监视器”的“内存”一列口径相同
    double cpu;              // 1 = 占满一个核心；还算不出时为 -1
    double read, write;      // 每秒读写的字节；系统进程读不到，为 -1
    uint64_t touched;        // 启动以来一共读写了多少字节，读不到时为 0
    double watts;            // 处理器花在它身上的功率，读不到时为 -1
    uint64_t started;
} ProcessSample;
/// 本用户的进程直接读；别的用户的进程（系统进程）要借 ps 和 top 才读得到。quick 时跳过后者。
/// 返回个数，out 由调用者 free。只能在同一个线程上调用。
int sample_processes(bool quick, ProcessSample **out);
/// 它算在谁名下，如浏览器的各个子进程都算浏览器的。
pid_t process_responsible(pid_t pid);
/// 进程的可执行文件路径；脚本解释器另外给出脚本名。
bool process_describe(pid_t pid, char *path, int pathSize, char *script, int scriptSize);
/// 核对仍是同一个进程（进程号会被重复使用）后才发信号。
int process_signal(pid_t pid, uint64_t started, int signal);
bool process_alive(pid_t pid, uint64_t started);
