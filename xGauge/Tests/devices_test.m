// 硬盘、网络、GPU、风扇、电池的读数，和菜单栏上的写法。运行：Tests/run.sh
#import "../Sources/devices.h"
#import "../Sources/flows.h"
#import "../Sources/icon.h"
#import "../Sources/smc.h"
#import <fcntl.h>
static int failed;
#define CHECK(name, cond) do { bool ok = (cond); printf("%s %s\n", ok ? "PASS" : "FAIL", name); failed += !ok; } while (0)
static bool shows(Metric m, double v, NSString *want) { NSString *got = metric_text(m, v, YES); if (![got isEqualToString:want]) printf("     %s，应为 %s\n", got.UTF8String, want.UTF8String); return [got isEqualToString:want]; }
static void set(NSDictionary *d) { [NSUserDefaults.standardUserDefaults setVolatileDomain:d forName:NSArgumentDomain]; }
static NSUInteger bit(Watch w) { return 1ul << w; }

int main(void) { @autoreleasepool {
    // 读数
    Rates r; double left, total, x;
    CHECK("第一次没有可比的，不报速度", !sample_disk(&r) && !sample_network(&r));
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"xgauge-devices-test"];
    int file = open(path.fileSystemRepresentation, O_CREAT | O_TRUNC | O_WRONLY, 0600); fcntl(file, F_NOCACHE, 1);
    NSMutableData *noise = [NSMutableData dataWithLength:32 << 20]; arc4random_buf(noise.mutableBytes, noise.length);
    ssize_t wrote = write(file, noise.bytes, noise.length); fcntl(file, F_FULLFSYNC); close(file); unlink(path.fileSystemRepresentation);
    usleep(300000);
    CHECK("写了 32 MB，硬盘写入看得到", sample_disk(&r) && wrote == 32 << 20 && r.out > 10e6);
    CHECK("网络速度不离谱", sample_network(&r) && r.in >= 0 && r.in < 2e9 && r.out < 2e9);
    CHECK("隔得太近不算", !sample_disk(&r));
    CHECK("剩余空间", disk_space(&left, &total) && left > 0 && left < total);
    CHECK("GPU", sample_gpu(&x) && x >= 0 && x <= 1);
    CHECK("整机功耗", !has_battery() || (system_power(&x) && x > 0.5 && x < 400));
    Fans fans; if (sample_fans(&fans)) CHECK("风扇", fans.rpm[0] >= 0 && fans.rpm[0] <= fans.most[0] * 1.1);
    Battery b; if (has_battery()) CHECK("电池", battery_detail(&b) && b.level > 0 && b.level <= 1 && b.health > 0.3 && b.health <= 1 && b.cycles >= 0 && b.celsius > 0 && b.celsius < 70);
    double began = CFAbsoluteTimeGetCurrent();
    for (int i = 0; i < 100; i++) { usleep(100); battery_level(&x); system_power(&x); sample_gpu(&x); disk_space(&left, &total); sample_disk(&r); sample_network(&r); }
    double each = (CFAbsoluteTimeGetCurrent() - began) * 10 - 0.1;
    printf("     每次全读一遍 %.2f 毫秒\n", each); CHECK("够轻", each < 5);
    // 流量：反复开关不出错
    Flow *list; bool can = flows_start(); int n = flows_read(&list); free(list);
    for (int i = 0; i < 5; i++) { flows_stop(); flows_start(); n = flows_read(&list); free(list); }
    flows_stop(); int after = flows_read(&list); free(list);
    CHECK("流量归属能开能关", can && n >= 0 && after == 0);

    // 写法
    CHECK("百分数", shows(MetricCPU, 0.163, @"16%") && shows(MetricCPU, 1, @"100%") && shows(MetricGPU, NAN, @"–"));
    CHECK("速度最多三个字", shows(MetricDown, 0, @"0K") && shows(MetricDown, 999.4e3, @"999K") && shows(MetricDown, 999.6e3, @"1.0M") && shows(MetricUp, 9.94e6, @"9.9M") && shows(MetricUp, 9.96e6, @"10M") && shows(MetricRead, 2.4e9, @"2.4G"));
    CHECK("剩余空间往少了说", shows(MetricFree, 61.9e9, @"61G") && shows(MetricFree, 1.25e12, @"1.2T") && shows(MetricFree, 12e12, @"12T"));
    CHECK("温度、转速、功耗", shows(MetricTemperature, 66.4, @"66°") && shows(MetricFan, 2510, @"2510") && shows(MetricPower, 21.6, @"22W"));
    CHECK("该留意的上色", metric_tone(MetricMemory, 0.9, 2) == 1 && metric_tone(MetricMemory, 0.9, 4) == 2 && metric_tone(MetricFree, 14e9, 1) == 1 && metric_tone(MetricFree, 4e9, 1) == 2 && metric_tone(MetricFree, NAN, 1) == 0 && metric_tone(MetricCPU, 1, 4) == 0);

    // 设置
    Metric m[2]; NSUInteger all = watch_mask();
    CHECK("默认全看", watching(all, WatchCPU) && watching(all, WatchGPU) && watching(all, WatchNetwork) && watching(all, WatchBattery) == has_battery());
    chosen_metrics(all, m); CHECK("默认写 CPU 和内存", m[0] == MetricCPU && m[1] == MetricMemory);
    set(@{ @"line1": @(MetricFree), @"line2": @(MetricDown) }); chosen_metrics(all, m); CHECK("自选两项", m[0] == MetricFree && m[1] == MetricDown);
    chosen_metrics(all & ~bit(WatchDisk), m); CHECK("选的那项不看了，换成还在看的", m[0] == MetricCPU && m[1] == MetricDown);
    chosen_metrics(bit(WatchMemory), m); CHECK("只剩内存时两行都是它", m[0] == MetricMemory && m[1] == MetricMemory);
    set(@{ @"line1": @99, @"line2": @-3 }); chosen_metrics(all, m); CHECK("设置里是乱的也不出错", m[0] == MetricCPU && m[1] == MetricMemory);
    set(@{ @"watch": @0 }); CHECK("一项不剩时退回 CPU 和内存", watch_mask() == (bit(WatchCPU) | bit(WatchMemory)));
    set(@{ @"watch": @(bit(WatchGPU)) }); CHECK("GPU 不能单独留着", watch_mask() == (bit(WatchCPU) | bit(WatchMemory)));
    CHECK("CPU 关了，GPU 也不看", !watching(bit(WatchGPU) | bit(WatchDisk), WatchGPU));

    // 图标：每种排法配每种数据都画得出；数字怎么变、有没有“!”、有没有读到，宽度都一样，也不会超出留的位置
    BOOL drawn = YES, steady = YES, mono = YES, fits = YES;
    double tries[MetricCount][8] = { { 0, 0.05, 0.99, 0.996, 1 }, { 9, 40, 99.6, 109 }, { 0, 0.5, 0.996, 1 }, { 0, 999, 1200, 9800 }, { 0.09, 0.5, 0.996, 1 }, { 4e8, 4e9, 14e9, 99e9, 994e9, 1.8e12, 9.96e12, 88e12 },
        { 0, 9e3, 999e3, 1e6, 88e6, 999e6, 7.4e9, 14e9 }, { 0, 9e3, 999e3, 1e6, 88e6, 999e6, 7.4e9, 14e9 }, { 0, 9e3, 999e3, 1e6, 88e6, 999e6, 1.2e9, 0 }, { 0, 9e3, 999e3, 1e6, 88e6, 999e6, 1.2e9, 0 }, { 0.01, 0.5, 0.996, 1 }, { 0, 9, 99.6, 140 } };
    NSDictionary *font = @{ NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold] };
    for (int k = 0; k < MetricCount; k++) for (int t = 0; t < 9; t++) for (int unit = 0; unit < 2; unit++) {
        NSString *s = metric_text(k, t < 8 ? tries[k][t] : NAN, unit);
        if ([s sizeWithAttributes:font].width > [metric_widest(k, unit) sizeWithAttributes:font].width + 0.05) { fits = NO; printf("     %s 写成 %s，超出留的位置\n", metric_name(k).UTF8String, s.UTF8String); }
    }
    for (int style = 0; style < IconStyleCount; style++) for (int k = 0; k < MetricCount; k++) {
        CGFloat width = 0;
        for (int t = 0; t < 9; t++) for (int tone = 0; tone < 3; tone++) {
            double v = t < 8 ? tries[k][t] : NAN;
            MenuLine a[2] = { { k, v, t % 2 ? NAN : 0.5, k == MetricMemory ? tone : metric_tone(k, v, 1) }, { MetricMemory, t % 2 ? 1 : 0.5, t < 8 ? 0.5 : NAN, tone } };
            NSImage *image = menu_icon(style, a, t % 2);
            if (!width) width = image.size.width;
            if (image.size.width < 15 || image.size.width > 90 || image.size.height != 22) drawn = NO;
            if (image.size.width != width) { steady = NO; printf("     %s 排法 %d 从 %.1f 变到 %.1f\n", metric_name(k).UTF8String, style, width, image.size.width); }
            mono = mono && image.template == !(a[0].tone || a[1].tone);
        }
    }
    CHECK("图标都画得出", drawn); CHECK("再长的数字也在留的位置里", fits); CHECK("数字、提醒、没读到时都一样宽", steady); CHECK("平时单色，要留意时才上色", mono);
    printf(failed ? "失败 %d 项\n" : "全部通过\n", failed); return failed;
} }
