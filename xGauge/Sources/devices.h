#pragma once
#include <stdbool.h>
#include <stdint.h>

// 硬盘、网络、GPU、风扇、电池。都只读系统已经记好的数，一次不到一毫秒。
// 速度是距上次调用以来的平均，第一次调用、或隔了太久时返回 false。

typedef struct { double in, out; } Rates;        // 每秒字节：网络是下载、上传，硬盘是读、写
bool sample_network(Rates *rates);
bool sample_disk(Rates *rates);
typedef struct { uint64_t in, out; } Traffic;
Traffic network_traffic(void);                   // 开机以来

bool disk_space(double *left, double *total);    // 启动盘，字节
typedef struct { char path[256]; double left, total; } Volume;
int external_volumes(Volume *out, int room);     // 外接盘，不含安装包

bool sample_gpu(double *share);
typedef struct { int count; double rpm[4], most[4]; } Fans;
bool sample_fans(Fans *out);
bool system_power(double *watts);                // 整机此刻的功耗

bool has_battery(void);
bool battery_level(double *share);
typedef struct {
    double level, health;            // 0–1，health 是还剩原来的多少
    int cycles, minutes;             // minutes：充满或用完还要多久，没算出来时为 -1
    bool external, charging, full;
    double flow;                     // 充进电池为正，放电为负，瓦
    double input;                    // 从电源取的瓦数
    int adapter;                     // 充电器的额定瓦数，没接时为 0
    double celsius;
} Battery;
bool battery_detail(Battery *out);
