// clang -fblocks Sources/history.c Tests/history_test.c -o /tmp/h && /tmp/h
#include "../Sources/history.h"
#include <stdio.h>
#include <string.h>
static int failed;
#define CHECK(name, cond) do { bool ok = (cond); printf("%s %s\n", ok ? "PASS" : "FAIL", name); failed += !ok; } while (0)
int main(void) {
    static History h; double t = 100;
    for (int i = 0; i < 400; i++, t += 2) history_add(&h, 0.1, 0.1, i / 400.0, i == 395 ? 2 : 1, t);
    CHECK("细的只留最近 10 分钟", h.fineUsed == FineCount && h.fine[FineCount - 1].memory == 249 && h.fine[0].memory == 63);
    CHECK("粗的每 30 秒一点", h.coarseUsed == 400 / CoarseEvery && h.coarse[0].memory == 4);
    char hex[FineCount * 8 + 1]; history_hex(h.fine, 1, hex); CHECK("十六进制", !strcmp(hex, "19193f01"));
    history_add(&h, 0, 0, 0, 1, t + 60); CHECK("睡一小会：细的重来，粗的保留", h.fineUsed == 1 && h.coarseUsed == 26);
    history_add(&h, 0, 0, 0, 1, t + 2000); CHECK("睡很久：都重来", h.fineUsed == 1 && h.coarseUsed == 0);
    static History quick, slow;
    for (int i = 0; i < 120; i++) history_add(&quick, i % 2 ? 0.2 : 0.4, 0, 0.5, 1, 10 + i);
    CHECK("每秒采样：两次合成一点取平均", quick.fineUsed >= 60 && quick.fineUsed <= 61 && quick.fine[30].user == 75 && quick.coarseUsed == 4);
    for (int i = 0; i < 24; i++) history_add(&slow, 0.1, 0, 0.5, 1, 10 + i * 5);
    CHECK("每 5 秒采样：时间轴长度不变", slow.fineUsed >= 57 && slow.fineUsed <= 60);
    history_add(&h, 2, -1, 0.5, 1, t + 2002); CHECK("越界值收回范围内", h.fine[1].user == 250 && h.fine[1].system == 0);
    // 每 2 秒一次，持续若干秒，返回提醒了几次
    __block Alarm a = {0}; __block double now = 1000;
    int (^run)(int, int) = ^(int level, int seconds) { int n = 0; for (int i = 0; i < seconds; i += 2, now += 2) n += alarm_step(&a, level, now); return n; };
    CHECK("一闪而过不提醒", run(2, 2) + run(1, 10) + run(2, 2) + run(1, 10) == 0);
    CHECK("持续偏紧只提醒一次", run(2, 900) == 1);
    CHECK("升到告急再提醒一次", run(4, 300) == 1);
    CHECK("在告急和偏紧之间短暂来回不重复", run(2, 30) + run(4, 30) + run(2, 30) + run(4, 30) == 0);
    CHECK("降回偏紧一阵后再次告急会提醒", run(2, 120) == 0 && run(4, 10) == 1);
    CHECK("短暂回落不重复提醒", run(1, 30) + run(4, 30) == 0);
    run(1, 90); CHECK("十分钟内又一次偏紧不打扰", run(2, 60) == 0);
    CHECK("但告急照样提醒", run(4, 10) == 1);
    run(1, 700); CHECK("过了很久再偏紧会提醒", run(2, 10) == 1);
    run(1, 700); run(2, 2); now += 8000; CHECK("睡醒时的单次毛刺不提醒", run(2, 2) + run(1, 10) == 0);
    printf(failed ? "失败 %d 项\n" : "全部通过\n", failed); return failed;
}
