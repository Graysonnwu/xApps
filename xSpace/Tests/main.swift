// 造一份假的家目录，核对量出来的大小、变化和清理。scripts/test.sh 会编译并运行。
import Foundation
var ok = 0, bad = 0
func check<T: Equatable>(_ n: String, _ got: T, _ want: T) { if got == want { ok += 1 } else { bad += 1; print("✗ \(n)：\(got) ≠ \(want)") } }
let fm = FileManager.default, home = Place.home, mb: UInt64 = 1 << 20
precondition(home.contains("/xspace-test-"), "只能在假目录里跑")
func file(_ p: String, _ m: Int, age: Double = 0) {
    let f = home + "/" + p; try! fm.createDirectory(atPath: (f as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    var d = Data(count: m << 20); d.withUnsafeMutableBytes { b in for i in stride(from: 0, to: b.count, by: 4096) { b[i] = UInt8.random(in: 1...255) } }
    try! d.write(to: URL(fileURLWithPath: f)); if age > 0 { try! fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age * 86400)], ofItemAtPath: f) }
}
func there(_ p: String) -> Bool { var s = stat(); return lstat(home + "/" + p, &s) == 0 }

file("Documents/a/b/c/d/e/f/深.bin", 40); file("Documents/a/大.mp4", 320); file("Documents/小/x.bin", 3)
link(home + "/Documents/a/大.mp4", home + "/Documents/另一个名字.mp4")
file("outside/precious.bin", 30); symlink(home + "/outside", home + "/Documents/链接")
file("Library/Containers/com.x/Data/y.bin", 20); file("Library/Other/z.bin", 12)
file("锁/里面.bin", 11); chmod(home + "/锁", 0)
let s = Scan(); s.run(); chmod(home + "/锁", 0o755)
func near(_ n: String, _ got: UInt64, _ m: UInt64) { check(n, (got + mb / 2) / mb, m) }
near("硬链接只算一次、链接不跟、别的 App 的数据不看", s.bytes, 40 + 320 + 3 + 30 + 12); near("深处的能找到", s.size("~/Documents/a/b/c/d/e/f"), 40); near("跨层相加", s.size("~/Documents"), 363)
check("太小的收起来", s.node("~/Documents/小") == nil, true); check("大文件", s.bigs.count, 2); check("数文件", s.files, 7)          // 硬链接的两个名字、链接本身都数
check("不在范围里的路径", s.size("/没有/这里"), 0)

let d = Disk.now(); check("四块加起来就是总量", d.free + d.data + d.swap + d.system, d.total); check("系统有大小", d.system > 5_000_000_000, true)

var old = Snapshot(s, disk: d, at: Date().timeIntervalSince1970 - 86400), new = old
func cut(_ s: inout Snapshot, _ path: String, _ by: Int64) { var p = path; while true { if let v = s.sizes[p] { s.sizes[p] = UInt64(Int64(v) - by) }; guard let i = p.lastIndex(of: "/") else { break }; p = String(p[..<i]) } }
old.sizes = ["~": 9000 * mb, "~/a": 5000 * mb, "~/a/b": 3000 * mb, "~/a/b/c": 2000 * mb, "~/x": 3000 * mb, "交换文件": 2000 * mb]
new.sizes = ["~": 9700 * mb, "~/a": 6000 * mb, "~/a/b": 4000 * mb, "~/a/b/c": 3000 * mb, "~/x": 2500 * mb, "~/n": 200 * mb, "交换文件": 2050 * mb]
var c = new.changes(since: old); check("说到最具体的那层", c.map(\.path), ["~/a/b/c", "~/x", "~/n"]); check("差多少", c.map { $0.delta / Int64(mb) }, [1000, -500, 200])
new.sizes["~/a"] = 6300 * mb; new.sizes["~"] = 10000 * mb; c = new.changes(since: old); check("上一层自己多的也说", c.first { $0.path == "~/a（其余）" }?.delta, 300 * Int64(mb))
do { var a = old, b = old; a.sizes = ["~": 5000 * mb, "~/L": 4000 * mb, "~/L/涨": 1000 * mb, "~/L/删": 2000 * mb]; b.sizes = ["~": 5000 * mb, "~/L": 4000 * mb, "~/L/涨": 2000 * mb, "~/L/删": 1000 * mb]
    check("上层没变，里面一涨一删也要说", Set(b.changes(since: a).map(\.path)), ["~/L/涨", "~/L/删"]) }
old.full = false; new.full = true; new.sizes["~/Library/Containers"] = 30000 * mb; new.sizes["~/Library"] = 31000 * mb; new.sizes["~"] = 41000 * mb
c = new.changes(since: old); check("刚能看到的不算涨", c.contains { $0.path.contains("Library") || $0.path == "~（其余）" }, false); check("别处照说", c.contains { $0.path == "~/a/b/c" }, true)
let now = Date().timeIntervalSince1970; for i in 0..<80 { old.at = now - Double(80 - i) * 86400; try! old.save() }
check("旧的每月只留一份", Snapshot.days().count < 42 && Snapshot.days().count > 35, true); check("读得回来", Snapshot.load(Snapshot.days().last!)?.sizes, old.sizes)

func cache(_ n: String) -> Cache { Cache.all.first { $0.name.hasPrefix(n) }! }
file(".cache/uv/w/a.bin", 5); file("Library/Caches/pip/b.bin", 4); near("量缓存", cache("Python").measure(), 9)
symlink(home + "/outside", home + "/.cache/uv/w/顺着删"); symlink(home + "/outside", home + "/Library/Caches/Homebrew")
var r = cache("Python").clean(); near("清掉多少", r.bytes, 9); check("没有失败", r.failed, 0); check("里面空了", there(".cache/uv/w"), false); check("外面的文件还在", there("outside/precious.bin"), true); check("文件夹留着", there(".cache/uv"), true)
r = cache("Homebrew").clean(); check("缓存本身是链接就不动", r.bytes == 0 && there("Library/Caches/Homebrew") && there("outside/precious.bin"), true)
file("go/pkg/mod/cache/m/v.zip", 6); chmod(home + "/go/pkg/mod/cache/m", 0o555); r = cache("Go").clean(); check("只读的也清得掉", there("go/pkg/mod/cache/m"), false)
file("Library/Logs/旧.log", 2, age: 40); file("Library/Logs/新.log", 2, age: 2); r = cache("旧日志").clean(); check("只清旧日志", [there("Library/Logs/旧.log"), there("Library/Logs/新.log")], [false, true])
file("Library/Caches/Google/Chrome/c.bin", 1); let h = FileHandle(forReadingAtPath: home + "/Library/Caches/Google/Chrome/c.bin"); check("有程序开着就说在用", cache("Chrome").busy([]), ""); try! h!.close(); check("关了就不在用", cache("Chrome").busy([]) == nil, true); check("认得程序名", cache("Chrome").busy(["Google Chrome"]), "Google Chrome")
do { let f = home + "/brew.rb"; try! "sleep 5".write(toFile: f, atomically: true, encoding: .utf8); let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash")
    p.arguments = ["--norc", "--noprofile", "-o", "posix", "-o", "pipefail", f, "", "install"]; p.environment = ["GOPATH": "/x/go", "PATH": "/bin"]; try! p.run(); usleep(200_000); let run = Cache.running()
    check("脚本名排在后面也认得", run.contains("brew"), true); check("不把环境变量当参数", run.contains("go"), false); p.terminate(); p.waitUntilExit() }
do { let f = home + "/npm-cli.js"; try! "sleep 5".write(toFile: f, atomically: true, encoding: .utf8); let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/bash"); p.arguments = [f]; try! p.run(); usleep(200_000); check("认得脚本写的工具", cache("npm").busy(Cache.running()), "npm"); p.terminate(); p.waitUntilExit() }
check("真能看到在跑的程序", Cache.running().contains("tests"), true)
// 上一层是链接：名单里的路径看着正常，其实通到外面
file("elsewhere/Homebrew/珍贵.bin", 3); try! fm.removeItem(atPath: home + "/Library/Caches"); symlink(home + "/elsewhere", home + "/Library/Caches"); r = cache("Homebrew").clean()
check("上一层是链接也不动", [cache("Homebrew").measure() == 0, there("elsewhere/Homebrew/珍贵.bin")], [true, true]); unlink(home + "/Library/Caches")
file(".npm/_cacache/锁着/里面/a.bin", 2); chmod(home + "/.npm/_cacache/锁着/里面", 0); r = cache("npm").clean(); check("没有读权限的也清得掉", [there(".npm/_cacache/锁着"), r.failed == 0], [false, true])
if let image = Place.env["XSPACE_IMAGE"] {          // 缓存里挂着一个盘：盘里的东西不能动
    file(".cache/uv/假.bin", 1); try! fm.createDirectory(atPath: home + "/.cache/uv/盘", withIntermediateDirectories: true)
    func sh(_ a: String...) -> Int32 { let p = Process(); p.executableURL = URL(fileURLWithPath: a[0]); p.arguments = Array(a.dropFirst()); p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice; try! p.run(); p.waitUntilExit(); return p.terminationStatus }
    check("挂上", sh("/usr/bin/hdiutil", "attach", image, "-mountpoint", home + "/.cache/uv/盘", "-nobrowse", "-noautoopen"), 0); file(".cache/uv/盘/盘里的.bin", 1)
    near("量的时候不算盘里的", cache("Python").measure(), 1); r = cache("Python").clean(); check("盘里的还在，外面的清了", [there(".cache/uv/盘/盘里的.bin"), there(".cache/uv/假.bin")], [true, false]); _ = sh("/usr/bin/hdiutil", "detach", "-force", home + "/.cache/uv/盘")
}
file(".npm/_cacache/x.bin", 1); chmod(home + "/.npm/_cacache", 0o555); r = cache("npm").clean(); do { var s = stat(); stat(home + "/.npm/_cacache", &s); check("只读的缓存目录清得掉，权限还原", [r.failed == 0, !there(".npm/_cacache/x.bin"), s.st_mode & 0o777 == 0o555], [true, true, true]); chmod(home + "/.npm/_cacache", 0o755) }
check("只清写明的地方", Cache.all.flatMap(\.paths).allSatisfy { p in ["~/Library/Caches/", "~/.cache/", "~/.npm/_cacache", "~/go/pkg/mod/cache", "~/.cargo/registry/cache", "~/Library/Developer/Xcode/DerivedData", "~/Library/Logs"].contains { p.hasPrefix($0) } }, true)
print("通过 \(ok)，失败 \(bad)"); exit(bad == 0 ? 0 : 1)
