#pragma once
#import <AppKit/AppKit.h>

/// 菜单栏图标的几种排法。编号会存进设置，只能往后加。
typedef NS_ENUM(NSInteger, IconStyle) { IconLetters, IconLabels, IconBars, IconBadge, IconColumns, IconStyleCount };

/// cpu、memory 为 0–1，负数表示还没有数据。level 大于 1 时内存那一项变色，此时返回的不是模板图，dark 决定另一项用黑还是白。
NSImage *_Nonnull menu_icon(IconStyle style, double cpu, double memory, int level, BOOL dark);
