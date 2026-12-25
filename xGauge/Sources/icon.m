#import "icon.h"

static NSAttributedString *text(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:weight], NSForegroundColorAttributeName: color }];
}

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
    // 宽度按平时最宽的样子留，数字变化时旁边的图标不会跟着挪；到 100 才变宽
    CGFloat left = 0, right = 0, widths[2];
    for (int i = 0; i < 2; i++) {
        MenuLine l = lines[i];
        BOOL unit = style != IconBars;
        colors[i] = l.tone > 1 ? red : l.tone ? amber : plain;
        bars[i] = style == IconBars && !isnan(l.share); shares[i] = isnan(l.share) ? 0 : MIN(1, MAX(0, l.share));
        NSString *label = metric_label(l.metric, style == IconLetters), *value = metric_text(l.metric, l.value, unit), *mark = l.tone ? @"!" : @"";
        [labels addObject:text(bars[i] ? @"" : [label stringByAppendingString:mark], labelSize, labelWeight, [colors[i] colorWithAlphaComponent:fade])];
        [numbers addObject:text(bars[i] ? [value stringByAppendingString:mark] : value, size, weight, colors[i])];
        CGFloat room = MAX(numbers[i].size.width, text(metric_widest(l.metric, unit), size, weight, plain).size.width);
        left = MAX(left, bars[i] ? 20 : labels[i].size.width);
        right = MAX(right, room);
        widths[i] = ceil(MAX(labels[i].size.width, room));
    }
    NSColor *first = colors[0], *second = colors[1];
    double shareFirst = shares[0], shareSecond = shares[1]; BOOL barFirst = bars[0], barSecond = bars[1];
    CGFloat inset = style == IconBadge ? 5 : 0, column = widths[0] + 5;
    CGFloat width = style == IconColumns ? column + widths[1] : ceil(left + 2.5 + right + 2 * inset);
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
                bar(NSMakeRect(0, y + 4.1, 20, 4), [color colorWithAlphaComponent:0.3]);
                bar(NSMakeRect(0, y + 4.1, MAX(4, 20 * (i ? shareSecond : shareFirst)), 4), color);
            } else [labels[i] drawAtPoint:NSMakePoint(inset, y + (size - labelSize) * 0.85)];      // 大小字号底边对齐
            [numbers[i] drawAtPoint:NSMakePoint(width - inset - numbers[i].size.width, y)];
        }
        return YES;
    }];
    image.template = !tinted;
    return image;
}
