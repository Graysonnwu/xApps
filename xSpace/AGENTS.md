# 维护 xSpace

`Sources/Core`：`walk.c` 用 getattrlistbulk 列目录，`Scan.swift` 量大小和每日快照，`Clean.swift` 清理名单。`Sources/App`：窗口；`Watch.swift` 是 launchd 每半小时叫起来的那部分，够用就退出，不够才留图标。

- **能删什么只看 `Clean.swift` 的名单。** 加新的一条要满足：会自己再长出来、删了不丢登录和设置、写明 `tools`。对话、模型、项目、数据库永远不进名单。删除走 `walk.c` 的 `empty_folder`，抓着打开的文件夹删，路上有链接就拒绝、挂着别的盘就跳过，不要换回按路径删的 `removeItem`。改完必须跑 `scripts/test.sh`，它在假目录里核对不会顺着链接删到外面。
- 没有完全磁盘访问权限时要跳过 `Place.guarded`，否则系统会弹窗。每日自动量只在界面完整量过一次之后才开始，也是为了不弹窗。
- 几个 APFS 宗卷共用空间，`statfs` 分不开，用 `volume_used`。克隆出来的文件会重复计。
- 快照在 `~/Library/Application Support/xSpace/history/`，最近五周每天一份，更早每月一份。两次权限不同，刚能看到的地方不算涨。
- 从启动台或 `open` 打开时，它用自己的身份，量真目录系统就会弹窗问文稿、桌面。只有 `XSPACE_SHOT` 会跳过头一次的说明页，别给其他测试开关也开这个口子。查有没有弹窗要看屏幕上有没有 `UserNotificationCenter` 的窗口，日志里看不出来。
- 测试环境变量：`XSPACE_HOME`、`XSPACE_STORE`、`XSPACE_FREE`（假装只剩多少字节）、`XSPACE_SHOT`（每页存一张图后退出）、`XSPACE_DARK`。
- 把文件挪到外接盘、原处留链接的人，可以让总览在盘没接时提醒：`defaults write app.xspace.mac movedIndex 路径`，指向一个 JSON，里面有 `diskName` 和 `assetCount`。没设就什么都不显示。
