import Foundation

/// 临时目录里自动化脚本启动浏览器时建的配置目录（issue #45）。
/// 截图、测试脚本常用 `mkdtemp` 在系统临时目录里建一个 Chrome 配置目录（`--user-data-dir`），用完只关浏览器不删目录；
/// macOS 平时不清这个目录。2026-12-10、12-11 两天，personal-ai-os 的截图脚本这样留下了 424 个，共 14.8 GB。
/// 只认临时目录第一层、名字和形状都对得上的（规则写在这里，扫描、删除前的安全检查、执行前复核共用）。
public enum TempProfiles {
    /// 名字前缀：自己写的截图脚本常用的 `cdp-`，Puppeteer、Playwright 默认的配置目录名
    public static let prefixes = ["cdp-", "puppeteer_dev_chrome_profile-", "playwright_chromiumdev_profile-"]
    /// 这么久没改动才算用完了（浏览器开着时会不停写 `Default/` 里的文件）
    static let idleSeconds: TimeInterval = 86_400

    /// 本机用户的临时目录（`getconf DARWIN_USER_TEMP_DIR`），按真实路径：`/var` 是指向 `/private/var` 的链接
    public static func systemRoot() -> URL {
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        let n = confstr(_CS_DARWIN_USER_TEMP_DIR, &buf, buf.count)
        let path = n > 0 && n <= buf.count ? String(cString: buf) : NSTemporaryDirectory()
        return resolved(URL(fileURLWithPath: path))
    }

    /// 这个主目录对应的临时目录：真主目录用本机的；沙盒（换了主目录）用 `<主目录>/tmp`，绝不碰真机的
    public static func root(home: URL) -> URL {
        let real = home.standardizedFileURL == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        return real ? systemRoot() : resolved(home.appendingPathComponent("tmp"))
    }

    /// 真实路径（全局坑 G-38）：路径还不存在时，解析存在的那一段上级，再接上剩下的
    static func resolved(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if let p = realpath(path, nil) {
            defer { free(p) }
            return URL(fileURLWithPath: String(cString: p))
        }
        let parent = url.standardizedFileURL.deletingLastPathComponent()
        if parent.path == path { return url.standardizedFileURL }
        return resolved(parent).appendingPathComponent(url.lastPathComponent)
    }

    /// 名字对得上：前缀后面跟 1–32 个字母或数字（`mkdtemp` 补的随机串）
    static func nameMatches(_ name: String) -> Bool {
        prefixes.contains { prefix in
            guard name.hasPrefix(prefix) else { return false }
            let rest = name.dropFirst(prefix.count)
            return (1...32).contains(rest.count) && rest.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        }
    }

    /// 允许当成「测试浏览器的临时配置」处理：正是临时目录第一层、名字对得上、自己不是链接、里面是 Chromium 配置目录的样子
    public static func allows(_ path: String, root: URL) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        if parts.contains(where: { $0 == "." || $0 == ".." }) { return false }
        let url = URL(fileURLWithPath: path)
        guard url.deletingLastPathComponent().standardizedFileURL.pathComponents == root.standardizedFileURL.pathComponents,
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

    /// 还不能删的原因；空表示可以删。查不到的一律当在用（G-39）
    /// - processes：`ps -axo command` 的输出；按目录名比（随机串，`ps` 里写的是 `/var/…`，和真实路径对不上）
    /// - open：打开着的文件（`OpenFiles.list`）
    static func blockers(_ dir: URL, processes: String?, open: [String]?, now: Date,
                         modifiedAt: (URL) -> Date? = { latestModification($0) },
                         alive: (Int32) -> Bool = processAlive) -> [String] {
        var reasons: [String] = []
        guard let processes else { return ["查不到有没有浏览器在用"] }
        if processes.contains(dir.lastPathComponent) { reasons.append("浏览器正开着它") }
        if let pid = lockOwner(dir), alive(pid) { reasons.append("浏览器可能还开着") }
        if let at = modifiedAt(dir) {
            if now.timeIntervalSince(at) < idleSeconds { reasons.append("1 天内用过") }
        } else {
            reasons.append("看不出最后用的时间")
        }
        if let reason = OpenFiles.inUse([dir], open: open) { reasons.append(reason) }
        return reasons
    }

    /// Chrome 开着时在配置目录里放一个链接 `SingletonLock`，指向「主机名-进程号」；退出时删掉，崩溃或被杀时会留下
    static func lockOwner(_ dir: URL) -> Int32? {
        guard let dest = try? FileManager.default.destinationOfSymbolicLink(atPath: dir.appendingPathComponent("SingletonLock").path),
              let tail = dest.split(separator: "-").last else { return nil }
        return Int32(tail)
    }

    /// 进程还在（没权限发信号也算在）
    static func processAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}

/// 扫临时目录第一层，把可以删的配置目录合成一项（默认勾选、可进自动清理）
public struct TempProfileScanner {
    let root: URL
    let now: Date
    let runner: CommandRunner
    let minBytes: Int64

    public init(root: URL, now: Date = Date(), runner: CommandRunner = ProcessRunner(), minBytes: Int64 = 50 * 1_048_576) {
        self.root = root
        self.now = now
        self.runner = runner
        self.minBytes = minBytes
    }

    public func scan() -> [Finding] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        let candidates = names.filter(TempProfiles.nameMatches).map { root.appendingPathComponent($0) }
            .filter { TempProfiles.allows($0.path, root: root) }
        if candidates.isEmpty { return [] }
        let ps = runner.run(["ps", "-axo", "command"], cwd: nil)
        let processes = ps.status == 0 && !ps.output.isEmpty ? ps.output : nil
        let open = OpenFiles.list(runner)
        let eligible = candidates.filter { TempProfiles.blockers($0, processes: processes, open: open, now: now).isEmpty }
            .map(\.path).sorted()
        if eligible.isEmpty { return [] }
        let bytes = allocatedSize(eligible.map { URL(fileURLWithPath: $0) })
        if bytes < minBytes { return [] }
        return [Finding(area: .hidden, category: Category.tempProfile, title: "\(Category.tempProfile) · \(eligible.count) 个",
                        detail: "截图、测试脚本启动浏览器时建的，用完没删。只列 1 天以上没动、没有浏览器在用的，删了不影响任何东西",
                        paths: eligible, bytes: bytes, risk: .safe, suggested: true, cleanup: .remove)]
    }
}
