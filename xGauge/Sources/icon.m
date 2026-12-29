#import "icon.h"

static NSAttributedString *text(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:weight], NSForegroundColorAttributeName: color }];
}

/// 有满格、能画成条的数据。速度和功耗没有。
static BOOL has_bar(Metric m) { return metric_watch(m) != WatchNetwork && m != MetricRead && m != MetricWrite && m != MetricPower; }

static void bar(NSRect r, NSColor *color) { [color setFill]; [[NSBezierPath bezierPathWithRoundedRect:r xRadius:r.size.height / 2 yRadius:r.size.height / 2] fill]; }

NSImage *menu_icon(IconStyle style, const MenuLine lines[2], BOOL dark) {
    BOOL tinted = lines[0].tone || lines[1].tone;
    // 平时画成黑色模板图，由系统随菜单栏变色；要上色时另一项得自己配黑白
    NSColor *plain = tinted && dark ? NSColor.whiteColor : NSColor.blackColor;
    NSColor *amber = [NSColor colorWithSRGBRed:0.98 green:0.70 blue:0.08 alpha:1], *red = [NSColor colorWithSRGBRed:1 green:0.36 blue:0.34 alpha:1];
    // 字号、粗细
    CGFloat size = 9, labelSize = 9, fade = 0.6; NSFontWeight weight = NSFontWeightSemibold, labelWeight = NSFontWeightMedium;
    if (style != IconLetters) { labelSize = 7.5; fade = 0.85; }
    if (style == IconLabels || style == IconBars) size = 9.5;
    if (style == IconBadge) { size = 8.5; weight = NSFontWeightBold; labelSize = 7; labelWeight = NSFontWeightSemibold; }
    if (style == IconColumns) { size = 12; fade = 1; }

    NSMutableArray<NSAttributedString *> *labels = [NSMutableArray new], *numbers = [NSMutableArray new];
    NSColor *colors[2]; BOOL bars[2]; double shares[2];
    // 宽度按最宽的样子留死，余量都在缩写和数字中间，旁边的图标不会跟着挪
    CGFloat widths[2];
    for (int i = 0; i < 2; i++) {
        MenuLine l = lines[i];
        BOOL unit = style != IconBars, alone = style == IconColumns;          // 左右两栏时数字自己占一行
        colors[i] = l.tone > 1 ? red : l.tone ? amber : plain;
        bars[i] = style == IconBars && has_bar(l.metric) && !isnan(l.share); shares[i] = isnan(l.share) ? 0 : MIN(1, MAX(0, l.share));
        NSString *label = metric_label(l.metric, style == IconLetters), *value = metric_text(l.metric, l.value, unit), *mark = l.tone ? @"!" : @"", *widest = metric_widest(l.metric, unit);
        // 两栏的字大，为 100% 多留一个字太占地方，到 100 时省掉百分号
        if (alone && [widest hasSuffix:@"%"]) { widest = @"88%"; if ([value isEqualToString:@"100%"]) value = @"100"; }
        [labels addObject:text(bars[i] ? mark : [label stringByAppendingString:mark], labelSize, labelWeight, [colors[i] colorWithAlphaComponent:fade])];
        [numbers addObject:text(value, size, weight, colors[i])];
        // 缩写和数字之间平时至少空 1.5 点。只有内存会既带“!”又到 100%，那时让两个字贴着（字形自带的空白叠掉 1.5 点），免得平时空太开
        CGFloat room = text(widest, size, weight, plain).size.width, lead = text(label, labelSize, labelWeight, plain).size.width + 1.5;
        if (l.metric == MetricMemory) lead = MAX(lead, text([label stringByAppendingString:@"!"], labelSize, labelWeight, plain).size.width - 1.5);
        if (style == IconBars && has_bar(l.metric)) lead = 20.5;
        widths[i] = alone ? ceil(MAX(lead, room)) : lead + room;
    }
    NSColor *first = colors[0], *second = colors[1];
    double shareFirst = shares[0], shareSecond = shares[1]; BOOL barFirst = bars[0], barSecond = bars[1];
    CGFloat inset = style == IconBadge ? 5 : 0, column = widths[0] + 5;
    CGFloat width = style == IconColumns ? column + widths[1] : ceil(MAX(widths[0], widths[1]) + 2 * inset);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(width, 22) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        if (style == IconColumns) {
            for (int i = 0; i < 2; i++) { [labels[i] drawAtPoint:NSMakePoint(i * column + 0.5, 0.5)]; [numbers[i] drawAtPoint:NSMakePoint(i * column, 7.5)]; }
            return YES;
        }
        if (style == IconBadge) { [[first colorWithAlphaComponent:0.18] setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, width, 22) xRadius:6 yRadius:6] fill]; }
        for (int i = 0; i < 2; i++) {
            CGFloat y = style == IconBadge ? i * 9.6 + 0.8 : style == IconLetters ? i * 10.5 : i * 10.5 - 0.5;
            if (i ? barSecond : barFirst) {
                NSColor *color = i ? second : first;
                CGFloat mark = labels[i].size.width, full = mark ? 19 - mark : 20;          // 要写“!”时，条让出一点位置
                bar(NSMakeRect(0, y + 4.1, full, 4), [color colorWithAlphaComponent:0.3]);
                bar(NSMakeRect(0, y + 4.1, MAX(4, full * (i ? shareSecond : shareFirst)), 4), color);
                [labels[i] drawAtPoint:NSMakePoint(20 - mark, y + (size - labelSize) * 0.85)];
            } else [labels[i] drawAtPoint:NSMakePoint(inset, y + (size - labelSize) * 0.85)];      // 大小字号底边对齐
            [numbers[i] drawAtPoint:NSMakePoint(width - inset - numbers[i].size.width, y)];
        }
        return YES;
    }];
    image.template = !tinted;
    return image;
}
