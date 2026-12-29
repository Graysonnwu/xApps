#import "metric.h"
#import "devices.h"

Watch metric_watch(Metric m) {
    switch (m) {
        case MetricCPU: case MetricTemperature: return WatchCPU;
        case MetricGPU: case MetricFan: return WatchGPU;
        case MetricMemory: return WatchMemory;
        case MetricFree: case MetricRead: case MetricWrite: return WatchDisk;
        case MetricDown: case MetricUp: return WatchNetwork;
        default: return WatchBattery;
    }
}

NSString *metric_name(Metric m) {
    switch (m) {
        case MetricCPU: return @"CPU";
        case MetricTemperature: return NSLocalizedString(@"CPU 温度", nil);
        case MetricGPU: return @"GPU";
        case MetricFan: return NSLocalizedString(@"风扇转速", nil);
        case MetricMemory: return NSLocalizedString(@"内存", nil);
        case MetricFree: return NSLocalizedString(@"硬盘剩余", nil);
        case MetricRead: return NSLocalizedString(@"硬盘读取", nil);
        case MetricWrite: return NSLocalizedString(@"硬盘写入", nil);
        case MetricDown: return NSLocalizedString(@"下载速度", nil);
        case MetricUp: return NSLocalizedString(@"上传速度", nil);
        case MetricBattery: return NSLocalizedString(@"电量", nil);
        default: return NSLocalizedString(@"整机功耗", nil);
    }
}

NSString *metric_label(Metric m, BOOL brief) {
    static NSString *const labels[MetricCount][2] = { { @"CPU", @"C" }, { @"TMP", @"T" }, { @"GPU", @"G" }, { @"FAN", @"F" }, { @"RAM", @"M" }, { @"SSD", @"D" },
        { @"READ", @"R" }, { @"WRITE", @"W" }, { @"↓", @"↓" }, { @"↑", @"↑" }, { @"BAT", @"B" }, { @"PWR", @"P" } };
    return labels[m][brief];
}

NSString *metric_text(Metric m, double v, BOOL unit) {
    if (isnan(v)) return @"–";
    switch (m) {
        case MetricCPU: case MetricGPU: case MetricMemory: case MetricBattery: return [NSString stringWithFormat:unit ? @"%.0f%%" : @"%.0f", MAX(0, v) * 100];
        case MetricTemperature: return [NSString stringWithFormat:@"%.0f°", v];
        case MetricFan: return [NSString stringWithFormat:@"%.0f", v];
        case MetricPower: return [NSString stringWithFormat:@"%.0fW", v];
        case MetricFree: return v >= 1e12 ? [NSString stringWithFormat:v >= 9.95e12 ? @"%.0fT" : @"%.1fT", v / 1e12] : [NSString stringWithFormat:@"%.0fG", floor(v / 1e9)];
        default: {                     // 速度最多三个字，省地方
            double k = v / 1e3;
            if (k < 999.5) return [NSString stringWithFormat:@"%.0fK", k];
            double s = k / 1e3; NSString *u = @"M";
            if (s >= 999.5) { s /= 1e3; u = @"G"; }
            return [NSString stringWithFormat:s < 9.95 ? @"%.1f%@" : @"%.0f%@", s, u];
        }
    }
}

NSString *metric_widest(Metric m, BOOL unit) {
    switch (metric_watch(m)) {
        case WatchDisk: case WatchNetwork: return m == MetricFree ? @"888G" : @"888M";
        default: return m == MetricTemperature ? @"100°" : m == MetricFan ? @"8888" : m == MetricPower ? @"888W" : unit ? @"100%" : @"100";
    }
}

int metric_tone(Metric m, double v, int level) {
    if (m == MetricMemory) return level >= 4 ? 2 : level > 1;
    if (m == MetricFree) return v < 5e9 ? 2 : v < 15e9;          // 与 xSpace 默认的提醒线一致；没有数据时不算
    return 0;
}

NSUInteger watch_mask(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSUInteger all = (1 << WatchCount) - 1, mask = [defaults objectForKey:@"watch"] ? [defaults integerForKey:@"watch"] & all : all;
    static int battery = -1;
    if (battery < 0) battery = has_battery();
    if (!battery) mask &= ~(1ul << WatchBattery);
    return mask & ~(1ul << WatchGPU) ? mask : 1 << WatchCPU | 1 << WatchMemory;
}

void chosen_metrics(NSUInteger mask, Metric out[2]) {
    static NSString *const keys[2] = { @"line1", @"line2" };
    static const Metric usual[] = { MetricCPU, MetricMemory, MetricFree, MetricDown, MetricUp, MetricBattery, MetricPower, MetricWrite };
    for (int i = 0; i < 2; i++) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        out[i] = [defaults objectForKey:keys[i]] ? [defaults integerForKey:keys[i]] : i ? MetricMemory : MetricCPU;
        if (out[i] < 0 || out[i] >= MetricCount || !watching(mask, metric_watch(out[i]))) out[i] = -1;
    }
    for (int i = 0; i < 2; i++) for (int k = 0; k < 8 && out[i] < 0; k++) if (watching(mask, metric_watch(usual[k])) && usual[k] != out[!i]) out[i] = usual[k];
    for (int i = 0; i < 2; i++) if (out[i] < 0) out[i] = out[!i];          // 只监视内存时，两行都是它
}
