import AppKit
import CryptoKit

extension Notification.Name { static let storeChanged = Notification.Name("xPasteStoreChanged") }

/// 历史存储。正文和图片都在磁盘上，内存里不保留任何条目。
final class Store {
    static let shared = Store()

    private static let inlineLimit = 16 * 1024
    let directory: URL
    let blobs: URL
    private let thumbs: URL
    private let queue = DispatchQueue(label: "xpaste.store", qos: .userInitiated)
    private var db: Database!

    private init() {
        let fm = FileManager.default
        if let custom = ProcessInfo.processInfo.environment["XPASTE_DATA"] {
            directory = URL(fileURLWithPath: custom, isDirectory: true)
        } else {
            directory = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("xPaste", isDirectory: true)
        }
        blobs = directory.appendingPathComponent("blobs", isDirectory: true)
        thumbs = directory.appendingPathComponent("thumbs", isDirectory: true)
    }

    func open() throws {
        let fm = FileManager.default
        for dir in [directory, blobs, thumbs] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        }
        try queue.sync {
            db = try Database(path: directory.appendingPathComponent("history.sqlite").path)
            try db.exec("""
                PRAGMA journal_mode=WAL; PRAGMA synchronous=NORMAL; PRAGMA cache_size=-512;
                PRAGMA mmap_size=0; PRAGMA foreign_keys=ON; PRAGMA secure_delete=ON;
                CREATE TABLE IF NOT EXISTS items(
                    id INTEGER PRIMARY KEY AUTOINCREMENT, kind INTEGER NOT NULL, title TEXT NOT NULL, search TEXT NOT NULL,
                    app_bundle TEXT, app_name TEXT, created REAL NOT NULL, last_used REAL NOT NULL,
                    copies INTEGER NOT NULL DEFAULT 1, pinned INTEGER NOT NULL DEFAULT 0,
                    hash TEXT NOT NULL UNIQUE, bytes INTEGER NOT NULL, meta BLOB NOT NULL);
                CREATE INDEX IF NOT EXISTS items_order ON items(pinned DESC, last_used DESC);
                CREATE TABLE IF NOT EXISTS reps(
                    item_id INTEGER NOT NULL REFERENCES items(id) ON DELETE CASCADE,
                    item INTEGER NOT NULL, position INTEGER NOT NULL, uti TEXT NOT NULL, inline BLOB, file TEXT);
                CREATE INDEX IF NOT EXISTS reps_item ON reps(item_id);
                """)
            sweepOrphans()      // 必须赶在开始监听之前，否则会误删子进程刚写好、尚未登记的图片
        }
        queue.async { [self] in trimLocked() }
    }

    // MARK: 读取

    func list(matching search: String = "") -> [Clip] {
        let terms = search.split(whereSeparator: \.isWhitespace).prefix(8)
        var sql = "SELECT id,kind,title,app_bundle,app_name,created,last_used,copies,pinned,bytes,meta FROM items"
        var args: [Any?] = []
        if !terms.isEmpty {
            sql += " WHERE " + terms.map { _ in "(search LIKE ? ESCAPE '\\' OR app_name LIKE ? ESCAPE '\\')" }.joined(separator: " AND ")
            for term in terms {
                let escaped = term.replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%").replacingOccurrences(of: "_", with: "\\_")
                args += ["%\(escaped)%", "%\(escaped)%"]
            }
        }
        sql += " ORDER BY pinned DESC, last_used DESC"
        return queue.sync {
            let decoder = JSONDecoder()
            return attempt("list") {
                try db.query(sql, args) { r in
                    Clip(id: r.int64(0), kind: Kind(rawValue: r.int(1)) ?? .text, title: r.text(2) ?? "",
                         appBundle: r.text(3), appName: r.text(4), created: r.double(5), lastUsed: r.double(6),
                         copies: r.int(7), pinned: r.int(8) != 0, bytes: r.int(9),
                         meta: (r.data(10).flatMap { try? decoder.decode(Meta.self, from: $0) }) ?? Meta())
                }
            } ?? []
        }
    }

    /// 大块数据以内存映射返回：不计入物理占用，且条目随后被删除时映射仍然有效。
    func reps(of id: Int64) -> [Rep] {
        queue.sync {
            let rows = attempt("reps") {
                try db.query("SELECT item,uti,inline,file FROM reps WHERE item_id=? ORDER BY item,position", [id]) {
                    (item: $0.int(0), uti: $0.text(1) ?? "", inline: $0.data(2), file: $0.text(3))
                }
            } ?? []
            return rows.compactMap { row in
                if let inline = row.inline { return Rep(item: row.item, uti: row.uti, data: inline) }
                guard let file = row.file,
                      let data = try? Data(contentsOf: blobs.appendingPathComponent(file), options: .alwaysMapped) else { return nil }
                var rep = Rep(item: row.item, uti: row.uti, data: data)
                rep.blob = file
                return rep
            }
        }
    }

    /// 供子进程写回剪贴板。大文件给出硬链接，这样条目随即被删除或淘汰也不影响；用完调用 `discard(names)`。
    func export(_ id: Int64, only uti: String? = nil) -> (entries: [Helper.Entry], links: [String]) {
        queue.sync {
            var links: [String] = []
            let rows = attempt("export") {
                try db.query("SELECT item,uti,inline,file FROM reps WHERE item_id=? ORDER BY item,position", [id]) {
                    (item: $0.int(0), uti: $0.text(1) ?? "", inline: $0.data(2), file: $0.text(3))
                }
            } ?? []
            let entries = rows.filter { uti == nil || $0.uti == uti }.compactMap { row -> Helper.Entry? in
                if let inline = row.inline { return Helper.Entry(item: row.item, uti: row.uti, file: nil, data: inline) }
                guard let file = row.file else { return nil }
                let name = UUID().uuidString, link = blobs.appendingPathComponent(name)
                guard (try? FileManager.default.linkItem(at: blobs.appendingPathComponent(file), to: link)) != nil else { return nil }
                links.append(name)
                return Helper.Entry(item: row.item, uti: row.uti, file: link.path, data: nil)
            }
            return (entries, links)
        }
    }

    func thumbURL(_ id: Int64) -> URL { thumbs.appendingPathComponent("\(id)") }
    func previewURL(_ id: Int64) -> URL { thumbs.appendingPathComponent("\(id)-preview") }

    // MARK: 写入

    /// 新内容入库；同样的内容再次复制时更新原条目并顶到最前。draft 里引用的 blob 文件由这里接管。
    private var clearedAt = Date.distantPast

    func save(_ draft: Draft) {
        queue.async { [self] in
            var written = draft.reps.compactMap(\.blob) + [draft.thumb, draft.preview].compactMap { $0 }
            var stale: [String] = []
            do {
                // 清空之前复制、清空之后才处理完的，一并丢弃
                guard draft.at > clearedAt else { return removeBlobs(written) }
                let now = draft.at.timeIntervalSince1970
                let meta = try JSONEncoder().encode(draft.meta)
                let bytes = draft.reps.reduce(0) { $0 + $1.size }
                var rows: [(Rep, String?)] = []
                for rep in draft.reps {
                    if let blob = rep.blob { rows.append((rep, blob)); continue }
                    guard rep.data.count > Self.inlineLimit else { rows.append((rep, nil)); continue }
                    let name = UUID().uuidString
                    let url = blobs.appendingPathComponent(name)
                    written.append(name)
                    try rep.data.write(to: url)
                    rows.append((rep, name))
                }
                // 同样的文字：纯文本不覆盖已存的富文本，只更新时间
                if let old = try db.query("SELECT id,meta FROM items WHERE hash=?", [draft.hash], { (id: $0.int64(0), meta: $0.data(1)) }).first {
                    let wasRich = old.meta.flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }?.rich == true
                    if draft.leftover || (wasRich && draft.meta.rich != true) {
                        removeBlobs(written)
                        if !draft.leftover { try db.run("UPDATE items SET last_used=MAX(last_used,?),copies=copies+1 WHERE id=?", [now, old.id]); changed() }
                        return
                    }
                }
                var id: Int64 = 0
                try db.transaction {
                    if let existing = try db.query("SELECT id FROM items WHERE hash=?", [draft.hash], { $0.int64(0) }).first {
                        id = existing
                        stale = try files(of: [id])
                        try db.run("DELETE FROM reps WHERE item_id=?", [id])
                        try db.run("""
                            UPDATE items SET kind=?,title=?,search=?,app_bundle=?,app_name=?,last_used=MAX(last_used,?),copies=copies+1,bytes=?,meta=? WHERE id=?
                            """, [draft.kind.rawValue, draft.title, draft.searchText, draft.appBundle, draft.appName, now, bytes, meta, id])
                    } else {
                        try db.run("""
                            INSERT INTO items(kind,title,search,app_bundle,app_name,created,last_used,hash,bytes,meta) VALUES(?,?,?,?,?,?,?,?,?,?)
                            """, [draft.kind.rawValue, draft.title, draft.searchText, draft.appBundle, draft.appName, now, now, draft.hash, bytes, meta])
                        id = db.lastInsertID
                    }
                    for (position, (rep, file)) in rows.enumerated() {
                        try db.run("INSERT INTO reps(item_id,item,position,uti,inline,file) VALUES(?,?,?,?,?,?)",
                                   [id, rep.item, position, rep.uti, file == nil ? rep.data : nil, file])
                    }
                }
                removeBlobs(stale)
                for (name, target) in [(draft.thumb, thumbURL(id)), (draft.preview, previewURL(id))] {
                    guard let name else { continue }
                    try? FileManager.default.removeItem(at: target)
                    try? FileManager.default.moveItem(at: blobs.appendingPathComponent(name), to: target)
                }
                trimLocked()
                changed()
            } catch {
                removeBlobs(written)
                NSLog("xPaste: 保存失败 %@", String(describing: error))
            }
        }
    }

    func touch(_ id: Int64) {
        mutate { try $0.run("UPDATE items SET last_used=?,copies=copies+1 WHERE id=?", [Date().timeIntervalSince1970, id]) }
    }

    func setPinned(_ id: Int64, _ pinned: Bool) {
        mutate { try $0.run("UPDATE items SET pinned=? WHERE id=?", [pinned, id]) }
    }

    func delete(_ id: Int64) {
        queue.async { [self] in
            attempt("delete") { try deleteLocked([id]) }
            changed()
        }
    }

    func clearUnpinned() {
        let now = Date()
        queue.async { [self] in
            clearedAt = now
            attempt("clear") {
                try deleteLocked(try db.query("SELECT id FROM items WHERE pinned=0") { $0.int64(0) })
                // 清空后不在磁盘上留下旧内容
                try db.exec("VACUUM")
                scrubLog()
            }
            changed()
        }
    }

    func trim() { queue.async { [self] in trimLocked(); changed() } }
    func releaseMemory() { queue.async { [self] in db?.releaseMemory() } }
    func flush() { queue.sync {} }

    func discard(_ names: [String?]) { queue.async { [self] in removeBlobs(names.compactMap { $0 }) } }

    // MARK: 私有

    private func mutate(_ body: @escaping (Database) throws -> Void) {
        queue.async { [self] in attempt("mutate") { try body(db) }; changed() }
    }

    private func trimLocked() {
        attempt("trim") {
            var ids = try db.query("SELECT id FROM items WHERE pinned=0 ORDER BY last_used DESC LIMIT -1 OFFSET ?", [Prefs.historyLimit]) { $0.int64(0) }
            if Prefs.keepDays > 0 {
                let cutoff = Date().timeIntervalSince1970 - Double(Prefs.keepDays) * 86400
                ids += try db.query("SELECT id FROM items WHERE pinned=0 AND last_used<?", [cutoff]) { $0.int64(0) }
            }
            if !ids.isEmpty { try deleteLocked(ids) }
        }
    }

    private func files(of ids: [Int64]) throws -> [String] {
        try ids.flatMap { try db.query("SELECT file FROM reps WHERE item_id=? AND file IS NOT NULL", [$0]) { $0.text(0) ?? "" } }
    }

    private func deleteLocked(_ ids: [Int64]) throws {
        let stale = try files(of: ids)
        try db.transaction { for id in ids { try db.run("DELETE FROM items WHERE id=?", [id]) } }
        removeBlobs(stale)
        scrubLog()
        for url in ids.flatMap({ [thumbURL($0), previewURL($0)] }) { try? FileManager.default.removeItem(at: url) }
    }

    /// 预写日志里仍有被删内容的明文，合并后截断。
    private func scrubLog() { attempt("checkpoint") { try db.run("PRAGMA wal_checkpoint(TRUNCATE)") } }

    private func removeBlobs(_ names: [String]) {
        for name in names where !name.isEmpty { try? FileManager.default.removeItem(at: blobs.appendingPathComponent(name)) }
    }

    /// 崩溃可能留下没有登记的文件，启动时清掉。
    private func sweepOrphans() {
        attempt("sweep") {
            let known = Set(try db.query("SELECT file FROM reps WHERE file IS NOT NULL") { $0.text(0) ?? "" })
            for name in try FileManager.default.contentsOfDirectory(atPath: blobs.path) where !known.contains(name) { removeBlobs([name]) }
            let ids = Set(try db.query("SELECT id FROM items") { String($0.int64(0)) })
            for name in try FileManager.default.contentsOfDirectory(atPath: thumbs.path) where !ids.contains(name.replacingOccurrences(of: "-preview", with: "")) {
                try? FileManager.default.removeItem(at: thumbs.appendingPathComponent(name))
            }
        }
    }

    @discardableResult
    private func attempt<T>(_ what: String, _ body: () throws -> T) -> T? {
        do { return try body() } catch {
            NSLog("xPaste: %@ 失败 %@", what, String(describing: error))
            return nil
        }
    }

    private func changed() { DispatchQueue.main.async { NotificationCenter.default.post(name: .storeChanged, object: nil) } }

    static func hash(_ parts: [Data]) -> String {
        var sha = SHA256()
        for part in parts { sha.update(data: withUnsafeBytes(of: part.count) { Data($0) }); sha.update(data: part) }
        return sha.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
