// 能放心清的东西。只有写在这里的地方才会删，都是会自己再长出来的缓存。
import Foundation

struct Cache: Identifiable {
    let name: String, paths: [String], note: String
    var usual = true                    // 默认勾上：重新生成又快又不用联网下载很多
    var tools: [String] = []            // 这些程序在跑时不清
    var id: String { name }

    static let all: [Cache] = [
        Cache(name: L("Homebrew 安装包"), paths: ["~/Library/Caches/Homebrew"], note: L("装过的软件不受影响"), tools: ["brew"]),
        Cache(name: L("Python 包缓存（uv、pip）"), paths: ["~/.cache/uv", "~/Library/Caches/uv", "~/Library/Caches/pip", "~/.cache/pip"], note: L("装好的环境不受影响，下次新装时重新下载"), tools: ["uv", "uvx", "pip", "pip3"]),
        Cache(name: L("npm、pnpm、Yarn 缓存"), paths: ["~/.npm/_cacache", "~/Library/Caches/pnpm", "~/Library/Caches/Yarn", "~/Library/Caches/node-gyp"], note: L("下次新装时重新下载"), tools: ["npm", "pnpm", "yarn"]),
        Cache(name: L("编译缓存（Swift、Go、Rust）"), paths: ["~/.cache/clang/ModuleCache", "~/Library/Caches/org.swift.swiftpm", "~/Library/Caches/go-build", "~/Library/Developer/Xcode/DerivedData", "~/.cargo/registry/cache"], note: L("下次编译会慢一回"), tools: ["go", "gopls", "swiftc", "swift-build", "swift-frontend", "sourcekit-lsp", "cargo", "rustc", "rust-analyzer", "clang", "clangd", "xcodebuild", "XCBBuildService", "Xcode"]),
        Cache(name: L("Blender 着色器"), paths: ["~/.cache/cycles", "~/Library/Caches/Blender", "~/Library/Caches/org.blenderfoundation.blender"], note: L("下次渲染会先编译一会儿"), tools: ["Blender", "blender"]),
        Cache(name: L("Go 模块"), paths: ["~/go/pkg/mod/cache"], note: L("下次编译时重新下载"), usual: false, tools: ["go", "gopls"]),
        Cache(name: L("自动化用的浏览器"), paths: ["~/Library/Caches/ms-playwright", "~/.cache/puppeteer"], note: L("AI 开网页、截图要用，下次要重新下载几百 MB"), usual: false, tools: ["Chromium", "Google Chrome for Testing", "chrome-headless-shell", "headless_shell", "firefox"]),
        Cache(name: L("Chrome 缓存"), paths: ["~/Library/Caches/Google/Chrome"], note: L("登录状态不受影响，网页头一次打开会慢一点"), usual: false, tools: ["Google Chrome"]),
        Cache(name: L("旧日志"), paths: ["~/Library/Logs"], note: L("只清 30 天没动过的"), usual: false),
    ]
    var existing: [String] { paths.map(Place.full).filter { plain_folder($0) } }          // 路上有链接的不算，免得顺着删到别处
    private var logs: Bool { paths == ["~/Library/Logs"] }

    /// 现在有多大。
    func measure() -> UInt64 { existing.reduce(0) { $0 + Self.weigh($1, older: logs ? Date().timeIntervalSince1970 - 30 * 86400 : nil) } }
    func busy(_ running: Set<String>) -> String? { tools.first(where: running.contains) ?? (!logs && existing.contains { folder_in_use($0) } ? "" : nil) }

    /// 清空里面的东西，文件夹本身留着。返回清掉多少、有几个没清成。
    func clean() -> (bytes: UInt64, failed: Int) {
        var bytes: UInt64 = 0, failed: Int32 = 0
        for root in existing where empty_folder(root, logs ? Int(Date().timeIntervalSince1970) - 30 * 86400 : 0, &bytes, &failed) != 0 { failed += 1 }
        return (bytes, Int(failed))
    }
    private static func weigh(_ path: String, older: Double?) -> UInt64 {
        final class Bag { var bytes: UInt64 = 0, dirs: [String] = [], older: Double?; init(_ o: Double?) { older = o } }
        let bag = Bag(older)
        let code = list_folder(path, Unmanaged.passUnretained(bag).toOpaque()) { e, c in
            let b = Unmanaged<Bag>.fromOpaque(c!).takeUnretainedValue(), e = e!.pointee
            if e.mount { return }
            if e.dir { b.dirs.append(String(cString: e.name)) } else if b.older == nil || !e.link && Double(e.changed) < b.older! { b.bytes += e.bytes / UInt64(max(1, e.links)) }
        }
        return code == 0 ? bag.dirs.reduce(bag.bytes) { $0 + weigh(path + "/" + $1, older: older) } : 0
    }
    static func running() -> Set<String> {
        // 分两步写：放在一句里，prefix 拿到的是系统填进去之前的那份，全是 0
        var pids = [pid_t](repeating: 0, count: Int(max(0, proc_listallpids(nil, 0))) + 64), out: Set<String> = [], buffer = [CChar](repeating: 0, count: 4096)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride)))
        guard n > 0 else { return Set(all.flatMap(\.tools)) }          // 查不到就当都开着
        for p in pids.prefix(n) where p > 0 && proc_pidpath(p, &buffer, 4096) > 0 {
            let name = (String(cString: buffer) as NSString).lastPathComponent; out.insert(name)
            if ["ruby", "node", "bash", "zsh", "sh"].contains(name) || name.lowercased().hasPrefix("python") { out.formUnion(script(p)) }          // brew、npm、pip 是脚本，进程名是 ruby、node、python
        }
        return out
    }
    /// 解释器在跑的是哪个脚本：看它的前几个参数。
    private static func script(_ pid: pid_t) -> [String] {
        // 依次是：参数个数、程序路径、几个补齐的 0、参数、环境变量。参数可能是空串，要按个数取，不然会取到环境变量里去
        var mib = [CTL_KERN, KERN_PROCARGS2, pid], size = 1 << 20, b = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &b, &size, nil, 0) == 0, size > 4 else { return [] }
        let count = Int(b.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) })
        guard count > 1, let end = b[4..<size].firstIndex(of: 0), let first = b[end..<size].firstIndex(where: { $0 != 0 }) else { return [] }
        return b[first..<size].split(separator: 0, maxSplits: min(count, 16), omittingEmptySubsequences: false).prefix(min(count, 16)).dropFirst().map {
            var n = (String(decoding: $0, as: UTF8.self) as NSString).lastPathComponent
            for e in [".js", ".cjs", ".rb"] where n.hasSuffix(e) { n = String(n.dropLast(e.count)) }
            return n == "npm-cli" ? "npm" : n.hasPrefix("yarn-") ? "yarn" : n
        }
    }
}
