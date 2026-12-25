#pragma once
#include <CoreFoundation/CoreFoundation.h>

#if defined(TESTHOOK) && !defined(LID_NAME)             // 模拟测试用另一套名字，不碰用户的设置
#define LID_NAME "app.xawake.test"
#elif !defined(LID_NAME)
#define LID_NAME "app.xawake.mac"
#endif
#define LID_DOMAIN CFSTR(LID_NAME)
#define LID_STATUS LID_NAME ".status"      // 后台状态：低 8 位 Flag，再 8 位 Reason，其余是进程号
#define LID_RELOAD LID_NAME ".reload"      // 设置改了

typedef enum {
    FlagRunning = 1, FlagPower = 2, FlagHolding = 4,          // 后台在跑、插着电、正在保持在线
    FlagClosed = 8, FlagLocked = 16, FlagDark = 32,           // 合着盖、已锁屏、背光已关
    FlagLidSleepBlocked = 64,                                 // 系统确认“合盖不睡眠”已生效
    FlagDimmed = 128,                                         // 闲置久了，已调暗
} Flag;

/// 为什么没有（或即将不再）保持在线。
typedef enum { ReasonNone, ReasonPaused, ReasonBattery, ReasonLowBattery, ReasonSchedule, ReasonApp } Reason;

int agent_main(void);
int agent_cleanup(void);
