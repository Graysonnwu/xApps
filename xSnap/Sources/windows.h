#pragma once
#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>

/// 窗口吸附：快捷键和拖到屏幕边缘。规则与 Magnet 的默认设置一致。

enum { CommandCount = 19 };

/// 主线程。没有辅助功能权限或选项关闭时传 false。
void windows_set(bool hotkeys, bool snapping);
/// 主线程，来自鼠标拦截。只记下位置，真正的工作在后台队列做。
void windows_mouse(CGEventType type, CGPoint at);
void windows_quit(void);
