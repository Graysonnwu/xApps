// 结束进程的完整流程（用自己启动的进程来试），和面板各页的数据。运行：Tests/run.sh
import AppKit

@main struct Test {
    static var failed = 0
    static func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
    static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    static func start(_ script: String) -> Process { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script]; try! p.run(); return p }
    static func sampled(_ model: Model) { var done = false; model.sample(quick: false) { done = true }; while !done { spin(0.02) } }

    /// 面板各页：换过去能拿到自己的数据，名单按那一页的东西排。
    static func pages(_ model: Model) {
        let n = Series.count.rawValue
        var points = [Float16](repeating: .nan, count: 2 * n)
        points[Series.user.rawValue] = 0.1; points[n + Series.user.rawValue] = 0.2; points[n + Series.down.rawValue] = 1.5
        let track = Track(Substring(points.withUnsafeBytes { Data($0) }.base64EncodedString()))
        check("历史数据解码", track.count == 2 && abs(track(.user, 0) - 0.1) < 0.001 && track(.down, 0).isNaN && track.last(.down) == 1.5)
        check("空历史、坏历史不出错", Track("").count == 0 && Track("不是").count == 0 && Track("").last(.user).isNaN)
        let k = Metric.count.rawValue
        model.receive(now: Substring((0..<2 * k).map { Double($0) }.withUnsafeBytes { Data($0) }.base64EncodedString()))
        check("此刻的数据解码", model[.memory] == Double(Metric.memory.rawValue) && model.line(.free).share == Double(k + Metric.free.rawValue))
        model.receive(now: "AAAA"); check("不完整的数据不采用", model[.memory] == Double(Metric.memory.rawValue))

        let folder = FileManager.default.temporaryDirectory.appending(path: "xgauge-model-test-\(getpid())")
        let writer = start("while :; do /bin/dd if=/dev/urandom of='\(folder.path)' bs=1m count=4 2>/dev/null; /bin/sync; done")
        model.tab = .disk; sampled(model); spin(1); sampled(model); spin(1); sampled(model)
        let disk = model.sorted(by: .disk), rates = disk.map(\.stir)
        check("硬盘页：剩余空间", model.disk.total > 0 && model.disk.left < model.disk.total)
        check("硬盘页：名单先列在动的，按快慢排", model.settled && disk.contains(where: \.active) && zip(rates, rates.dropFirst()).allSatisfy { max($0, 100) >= $1 || $1 < 100 })
        check("硬盘页：只列读写过的进程", disk.allSatisfy { $0.members.allSatisfy { $0.total > 0 } })
        writer.terminate(); try? FileManager.default.removeItem(at: folder)
        model.tab = .network; check("刚换页时不拿上一页的名单充数", !model.settled && model.sorted(by: .network).isEmpty)
        sampled(model); spin(1); sampled(model)
        check("网络页：开机以来的流量", model.settled && model.net.traffic.in > 0)
        check("网络页：代理排在最后", { let p = model.sorted(by: .network).map(\.proxy); return p.firstIndex(of: true).map { p[$0...].allSatisfy { $0 } } ?? true }())
        model.tab = .battery; sampled(model); spin(1); sampled(model)
        check("电池页", has_battery() == (model.battery.level > 0) && !model.sorted(by: .battery).isEmpty)
        model.tab = .cpu; sampled(model); check("回到 CPU 页", model.settled && model.cpu.cores > 0 && !model.sorted(by: .cpu).isEmpty)
        model.rest()

        // 设置。这里写的是测试程序自己的偏好，不动 xGauge 的
        model.watch = watch_mask()
        model.toggle(.network); check("关掉网络，就没有那一页", !model.tabs.contains(.network) && !model.choices.contains(.down))
        model.tab = .network; check("正看着的页被关掉时，换到第一页", model.page == model.tabs.first)
        model.toggle(.network); model.choose(.down, line: 0); check("菜单栏改写网速", model.lines == [.down, .memory])
        model.toggle(.network); check("网络关掉后，菜单栏换成还在看的", model.lines == [.CPU, .memory])
        for w in [Watch.CPU, .memory, .disk, .battery] { model.toggle(w) }
        check("最后一项关不掉", model.tabs.count == 1 && !model.canTurnOff(model.tabs[0].watch))
        check("写法", Format.rate(0) == "0 KB/s" && Format.rate(20) == "1 KB/s" && Format.rate(1.25e6) == "1.2 MB/s" && Format.space(494.4e9) == "494 GB" && Format.space(61.44e9) == "61.4 GB" && Format.space(2e12) == "2.00 TB" && Format.watts(0.052) == "52 mW" && Format.watts(1.234) == "1.23 W")
    }

    static func main() {
        let polite = start("while :; do /bin/sleep 0.1; done"), stubborn = start("trap '' TERM; while :; do /bin/sleep 0.1; done"), bystander = start("while :; do /bin/sleep 0.1; done")
        let model = Model()
        model.merged = false
        var finished = false
        model.sample(quick: true) { finished = true }
        while !finished { spin(0.05) }
        finished = false; spin(0.4); model.sample(quick: false) { finished = true }
        while !finished { spin(0.05) }
        func find(_ pid: pid_t) -> Proc? { model.groups.flatMap(\.members).first { $0.pid == pid } }
        guard let a = find(polite.processIdentifier), let b = find(stubborn.processIdentifier), let c = find(bystander.processIdentifier) else { check("能找到测试进程", false); exit(1) }
        check("能读到系统进程", model.groups.contains { $0.name == "WindowServer" && $0.memory > 0 })
        check("系统进程不给结束按钮", model.groups.flatMap(\.members).filter { ["WindowServer", "launchd", "loginwindow", "Dock", "程序坞", "Finder", "访达"].contains($0.name) }.allSatisfy { !model.canEnd($0) })
        model.end(a); spin(0.3)
        check("点一次只询问，不结束", polite.isRunning && model.arming == a.key)
        model.end(c); check("换一个点，之前的询问作废", model.arming == c.key); 
        model.end(a); check("再点回来仍是询问", model.arming == a.key && polite.isRunning)
        model.end(a); spin(0.4)
        check("确认后结束", !polite.isRunning)
        model.end(b); model.end(b); spin(0.5); model.end(b); spin(0.3)
        check("不理会结束信号的，三秒内再点也不强杀", stubborn.isRunning && model.endLabel(b) == "正在结束")
        spin(3); check("三秒后按钮变为强制结束", model.endLabel(b) == "强制结束")
        model.end(b); spin(0.4); check("强制结束有效", !stubborn.isRunning)
        let fake = Proc(pid: c.pid, started: c.started + 1, name: "x", bundle: nil, memory: 1, cpu: 0, mine: true)
        model.arming = nil; model.end(fake); model.end(fake); spin(0.4)
        check("进程号被别的进程复用时不误杀", bystander.isRunning)
        model.arming = fake.key; model.end(c); spin(0.3)
        check("对旧进程点过的“结束”，不会算到复用同一进程号的新进程头上", bystander.isRunning && model.arming == c.key)
        bystander.terminate()
        model.merged = true
        let total = model.groups.reduce(0) { $0 + $1.members.count }
        check("合并后进程一个不少", total == Set(model.groups.flatMap { $0.members.map(\.pid) }).count && model.groups.contains { $0.members.count > 3 })
        pages(model)
        print(failed == 0 ? "全部通过" : "失败 \(failed) 项")
        exit(Int32(failed))
    }
}
