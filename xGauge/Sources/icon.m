#import "icon.h"

static NSAttributedString *text(NSString *s, CGFloat size, NSFontWeight weight, NSColor *color) {
    return [[NSAttributedString alloc] initWithString:s attributes:@{ NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:size weight:weight], NSForegroundColorAttributeName: color }];
}

static void bar(NSRect r, NSColor *color) { [color setFill]; [[NSBezierPath bezierPathWithRoundedRect:r xRadius:r.size.height / 2 yRadius:r.size.height / 2] fill]; }

NSImage *menu_icon(IconStyle style, double cpu, double memory, int level, BOOL dark) {
    double shares[2] = { cpu, memory };
    BOOL tight = level > 1;
    // 平时画成黑色模板图，由系统随菜单栏变色；要上色时另一项得自己配黑白
    NSColor *plain = tight && dark ? NSColor.whiteColor : NSColor.blackColor;
    NSColor *warning = level >= 4 ? [NSColor colorWithSRGBRed:1 green:0.36 blue:0.34 alpha:1] : [NSColor colorWithSRGBRed:0.98 green:0.70 blue:0.08 alpha:1];
    // 字号、粗细、标签
    CGFloat size = 9, labelSize = 9, fade = 0.6; NSFontWeight weight = NSFontWeightSemibold, labelWeight = NSFontWeightMedium;
    NSString *names[2] = { @"C", tight ? @"M!" : @"M" };
    if (style != IconLetters) { names[0] = @"CPU"; names[1] = tight ? @"RAM!" : @"RAM"; labelSize = 7.5; fade = 0.85; }
    if (style == IconLabels || style == IconBars) size = 9.5;
    if (style == IconBadge) { size = 8.5; weight = NSFontWeightBold; labelSize = 7; labelWeight = NSFontWeightSemibold; }
    if (style == IconColumns) { size = 12; fade = 1; }
    NSString *unit = style == IconBars ? @"" : @"%";

    NSMutableArray<NSAttributedString *> *labels = [NSMutableArray new], *numbers = [NSMutableArray new];
    NSColor *colors[2];
    // 宽度按两位数留，数字在一位和两位之间变化时旁边的图标不会跟着挪；到 100 才变宽
    CGFloat left = 0, two = text([@"88" stringByAppendingString:unit], size, weight, plain).size.width, right = two, widths[2];
    for (int i = 0; i < 2; i++) {
        colors[i] = i && tight ? warning : plain;
        NSString *value = shares[i] < 0 ? @"–" : [NSString stringWithFormat:@"%.0f%@%@", shares[i] * 100, unit, style == IconBars && i && tight ? @"!" : @""];
        [labels addObject:text(names[i], labelSize, labelWeight, [colors[i] colorWithAlphaComponent:fade])];
        [numbers addObject:text(value, size, weight, colors[i])];
        left = MAX(left, labels[i].size.width);
        right = MAX(right, numbers[i].size.width);
        widths[i] = ceil(MAX(MAX(labels[i].size.width, numbers[i].size.width), two));
    }
    NSColor *first = colors[0], *second = colors[1];
    double shareCPU = MIN(1, MAX(0, cpu)), shareMemory = MIN(1, MAX(0, memory));
    CGFloat inset = style == IconBadge ? 5 : 0, column = widths[0] + 5;
    CGFloat width = style == IconColumns ? column + widths[1] : ceil((style == IconBars ? 20 : left) + 2.5 + right + 2 * inset);
    NSImage *image = [NSImage imageWithSize:NSMakeSize(width, 22) flipped:YES drawingHandler:^BOOL(NSRect rect) {
        if (style == IconColumns) {
            for (int i = 0; i < 2; i++) { [labels[i] drawAtPoint:NSMakePoint(i * column + 0.5, 0.5)]; [numbers[i] drawAtPoint:NSMakePoint(i * column, 7.5)]; }
            return YES;
        }
        if (style == IconBadge) { [[first colorWithAlphaComponent:0.18] setFill]; [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(0, 0, width, 22) xRadius:6 yRadius:6] fill]; }
        for (int i = 0; i < 2; i++) {
            CGFloat y = style == IconBadge ? i * 9.6 + 0.8 : style == IconLetters ? i * 10.5 : i * 10.5 - 0.5;
            if (style == IconBars) {
                NSColor *color = i ? second : first;
                bar(NSMakeRect(0, y + 4.1, 20, 4), [color colorWithAlphaComponent:0.3]);
                bar(NSMakeRect(0, y + 4.1, MAX(4, 20 * (i ? shareMemory : shareCPU)), 4), color);
            } else [labels[i] drawAtPoint:NSMakePoint(inset, y + (size - labelSize) * 0.85)];      // 大小字号底边对齐
            [numbers[i] drawAtPoint:NSMakePoint(width - inset - numbers[i].size.width, y)];
        }
        return YES;
    }];
    image.template = !tight;
    return image;
}
