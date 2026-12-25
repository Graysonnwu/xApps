// clang Sources/engine.c Tests/windows_test.c -framework ApplicationServices -framework Carbon -o /tmp/w && /tmp/w
#include "../Sources/windows.c"
static int failed;
#define CHECK(name, cond) do { bool ok = (cond); printf("%s %s\n", ok ? "PASS" : "FAIL", name); failed += !ok; } while (0)
static bool eq(CGRect r, double x, double y, double w, double h) { return r.origin.x == x && r.origin.y == y && r.size.width == w && r.size.height == h; }
int main(void) {
    CGRect wide = CGRectMake(0, 0, 1800, 1169), use = CGRectMake(0, 39, 1800, 1130), tall = CGRectMake(1800, 0, 1080, 1920);
    CHECK("左半、右半严丝合缝", eq(cells_rect(use, 0, commands[0].wide.target), 0, 39, 900, 1130) && eq(cells_rect(use, 0, commands[1].wide.target), 900, 39, 900, 1130));
    CHECK("上半、下半严丝合缝", eq(cells_rect(use, 0, commands[2].wide.target), 0, 39, 1800, 565) && eq(cells_rect(use, 0, commands[3].wide.target), 0, 604, 1800, 565));
    CHECK("三等分", eq(cells_rect(use, 0, commands[8].wide.target), 0, 39, 600, 1130) && eq(cells_rect(use, 0, commands[9].wide.target), 600, 39, 600, 1130) && eq(cells_rect(use, 0, commands[10].wide.target), 1200, 39, 600, 1130));
    CHECK("三分之二", eq(cells_rect(use, 0, commands[11].wide.target), 0, 39, 1200, 1130) && eq(cells_rect(use, 0, commands[12].wide.target), 300, 39, 1200, 1130) && eq(cells_rect(use, 0, commands[13].wide.target), 600, 39, 1200, 1130));
    CHECK("最大化", eq(cells_rect(use, 0, commands[16].wide.target), 0, 39, 1800, 1130));
    CHECK("竖屏上三分之一", eq(cells_rect(tall, 1, commands[8].tall.target), 1800, 0, 1080, 640));
    struct { double x, y; int want; const char *name; } z[] = {
        {0, 600, 0, "左边缘中段→左半"}, {1799, 600, 1, "右边缘中段→右半"}, {0, 150, 2, "左边缘偏上→上半"}, {1799, 1000, 3, "右边缘偏下→下半"},
        {0, 0, 4, "左上角"}, {1799, 0, 5, "右上角"}, {0, 1168, 6, "左下角"}, {1799, 1168, 7, "右下角"}, {900, 0, 16, "顶部→最大化"},
        {300, 1168, 8, "底部左段→左三分之一"}, {900, 1168, 9, "底部中段→中三分之一"}, {1500, 1168, 10, "底部右段→右三分之一"},
        {600, 1168, 11, "底部左中→左三分之二"}, {1200, 1168, 13, "底部右中→右三分之二"}, {900, 1000, 12, "底部中段上移→中三分之二"}, {900, 600, -1, "屏幕中间不触发"},
    };
    for (size_t i = 0; i < sizeof z / sizeof *z; i++) CHECK(z[i].name, zone_at(wide, CGPointMake(z[i].x, z[i].y)) == z[i].want);
    CHECK("竖屏底边左半→左半", zone_at(tall, CGPointMake(1800 + 200, 1919)) == 0 && zone_at(tall, CGPointMake(1801, 5)) == 4);
    // 每格最多命中一条规则
    int clash = 0;
    for (int t = 0; t < 2; t++) for (int x = 0; x < (t ? 12 : 24); x++) for (int y = 0; y < (t ? 24 : 12); y++) {
        int hits = 0;
        for (int i = 0; i < CommandCount; i++) for (int k = 0; k < 2; k++) { Cells c = t ? commands[i].tall.zones[k] : commands[i].wide.zones[k]; hits += c.w && x >= c.x && x < c.x + c.w && y >= c.y && y < c.y + c.h; }
        clash += hits > 1;
    }
    CHECK("触发区互不重叠", clash == 0);
    CGRect a = CGRectMake(100, 100, 800, 600);
    CHECK("窗口跟着指针走才算拖窗口", follows(a, CGRectMake(200, 150, 800, 600), CGPointMake(300, 110), CGPointMake(405, 162)));
    CHECK("拖到顶被菜单栏挡住也算", follows(a, CGRectMake(200, 39, 800, 600), CGPointMake(300, 110), CGPointMake(400, 0)));
    CHECK("拉伸窗口、选文字不算", !follows(a, CGRectMake(100, 100, 900, 600), CGPointMake(900, 300), CGPointMake(1000, 300)) && !follows(a, a, CGPointMake(300, 300), CGPointMake(500, 300)));
    remember(7, 1, a, CGRectMake(0, 39, 900, 1130)); remember(7, 1, CGRectMake(0, 39, 900, 1130), CGRectMake(900, 39, 900, 1130));
    CHECK("连续吸附后仍记得最初的样子", same_rect(recall(7, 1)->original, a));
    remember(7, 1, CGRectMake(50, 60, 500, 400), CGRectMake(0, 39, 900, 1130));
    CHECK("手动调过后以新的为准", same_rect(recall(7, 1)->original, CGRectMake(50, 60, 500, 400)));
    CHECK("窗口号被别的 App 复用时不认", !recall(7, 2));
    Screen s[16]; int n = all_screens(s, 16);
    for (int i = 0; i < n; i++) printf("屏幕 %u 可用 %.0f,%.0f %.0fx%.0f\n", s[i].id, s[i].usable.origin.x, s[i].usable.origin.y, s[i].usable.size.width, s[i].usable.size.height);
    printf(failed ? "失败 %d 项\n" : "全部通过\n", failed);
    return failed;
}
