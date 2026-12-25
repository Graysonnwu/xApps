// 同一个程序两种用法：launchd 带 --agent 启动时是后台；用户双击时载入界面库，显示设置窗口。
// 共用一个身份，“辅助功能”里就只有一项；后台不链接 AppKit，占用才小。
#include "engine.h"
#include <dlfcn.h>
#include <libgen.h>
#include <mach-o/dyld.h>
#include <stdio.h>
#include <string.h>
#include <sys/param.h>

int main(int argc, char **argv) {
    if (argc > 1 && !strcmp(argv[1], "--agent")) return agent_main();
    char path[MAXPATHLEN], full[MAXPATHLEN], ui[MAXPATHLEN + 32];
    uint32_t size = sizeof path;
    if (_NSGetExecutablePath(path, &size) || !realpath(path, full)) return 1;
    snprintf(ui, sizeof ui, "%s/../Frameworks/libxSnapUI.dylib", dirname(full));
    void *lib = dlopen(ui, RTLD_NOW);
    void (*run)(void) = lib ? dlsym(lib, "xsnap_run_ui") : NULL;
    void (*preview)(void) = lib ? dlsym(lib, "xsnap_preview") : NULL;
    int (*enable)(int) = lib ? dlsym(lib, "xsnap_enable") : NULL;
    if (!run || !enable || !preview) { fprintf(stderr, "%s\n", dlerror()); return 1; }
    if (argc > 1 && !strcmp(argv[1], "--enable")) return enable(1);        // 命令行启停，与设置窗口里的开关相同
    if (argc > 1 && !strcmp(argv[1], "--disable")) return enable(0);
    if (argc > 1 && !strcmp(argv[1], "--preview")) { preview(); return 0; }       // 拖动窗口时的落点预览，由后台启动
    run();
    return 0;
}
