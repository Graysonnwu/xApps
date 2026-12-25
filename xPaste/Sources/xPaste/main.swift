import AppKit

umask(0o077)               // 数据库、图片、缩略图从创建那一刻起就只有本人可读
signal(SIGPIPE, SIG_IGN)   // 子进程提前退出时，写管道应当报错而不是杀掉整个 App
Helper.runIfRequested()

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
