#pragma once
#include <stdbool.h>

#define XGAUGE_ID "app.xgauge.mac"
#define XGAUGE_RELOAD "app.xgauge.mac.reload"        // 面板改了设置
#define XGAUGE_QUIT "app.xgauge.mac.quit"

int agent_main(void);
bool login_enabled(void);
bool login_set(bool on);        // 只增删登录项，不影响正在运行的
bool login_start(void);         // 写好登录项，并立即由系统启动后台
void login_stop(void);
