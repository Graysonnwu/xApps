#pragma once
/// 标准的 App 主循环：派发快捷键；用户再次双击 App 时调用 reopen。
void run_app_loop(void (^reopen)(void));
