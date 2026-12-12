import Foundation

/// 临时目录里自动化脚本启动浏览器时建的配置目录（issue #45）。
/// 截图、测试脚本常用 `mkdtemp` 在系统临时目录里建一个 Chrome 配置目录（`--user-data-dir`），用完只关浏览器不删目录；
/// macOS 平时不清这个目录。2026-12-10、12-11 两天，personal-ai-os 的截图脚本这样留下了 424 个，共 14.8 GB。
/// 只认临时目录第一层、名字和形状都对得上的（规则写在这里，扫描、删除前的安全检查、执行前复核、清理器共用）。
/// 凡是查不到、读不全的（进程表、打开的文件、锁、修改时间、临时目录本身）一律当在用，不当没人用（G-39）。
public enum TempProfiles {
    /// 名字前缀：自己写的截图脚本常用的 `cdp-`，Puppeteer、Playwright 默认的配置目录名
    public static let prefixes = ["cdp-", "puppeteer_dev_chrome_profile-", "playwright_chromiumdev_profile-"]
    /// 这么久没改动才算用完了（浏览器开着时会不停写 `Default/` 里的文件）
    static let idleSeconds: TimeInterval = 86_400

    // MARK: 临时目录在哪

    /// 本机用户的临时目录（`getconf DARWIN_USER_TEMP_DIR`），按真实路径。取不到、或不是 `/private/var/folders/…/T` 的样子时为 nil，
    /// 这一类就不扫不删；不退回 `TMPDIR`（环境变量能被改成任何地方）
    public static func systemRoot() -> URL? {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        guard n > 0, n <= buf.count, let real = realPath(String(cString: buf)) else { return nil }
        return validSystemRoot(real) ? URL(fileURLWithPath: real) : nil
    }

    /// 系统临时目录的样子：`/private/var/folders/<两位>/<一串>/T`
    static func validSystemRoot(_ path: String) -> Bool {
        let parts = URL(fileURLWithPath: path).pathComponents
        return parts.count == 7 && Array(parts.prefix(4)) == ["/", "private", "var", "folders"] && parts[6] == "T"
            && !parts[4].isEmpty && !parts[5].isEmpty && !parts.contains("..") && !parts.contains(".")
    }

    /// 沙盒（自测时换了主目录）用的临时目录：`<主目录>/tmp`。`tmp` 自己是链接、或不是目录时为 nil，绝不顺着链接走到别处
    static func sandboxRoot(home: URL) -> URL? {
        guard let realHome = realPath(home.path) else { return nil }
        let tmp = URL(fileURLWithPath: realHome).appendingPathComponent("tmp")
        var st = stat()
        if lstat(tmp.path, &st) != 0 { return errno == ENOENT ? tmp : nil }
        return (st.st_mode & S_IFMT) == S_IFDIR ? tmp : nil
    }

    /// 这个主目录对应的临时目录。`isolated` 明确说是不是沙盒；nil 时按主目录是不是本机用户的来认
    public static func root(home: URL, isolated: Bool? = nil) -> URL? {
        let sandbox = isolated ?? (home.standardizedFileURL != FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL)
        return sandbox ? sandboxRoot(home: home) : systemRoot()
    }

    /// 真实路径（全局坑 G-38）；不存在或解析不了为 nil
    static func realPath(_ path: String) -> String? {
        guard let p = realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }

    // MARK: 认不认

    /// 名字对得上：前缀后面跟 1–32 个字母或数字（`mkdtemp` 补的随机串）
    static func nameMatches(_ name: String) -> Bool {
        prefixes.contains { prefix in
            guard name.hasPrefix(prefix) else { return false }
            let rest = name.dropFirst(prefix.count)
            return (1...32).contains(rest.count) && rest.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }

    /// 允许当成「测试浏览器的临时配置」处理：正是临时目录第一层、名字对得上、自己不是链接、里面是 Chromium 配置目录的样子，
    /// 而且临时目录现在的真实路径还是它（上级没被换成链接）
    public static func allows(_ path: String, root: URL) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.contains(where: { $0 == "." || $0 == ".." }) { return false }
        let url = URL(fileURLWithPath: path)
        guard url.deletingLastPathComponent().path == root.path, realPath(root.path) == root.path,
              nameMatches(url.lastPathComponent) else { return false }
        return isDir(url) && looksLikeProfile(url)
    }

    /// 有 `Local State` 文件和 `Default` 目录（Chromium 配置目录一定有这两样），两样都不是链接
    static func looksLikeProfile(_ dir: URL) -> Bool {
        var st = stat()
        guard lstat(dir.appendingPathComponent("Local State").path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        return isDir(dir.appendingPathComponent("Default"))
    }

    /// 是目录，而且自己不是链接
    static func isDir(_ url: URL) -> Bool {
        var st = stat()
        return lstat(url.path, &st) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// 目录是哪一个（设备号 + 节点号）：挪走前后对一下，确认挪走的就是刚检查过的那个
    struct Identity: Equatable { let dev: Int32; let ino: UInt64 }
    static func identity(_ url: URL) -> Identity? {
        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return Identity(dev: st.st_dev, ino: st.st_ino)
    }

    // MARK: 按目录句柄挪和删（第 2 轮审查）

    /// 清理器挪进暂存目录、还没核对完的名字：「核对中-原名-UUID」。补删只认纯 UUID 的名字，不会删它；中途断了，下次清理放回原处
    static let checkingPrefix = "核对中-"
    /// 核对通过、开始删的名字：「删除中-原名-UUID」。中途断了，下次清理接着删，不放回（可能已经删了一半）
    static let deletingPrefix = "删除中-"
    /// 删到一半停下的（里面有东西被换过或读不出来）：「没删完-原名-UUID」。恢复和补删都不认，留给人看
    static let unfinishedPrefix = "没删完-"
    /// 暂存目录里的锁文件：清理和恢复都拿着它，同一时间只有一个清理在动暂存目录
    static let lockName = ".lock"
    static func stagedName(_ name: String, prefix: String = checkingPrefix) -> String { prefix + name + "-" + UUID().uuidString }
    /// 暂存名拆成（是不是已经开始删、原名）；不是这个格式、原名不像配置目录的都是 nil
    static func stagedEntry(_ staged: String) -> (deleting: Bool, name: String)? {
        for (prefix, deleting) in [(checkingPrefix, false), (deletingPrefix, true)] where staged.hasPrefix(prefix) {
            guard staged.count > prefix.count + 37 else { return nil }
            let body = staged.dropFirst(prefix.count)
            let tail = body.suffix(37), name = String(body.dropLast(37))
            guard tail.first == "-", UUID(uuidString: String(tail.dropFirst())) != nil, nameMatches(name) else { return nil }
            return (deleting, name)
        }
        return nil
    }

    /// 按目录句柄列出里面的名字（不含 . 和 ..）；读不全时只返回读到的，调用方逐个再核
    static func names(in fd: Int32) -> [String] {
        let listing = dup(fd)
        guard listing >= 0 else { return [] }
        guard let dir = fdopendir(listing) else { close(listing); return [] }
        defer { closedir(dir) }
        rewinddir(dir)
        var out: [String] = []
        while let e = readdir(dir) {
            let n = Int(e.pointee.d_namlen)
            let name = withUnsafeBytes(of: e.pointee.d_name) { String(decoding: $0.prefix(n), as: UTF8.self) }
            if name != "." && name != ".." { out.append(name) }
        }
        return out
    }

    /// 目录句柄现在对应的路径（只用来测试里认是哪个目录）
    static func path(of fd: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        return fcntl(fd, F_GETPATH, &buf) == 0 ? String(cString: buf) : nil
    }

    /// 逐项删之前调一下（只给测试用，好在这一刻把东西换掉）：目录句柄、要删的名字
    typealias RemovalHook = (_ dirFD: Int32, _ name: String) -> Void

    /// 只读打开一个目录，最后一层是链接就失败
    static func openDir(_ path: String) -> Int32 { open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC) }

    /// 排他改名：目标已经在（哪怕是空目录）就失败，不顶掉别人的东西。两边都按目录句柄找，路径中途被换成链接也找不偏
    static func move(_ fromFD: Int32, _ from: String, _ toFD: Int32, _ to: String) -> Bool {
        renameatx_np(fromFD, from, toFD, to, UInt32(RENAME_EXCL)) == 0
    }

    static func identity(fd: Int32) -> Identity? {
        var st = stat()
        guard fstat(fd, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return Identity(dev: st.st_dev, ino: st.st_ino)
    }

    static func identity(at fd: Int32, _ name: String) -> Identity? {
        var st = stat()
        guard fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFDIR else { return nil }
        return Identity(dev: st.st_dev, ino: st.st_ino)
    }

    /// 和 `looksLikeProfile(_:)` 一样，按目录句柄看
    static func looksLikeProfile(fd: Int32) -> Bool {
        var st = stat()
        guard fstatat(fd, "Local State", &st, AT_SYMLINK_NOFOLLOW) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return false }
        return fstatat(fd, "Default", &st, AT_SYMLINK_NOFOLLOW) == 0 && (st.st_mode & S_IFMT) == S_IFDIR
    }

    /// 删掉 parentFD 下名叫 name 的目录。先打开它，确认就是核对过的那一个（设备号 + 节点号）、还是配置目录的样子，
    /// 再按句柄往下删，不跟链接走。名字中途被换掉：打开的不是它就不删；最后删空目录前再认一次名字对应的还是它
    static func removeTree(at parentFD: Int32, _ name: String, expect: Identity, hook: RemovalHook? = nil) -> Bool {
        let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        guard identity(fd: fd) == expect, looksLikeProfile(fd: fd) else { close(fd); return false }
        let ok = removeContents(fd, dev: expect.dev, hook: hook)
        close(fd)
        return ok && identity(at: parentFD, name) == expect && unlinkat(parentFD, name, AT_REMOVEDIR) == 0
    }

    /// 删掉暂存目录里上次删到一半的。只认目录本身、和暂存目录在同一个卷上的
    static func removeLeftover(at parentFD: Int32, _ name: String, hook: RemovalHook? = nil) -> Bool {
        var parent = stat()
        guard fstat(parentFD, &parent) == 0 else { return false }
        let fd = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return false }
        guard let id = identity(fd: fd), id.dev == parent.st_dev else { close(fd); return false }
        let ok = removeContents(fd, dev: id.dev, hook: hook)
        close(fd)
        return ok && identity(at: parentFD, name) == id && unlinkat(parentFD, name, AT_REMOVEDIR) == 0
    }

    /// 删掉目录句柄 fd 里的全部内容。每一项按读目录时记下的节点号认：删之前对不上（被换过）、
    /// 不在同一个卷上的不碰；子目录按句柄打开、不跟链接，打开后再认一次。读目录中途出错，这一层一项都不删
    private static func removeContents(_ fd: Int32, dev: Int32, hook: RemovalHook?) -> Bool {
        var st = stat()
        if fstat(fd, &st) == 0, st.st_mode & S_IRWXU != S_IRWXU { fchmod(fd, (st.st_mode & 0o7777) | S_IRWXU) }
        let listing = dup(fd)
        guard listing >= 0 else { return false }
        guard let dir = fdopendir(listing) else { close(listing); return false }
        var entries: [(name: [CChar], ino: UInt64)] = []
        var readFailed = false
        while true {
            errno = 0
            guard let e = readdir(dir) else { readFailed = errno != 0; break }
            let n = Int(e.pointee.d_namlen)
            var name = withUnsafeBytes(of: e.pointee.d_name) { Array($0.prefix(n)).map { CChar(bitPattern: $0) } }
            if name == [46] || name == [46, 46] { continue }
            name.append(0)
            entries.append((name, e.pointee.d_ino))
        }
        closedir(dir)
        if readFailed { return false }
        var ok = true
        for entry in entries {
            let name = entry.name
            hook?(fd, String(cString: name))
            var item = stat()
            guard fstatat(fd, name, &item, AT_SYMLINK_NOFOLLOW) == 0, item.st_ino == entry.ino, item.st_dev == dev else { ok = false; continue }
            if (item.st_mode & S_IFMT) != S_IFDIR {
                if unlinkat(fd, name, 0) != 0 { ok = false }
                continue
            }
            if item.st_mode & S_IRWXU != S_IRWXU { fchmodat(fd, name, (item.st_mode & 0o7777) | S_IRWXU, AT_SYMLINK_NOFOLLOW) }
            let sub = openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard sub >= 0 else { ok = false; continue }
            var opened = stat()
            guard fstat(sub, &opened) == 0, opened.st_ino == entry.ino, opened.st_dev == dev else { close(sub); ok = false; continue }
            let inner = removeContents(sub, dev: dev, hook: hook)
            close(sub)
            if !inner || identity(at: fd, String(cString: name)) != Identity(dev: dev, ino: entry.ino) || unlinkat(fd, name, AT_REMOVEDIR) != 0 { ok = false }
        }
        return ok
    }

    // MARK: 在不在用

    /// 进程表（`ps -axo command`）。失败、空的、只有表头的、最后一行没收尾（可能被截断）的都算查不到
    static func processes(_ runner: CommandRunner) -> String? {
        let r = runner.run(["ps", "-axo", "command"], cwd: nil)
        let lines = r.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return r.status == 0 && r.output.hasSuffix("\n") && lines.contains(where: { $0 != "COMMAND" }) ? r.output : nil
    }

    /// 打开着的文件。和 `OpenFiles.list` 一样，另外输出没以换行结尾的（最后一条可能被截断）也算查不到
    static func openFiles(_ runner: CommandRunner) -> [String]? {
        let r = runner.run(["/usr/sbin/lsof", "-n", "-w", "-u", String(getuid()), "-Fn"], cwd: nil)
        let paths = r.output.split(separator: "\n").filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
        return r.status == 0 && r.output.hasSuffix("\n") && !paths.isEmpty ? paths : nil
    }

    /// Chrome 开着时在配置目录里放一个链接 `SingletonLock`，指向「主机名-进程号」；退出时删掉，崩溃或被杀时会留下
    enum Lock: Equatable { case none, pid(Int32), unknown }
    static func lock(_ dir: URL) -> Lock {
        let path = dir.appendingPathComponent("SingletonLock").path
        var st = stat()
        if lstat(path, &st) != 0 { return errno == ENOENT ? .none : .unknown }
        guard (st.st_mode & S_IFMT) == S_IFLNK, let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
              let dash = dest.lastIndex(of: "-") else { return .unknown }
        // 主机名不空、不带路径；进程号是纯数字。别的写法看不懂，当在用
        let host = dest[..<dash], digits = dest[dest.index(after: dash)...]
        guard !host.isEmpty, !host.contains("/"), (1...10).contains(digits.count),
              digits.allSatisfy({ $0.isASCII && $0.isNumber }), let pid = Int32(digits), pid > 0 else { return .unknown }
        return .pid(pid)
    }

    /// 进程还在（没权限发信号也算在）
    static func processAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// 目录和往下两层里最新的修改时间；有一处读不出（没权限、读到一半出错）就是 nil，当作看不出
    static func lastModified(_ dir: URL) -> Date? {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard var latest = (try? dir.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { return nil }
        var failed = false
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: keys, options: [],
                                                     errorHandler: { _, _ in failed = true; return true }) else { return nil }
        for case let u as URL in e {
            if e.level >= 2 { e.skipDescendants() }
            guard let d = (try? u.resourceValues(forKeys: Set(keys)))?.contentModificationDate else { return nil }
            if d > latest { latest = d }
        }
        return failed ? nil : latest
    }

    /// 还不能删的原因；空表示可以删。查不到的一律当在用（G-39）
    /// - processes：`processes(_:)` 的结果；按目录名比（随机串，`ps` 里写的是 `/var/…`，和真实路径对不上）
    /// - open：`openFiles(_:)` 的结果
    /// - name：按哪个名字查进程（挪进暂存目录后传原来的名字）
    static func blockers(_ dir: URL, processes: String?, open: [String]?, now: Date, name: String? = nil,
                         alive: (Int32) -> Bool = processAlive) -> [String] {
        guard let processes else { return ["查不到有没有浏览器在用"] }
        var reasons: [String] = []
        if processes.contains(name ?? dir.lastPathComponent) { reasons.append("浏览器正开着它") }
        switch lock(dir) {
        case .none: break
        case .pid(let pid): if alive(pid) { reasons.append("浏览器可能还开着") }
        case .unknown: reasons.append("看不懂浏览器留下的锁")
        }
        if let at = lastModified(dir) {
            if now.timeIntervalSince(at) < idleSeconds { reasons.append("1 天内用过") }
        } else {
            reasons.append("看不出最后用的时间")
        }
        if let reason = OpenFiles.inUse([dir], open: open) { reasons.append(reason) }
        return reasons
    }
}

/// 扫临时目录第一层，把可以删的配置目录合成一项（默认勾选、可进自动清理）
public struct TempProfileScanner {
    let root: URL?
    let now: Date
    let runner: CommandRunner
    let minBytes: Int64

    public init(root: URL?, now: Date = Date(), runner: CommandRunner = ProcessRunner(), minBytes: Int64 = 50 * 1_048_576) {
        self.root = root
        self.now = now
        self.runner = runner
        self.minBytes = minBytes
    }

    public func scan() -> [Finding] {
        guard let root else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let candidates = names.filter(TempProfiles.nameMatches).map { root.appendingPathComponent($0) }
            .filter { TempProfiles.allows($0.path, root: root) }
        if candidates.isEmpty { return [] }
        let processes = TempProfiles.processes(runner)
        let open = TempProfiles.openFiles(runner)
        let eligible = candidates.filter { TempProfiles.blockers($0, processes: processes, open: open, now: now).isEmpty }
            .map(\.path).sorted()
        if eligible.isEmpty { return [] }
        let bytes = allocatedSize(eligible.map { URL(fileURLWithPath: $0) })
        if bytes < minBytes { return [] }
        return [Finding(area: .hidden, category: Category.tempProfile, title: "\(Category.tempProfile) · \(eligible.count) 个",
                        detail: "名字和里面的样子都是截图、测试脚本启动浏览器时建的临时配置，用完没删；只列 1 天以上没动、没有浏览器在用的",
                        paths: eligible, bytes: bytes, risk: .safe, suggested: true, cleanup: .remove)]
    }
}
