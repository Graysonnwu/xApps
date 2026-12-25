#include "engine.h"
#include <math.h>
#include <pthread.h>
#include <string.h>

enum { MaxDevices = 8 };
/// 手指放着时触控板会不停送帧。超过这个时间没有新帧，之前的手指数就不可信：
/// 睡眠或断开时若停在“三指”，宁可漏掉一次中键，也不能把之后每次左键都变成中键。
static const double FreshFor = 0.25;
static const double TapTime = 0.30;       // 从第一根手指落下到全部离开
static const float TapTravel = 0.03f;     // 占触控板宽高的比例

typedef struct {
    int touching; double seen;
    // 当前这一次触摸，从第一根手指落下到全部离开
    double began; int most; bool spoiled, anchored; Point2 anchor;
} Pad;

static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;      // 触点回调在框架自己的线程上
static Pad pads[MaxDevices];
static uint32_t current;                                       // 代次，每次重启触控板加一
static Options options = { 3, false };
static CGEventType held = kCGEventNull;                        // 正被改写成中键的那次按下

void engine_configure(Options next) {
    pthread_mutex_lock(&lock);
    options = next;
    pthread_mutex_unlock(&lock);
}

uint32_t engine_reset(void) {
    pthread_mutex_lock(&lock);
    memset(pads, 0, sizeof pads);
    uint32_t epoch = ++current;
    pthread_mutex_unlock(&lock);
    return epoch;
}

bool engine_frame(uint32_t epoch, int device, const Touch *touches, int count, double now) {
    if (device < 0 || device >= MaxDevices) return false;
    int touching = 0;
    Point2 center = { 0, 0 };
    for (int i = 0; i < count; i++) {
        if (touches[i].state != 3 && touches[i].state != 4) continue;
        touching++;
        center.x += touches[i].position.x;
        center.y += touches[i].position.y;
    }
    if (touching) { center.x /= touching; center.y /= touching; }

    bool tapped = false;
    pthread_mutex_lock(&lock);
    if (epoch != current) { pthread_mutex_unlock(&lock); return false; }
    Pad *pad = &pads[device];
    if (touching && (!pad->touching || now - pad->seen > FreshFor)) {
        pad->began = now; pad->most = 0; pad->spoiled = false; pad->anchored = false;
    }
    if (touching > pad->most) { pad->most = touching; pad->anchored = false; }
    if (touching && touching == options.fingers) {
        if (!pad->anchored) { pad->anchor = center; pad->anchored = true; }
        else if (hypotf(center.x - pad->anchor.x, center.y - pad->anchor.y) > TapTravel) pad->spoiled = true;
    }
    if (!touching && pad->touching) {
        tapped = options.tap && pad->most == options.fingers && !pad->spoiled && now - pad->began <= TapTime && now - pad->seen <= FreshFor;
    }
    pad->touching = touching;
    pad->seen = now;
    pthread_mutex_unlock(&lock);
    return tapped;
}

/// 有没有哪块触控板正好放着指定数量的手指。同时把这次触摸标记为“按下过”，免得抬手时又算一次轻点。
static bool claim_press(double now) {
    bool match = false;
    pthread_mutex_lock(&lock);
    for (int i = 0; i < MaxDevices; i++) {
        if (!pads[i].touching || now - pads[i].seen > FreshFor) continue;
        pads[i].spoiled = true;
        if (pads[i].touching == options.fingers) match = true;
    }
    pthread_mutex_unlock(&lock);
    return match;
}

static bool rewrite(CGEventRef event, CGEventType type) {
    CGEventSetType(event, type);
    CGEventSetIntegerValueField(event, kCGMouseEventButtonNumber, kCGMouseButtonCenter);
    return true;
}

bool engine_mouse(CGEventType type, CGEventRef event, double now) {
    switch (type) {
    case kCGEventLeftMouseDown:
    case kCGEventRightMouseDown:
        if (held != kCGEventNull && held != type) return false;      // 中键还按着，另一个键照常
        held = claim_press(now) ? type : kCGEventNull;
        return held == type && rewrite(event, kCGEventOtherMouseDown);
    case kCGEventLeftMouseDragged:
        return held == kCGEventLeftMouseDown && rewrite(event, kCGEventOtherMouseDragged);
    case kCGEventRightMouseDragged:
        return held == kCGEventRightMouseDown && rewrite(event, kCGEventOtherMouseDragged);
    case kCGEventLeftMouseUp:
        if (held != kCGEventLeftMouseDown) return false;
        held = kCGEventNull;
        return rewrite(event, kCGEventOtherMouseUp);
    case kCGEventRightMouseUp:
        if (held != kCGEventRightMouseDown) return false;
        held = kCGEventNull;
        return rewrite(event, kCGEventOtherMouseUp);
    default:
        return false;
    }
}

CGEventType engine_held(void) { return held; }
void engine_clear_held(void) { held = kCGEventNull; }
