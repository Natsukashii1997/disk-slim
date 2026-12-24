import CryptoKit
import Foundation

// MARK: - 废纸篓

/// 移到废纸篓，返回它在废纸篓里的位置（撤销时用）。测试里换成假的，免得弄脏真实的废纸篓。
public protocol Trasher {
    func trash(_ url: URL) throws -> URL
}

public struct SystemTrasher: Trasher {
    public init() {}
    public func trash(_ url: URL) throws -> URL {
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return (result as URL?) ?? url
    }
}

// MARK: - 操作记录

public enum Outcome: String, Codable {
    case done
    case skipped
    case failed
}

public struct ItemResult: Codable {
    public let title: String
    public let paths: [String]
    public let cleanup: Cleanup
    public let outcome: Outcome
    public let message: String
    /// 移到废纸篓的大小（清空废纸篓后才释放）
    public let trashedBytes: Int64
    /// 已经真正释放的大小（直接删除、清理命令）
    public let freedBytes: Int64
    /// 原路径 → 废纸篓里的路径
    public let trashed: [String: String]
}

public struct Batch: Codable {
    public let id: String
    public let at: Date
    /// 清完一项追加一项（逐项落盘）
    public internal(set) var items: [ItemResult]
    /// 这一批里能放回的都放回了
    public var undone: Bool
    /// 已经放回原处的原路径；没放回的下次撤销还能再试
    public var restored: [String]?
    /// 操作记录没写成功等需要告诉用户的事；有它时不提供撤销
    public var note: String?
    /// 还在清（每清完一项落一次盘）。清完后去掉；一直为 true 说明那次清理中途断了（崩溃、被强退、断电），
    /// 已经移走的照样记着、能撤销
    public var unfinished: Bool? = nil
    /// 清理开始前、结束后的卷可用空间；旧记录没有这两个字段时按 nil 解码。
    public var availableBefore: Int64? = nil
    public var availableAfter: Int64? = nil

    public var trashedBytes: Int64 { items.reduce(0) { $0 + $1.trashedBytes } }
    public var freedBytes: Int64 { items.reduce(0) { $0 + $1.freedBytes } }

    /// 还在废纸篓里、可以放回的：原路径 → 废纸篓路径
    public var pending: [(String, String)] {
        let done = Set(restored ?? [])
        return items.flatMap { $0.trashed.map { ($0.key, $0.value) } }.filter { !done.contains($0.0) }.sorted { $0.0 < $1.0 }
    }
}

/// 操作记录存成一个 JSON 文件，只留最近 200 次。
public struct OperationLog {
    public let url: URL
    var file: RecordFile<[Batch]> { RecordFile(url: url) }
    static let keep = 200

    public init(url: URL) { self.url = url }

    public static func standard(home: URL) -> OperationLog {
        OperationLog(url: home.appendingPathComponent("Library/Application Support/disk-slim/history.json"))
    }

    /// 读不出来（文件坏了）时，先把坏文件改名留底再当作没有记录，下一次写入就不会把它覆盖掉（L-06）。
    /// 返回值的 `backup` 是留底文件的位置，没坏时为 nil；`unreadable` 表示文件在但读不了（权限、读错误），这时不能写。
    /// `readOnly` 为 true 时（扫描、查能不能撤销）坏文件不挪，只当没有记录。
    public func loadChecked(readOnly: Bool = false) -> (batches: [Batch], backup: URL?, unreadable: Bool) {
        let l = file.load(readOnly: readOnly)
        return (l.value ?? [], l.backup, l.unreadable)
    }

    public func load(readOnly: Bool = false) -> [Batch] { loadChecked(readOnly: readOnly).batches }

    /// 不加锁的整份写：调用方要先拿着 `withFileLock(url)`（撤销）
    public func save(_ batches: [Batch]) throws { try file.write(Array(batches.suffix(Self.keep))) }

    /// 加锁后把这一批写进记录：锁里重读最新内容，已有同 id 的原地替换，没有就追加到最后。
    /// 替换时保留记录里已经放回的（清理还没结束时，命令行可能已经撤销过这一批的一部分），不拿内存里的旧状态盖掉
    public func put(_ batch: Batch) throws {
        try file.update { latest in
            var all = latest.value ?? []
            if let i = all.firstIndex(where: { $0.id == batch.id }) {
                var merged = batch
                merged.restored = all[i].restored
                merged.undone = all[i].undone && merged.pending.isEmpty
                all[i] = merged
            } else {
                all.append(batch)
            }
            return Array(all.suffix(Self.keep))
        }
    }
}

// MARK: - 执行

public struct Cleaner {
    let safety: SafetyGuard
    let runner: CommandRunner
    let trasher: Trasher
    let log: OperationLog
    let newMeter: () -> SizeMeter
    let availableSpace: (URL) -> Int64?
    /// 执行前按规则再判一次（扫描和清理之间可能过了很久）；返回不清的原因，nil 表示照常清
    let recheck: (Finding) -> String?
    /// 用户刚在确认页点了。没有它，删了找不回的一律不删：自动清理、命令行就算哪天挑错了也过不了这一道
    let userConfirmed: Bool
    /// 沙盒自测时关掉：清理命令作用在真实电脑上，不受 --home 影响
    let allowCommands: Bool

    /// 只给测试用：删临时配置时逐项删之前调一下（第 4 轮审查 P3-1：不用全局变量）
    var beforeRemovingTempItem: TempProfiles.RemovalHook?
    /// 删旧增量缓存时逐项删之前调一下（只给测试用）
    var beforeRemovingCacheItem: TempProfiles.RemovalHook?
    /// 直接删除时，把目录挪进暂存目录前、后各调一下（只给测试用，好在这一刻把路径里的一层换掉）
    enum MoveStep { case before, after }
    var aroundMovingItem: ((MoveStep, URL) -> Void)?

    public init(safety: SafetyGuard, runner: CommandRunner = ProcessRunner(), trasher: Trasher = SystemTrasher(),
                log: OperationLog, newMeter: @escaping () -> SizeMeter = { SizeMeter() },
                availableSpace: @escaping (URL) -> Int64? = { diskStatus(of: $0)?.availableBytes },
                recheck: @escaping (Finding) -> String? = { _ in nil }, allowCommands: Bool = true, userConfirmed: Bool = false) {
        self.safety = safety
        self.runner = runner
        self.trasher = trasher
        self.log = log
        self.newMeter = newMeter
        self.availableSpace = availableSpace
        self.recheck = recheck
        self.allowCommands = allowCommands
        self.userConfirmed = userConfirmed
    }

    /// 逐项执行，每清完一项写一次操作记录。不允许的、已经不在的、正在使用的、复核不通过的都跳过，不会中断其他项。
    public func clean(_ findings: [Finding], now: Date = Date()) -> Batch {
        let (_, backup, unreadable) = log.loadChecked()
        // 操作记录在但读不了：清了也记不下来、会覆盖旧记录、也没法撤销，干脆一项都不清
        if unreadable {
            let items = findings.map { f in
                ItemResult(title: f.title, paths: f.paths, cleanup: f.cleanup, outcome: .skipped,
                           message: "操作记录读不了，为了能撤销这次没有清理", trashedBytes: 0, freedBytes: 0, trashed: [:])
            }
            return Batch(id: UUID().uuidString, at: now, items: items, undone: false, restored: [],
                         note: "操作记录 \(log.url.lastPathComponent) 在但读不了（权限或读错误），这次没有清理任何东西")
        }
        let availableBefore = availableSpace(safety.home)
        clearStaging()
        // 没查成：不知道谁在跑，凡是要看有没有人在用的都跳过（L-19）
        let processes = ProcessTable.list(runner)
        let meter = newMeter()
        // 逐项落盘：先记一条「进行中」，每清完一项写一次，最后去掉「进行中」。
        // 中途崩溃、被强退、断电时，已经移到废纸篓的也记着、能撤销。每次都在锁里重读再替换，不覆盖别的进程同时写的记录。
        var batch = Batch(id: UUID().uuidString, at: now, items: [], undone: false, restored: [], note: nil, unfinished: true,
                          availableBefore: availableBefore)
        var saveError: Error?
        /// 最近一次成功落盘时记下了几项（nil：一次都没写成）
        var savedItems: Int?
        func persist() {
            do { try log.put(batch); saveError = nil; savedItems = batch.items.count } catch { saveError = error }
        }
        persist()
        // 共用编译目录整个删之前，先清里面单列的旧增量缓存：反过来的话它的位置已经没了，会当成出错
        for f in findings.filter({ $0.kind == .incrementalCache }) + findings.filter({ $0.kind != .incrementalCache }) {
            // 删了找不回的：动手前先记下要删哪些，中途崩了也看得出删过什么
            if f.irreplaceable {
                batch.items.append(ItemResult(title: f.title, paths: f.paths, cleanup: f.cleanup, outcome: .failed,
                                              message: "开始删了，没删完就断了", trashedBytes: 0, freedBytes: 0, trashed: [:]))
                persist()
                batch.items.removeLast()
            }
            batch.items.append(clean(f, processes: processes, meter: meter))
            persist()
        }
        batch.unfinished = nil
        batch.availableAfter = availableSpace(safety.home)
        persist()
        var notes: [String] = []
        if let backup { notes.append("原来的操作记录读不出来，已另存为 \(backup.lastPathComponent)") }
        if let saveError {
            if let n = savedItems, n > 0 {
                notes.append("操作记录只记下了前 \(n) 项（\(saveError.localizedDescription)），撤销只能放回这几项里移走的，其余请到废纸篓里找")
            } else {
                notes.append("操作记录没保存成功（\(saveError.localizedDescription)），这次不能用撤销，移走的文件请到废纸篓里找")
            }
        }
        batch.note = notes.isEmpty ? nil : notes.joined(separator: "；")
        return batch
    }

    /// 直接删除前先改名挪到这里（同一个卷，改名是瞬间的），再慢慢删；上次没删完的下次清理时补删
    var staging: URL { log.url.deletingLastPathComponent().appendingPathComponent("deleting") }

    /// 打开暂存目录 `dir`（`staging` 或它里面的）：从主目录起逐层按句柄打开，任何一层是链接都不进（第 4 轮审查 P0-1、issue #48）；
    /// 只能是自己的、别人写不进。`create`：缺的层用 0700 建。用不了为 nil；用完由调用方关
    private func openStaging(_ dir: URL, create: Bool) -> Int32? {
        let home = safety.home.path
        guard dir.path.hasPrefix(home + "/") else { return nil }
        let fd = TempProfiles.openChain(home, dir.path.dropFirst(home.count + 1).split(separator: "/").map(String.init), create: create)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, st.st_uid == getuid(), st.st_mode & (S_IWGRP | S_IWOTH) == 0 else { close(fd); return nil }
        return fd
    }

    /// 暂存目录和它的上一层都不是符号链接、确实是目录（或还不存在）
    var stagingUsable: Bool {
        [staging, staging.deletingLastPathComponent()].allSatisfy { u in
            var st = stat()
            if lstat(u.path, &st) != 0 { return errno == ENOENT }
            return (st.st_mode & S_IFMT) == S_IFDIR
        }
    }

    /// 补删上次没删完的：只删名字是 UUID、而且放了一小时以上的目录（别的进程可能正在删刚放进来的）。
    /// 列出和删除都按暂存目录的句柄来，路径上哪一层是链接都不进（issue #48）
    func clearStaging(now: Date = Date()) {
        guard let stage = openStaging(staging, create: false) else { return }
        defer { close(stage) }
        for name in TempProfiles.names(in: stage) where UUID(uuidString: name) != nil {
            var st = stat()
            guard let id = TempProfiles.identity(at: stage, name), fstatat(stage, name, &st, AT_SYMLINK_NOFOLLOW) == 0,
                  now.timeIntervalSince1970 - IncrementalCaches.seconds(st.st_mtimespec) >= 3600 else { continue }
            _ = TempProfiles.removeTree(at: stage, name, expect: id, check: { _ in true })
        }
        recoverTempProfiles()
    }

    private func clean(_ f: Finding, processes: String?, meter: SizeMeter) -> ItemResult {
        func result(_ outcome: Outcome, _ message: String, trashedBytes: Int64 = 0, freedBytes: Int64 = 0,
                    trashed: [String: String] = [:]) -> ItemResult {
            ItemResult(title: f.title, paths: f.paths, cleanup: f.cleanup, outcome: outcome, message: message,
                       trashedBytes: trashedBytes, freedBytes: freedBytes, trashed: trashed)
        }

        // 直接删除的先认准是哪一个目录，再做下面这些检查；动手时对不上就不删（issue #44）
        let pins = f.cleanup == .remove && f.kind != .tempProfile && f.kind != .incrementalCache
            ? f.paths.map { PinnedDir($0, under: safety.linkRoot($0)) } : []
        if f.irreplaceable && !userConfirmed { return result(.failed, "拒绝执行：删了找不回的，只有在确认页点了才删") }
        if let reason = safety.refusal(for: f) { return result(.failed, "拒绝执行：\(reason)") }
        if let reason = recheck(f) { return result(.skipped, reason) }
        let lines = (processes ?? "").split(separator: "\n")
        let markers = safety.busyMarkers(for: f)
        if processes == nil, !markers.isEmpty || f.cleanup == .remove { return result(.skipped, "查不到有没有程序在用，这次先不清") }
        if !markers.isEmpty, lines.contains(where: { line in markers.contains { $0.running(in: line) } }) {
            return result(.skipped, "相关程序正在运行，这次先不清")
        }
        let fm = FileManager.default
        let urls = f.paths.map { URL(fileURLWithPath: $0) }

        switch f.cleanup {
        case .trash:
            var moved: [String: String] = [:], bytes: Int64 = 0, errors: [String] = []
            for u in urls where fm.fileExists(atPath: u.path) {
                let measurement = meter.measure(u)
                do {
                    moved[u.path] = try trasher.trash(u).path
                    meter.confirm(measurement)
                    bytes += measurement.bytes
                } catch {
                    errors.append(u.lastPathComponent)
                }
            }
            if moved.isEmpty && errors.isEmpty { return result(.skipped, "已经不在了") }
            if !errors.isEmpty { return result(.failed, "有 \(errors.count) 个没能移到废纸篓：\(errors.joined(separator: "、"))", trashedBytes: bytes, trashed: moved) }
            return result(.done, "已移到废纸篓", trashedBytes: bytes, trashed: moved)

        case .remove where f.kind == .tempProfile:
            return cleanTempProfiles(urls, meter: meter, result: { result($0, $1, freedBytes: $2) })

        case .remove where f.kind == .incrementalCache:
            return cleanIncremental(urls, result: { result($0, $1, freedBytes: $2) })

        case .remove:
            let items = zip(urls, pins).filter { fm.fileExists(atPath: $0.0.path) }
            if items.isEmpty { return result(.skipped, "已经不在了") }
            // 每一项删之前现查，不用整批开头那一次的：前面几项可能删了好几分钟
            guard let openPaths = WorktreeScanner.openPaths(runner) else { return result(.skipped, "查不到有没有程序在用，这次先不删") }
            let busy = items.contains { u, _ in
                let paths = [u.path, u.resolvingSymlinksInPath().path]
                return lines.contains { line in paths.contains { line.contains($0) } }
                    || openPaths.contains { p in paths.contains { p == $0 || p.hasPrefix($0 + "/") } }
            }
            if busy { return result(.skipped, "有程序正在使用，这次先不删") }
            var bytes: Int64 = 0, inUse = 0, changed = 0
            // 这几类里打开着普通文件也算在用，上面那次只看得到工作目录和可执行文件
            let checkEach = f.irreplaceable || safety.mustBeIdle(f) || f.category == Category.sharedBuild
            let stage = openStaging(staging, create: true)
            defer { if let stage { close(stage) } }
            for (u, pin) in items {
                // 前面几份可能删了好几分钟：每一份动手前都重查一遍，打开着的、查不到的跳过这一份
                if checkEach, OpenFiles.inUse([u], open: OpenFiles.list(runner)) != nil {
                    inUse += 1
                    continue
                }
                // 拿住 cargo 的锁再挪走：这期间开始的编译会等一下，不会往里写；拿不到就是正在编译
                guard var locks = WorktreeScanner.holdCargoLocks(u) else {
                    return result(.skipped, "正在编译，这次先不删", freedBytes: bytes)
                }
                defer { WorktreeScanner.release(locks) }
                let measurement = meter.measure(u)
                guard let pin, let parent = pin.openParent() else { changed += 1; continue }
                defer { close(parent) }
                guard TempProfiles.identity(at: parent, pin.name) == pin.id else { changed += 1; continue }
                aroundMovingItem?(.before, u)
                // 只改名：同卷瞬间完成；跨卷（EXDEV）或暂存目录不可用时不复制，改为持锁原地删。
                // 先叫「核对中-」，核对过才改成补删认得的 UUID 名字：中途断了也不会把没核对的当残留删掉
                var dir = parent, name = pin.name
                let checking = TempProfiles.checkingPrefix + UUID().uuidString
                let moved = stage.map { TempProfiles.move(parent, pin.name, $0, checking) } ?? false
                if moved, let stage {
                    aroundMovingItem?(.after, u)
                    (dir, name) = (stage, UUID().uuidString)
                    // 挪进来的是检查过的那个、原来的位置也没被换过，才往下删；否则放回去
                    guard TempProfiles.identity(at: stage, checking) == pin.id, pin.parentInPlace(),
                          TempProfiles.move(stage, checking, stage, name) else {
                        if TempProfiles.move(stage, checking, parent, pin.name) { changed += 1; continue }
                        return result(.failed, "检查后位置变了，又放不回原处，留在 \(staging.path)/\(checking)，没删", freedBytes: bytes)
                    }
                    WorktreeScanner.release(locks)
                    locks = []
                } else if !pin.inPlace(parent) {
                    // 没挪成要原地删：再认一次还是不是检查过的那个
                    changed += 1
                    continue
                }
                guard TempProfiles.removeTree(at: dir, name, expect: pin.id, check: { _ in true }) else {
                    let left = moved ? "（已挪进 \(staging.path)，下次清理时再补删）" : ""
                    return result(.failed, "删除失败：\(u.lastPathComponent)\(left)", freedBytes: bytes)
                }
                meter.confirm(measurement)
                bytes += measurement.bytes
            }
            if inUse == items.count { return result(.skipped, "有程序打开着，或查不到有没有，这次先不删") }
            if inUse + changed == items.count { return result(.skipped, "检查后位置变了或打不开，这次不删") }
            return result(.done, (f.irreplaceable ? "已删除（不能撤销）" : "已删除（可再生，不能撤销）") + (inUse > 0 ? "，\(inUse) 个有程序打开着没删" : "")
                          + (changed > 0 ? "，\(changed) 个检查后位置变了或打不开没删" : ""), freedBytes: bytes)

        case .command(let args):
            if !allowCommands { return result(.skipped, "沙盒模式不运行清理命令（它会作用在真实电脑上）") }
            if f.kind == .codexSubtasks { return cleanSubtasks(f, args, result: { result($0, $1, freedBytes: $2) }) }
            let beforeMeter = newMeter()
            let before = urls.reduce(Int64(0)) { $0 + beforeMeter.size($1) }
            let r = runner.run(args, cwd: nil)
            let afterMeter = newMeter()
            let after = urls.reduce(Int64(0)) { $0 + (fm.fileExists(atPath: $1.path) ? afterMeter.size($1) : 0) }
            if r.status == 127 { return result(.skipped, "没装 \(args[0])，跳过") }
            if r.status == 124 { return result(.failed, "`\(args.joined(separator: " "))` 超时，已停止", freedBytes: max(0, before - after)) }
            if r.status != 0 { return result(.failed, "`\(args.joined(separator: " "))` 退出码 \(r.status)", freedBytes: max(0, before - after)) }
            return result(.done, "已运行 `\(args.joined(separator: " "))`", freedBytes: max(0, before - after))

        case .none:
            return result(.failed, "这一项没有清理方式")
        }
    }

    /// 共用编译目录里的旧增量缓存（issue #49）：每一份从根目录起按句柄打开，拿住 rustc 的锁、再读一遍清单，
    /// 把旧会话挪进暂存目录 `deleting/增量缓存` 核对无误后再删（规则在 `IncrementalCaches.remove`）。
    /// 不进废纸篓（可再生）；释放量按删完后链接数真成了 0 的文件算。打开的文件每 32 份重查一次
    private func cleanIncremental(_ urls: [URL], result: (Outcome, String, Int64) -> ItemResult) -> ItemResult {
        let stage = IncrementalCaches.openStage(staging)
        guard stage >= 0 else { return result(.skipped, "暂存目录用不了（不存在建不出来、是链接或别人能写），这次不删", 0) }
        defer { close(stage) }
        var freed: Int64 = 0, removed = 0, kept = 0, partial = 0, partialClean = 0, deleteFailed = 0, otherVolume = 0
        var open: [String]?
        for (i, u) in urls.enumerated() {
            if i % 32 == 0 { open = TempProfiles.openFiles(runner) }
            guard let open else { kept += urls.count - i; break }
            switch IncrementalCaches.remove(u, home: safety.home, stageFD: stage, deleting: staging, open: open, now: Date(),
                                            hook: beforeRemovingCacheItem, freed: &freed) {
            case .removed: removed += 1
            case .kept: kept += 1
            case .partial: partial += 1
            case .partialClean: partialClean += 1
            case .deleteFailed: deleteFailed += 1
            case .otherVolume: otherVolume += 1
            }
        }
        var rest = kept > 0 ? "，\(kept) 份扫描后又用上了、查不到有没有在用或打不开，没删" : ""
        if otherVolume > 0 { rest += "，\(otherVolume) 份和本应用的数据不在同一个磁盘上，没删" }
        if partialClean > 0 { rest += "，\(partialClean) 份只删了一部分，其余会话核对时有变化、已原样放回" }
        if partial == 0 && deleteFailed > 0 {
            return result(.failed, (removed > 0 ? "删了 \(removed) 份；" : "") + "\(deleteFailed) 份里有会话删不掉（文件删除被拒绝），删不掉的会话已原样放回" + rest, freed)
        }
        if partial > 0 {
            if deleteFailed > 0 { rest += "，\(deleteFailed) 份里有会话删不掉、删不掉的会话已原样放回" }
            return result(.failed, "删了 \(removed) 份；\(partial) 份删到一半停下（里面有东西被换过或删不掉）。已经挪走的部分留在 \(staging.path)/\(IncrementalCaches.stageName) 里名字以「没删完-」或「删除中-」开头的目录和文件，要人看一眼；还没挪走的会话留在原处" + rest, freed)
        }
        if removed == 0 && partialClean == 0 {
            if otherVolume == urls.count { return result(.skipped, "缓存和本应用的数据不在同一个磁盘上，这一类删不了", 0) }
            return result(.skipped, "一份也没删" + rest, 0)
        }
        return result(.done, "已删除（可再生，不能撤销）" + rest, freed)
    }

    /// 一份一份交给 Codex 自己的命令删；连着三份不成就停，不硬删文件
    private func cleanSubtasks(_ f: Finding, _ args: [String], result: (Outcome, String, Int64) -> ItemResult) -> ItemResult {
        var freed: Int64 = 0, done = 0, failed = 0, streak = 0
        for path in f.paths {
            guard FileManager.default.fileExists(atPath: path), let id = CodexSubtasks.id(of: path, home: safety.home) else { continue }
            // 一批要删几分钟，每份删之前重查一遍：这期间又用过的、成了别人上级的、有程序打开着的（或查不到的）不删
            guard CodexSubtasks.eligible(home: safety.home, runner: runner, now: Date()).contains(where: { $0.path == path }),
                  OpenFiles.inUse([URL(fileURLWithPath: path)], open: OpenFiles.list(runner)) == nil else { continue }
            let bytes = newMeter().size(URL(fileURLWithPath: path))
            _ = runner.run(args + [id], cwd: nil)
            // 以文件还在不在为准：命令超时、报错但其实删掉了的，要照实算删了
            if !FileManager.default.fileExists(atPath: path) {
                freed += bytes
                done += 1
                streak = 0
            } else {
                failed += 1
                streak += 1
                if streak >= 3 { break }
            }
        }
        if failed > 0 { return result(.failed, "删了 \(done) 份，\(failed) 份没删成\(streak >= 3 ? "，已停下" : "")", freed) }
        return done == 0 ? result(.skipped, "已经不在了，或又在用了", 0) : result(.done, "已删除 \(done) 份子任务记录（不能撤销）", freed)
    }

    /// 临时配置目录专用的暂存目录，按临时目录分开（沙盒和真机的不混）。名字不是 UUID，通用补删不进来
    func tempStaging(_ root: URL) -> URL {
        let tag = SHA256.hash(data: Data(root.path.utf8)).prefix(6).map { String(format: "%02x", $0) }.joined()
        return staging.appendingPathComponent("临时配置-" + tag)
    }

    /// 打开临时目录和它的暂存目录，之后挪、删都按这两个句柄来：路径中途被换成链接也找不偏。
    private func openTempDirs(_ root: URL, create: Bool) -> (root: Int32, stage: Int32, stageURL: URL)? {
        let stage = tempStaging(root)
        guard let fd = openStaging(stage, create: create) else { return nil }
        let r = TempProfiles.openDir(root.path)
        guard r >= 0 else { close(fd); return nil }
        // 临时目录是 realpath 过的，路径上没有链接；再核一次手里打开的就是它
        guard TempProfiles.realPath(root.path) == root.path, let held = TempProfiles.identity(fd: r), let onPath = TempProfiles.identity(root),
              held == onPath else { close(r); close(fd); return nil }
        return (r, fd, stage)
    }

    /// 拿暂存目录的锁（不等）：清理和恢复都拿着它，同一时间只有一个清理在动这个暂存目录。
    /// 拿着锁的进程一退出（哪怕被强退）锁就放开。返回锁文件的句柄，关掉就放开；拿不到是 nil
    private func lockTempStage(_ stageFD: Int32) -> Int32? {
        let fd = openat(stageFD, TempProfiles.lockName, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return nil }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG, st.st_uid == getuid(),
              flock(fd, LOCK_EX | LOCK_NB) == 0 else { close(fd); return nil }
        return fd
    }

    /// 上次清理断在暂存目录里的（被强退、断电）：拿到锁就说明没有别的清理还在处理它们。这里从不删东西：
    /// 还在核对的、还是配置目录样子的放回原处（原处已经有同名的就留着，下次再试）；不像配置目录的留着不动；
    /// 已经开始删的（可能删了一半）不放回、也不接着删，改名为「没删完」留给人看；改名失败就原样留着，下次也只会再试着改名。
    /// 返回放回、留下各几个；没动手（暂存目录用不了、别的清理拿着锁）是 nil
    @discardableResult
    func recoverTempProfiles() -> (restored: Int, parked: Int)? {
        guard let root = safety.tempRoot, let dirs = openTempDirs(root, create: false) else { return nil }
        defer { close(dirs.root); close(dirs.stage) }
        guard let lock = lockTempStage(dirs.stage) else { return nil }
        defer { close(lock) }
        var counts = (restored: 0, parked: 0)
        for name in TempProfiles.names(in: dirs.stage) {
            guard let entry = TempProfiles.stagedEntry(name), TempProfiles.identity(at: dirs.stage, name) != nil else { continue }
            if entry.deleting {
                if TempProfiles.move(dirs.stage, name, dirs.stage, TempProfiles.stagedName(entry.name, prefix: TempProfiles.unfinishedPrefix)) {
                    counts.parked += 1
                }
                continue
            }
            let fd = openat(dirs.stage, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard fd >= 0 else { continue }
            let profile = TempProfiles.looksLikeProfile(fd: fd)
            close(fd)
            if profile, TempProfiles.move(dirs.stage, name, dirs.root, entry.name) { counts.restored += 1 }
        }
        return counts
    }

    /// 没有要清的项时，收一下上次断在暂存目录里的临时配置（只这一类，不跑通用补删，也不删任何东西，所以不碰操作记录）。
    /// 返回给人看的一句话；什么都没动是 nil
    public func tidyStaging() -> String? {
        guard let c = recoverTempProfiles() else { return nil }
        var parts: [String] = []
        if c.restored > 0 { parts.append("放回 \(c.restored) 个") }
        if c.parked > 0 { parts.append("\(c.parked) 个上次删到一半，留在 \(tempStaging(safety.tempRoot!).path) 给人看") }
        return parts.isEmpty ? nil : "收拾了上次没做完的测试浏览器临时配置：" + parts.joined(separator: "，")
    }

    /// 临时目录里测试浏览器的配置目录（issue #45）。检查和删除之间目录可能被换掉、浏览器可能又用上，所以：
    /// 1. 每个目录动手前现查名字、形状、锁、修改时间，记下它是哪一个（设备号 + 节点号），排他改名挪进暂存目录，
    ///    名字叫「核对中-原名-UUID」：通用补删不认，中途断了下次清理放回原处。挪过去的不是刚才那个、或不再是配置目录的样子，放回原处。
    /// 2. 全部挪完后再查一次进程表和打开的文件：有浏览器开着它、有程序打开着里面的文件、锁里的进程还活着、
    ///    里面又被写过、暂存目录被换掉了、查不到的，放回原处。浏览器打开着的文件跟着目录走，挪走后照样查得到。
    ///    放不回（原处又有了同名的）的留在暂存目录，下次清理再试着放回；暂存的已经不是核对过的那个，不碰。
    /// 3. 剩下的按句柄删：打开时再认一次是不是核对过的那个。
    private func cleanTempProfiles(_ urls: [URL], meter: SizeMeter, result: (Outcome, String, Int64) -> ItemResult) -> ItemResult {
        let fm = FileManager.default
        guard let root = safety.tempRoot else { return result(.skipped, "认不准临时目录在哪，这次不删", 0) }
        let existing = urls.filter { fm.fileExists(atPath: $0.path) }
        if existing.isEmpty { return result(.skipped, "已经不在了", 0) }
        guard let dirs = openTempDirs(root, create: true) else { return result(.skipped, "暂存目录用不了，这次不删", 0) }
        defer { close(dirs.root); close(dirs.stage) }
        guard let lock = lockTempStage(dirs.stage) else { return result(.skipped, "另一个清理正在处理测试浏览器的临时配置，这次不删", 0) }
        defer { close(lock) }
        guard let before = ProcessTable.list(runner) else { return result(.skipped, "查不到有没有浏览器在用，这次不删", 0) }
        var moved: [(orig: URL, staged: String, id: TempProfiles.Identity)] = [], kept = 0, stuck: [String] = [], foreign = 0

        /// 放回原处；放不回就留着「核对中-」的名字，下次清理再试
        func putBack(_ staged: String, _ name: String) {
            if TempProfiles.move(dirs.stage, staged, dirs.root, name) { kept += 1 } else { stuck.append(name) }
        }

        for u in existing {
            let name = u.lastPathComponent
            // 动手前现查：open 传空表，打开的文件放到挪走之后一起查（一次 lsof 要一两秒，四百个目录逐个查太慢）
            guard TempProfiles.allows(u.path, root: root), let id = TempProfiles.identity(u),
                  TempProfiles.blockers(u, processes: before, open: [], now: Date()).isEmpty else { kept += 1; continue }
            let staged = TempProfiles.stagedName(name)
            guard TempProfiles.move(dirs.root, name, dirs.stage, staged) else { kept += 1; continue }
            guard TempProfiles.identity(at: dirs.stage, staged) == id,
                  TempProfiles.looksLikeProfile(dirs.stageURL.appendingPathComponent(staged)) else { putBack(staged, name); continue }
            moved.append((u, staged, id))
        }

        var bytes: Int64 = 0, deleted = 0, failed = 0
        if !moved.isEmpty {
            // 量大小要把整棵树走一遍，比较慢：放在最后一次查之前，查完马上删，中间不留长空档
            var batchIDs = Set<FileID>()
            let measurements = moved.map { m in
                let r = meter.measure(dirs.stageURL.appendingPathComponent(m.staged), excluding: batchIDs)
                batchIDs.formUnion(r.fileIDs) // 同一批里共用的硬链接只计一次；前一个没删成时少算，不会多算
                return r
            }
            let processes = ProcessTable.list(runner), open = TempProfiles.openFiles(runner)
            // 暂存目录这期间被换掉（挪走、换成链接）：路径上查到的不是手里这个，查的结果不作数，全部放回
            let heldStage = TempProfiles.identity(fd: dirs.stage), pathStage = TempProfiles.identity(dirs.stageURL)
            let stageIntact = stagingUsable && heldStage != nil && heldStage == pathStage
            for (m, measurement) in zip(moved, measurements) {
                let name = m.orig.lastPathComponent
                // 暂存的已经不是核对过的那个：不是我们放的，不挪不删
                guard TempProfiles.identity(at: dirs.stage, m.staged) == m.id else { foreign += 1; continue }
                let path = dirs.stageURL.appendingPathComponent(m.staged)
                // 按真实路径比：lsof 报的是 /private/var/…，暂存目录的写法可能带链接（G-38）
                let real = URL(fileURLWithPath: TempProfiles.realPath(path.path) ?? path.path)
                let busy = !stageIntact
                    || !TempProfiles.blockers(real, processes: processes, open: open, now: Date(), name: name).isEmpty
                    || open.map { o in o.contains { $0 == m.orig.path || $0.hasPrefix(m.orig.path + "/") } } ?? true
                if busy { putBack(m.staged, name); continue }
                // 改成「删除中」再删：中途断了，下次只改成「没删完」，不放回、不接着删
                let deleting = TempProfiles.stagedName(name, prefix: TempProfiles.deletingPrefix)
                guard TempProfiles.move(dirs.stage, m.staged, dirs.stage, deleting) else { putBack(m.staged, name); continue }
                if TempProfiles.removeTree(at: dirs.stage, deleting, expect: m.id, hook: beforeRemovingTempItem) {
                    meter.confirm(measurement)
                    bytes += measurement.bytes
                    deleted += 1
                } else {
                    // 删到一半停下：里面可能有被换进来的东西。改成「没删完-」，恢复和补删都不认，留给人看
                    _ = TempProfiles.move(dirs.stage, deleting, dirs.stage, TempProfiles.stagedName(name, prefix: TempProfiles.unfinishedPrefix))
                    failed += 1
                }
            }
        }
        var notes: [String] = []
        if kept > 0 { notes.append("\(kept) 个还在用或情况变了，没删") }
        if !stuck.isEmpty { notes.append("\(stuck.count) 个放不回原处（原处又有了同名的），留在 \(dirs.stageURL.path)，下次清理再试着放回") }
        if foreign > 0 { notes.append("\(foreign) 个在暂存目录里被换成了别的，没碰，在 \(dirs.stageURL.path)") }
        if failed > 0 { notes.append("\(failed) 个删到一半停下了（里面有东西被换过或读不出来），剩下的没再碰，在 \(dirs.stageURL.path)") }
        let problems = !stuck.isEmpty || foreign > 0 || failed > 0
        if deleted == 0 {
            if failed > 0 { return result(.failed, "没删完：" + notes.joined(separator: "；"), 0) }
            return problems ? result(.failed, "一个也没删：" + notes.joined(separator: "；"), 0)
                            : result(.skipped, "都还在用，或扫描后情况变了，这次不删", 0)
        }
        let note = notes.isEmpty ? "" : "，" + notes.joined(separator: "；")
        if problems { return result(.failed, "删了 \(deleted) 个（可再生，不能撤销）" + note, bytes) }
        return result(.done, "已删除（可再生，不能撤销）" + note, bytes)
    }

    /// 撤销结果里「放回成功」那几行的开头；应用靠它数放回了几项
    public static let restoredPrefix = "已放回"

    /// 还有没有能放回的（应用里常驻「撤销上一次」用）
    public func canUndo() -> Bool { log.load(readOnly: true).contains { !$0.undone && !$0.pending.isEmpty } }

    /// 撤销：从最近一次往前，找第一批还没撤销完、而且有文件可放回的，把还在废纸篓里的放回原处（可以一次次往前撤）。
    /// 放不回的（原位置有同名文件）下次还能再试；全部放回后这一批才算撤销完。
    /// 直接删除和清理命令无法撤销，会在结果里说明。
    public func undoLast() -> [String] { withFileLock(log.url) { undoLastLocked() } }

    private func undoLastLocked() -> [String] {
        var all = log.load()
        // 跳过没有可放回文件的批次（什么都没清掉、或只有清理命令和直接删除的）
        guard let i = all.lastIndex(where: { !$0.undone && !$0.pending.isEmpty }) else {
            return ["没有可以撤销的操作（清理命令和直接删除的放不回去）"]
        }
        let fm = FileManager.default
        var lines: [String] = []
        for item in all[i].items where item.outcome == .done && item.trashed.isEmpty {
            lines.append("不能撤销：\(item.title)，直接删除和清理命令放不回去")
        }
        var restored = all[i].restored ?? []
        for (orig, inTrash) in all[i].pending {
            let name = URL(fileURLWithPath: orig).lastPathComponent
            if fm.fileExists(atPath: orig) && !fm.fileExists(atPath: inTrash) {
                // 用户已经在访达里放回原处了
                lines.append("已在原处：\(name)")
                restored.append(orig)
            } else if fm.fileExists(atPath: orig) {
                lines.append("没有放回：\(name)（原位置已有同名文件，挪开后可以再撤销）")
            } else if !fm.fileExists(atPath: inTrash) {
                lines.append("没有放回：\(name)（废纸篓里找不到了，可能已清空）")
                restored.append(orig) // 再试也没用
            } else {
                do {
                    try fm.createDirectory(at: URL(fileURLWithPath: orig).deletingLastPathComponent(), withIntermediateDirectories: true)
                    try fm.moveItem(atPath: inTrash, toPath: orig)
                    lines.append("\(Self.restoredPrefix)：\(name)")
                    restored.append(orig)
                } catch {
                    lines.append("没有放回：\(name)（\(error.localizedDescription)）")
                }
            }
        }
        all[i].restored = restored
        all[i].undone = all[i].pending.isEmpty
        do {
            try log.save(all)
        } catch {
            lines.append("撤销结果没写进操作记录（\(error.localizedDescription)）")
        }
        return lines.isEmpty ? ["这次操作没有可以放回的文件"] : lines
    }
}
