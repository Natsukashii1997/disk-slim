import Foundation

/// 共用编译目录里 rustc 的旧增量编译缓存（issue #49）。
/// postpane 把编译中间产物改成所有工作目录共用 `~/.cargo/build/postpane`（postpane#692）后，rustc 的增量缓存
/// `…/incremental/<crate>-<hash>/` 每逢版本、依赖或编译开关不同就另开一份，旧的没人清：2026-12-13 一天半攒了 454 份、21.3 GB。
///
/// 只认共用目录里 `incremental` 下面、名字和里面的样子都和 rustc 写的一样的：会话目录 `s-<时间>-<随机>-<哈希>` 和锁文件
/// `s-<时间>-<随机>.lock` 一一对应，会话目录里只有普通文件。6 小时以上没写过、没有程序打开着、每把锁都拿得到才删。
/// rustc 1.99 在 Unix 上用 `fcntl` 记录锁占着正在用的会话，本模块也用 `fcntl`；macOS 上它和 `flock` 互相挡（2026-12-13 实测），
/// 哪种锁占着都认得出来。查不到、读不全的一律当在用（G-39）。
///
/// 删的时候不按名字原地删：拿住锁、重新读一遍清单，把会话目录排他改名挪进本应用自己的暂存目录，核对挪进来的正是清单里那一个、
/// 里面一项不多一项不少，才逐个删文件；对不上就改名成「没删完-…」留给人看，不往下删。外层 `<crate>-<hash>` 目录留着
/// （rustc 先认外层目录再建锁，删它会撞上刚开始的编译）。共用目录整个删是另一项（`BuildScanner.sharedBlockers`，issue #56）。
public enum IncrementalCaches {
    /// 这么久没写过才算这一份不用了
    static let idleSeconds: TimeInterval = 6 * 3600
    /// 暂存目录（在清理器的 `deleting/` 下）
    static let stageName = "增量缓存"
    static let deletingPrefix = "删除中-"
    static let unfinishedPrefix = "没删完-"

    // MARK: 名字

    static func base36(_ s: Substring) -> Bool {
        (1...32).contains(s.count) && s.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
    }

    /// 名字 `<crate>-<hash>`：crate 名是字母、数字、下划线，hash 是 10–16 个小写字母或数字（rustc 的 base36）
    static func nameMatches(_ name: String) -> Bool {
        guard let dash = name.lastIndex(of: "-") else { return false }
        let crate = name[..<dash], hash = name[name.index(after: dash)...]
        return !crate.isEmpty && crate.count <= 128 && crate.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
            && (10...16).contains(hash.count) && base36(hash)
    }

    /// 会话名的时间段和随机段：rustc 1.99 写的是 10 位和 7 位 base36（2026-12-13 真机 230 个会话全是），留点余地
    static func stamp(_ t: Substring, _ r: Substring) -> Bool { (8...13).contains(t.count) && (5...9).contains(r.count) && base36(t) && base36(r) }

    /// 会话目录 `s-<时间>-<随机>-<哈希>` 或编到一半的 `s-<时间>-<随机>-working` 对应的锁文件名 `s-<时间>-<随机>.lock`；
    /// 不是会话目录的名字为 nil
    static func lockName(forSession name: String) -> String? {
        let p = name.split(separator: "-", omittingEmptySubsequences: false)
        guard p.count == 4, p[0] == "s", stamp(p[1], p[2]), p[3] == "working" || ((20...32).contains(p[3].count) && base36(p[3])) else { return nil }
        return "s-\(p[1])-\(p[2]).lock"
    }

    static func isLockName(_ name: String) -> Bool {
        guard name.hasSuffix(".lock") else { return false }
        let p = name.dropLast(5).split(separator: "-", omittingEmptySubsequences: false)
        return p.count == 3 && p[0] == "s" && stamp(p[1], p[2])
    }

    /// rustc 1.99 写进会话的固定文件名（2026-12-13 真机 230 个会话、2 万多个文件逐个核过）
    static let fixedArtifacts: Set<String> = ["dep-graph.bin", "dep-graph.part.bin", "query-cache.bin", "work-products.bin", "metadata.rmeta"]

    /// 会话里的文件名：上面那几个固定名字，或 `<20–32 位 base36>.o`（目标文件）。别的一律不认（审查 #49 第 3 轮 P1-01）
    static func artifactName(_ name: String) -> Bool {
        if fixedArtifacts.contains(name) { return true }
        guard name.hasSuffix(".o") else { return false }
        let stem = name.dropLast(2)
        return (20...32).contains(stem.count) && base36(stem)
    }

    // MARK: 位置

    /// 允许当成「旧增量缓存」处理的位置：正是 `~/.cargo/build/<名字>/[<目标>/]<配置>/incremental/<crate>-<hash>`，
    /// `<名字>` 里有 cargo 的 `CACHEDIR.TAG`，从根目录起一路（含最后一层）没有链接，是目录
    public static func allows(_ path: String, home: URL) -> Bool {
        guard let rel = relative(path, home: home) else { return false }
        let fd = openChain(home: home, rel)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// 相对主目录的各层（`.cargo`、`build`、`<名字>`、…、`<crate>-<hash>`）；不是允许的样子为 nil
    static func relative(_ path: String, home: URL) -> [String]? {
        if path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) { return nil }
        let parts = URL(fileURLWithPath: path).pathComponents
        let base = home.standardizedFileURL.pathComponents
        guard [base.count + 6, base.count + 7].contains(parts.count), Array(parts.prefix(base.count)) == base else { return nil }
        let rel = Array(parts.dropFirst(base.count))
        guard rel[0] == ".cargo", rel[1] == "build", rel[rel.count - 2] == "incremental", nameMatches(rel[rel.count - 1]),
              rel[2..<(rel.count - 2)].allSatisfy({ BuildScanner.safeName($0) && $0 != "incremental" }) else { return nil }
        return rel
    }

    /// 只读打开一个目录（最后一层不跟链接）
    static func openAt(_ fd: Int32, _ name: String) -> Int32 { openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }

    /// 主目录的真实路径各层（G-38）；从根目录按句柄一层层打开时用，路径上任何一层后来被换成链接都打不开
    static func homeParts(_ home: URL) -> [String]? {
        guard let real = TempProfiles.realPath(home.path) else { return nil }
        return Array(URL(fileURLWithPath: real).pathComponents.dropFirst())
    }

    /// 从根目录起按句柄一层层打开 `<主目录>/<rel>`（每层都不跟链接），打开到 `.cargo/build/<名字>` 时按句柄核对 cargo 的标记。
    /// 返回最后一层的句柄；失败为 -1
    static func openChain(home: URL, _ rel: [String]) -> Int32 {
        guard let homeParts = homeParts(home) else { return -1 }
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        for (i, name) in (homeParts + rel).enumerated() {
            guard fd >= 0 else { return -1 }
            let next = openAt(fd, name)
            close(fd)
            fd = next
            // `<名字>` 这一层：标记文件要在手里这个目录里
            if fd >= 0, i == homeParts.count + 2, !tagIsCargo(fd) { close(fd); return -1 }
        }
        return fd
    }

    /// 目录句柄里的 `CACHEDIR.TAG` 是普通文件、开头是 cargo 的签名（不跟随链接、不等管道，只读前 4 KB）
    static func tagIsCargo(_ dirFD: Int32) -> Bool {
        let fd = openat(dirFD, "CACHEDIR.TAG", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        var buf = [UInt8](repeating: 0, count: 4096)
        let n = read(fd, &buf, buf.count)
        return n > 0 && String(decoding: buf[0..<n], as: UTF8.self).hasPrefix(BuildScanner.cacheDirSignature)
    }

    /// 按目录句柄读出里面的每一项（含节点号）；读到一半出错为 nil
    static func entries(_ fd: Int32) -> [(name: String, ino: UInt64)]? {
        let listing = dup(fd)
        guard listing >= 0 else { return nil }
        guard let dir = fdopendir(listing) else { close(listing); return nil }
        defer { closedir(dir) }
        rewinddir(dir)
        var out: [(String, UInt64)] = []
        while true {
            errno = 0
            guard let e = readdir(dir) else { return errno == 0 ? out : nil }
            let n = Int(e.pointee.d_namlen)
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(n), as: UTF8.self) }
            if name != "." && name != ".." { out.append((name, e.pointee.d_ino)) }
        }
    }

    // MARK: 认一份缓存

    /// 会话里的一个文件：名字、节点号、大小、修改时间（挪进暂存目录后逐项再比，原地改写过的也认得出）
    struct File: Equatable { let name: String; let ino: UInt64; let size: Int64; let mtime: timespecKey }
    struct timespecKey: Equatable { let sec: Int; let nsec: Int; init(_ t: timespec) { sec = t.tv_sec; nsec = t.tv_nsec } }
    struct Session: Equatable { let name: String; let ino: UInt64; let lock: String; let lockIno: UInt64; let files: [File] }
    struct Snapshot: Equatable {
        let sessions: [Session]
        /// 这份缓存、会话目录、锁文件、会话里每个文件中最新的修改时间（秒，带纳秒）
        let latest: Double
    }

    static func seconds(_ t: timespec) -> Double { Double(t.tv_sec) + Double(t.tv_nsec) / 1e9 }

    /// 按句柄读一份缓存：只有成对的会话目录和锁文件，会话目录里只有 rustc 写的那几种普通文件，编完的会话有依赖图。
    /// 不是这个样子、或有一处读不出为 nil
    static func inspect(_ fd: Int32) -> Snapshot? {
        var st = stat()
        guard fstat(fd, &st) == 0, let list = entries(fd), !list.isEmpty else { return nil }
        var latest = seconds(st.st_mtimespec)
        var locks: [String: UInt64] = [:], dirs: [(name: String, ino: UInt64, lock: String)] = []
        for (name, ino) in list {
            guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == ino else { return nil }
            latest = max(latest, seconds(st.st_mtimespec))
            if isLockName(name) {
                // rustc 的锁文件是空的；有内容的不是它
                guard (st.st_mode & S_IFMT) == S_IFREG, st.st_size == 0 else { return nil }
                locks[name] = ino
            } else if let lock = lockName(forSession: name) {
                guard (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
                dirs.append((name, ino, lock))
            } else {
                return nil
            }
        }
        // 一个会话一把锁：缺锁的会话、没有会话的锁、两个会话抢一把锁，都不是 rustc 留下的正常样子
        guard dirs.count == locks.count, Set(dirs.map(\.lock)) == Set(locks.keys) else { return nil }
        var sessions: [Session] = []
        for d in dirs.sorted(by: { $0.name < $1.name }) {
            let sub = openAt(fd, d.name)
            guard sub >= 0 else { return nil }
            defer { close(sub) }
            guard fstat(sub, &st) == 0, st.st_ino == d.ino, let inner = entries(sub) else { return nil }
            var files: [File] = []
            for (n, ino) in inner {
                guard artifactName(n), fstatat(sub, n, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == ino,
                      (st.st_mode & S_IFMT) == S_IFREG else { return nil }
                latest = max(latest, seconds(st.st_mtimespec))
                files.append(File(name: n, ino: ino, size: Int64(st.st_size), mtime: timespecKey(st.st_mtimespec)))
            }
            // 编完的会话一定有依赖图 `dep-graph.bin`；只有编到一半的 `-working` 会没有
            guard d.name.hasSuffix("-working") || files.contains(where: { $0.name == "dep-graph.bin" }) else { return nil }
            sessions.append(Session(name: d.name, ino: d.ino, lock: d.lock, lockIno: locks[d.lock]!, files: files.sorted { $0.name < $1.name }))
        }
        return Snapshot(sessions: sessions, latest: latest)
    }

    /// 拿住每把锁（`fcntl` 写锁，和 rustc 同一种，不等）；有一把拿不到就全放开、返回 nil。
    /// 返回的句柄关掉就放开。`fcntl` 锁按进程记：本进程里别处打开再关掉同一个文件也会放掉它，所以只有 `remove` 打开锁文件，
    /// 而且 `remove` 一次只跑一个（`busy`）
    static func holdLocks(_ fd: Int32, _ sessions: [Session]) -> [Int32]? {
        var held: [Int32] = []
        for s in sessions {
            let l = openat(fd, s.lock, O_RDWR | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            var st = stat()
            var lk = flock(l_start: 0, l_len: 0, l_pid: 0, l_type: Int16(F_WRLCK), l_whence: Int16(SEEK_SET))
            guard l >= 0, fstat(l, &st) == 0, st.st_ino == s.lockIno, (st.st_mode & S_IFMT) == S_IFREG, fcntl(l, F_SETLK, &lk) == 0 else {
                if l >= 0 { close(l) }
                held.forEach { close($0) }
                return nil
            }
            held.append(l)
        }
        return held
    }

    /// 有程序打开着里面的文件（按原写法和真实路径都比，`lsof` 报的是 `/private/var/…`，G-38）
    static func opened(_ dir: URL, open: [String]) -> Bool {
        let roots = Set([dir.path, TempProfiles.realPath(dir.path) ?? dir.path])
        return open.contains { p in roots.contains { p == $0 || p.hasPrefix($0 + "/") } }
    }

    /// 还不能删的原因；空表示可以删
    static func blockers(_ dir: URL, home: URL, open: [String]?, now: Date) -> [String] {
        guard let rel = relative(dir.path, home: home) else { return ["不是共用编译目录里的增量缓存"] }
        let fd = openChain(home: home, rel)
        guard fd >= 0 else { return ["打不开，或路径上有链接"] }
        defer { close(fd) }
        guard let snap = inspect(fd) else { return ["看不出是增量编译缓存"] }
        if now.timeIntervalSince1970 - snap.latest < idleSeconds { return ["6 小时内编译过"] }
        guard let open else { return ["查不到有没有程序在用"] }
        if opened(dir, open: open) { return ["有程序打开着"] }
        // 扫描不碰锁文件：`fcntl` 锁按进程记，同一进程里打开再关掉锁文件，会把清理正拿着的锁一起放掉（审查 #49 第 2 轮 P1-01）。
        // 锁只在清理时拿（`remove`），拿不到就不删
        return []
    }

    /// 删了能腾出多少：目录本身，加上删完以后不再有别的硬链接的文件（同一批里的链接都算上才算）
    static func freeable(_ dirs: [URL]) -> Int64 {
        var total: Int64 = 0
        var links: [TempProfiles.Identity: (seen: Int, nlink: Int, bytes: Int64)] = [:]
        for dir in dirs {
            var st = stat()
            guard let e = FileManager.default.enumerator(atPath: dir.path) else { continue }
            for case let rel as String in e {
                guard lstat(dir.appendingPathComponent(rel).path, &st) == 0 else { continue }
                let bytes = Int64(st.st_blocks) * 512
                if (st.st_mode & S_IFMT) == S_IFDIR || st.st_nlink <= 1 { total += bytes; continue }
                let id = TempProfiles.Identity(dev: st.st_dev, ino: st.st_ino)
                var v = links[id] ?? (0, Int(st.st_nlink), bytes)
                v.seen += 1
                links[id] = v
            }
        }
        return total + links.values.filter { $0.seen >= $0.nlink }.reduce(0) { $0 + $1.bytes }
    }

    /// 一个共用目录里现在可以删的旧缓存。先按名字、样子、时间筛（便宜），有候选才查一次打开的文件
    static func eligible(shared: URL, home: URL, runner: CommandRunner, now: Date) -> [URL] {
        var candidates: [URL] = []
        for inc in incrementalDirs(shared) {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: inc.path)) ?? []).sorted() where nameMatches(name) {
                let u = inc.appendingPathComponent(name)
                guard let rel = relative(u.path, home: home) else { continue }
                let fd = openChain(home: home, rel)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                guard let snap = inspect(fd), now.timeIntervalSince1970 - snap.latest >= idleSeconds else { continue }
                candidates.append(u)
            }
        }
        if candidates.isEmpty { return [] }
        let open = TempProfiles.openFiles(runner)
        return candidates.filter { blockers($0, home: home, open: open, now: now).isEmpty }
    }

    /// 共用目录里放增量缓存的目录：`<配置>/incremental` 和 `<目标>/<配置>/incremental`（只看这两层，按名字拼，不跟链接）
    static func incrementalDirs(_ shared: URL) -> [URL] {
        func subdirs(_ u: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: u.path)) ?? [])
                .filter { BuildScanner.safeName($0) && TempProfiles.isDir(u.appendingPathComponent($0)) }.sorted()
        }
        var out: [URL] = []
        for p in subdirs(shared) where p != "incremental" {
            let first = shared.appendingPathComponent(p)
            if TempProfiles.isDir(first.appendingPathComponent("incremental")) { out.append(first.appendingPathComponent("incremental")) }
            for q in subdirs(first) where q != "incremental" {
                let second = first.appendingPathComponent(q).appendingPathComponent("incremental")
                if TempProfiles.isDir(second) { out.append(second) }
            }
        }
        return out
    }

    /// 这份缓存属于哪个共用目录（`…/.cargo/build/<名字>`）；「留着」按它记，组里多一份少一份都还是同一项
    public static func sharedDir(of path: String) -> String? {
        let parts = URL(fileURLWithPath: path).pathComponents
        guard parts.count >= 3, let i = (0..<(parts.count - 2)).last(where: { parts[$0] == ".cargo" && parts[$0 + 1] == "build" }) else { return nil }
        return NSString.path(withComponents: Array(parts.prefix(i + 3)))
    }

    // MARK: 删

    /// 打开（没有就建）暂存目录 `<deleting>/增量缓存`：从根目录起按句柄一层层走，不跟链接；`disk-slim`、`deleting`、`增量缓存`
    /// 三层都只能是自己的、别人写不进。`create` 为 false 时不建。失败为 -1
    static func openStage(_ deleting: URL, create: Bool = true) -> Int32 {
        guard let parent = TempProfiles.realPath(deleting.deletingLastPathComponent().path) else { return -1 }
        let parts = Array(URL(fileURLWithPath: parent).pathComponents.dropFirst()) + [deleting.lastPathComponent, stageName]
        var fd = open("/", O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        for (i, name) in parts.enumerated() {
            guard fd >= 0 else { return -1 }
            var next = openAt(fd, name)
            if next < 0, errno == ENOENT, create, i >= parts.count - 2, mkdirat(fd, name, 0o700) == 0 || errno == EEXIST { next = openAt(fd, name) }
            close(fd)
            fd = next
            var st = stat()
            if fd >= 0, i >= parts.count - 3, fstat(fd, &st) != 0 || st.st_uid != getuid() || st.st_mode & (S_IWGRP | S_IWOTH) != 0 {
                close(fd)
                return -1
            }
        }
        return fd
    }

    /// 手里的句柄还是这个位置上的那个目录（从根目录重新按句柄打开一遍比身份）
    static func samePlace(_ held: Int32, _ fresh: Int32) -> Bool {
        defer { if fresh >= 0 { close(fresh) } }
        guard fresh >= 0, let a = TempProfiles.identity(fd: held), let b = TempProfiles.identity(fd: fresh) else { return false }
        return a == b
    }

    /// 一份缓存的结果。partial：删了一部分、暂存目录里留了东西要人看；partialClean：删了一部分、其余原样放回，暂存目录没留东西；
    /// deleteFailed：核对都过了、删第一个文件就失败，已原样放回（不是「又用上了」，要报失败）
    enum Removal: Equatable { case removed, kept, partial, partialClean, deleteFailed, otherVolume }

    /// 删掉 path 这一份缓存里的旧会话（外层目录留着）。stageFD：`openStage` 给的暂存目录，deleting：它所在的 `deleting/`。
    /// freed 加上真正腾出来的空间：删掉的目录，和删完以后链接数真的成了 0 的文件
    static func remove(_ path: URL, home: URL, stageFD: Int32, deleting: URL, open: [String], now: Date,
                       hook: TempProfiles.RemovalHook?, freed: inout Int64) -> Removal {
        guard let rel = relative(path.path, home: home) else { return .kept }
        let incRel = Array(rel.dropLast())
        let inc = openChain(home: home, incRel)
        guard inc >= 0 else { return .kept }
        defer { close(inc) }
        let name = path.lastPathComponent
        let fd = openAt(inc, name)
        guard fd >= 0 else { return .kept }
        defer { close(fd) }
        var crate = stat(), stage = stat()
        guard fstat(fd, &crate) == 0, fstat(stageFD, &stage) == 0 else { return .kept }
        // 改名只能在同一个卷上：缓存和应用数据不在一个卷上就不删，也不退回去原地删
        guard crate.st_dev == stage.st_dev else { return .otherVolume }
        let id = TempProfiles.Identity(dev: crate.st_dev, ino: crate.st_ino)
        guard let first = inspect(fd), now.timeIntervalSince1970 - first.latest >= idleSeconds, !opened(path, open: open),
              let locks = holdLocks(fd, first.sessions) else { return .kept }
        defer { locks.forEach { close($0) } }
        // 拿住锁再读一遍：和拿锁前一模一样（也就还是没写过）、名字还对应这一份，才按这份清单删
        guard let snap = inspect(fd), snap == first, TempProfiles.identity(at: inc, name) == id else { return .kept }
        // 外层目录的修改时间会变成清理的时间，不改回去：改回去会盖掉清理期间别人对它的改动（审查 #49 第 3 轮 P2-01）
        var touched = false
        for s in snap.sessions {
            hook?(fd, s.name)
            // 每挪一个会话前，从根目录重新走一遍：`incremental` 和上面各层都还在原位置（标记也还在）、这一份还在它里面，
            // 暂存目录也还是原来那个。手里的句柄会跟着被挪走的目录走，不能只看它
            guard samePlace(inc, openChain(home: home, incRel)), TempProfiles.identity(at: inc, name) == id,
                  samePlace(stageFD, openStage(deleting, create: false)) else { return touched ? .partial : .kept }
            let staged = deletingPrefix + UUID().uuidString
            guard renameatx_np(fd, s.name, stageFD, staged, UInt32(RENAME_EXCL)) == 0 else { return touched ? .partial : .kept }
            touched = true
            let result = removeStaged(stageFD, staged, s, dev: id.dev, freed: &freed)
            switch result {
            case .done: break
            case .untouched, .deleteFailed:
                // 一个文件都还没删：原样放回去，锁和会话照旧成对，下次还能认（第 3 轮 P2-02）。放回前确认这一份还在原处、
                // 原来那把锁还在原名下（空的、节点号没变），否则留在暂存目录给人看（第 4 轮 P2-01）
                var lk = stat()
                if samePlace(inc, openChain(home: home, incRel)), TempProfiles.identity(at: inc, name) == id,
                   fstatat(fd, s.lock, &lk, AT_SYMLINK_NOFOLLOW) == 0, lk.st_ino == s.lockIno, lk.st_dev == id.dev,
                   (lk.st_mode & S_IFMT) == S_IFREG, lk.st_size == 0,
                   renameatx_np(stageFD, staged, fd, s.name, UInt32(RENAME_EXCL)) == 0 {
                    // 真删不掉的照实报失败，哪怕前面的会话已经删了（第 5 轮 P2-01）
                    if result == .deleteFailed { return .deleteFailed }
                    return s == snap.sessions.first ? .kept : .partialClean
                }
                _ = renameatx_np(stageFD, staged, stageFD, unfinishedPrefix + String(staged.dropFirst(deletingPrefix.count)), UInt32(RENAME_EXCL))
                return .partial
            case .partial:
                _ = renameatx_np(stageFD, staged, stageFD, unfinishedPrefix + String(staged.dropFirst(deletingPrefix.count)), UInt32(RENAME_EXCL))
                return .partial
            }
            // 锁文件也挪进来、认准是拿着锁的那一个再删；挪不走或认不准都算没删完
            let stagedLock = deletingPrefix + UUID().uuidString + ".lock"
            guard renameatx_np(fd, s.lock, stageFD, stagedLock, UInt32(RENAME_EXCL)) == 0 else { return .partial }
            var st = stat()
            guard fstatat(stageFD, stagedLock, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == s.lockIno, (st.st_mode & S_IFMT) == S_IFREG,
                  st.st_size == 0, unlinkat(stageFD, stagedLock, 0) == 0 else {
                _ = renameatx_np(stageFD, stagedLock, stageFD, unfinishedPrefix + String(stagedLock.dropFirst(deletingPrefix.count)), UInt32(RENAME_EXCL))
                return .partial
            }
        }
        return .removed
    }

    /// 删暂存目录里挪进来的一个会话：挪进来的正是清单里那个目录，里面的文件一项不多一项不少，名字、节点号、大小、修改时间都对，
    /// 才逐个删。每个文件先按句柄打开再核一遍，删完看它的链接数，真成了 0 才算腾出空间。
    /// 暂存目录只有自己能写；按名字删和打开核对之间理论上仍有空隙，只有本用户的程序钻进这个私有目录才碰得到
    /// done：删完；untouched：核对没过、一个没删；deleteFailed：核对都过了、删第一个就失败；partial：删了一部分
    enum Staged { case done, untouched, deleteFailed, partial }

    private static func removeStaged(_ stageFD: Int32, _ staged: String, _ s: Session, dev: Int32, freed: inout Int64) -> Staged {
        let dir = openAt(stageFD, staged)
        guard dir >= 0 else { return .partial }
        defer { close(dir) }
        var st = stat()
        guard fstat(dir, &st) == 0, st.st_ino == s.ino, st.st_dev == dev else { return .partial }
        guard let list = entries(dir), list.count == s.files.count else { return .untouched }
        let dirBytes = Int64(st.st_blocks) * 512
        var now: [File] = []
        for (n, ino) in list {
            guard fstatat(dir, n, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == ino, (st.st_mode & S_IFMT) == S_IFREG else { return .untouched }
            now.append(File(name: n, ino: ino, size: Int64(st.st_size), mtime: timespecKey(st.st_mtimespec)))
        }
        guard now.sorted(by: { $0.name < $1.name }) == s.files else { return .untouched }
        var deleted = false
        for f in s.files {
            let ffd = openat(dir, f.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            guard ffd >= 0 else { return deleted ? .partial : .untouched }
            defer { close(ffd) }
            guard fstat(ffd, &st) == 0, st.st_ino == f.ino, Int64(st.st_size) == f.size, timespecKey(st.st_mtimespec) == f.mtime else {
                return deleted ? .partial : .untouched
            }
            guard unlinkat(dir, f.name, 0) == 0 else { return deleted ? .partial : .deleteFailed }
            deleted = true
            if fstat(ffd, &st) == 0, st.st_nlink == 0 { freed += Int64(st.st_blocks) * 512 }
        }
        guard unlinkat(stageFD, staged, AT_REMOVEDIR) == 0 else { return .partial }
        freed += dirBytes
        return .done
    }
}
