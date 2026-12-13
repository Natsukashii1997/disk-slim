import Foundation

/// 共用编译目录里 rustc 的旧增量编译缓存（issue #49）。
/// postpane 把编译中间产物改成所有工作目录共用 `~/.cargo/build/postpane`（postpane#692）后，rustc 的增量缓存
/// `…/incremental/<crate>-<hash>/` 每逢版本、依赖或编译开关不同就另开一份，旧的没人清：2026-12-13 一天半攒了 454 份、21.3 GB。
/// 只认共用目录里 `incremental` 下面、名字和里面的样子都是 rustc 写的；6 小时以上没编译过、没有程序打开着、
/// 里面每个锁文件都拿得到排他锁（rustc 编译期间一直拿着，`flock` 拿不到，2026-12-13 实测）才删。
/// 查不到、读不全的一律当在用（G-39）。共用目录别的地方照旧只看不删（issue #44）。
public enum IncrementalCaches {
    /// 这么久没写过才算这个工作目录不编译了
    static let idleSeconds: TimeInterval = 6 * 3600

    // MARK: 在哪、认不认

    /// 名字 `<crate>-<hash>`：crate 名是字母、数字、下划线，hash 是 10–16 个小写字母或数字（rustc 的 base36）
    static func nameMatches(_ name: String) -> Bool {
        guard let dash = name.lastIndex(of: "-") else { return false }
        let crate = name[..<dash], hash = name[name.index(after: dash)...]
        return !crate.isEmpty && crate.count <= 128 && crate.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }
            && (10...16).contains(hash.count) && hash.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber) }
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

    /// 允许当成「旧增量缓存」删：正是 `~/.cargo/build/<名字>/[<目标>/]<配置>/incremental/<crate>-<hash>`，
    /// `<名字>` 里有 cargo 的 `CACHEDIR.TAG`，一路（含最后一层）没有链接，是目录
    public static func allows(_ path: String, home: URL) -> Bool {
        let parts = URL(fileURLWithPath: path).pathComponents
        if path.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }) { return false }
        let base = BuildScanner.sharedRoot(home).standardizedFileURL.pathComponents
        guard [base.count + 4, base.count + 5].contains(parts.count), Array(parts.prefix(base.count)) == base else { return false }
        let rest = Array(parts.dropFirst(base.count))
        guard rest[rest.count - 2] == "incremental", nameMatches(rest[rest.count - 1]),
              rest.dropLast(2).allSatisfy({ BuildScanner.safeName($0) && $0 != "incremental" }) else { return false }
        let shared = BuildScanner.sharedRoot(home).appendingPathComponent(rest[0])
        return BuildScanner.tagIsCargo(shared.appendingPathComponent("CACHEDIR.TAG"))
            && !hasSymlink(path, under: home) && TempProfiles.isDir(URL(fileURLWithPath: path))
    }

    /// 一项：名字、节点号、是不是锁文件
    struct Entry { let name: String; let ino: UInt64; let lock: Bool }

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

    /// 里面是 rustc 增量缓存的样子：至少一项，全是 `s-` 开头，`.lock` 结尾的是普通文件，其余是目录（会话），都不是链接。
    /// 不是这个样子为 nil
    static func shape(_ fd: Int32) -> [Entry]? {
        guard let list = entries(fd), !list.isEmpty else { return nil }
        var out: [Entry] = []
        for (name, ino) in list {
            guard name.hasPrefix("s-") else { return nil }
            var st = stat()
            guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == ino else { return nil }
            let kind = st.st_mode & S_IFMT
            let lock = name.hasSuffix(".lock")
            guard lock ? kind == S_IFREG : kind == S_IFDIR else { return nil }
            out.append(Entry(name: name, ino: ino, lock: lock))
        }
        return out
    }

    /// 这份缓存、每个会话目录、会话目录里每一项中最新的修改时间；有一处读不出为 nil
    static func lastModified(_ fd: Int32) -> Date? {
        var st = stat()
        guard fstat(fd, &st) == 0 else { return nil }
        var latest = st.st_mtimespec.tv_sec
        guard let list = entries(fd) else { return nil }
        for (name, _) in list {
            guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
            latest = max(latest, st.st_mtimespec.tv_sec)
            guard (st.st_mode & S_IFMT) == S_IFDIR else { continue }
            let sub = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard sub >= 0 else { return nil }
            defer { close(sub) }
            guard let inner = entries(sub) else { return nil }
            for (n, _) in inner {
                guard fstatat(sub, n, &st, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
                latest = max(latest, st.st_mtimespec.tv_sec)
            }
        }
        return Date(timeIntervalSince1970: TimeInterval(latest))
    }

    /// 拿住每个锁文件的排他锁（和 rustc 同一种 `flock`）；有一个拿不到就全放开、返回 nil。返回的句柄关掉就放开
    static func holdLocks(_ fd: Int32, _ entries: [Entry]) -> [Int32]? {
        var held: [Int32] = []
        for e in entries where e.lock {
            let l = openat(fd, e.name, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
            var st = stat()
            guard l >= 0, fstat(l, &st) == 0, st.st_ino == e.ino, (st.st_mode & S_IFMT) == S_IFREG, flock(l, LOCK_EX | LOCK_NB) == 0 else {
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
    static func blockers(_ dir: URL, open: [String]?, now: Date) -> [String] {
        let fd = TempProfiles.openDir(dir.path)
        guard fd >= 0 else { return ["打不开"] }
        defer { close(fd) }
        guard let entries = shape(fd) else { return ["看不出是增量编译缓存"] }
        guard let at = lastModified(fd) else { return ["看不出最后编译的时间"] }
        if now.timeIntervalSince(at) < idleSeconds { return ["6 小时内编译过"] }
        guard let open else { return ["查不到有没有程序在用"] }
        if opened(dir, open: open) { return ["有程序打开着"] }
        guard let locks = holdLocks(fd, entries) else { return ["正在编译"] }
        locks.forEach { close($0) }
        return []
    }

    /// 删了能腾出多少：目录本身，加上删完以后不再有别的硬链接的文件（同一批里的链接都算上才算）
    static func freeable(_ dirs: [URL]) -> Int64 {
        var total: Int64 = 0
        var links: [TempProfiles.Identity: (seen: Int, nlink: Int, bytes: Int64)] = [:]
        for dir in dirs {
            var st = stat()
            guard lstat(dir.path, &st) == 0 else { continue }
            total += Int64(st.st_blocks) * 512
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

    /// 一个共用目录里现在可以删的旧缓存。先按名字、样子、时间筛（便宜），有候选才查一次打开的文件、逐个试锁
    static func eligible(shared: URL, home: URL, runner: CommandRunner, now: Date) -> [URL] {
        var candidates: [URL] = []
        for inc in incrementalDirs(shared) where !hasSymlink(inc.path, under: home) {
            for name in ((try? FileManager.default.contentsOfDirectory(atPath: inc.path)) ?? []).sorted() where nameMatches(name) {
                let u = inc.appendingPathComponent(name)
                let fd = TempProfiles.openDir(u.path)
                guard fd >= 0 else { continue }
                defer { close(fd) }
                guard shape(fd) != nil, let at = lastModified(fd), now.timeIntervalSince(at) >= idleSeconds else { continue }
                candidates.append(u)
            }
        }
        if candidates.isEmpty { return [] }
        let open = TempProfiles.openFiles(runner)
        return candidates.filter { allows($0.path, home: home) && blockers($0, open: open, now: now).isEmpty }
    }

    // MARK: 删

    /// 从主目录起一层层按句柄打开（每层都不跟链接），返回这份缓存所在的 `incremental` 目录句柄；失败为 -1
    static func openParent(_ dir: URL, home: URL) -> Int32 {
        let homeParts = home.standardizedFileURL.pathComponents
        let parts = URL(fileURLWithPath: dir.path).pathComponents
        guard parts.count > homeParts.count + 1, Array(parts.prefix(homeParts.count)) == homeParts else { return -1 }
        var fd = TempProfiles.openDir(home.standardizedFileURL.path)
        for name in parts.dropFirst(homeParts.count).dropLast() {
            guard fd >= 0 else { return -1 }
            let next = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            close(fd)
            fd = next
        }
        return fd
    }

    enum Removal: Equatable { case removed, kept, partial }

    /// 删掉 parentFD 下名叫 name 的一份缓存：打开它，再核一遍样子、时间、打开的文件，拿住全部锁后，
    /// 只删列目录时记下的会话目录和锁文件（按节点号认，被换过的不碰）；中途新冒出来的会话留着，这时外层目录删不掉也算删完了。
    /// freed 加上真正腾出来的空间：目录，和删的那一刻已经没有别的硬链接的文件
    static func remove(at parentFD: Int32, _ name: String, path: URL, open: [String], now: Date,
                       hook: TempProfiles.RemovalHook?, freed: inout Int64) -> Removal {
        let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return .kept }
        defer { close(fd) }
        guard let id = TempProfiles.identity(fd: fd), let entries = shape(fd),
              let at = lastModified(fd), now.timeIntervalSince(at) >= idleSeconds, !opened(path, open: open),
              let locks = holdLocks(fd, entries) else { return .kept }
        defer { locks.forEach { close($0) } }
        // 拿锁前后之间可能刚编译完：拿住锁再看一遍时间，名字也还对应这一份
        guard let again = lastModified(fd), now.timeIntervalSince(again) >= idleSeconds,
              TempProfiles.identity(at: parentFD, name) == id else { return .kept }
        var ok = true
        for e in entries where !e.lock {
            hook?(fd, e.name)
            var st = stat()
            guard fstatat(fd, e.name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == e.ino, st.st_dev == id.dev,
                  (st.st_mode & S_IFMT) == S_IFDIR else { ok = false; continue }
            let sub = openat(fd, e.name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard sub >= 0 else { ok = false; continue }
            var opened = stat()
            guard fstat(sub, &opened) == 0, opened.st_ino == e.ino, opened.st_dev == id.dev else { close(sub); ok = false; continue }
            let inner = TempProfiles.removeContents(sub, dev: id.dev, hook: hook, freed: &freed)
            close(sub)
            guard inner, TempProfiles.identity(at: fd, e.name) == TempProfiles.Identity(dev: id.dev, ino: e.ino),
                  unlinkat(fd, e.name, AT_REMOVEDIR) == 0 else { ok = false; continue }
            freed += Int64(opened.st_blocks) * 512
        }
        for e in entries where e.lock {
            var st = stat()
            guard fstatat(fd, e.name, &st, AT_SYMLINK_NOFOLLOW) == 0, st.st_ino == e.ino, (st.st_mode & S_IFMT) == S_IFREG,
                  unlinkat(fd, e.name, 0) == 0 else { ok = false; continue }
            if st.st_nlink <= 1 { freed += Int64(st.st_blocks) * 512 }
        }
        guard ok else { return .partial }
        var st = stat()
        if fstat(fd, &st) == 0, TempProfiles.identity(at: parentFD, name) == id, unlinkat(parentFD, name, AT_REMOVEDIR) == 0 {
            freed += Int64(st.st_blocks) * 512
        }
        return .removed
    }
}
