// 历史记录和提醒时机。运行：Tests/run.sh
#include "../Sources/history.h"
#include <stdio.h>
static int failed;
#define CHECK(name, cond) do { bool ok = (cond); printf("%s %s\n", ok ? "PASS" : "FAIL", name); failed += !ok; } while (0)
static bool near(double a, double b) { return fabs(a - b) < 0.002; }
/// 只填几项，其余没有数据。
static void add(History *h, double user, double memory, double level, double down, double now) {
    double v[SeriesCount]; for (int i = 0; i < SeriesCount; i++) v[i] = NAN;
    v[SeriesUser] = user; v[SeriesMemory] = memory; v[SeriesLevel] = level; v[SeriesDown] = down;
    history_add(h, v, now);
}
int main(void) {
    static History h; double t = 100;
    for (int i = 0; i < 400; i++, t += 2) add(&h, 0.1, i / 400.0, i == 395 ? 2 : 1, i < 30 ? NAN : 3, t);
    CHECK("细的只留最近 10 分钟", h.fineUsed == FineCount && near(h.fine[FineCount - 1].v[SeriesMemory], 399 / 400.0) && near(h.fine[0].v[SeriesMemory], 100 / 400.0));
    CHECK("粗的每 30 秒一点，取平均", h.coarseUsed == 400 / CoarseEvery && near(h.coarse[0].v[SeriesMemory], 7 / 400.0));
    CHECK("内存压力取最严重的", h.coarse[395 / CoarseEvery - 1].v[SeriesLevel] == 1 && h.fine[FineCount - 5].v[SeriesLevel] == 2);
    CHECK("没有数据的是空的，不当成零", isnan(h.coarse[0].v[SeriesDown]) && near(h.coarse[3].v[SeriesDown], 3) && isnan(h.fine[9].v[SeriesGPU]));
    add(&h, 0, 0, 1, 0, t + 60); CHECK("睡一小会：细的重来，粗的保留", h.fineUsed == 1 && h.coarseUsed == 26);
    add(&h, 0, 0, 1, 0, t + 2000); CHECK("睡很久：都重来", h.fineUsed == 1 && h.coarseUsed == 0);
    static History quick, slow, half;
    for (int i = 0; i < 120; i++) add(&quick, i % 2 ? 0.2 : 0.4, 0.5, 1, 0, 10 + i);
    CHECK("每秒采样：两次合成一点取平均", quick.fineUsed >= 60 && quick.fineUsed <= 61 && near(quick.fine[30].v[SeriesUser], 0.3) && quick.coarseUsed == 4);
    for (int i = 0; i < 24; i++) add(&slow, 0.1, 0.5, 1, 0, 10 + i * 5);
    CHECK("每 5 秒采样：时间轴长度不变", slow.fineUsed >= 57 && slow.fineUsed <= 60);
    for (int i = 0; i < 15; i++) add(&half, i < 10 ? NAN : 0.6, 0.5, 1, 0, 10 + i * 2);
    CHECK("一段里只有一部分有数据：只平均有的", half.coarseUsed == 1 && near(half.coarse[0].v[SeriesUser], 0.6));
    add(&h, -1, 0.5, 1, 1e9, t + 2002); CHECK("越界值收回范围内", h.fine[1].v[SeriesUser] == 0 && isfinite((double)h.fine[1].v[SeriesDown]));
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
