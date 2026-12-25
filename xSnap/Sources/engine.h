#pragma once
#include <ApplicationServices/ApplicationServices.h>
#include <stdbool.h>
#include <stdint.h>

#define XSNAP_DOMAIN CFSTR("app.xsnap.mac")
#define XSNAP_RELOAD "app.xsnap.mac.reload"     // 设置窗口改了选项
#define XSNAP_STATUS "app.xsnap.mac.status"     // 后台的状态，见 Status

typedef enum { StatusStopped = 0, StatusNeedsPermission = 1, StatusActive = 2, StatusNoTrackpad = 3, StatusUnsupported = 4 } Status;

/// 触控板私有框架回调里的一根手指。布局多年未变，共 96 字节。
typedef struct { float x, y; } Point2;
typedef struct {
    int32_t frame; double timestamp;
    int32_t path, state, finger, hand;            // state：3 刚接触，4 接触中，5 正在离开
    Point2 position, velocity;                    // 归一化到 0–1
    float size; int32_t reserved1;
    float angle, major, minor;
    Point2 absolutePosition, absoluteVelocity;
    int32_t reserved2[2]; float density;
} Touch;
_Static_assert(sizeof(Touch) == 96, "触点结构大小不对");

typedef struct { int fingers; bool tap; } Options;

/// 与系统无关的判断逻辑，便于单独测试。
void engine_configure(Options options);
/// 一帧触点。返回 true 表示刚完成一次多指轻点。epoch 与当前代次不符的是旧设备的残帧，直接丢弃。
bool engine_frame(uint32_t epoch, int device, const Touch *touches, int count, double now);
/// 改写鼠标事件。原事件不需要改时返回 false。
bool engine_mouse(CGEventType type, CGEventRef event, double now);
/// 清空触点，进入新的一代，返回代次。
uint32_t engine_reset(void);
/// 正被改写成中键、尚未抬起的那次按下；没有则为 kCGEventNull。
CGEventType engine_held(void);
void engine_clear_held(void);

int agent_main(void);
