// 结束进程的完整流程，用自己启动的进程来试。运行：Tests/model_test.sh
import AppKit

@main struct Test {
    static var failed = 0
    static func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failed += 1 } }
    static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }
    static func start(_ script: String) -> Process { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", script]; try! p.run(); return p }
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
        model.receive(history: "19327d01fafafa04", long: false)
        check("历史数据解码", model.fine.count == 2 && abs(model.fine[0].user - 0.1) < 0.001 && model.fine[1].level == 4)
        model.receive(history: "", long: false); check("空历史不出错", model.fine.isEmpty)
        print(failed == 0 ? "全部通过" : "失败 \(failed) 项")
        exit(Int32(failed))
    }
}
