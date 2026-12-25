# xSnap

两件事，一个后台（约 10 MB），没有菜单栏图标，共用一份“辅助功能”权限（macOS 27.3 起叫“系统与 App 保护覆盖”）：

- **中键**：三指（或四指）按下触控板 = 鼠标中键。
- **窗口**：快捷键和拖到屏幕边缘吸附，规则与 Magnet 的默认设置一致。

| ⌃⌥ 加 | 位置 | ⌃⌥ 加 | 位置 |
|---|---|---|---|
| ← → ↑ ↓ | 左、右、上、下半屏 | E R T | 左、中、右三分之二 |
| U I J K | 左上、右上、左下、右下 | ↩ | 最大化 |
| D F G | 左、中、右三分之一 | C | 居中 |
| ⌫ | 还原 | ⌘← ⌘→ | 移到上一块、下一块显示器 |

- 构建：`scripts/build.sh`，只需要 Command Line Tools，产物在 `build/`。
- 启停：打开 App 用右上角开关；或 `…/MacOS/xSnap --enable`、`--disable`。
- 自己构建默认是临时签名，**每次重新构建后都要重新授权**；想避免，见[主页](../README.md)“权限”一节。

| 文件 | 作用 |
|---|---|
| `Sources/engine.c` | 中键的判断逻辑：手指数、按下与抬起配对、轻点 |
| `Sources/windows.c` | 窗口：规则表、快捷键、拖动识别、还原 |
| `Sources/agent.c` | 后台：读触控板、改写点击、处理唤醒和妙控板插拔 |
| `Sources/loop.m` | 后台的主循环：收快捷键；再次双击 App 时打开设置窗口 |
| `Sources/Windows.swift` | 落点预览（拖动时才启动的小进程）、快捷键一览、自检 |
| `Sources/UI.swift` | 设置窗口，只在打开 App 时载入 |
| `Sources/Autostart.swift` | 随登录启动：`~/Library/LaunchAgents/app.xsnap.agent.plist` |

## 测试

```
clang Sources/engine.c Tests/engine_test.c -framework ApplicationServices -o /tmp/t && /tmp/t
clang Tests/windows_test.c -framework ApplicationServices -framework Carbon -o /tmp/w && /tmp/w
swiftc -O -swift-version 5 Tests/live_test.swift -o /tmp/live_test && /tmp/live_test     # 需已授权；会自己开窗口、发快捷键、拖动，约 20 秒，期间别动鼠标键盘
```

卸载：先停用，再删 App。
