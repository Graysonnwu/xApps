#pragma once
#import "metric.h"
#include <stdbool.h>

// 历史记录和提醒时机。纯逻辑，便于测试。

enum { FineSeconds = 2, FineCount = 300, CoarseCount = 360, CoarseEvery = 15 };        // 每 2 秒一点共 10 分钟；每 30 秒一点共 3 小时，与采样间隔无关

typedef struct { _Float16 v[SeriesCount]; } Tick;        // 次序见 Series，没有数据是 NaN
typedef struct { double sum[SeriesCount]; int count[SeriesCount]; } Pile;      // 正在凑的一个点
typedef struct {
    Tick fine[FineCount], coarse[CoarseCount];
    int fineUsed, coarseUsed;
    int pending; Pile thick;             // 正在凑的一个粗点
    double slot; Pile thin;              // 正在凑的一个细点，slot 是它的起点
    double last;
} History;

void history_add(History *h, const double v[SeriesCount], double now);

typedef struct { int announced; double tightSince, calmSince, last, previous; } Alarm;
/// 每次采样调用一次，返回此刻是否该弹出提醒。
bool alarm_step(Alarm *a, int level, double now);
