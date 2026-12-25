// --agent 菜单栏后台；--panel 面板进程（后台启动）；不带参数是用户双击：由系统启动后台，此后随登录启动。
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import "app.h"

int main(int argc, char **argv) {
    const char *mode = argc > 1 ? argv[1] : "";
    if (!strcmp(mode, "--agent")) return agent_main();
    @autoreleasepool {
        if (!strcmp(mode, "--disable")) { login_set(false); login_stop(); return 0; }
        if (!strcmp(mode, "--panel")) {
            NSString *path = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"libxGaugePanel.dylib"];
            void *lib = dlopen(path.fileSystemRepresentation, RTLD_NOW);
            void (*run)(void) = lib ? dlsym(lib, "xgauge_panel") : NULL;
            if (!run) { fprintf(stderr, "%s\n", dlerror()); return 1; }
            run();
            return 0;
        }
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        bool first = ![defaults boolForKey:@"configured"];
        [defaults setBool:YES forKey:@"configured"];
        if (first || login_enabled() || !strcmp(mode, "--enable")) return login_start() ? 0 : 1;
    }
    return agent_main();        // 用户关掉了随登录启动，这次只运行到退出为止
}
