#pragma once
#import <Foundation/Foundation.h>
#include <math.h>

// 能监视的东西，和它们写出来的样子。后台、面板、图标共用。

/// 监视项。设置里按位存（第 0 位是 CPU），只能往后加。GPU 和风扇放在 CPU 页里，CPU 关了它也跟着不看。
typedef NS_ENUM(NSInteger, Watch) { WatchCPU, WatchGPU, WatchMemory, WatchDisk, WatchNetwork, WatchBattery, WatchCount };
/// 能放进菜单栏的数据。编号会存进设置，只能往后加。
typedef NS_ENUM(NSInteger, Metric) { MetricCPU, MetricTemperature, MetricGPU, MetricFan, MetricMemory, MetricFree, MetricRead, MetricWrite, MetricDown, MetricUp, MetricBattery, MetricPower, MetricCount };
/// 有历史曲线的数据。比例以 1 为满，速度以每秒 MB 计，功耗以瓦计；没有数据是 NaN。
typedef NS_ENUM(NSInteger, Series) { SeriesUser, SeriesSystem, SeriesMemory, SeriesLevel, SeriesGPU, SeriesRead, SeriesWrite, SeriesDown, SeriesUp, SeriesPower, SeriesBattery, SeriesCount };

NS_ASSUME_NONNULL_BEGIN
Watch metric_watch(Metric m);
NSString *metric_name(Metric m);                         // 设置里和朗读用的名字
NSString *metric_label(Metric m, BOOL brief);            // 图标上的缩写
NSString *metric_text(Metric m, double value, BOOL unit);
NSString *metric_widest(Metric m, BOOL unit);            // 平时最宽的样子，用来留位置
/// 0 正常，1 该留意，2 很紧。level 是系统给的内存压力级别。
int metric_tone(Metric m, double value, int level);

/// 设置里选的监视项，去掉这台电脑没有的。至少会剩一个。
NSUInteger watch_mask(void);
static inline BOOL watching(NSUInteger mask, Watch w) { return (mask >> w & 1) && (w != WatchGPU || (mask >> WatchCPU & 1)); }
/// 菜单栏上的两项。选的那项已经不监视了，就换成还在监视的。
void chosen_metrics(NSUInteger mask, Metric out[_Nonnull 2]);
NS_ASSUME_NONNULL_END
