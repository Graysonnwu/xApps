#pragma once
#import <AppKit/AppKit.h>
#import "metric.h"

/// 菜单栏图标的几种排法。编号会存进设置，只能往后加。
typedef NS_ENUM(NSInteger, IconStyle) { IconLetters, IconLabels, IconBars, IconBadge, IconColumns, IconStyleCount };

/// 图标上的一项。value 和 share 没有数据时是 NaN；share 是进度条的长短（0–1），速度、转速这些没有满格的不画条，写缩写。
typedef struct { Metric metric; double value, share; int tone; } MenuLine;
/// 宽度只看排法和选了哪两项，数字怎么变、有没有变色都一样宽。
/// 有一项 tone 大于 0 时要上色，此时返回的不是模板图，dark 决定另一项用黑还是白。
NSImage *_Nonnull menu_icon(IconStyle style, const MenuLine lines[_Nonnull 2], BOOL dark);
