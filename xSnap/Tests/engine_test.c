// clang Sources/engine.c Tests/engine_test.c -framework ApplicationServices -o /tmp/t && /tmp/t
#include "../Sources/engine.h"
#include <stdio.h>
#include <string.h>
static int failed; static uint32_t epoch;
#define CHECK(name, cond) do { bool ok = (cond); printf("%s %s\n", ok ? "PASS" : "FAIL", name); failed += !ok; } while (0)

static bool frame(int dev, int n, int state, float dx, double t) {
    Touch f[8]; memset(f, 0, sizeof f);
    for (int i = 0; i < n; i++) { f[i].state = state; f[i].position = (Point2){ 0.3f + 0.1f * i + dx, 0.5f }; }
    return engine_frame(epoch, dev, f, n, t);
}
static CGEventRef ev; static CGEventType typ;
static bool mouse(CGEventType t, CGMouseButton b, double at) {
    if (ev) CFRelease(ev);
    ev = CGEventCreateMouseEvent(NULL, t, CGPointZero, b);
    bool changed = engine_mouse(t, ev, at);
    typ = CGEventGetType(ev);
    return changed;
}
static long button(void) { return CGEventGetIntegerValueField(ev, kCGMouseEventButtonNumber); }

int main(void) {
    engine_configure((Options){ 3, false });
    frame(0, 1, 4, 0, 1);
    CHECK("一指按下仍是左键", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 1.01) && typ == kCGEventLeftMouseDown);
    CHECK("一指抬起仍是左键", !mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 1.05) && typ == kCGEventLeftMouseUp);
    frame(0, 3, 4, 0, 2);
    CHECK("三指按下变中键", mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 2.01) && typ == kCGEventOtherMouseDown && button() == 2);
    CHECK("三指拖动变中键拖动", mouse(kCGEventLeftMouseDragged, kCGMouseButtonLeft, 2.02) && typ == kCGEventOtherMouseDragged && button() == 2);
    frame(0, 1, 4, 0, 2.05);
    CHECK("先抬两指再松开，仍配对成中键抬起", mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 2.06) && typ == kCGEventOtherMouseUp && button() == 2);
    frame(0, 1, 4, 0, 2.2);
    CHECK("之后一指点击恢复左键", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 2.21));
    frame(0, 3, 4, 0, 2.25);
    CHECK("左键按住时再放上手指，抬起仍是左键", !mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 2.26));
    frame(0, 3, 4, 0, 3);
    CHECK("三指按出的右键也变中键", mouse(kCGEventRightMouseDown, kCGMouseButtonRight, 3.01) && mouse(kCGEventRightMouseUp, kCGMouseButtonRight, 3.1) && typ == kCGEventOtherMouseUp);
    frame(0, 4, 4, 0, 4);
    CHECK("四指按下不算", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 4.01)); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 4.02);
    frame(0, 3, 4, 0, 5);
    CHECK("触点停在三指但已无新帧，不误判", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 6)); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 6.02);
    frame(0, 3, 6, 0, 7);
    CHECK("悬停未接触的手指不算", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 7.01)); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 7.02);
    frame(1, 3, 4, 0, 8); frame(0, 0, 4, 0, 8.01);
    CHECK("第二块触控板也生效", mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 8.02)); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 8.03);
    epoch = engine_reset();
    CHECK("关闭轻点时三指轻点无效", (frame(0, 3, 4, 0, 10), !frame(0, 0, 0, 0, 10.1)));
    engine_configure((Options){ 3, true });
    CHECK("三指轻点触发", (frame(0, 1, 4, 0, 11), frame(0, 3, 4, 0, 11.03), frame(0, 1, 4, 0, 11.1), frame(0, 0, 0, 0, 11.12)));
    CHECK("停留过久不算轻点", (frame(0, 3, 4, 0, 12), frame(0, 3, 4, 0, 12.2), frame(0, 3, 4, 0, 12.4), !frame(0, 0, 0, 0, 12.5)));
    CHECK("三指滑动不算轻点", (frame(0, 3, 4, 0, 13), frame(0, 3, 4, 0.08f, 13.1), !frame(0, 0, 0, 0, 13.15)));
    CHECK("两指、四指轻点不算", (frame(0, 2, 4, 0, 14), !frame(0, 0, 0, 0, 14.1)) && (frame(0, 4, 4, 0, 15), !frame(0, 0, 0, 0, 15.1)));
    frame(0, 3, 4, 0, 16); mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 16.05); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 16.1);
    CHECK("按下过就不再补一次轻点", !frame(0, 0, 0, 0, 16.15));
    engine_configure((Options){ 4, false }); frame(0, 4, 4, 0, 17);
    CHECK("改成四指后四指有效", mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 17.01));
    engine_configure((Options){ 3, true });
    frame(0, 3, 4, 0, 18); mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 18.01);
    CHECK("中键按着时另按右键，右键照常", !mouse(kCGEventRightMouseDown, kCGMouseButtonRight, 18.02) && !mouse(kCGEventRightMouseUp, kCGMouseButtonRight, 18.03));
    CHECK("原来的中键仍能正常抬起", engine_held() == kCGEventLeftMouseDown && mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 18.04) && typ == kCGEventOtherMouseUp && engine_held() == kCGEventNull);
    uint32_t old = epoch; epoch = engine_reset(); uint32_t fresh = epoch;
    epoch = old; frame(0, 3, 4, 0, 19); epoch = fresh;
    CHECK("旧设备的残帧被丢弃", !mouse(kCGEventLeftMouseDown, kCGMouseButtonLeft, 19.01)); mouse(kCGEventLeftMouseUp, kCGMouseButtonLeft, 19.02);
    frame(0, 3, 4, 0, 20);
    CHECK("断帧后才离开，不算轻点", !frame(0, 0, 0, 0, 20.28));
    printf(failed ? "失败 %d 项\n" : "全部通过\n", failed);
    return failed != 0;
}
