#pragma once
#include <stdbool.h>
#include <stdint.h>

// 历史记录和提醒时机。纯逻辑，便于测试。

enum { FineSeconds = 2, FineCount = 300, CoarseCount = 360, CoarseEvery = 15 };        // 每 2 秒一点共 10 分钟；每 30 秒一点共 3 小时，与采样间隔无关

typedef struct { uint8_t user, system, memory, level; } Tick;        // 前三项以 250 为满
typedef struct {
    Tick fine[FineCount], coarse[CoarseCount];
    int fineUsed, coarseUsed;
    int pending, worst; double sums[3];             // 正在凑的一个粗点
    int seen, seenLevel; double seenSums[3], slot;  // 正在凑的一个细点，slot 是它的起点
    double last;
} History;

void history_add(History *h, double user, double system, double memory, int level, double now);
/// 写成十六进制，旧的在前。out 至少 count * 8 + 1 字节。
void history_hex(const Tick *points, int used, char *out);

typedef struct { int announced; double tightSince, calmSince, last, previous; } Alarm;
/// 每次采样调用一次，返回此刻是否该弹出提醒。
bool alarm_step(Alarm *a, int level, double now);
