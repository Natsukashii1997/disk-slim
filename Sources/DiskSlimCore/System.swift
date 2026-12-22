import CoreServices
import Foundation

// MARK: - 文件元数据

/// 下载区规则要用的三样元数据。测试里换成假的。
public protocol FileMetadata {
    func dateAdded(_ url: URL) -> Date?
    func lastUsed(_ url: URL) -> Date?
    func tags(_ url: URL) -> [String]
}

/// 真实实现：Spotlight 的 kMDItemDateAdded / kMDItemLastUsedDate，Finder 标签。
public struct SpotlightMetadata: FileMetadata {
    public init() {}

    public func dateAdded(_ url: URL) -> Date? {
        if let d = attribute(url, kMDItemDateAdded) as? Date { return d }
        return (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]))?.addedToDirectoryDate
    }

    public func lastUsed(_ url: URL) -> Date? {
        attribute(url, kMDItemLastUsedDate) as? Date
    }

    public func tags(_ url: URL) -> [String] {
        (try? url.resourceValues(forKeys: [.tagNamesKey]))?.tagNames ?? []
    }

    private func attribute(_ url: URL, _ key: CFString) -> Any? {
        guard let item = MDItemCreateWithURL(nil, url as CFURL) else { return nil }
        return MDItemCopyAttribute(item, key)
    }
}

// MARK: - 占用大小

/// 同一设备上的同一个 inode（硬链接共享同一个 FileID）
struct FileID: Hashable {
    let dev: dev_t
    let ino: ino_t
}

struct SizeMeasurement {
    let bytes: Int64
    let fileIDs: Set<FileID>
}

/// 可复用的大小量具：同一把量具量过的硬链接只计一次。
public final class SizeMeter {
    private var seen = Set<FileID>()

    public init() {}

    /// 量一个路径，只计这把量具之前没见过的 inode。读不了的部分按 0 算。
    public func size(_ url: URL) -> Int64 {
        let result = measure(url)
        confirm(result)
        return result.bytes
    }

    /// 先测量但不记入量具；清理确认成功后再调用 `confirm`。
    /// - excluding：同一批里先量过、还没确认的硬链接，这次不再计
    func measure(_ url: URL, excluding: Set<FileID> = []) -> SizeMeasurement {
        var fileIDs = Set<FileID>()
        let bytes = measureSize(url, seen: excluding.isEmpty ? seen : seen.union(excluding), pending: &fileIDs, onError: {})
        return SizeMeasurement(bytes: bytes, fileIDs: fileIDs)
    }

    /// 确认这次测量的硬链接 inode 已计入批次。
    func confirm(_ measurement: SizeMeasurement) { seen.formUnion(measurement.fileIDs) }
}

/// 文件或目录实际占用的磁盘空间（目录递归累加，不跟随符号链接，硬链接按 (设备, inode) 去重）。读不了的部分按 0 算。
public func allocatedSize(_ url: URL) -> Int64 { SizeMeter().size(url) }

/// 多个路径合起来的实际占用空间，共用一份硬链接去重表。
public func allocatedSize(_ urls: [URL]) -> Int64 {
    let meter = SizeMeter()
    return urls.reduce(Int64(0)) { $0 + meter.size($1) }
}

/// 同上，出错时调 `onError`
private func measureSize(_ url: URL, seen: Set<FileID>, pending: inout Set<FileID>, onError: () -> Void) -> Int64 {
    var st = stat()
    let ok = url.withUnsafeFileSystemRepresentation { rep -> Bool in
        guard let rep else { return false }
        return lstat(rep, &st) == 0
    }
    guard ok else { onError(); return 0 }
    if (st.st_mode & S_IFMT) != S_IFDIR {
        if let bytes = allocatedSize(of: st, seen: seen, pending: &pending) { return bytes }
        return 0
    }
    var failed = false
    var total: Int64 = 0
    let opened = url.withUnsafeFileSystemRepresentation { rep -> Bool in
        guard let rep else { return false }
        var paths: [UnsafeMutablePointer<CChar>?] = [UnsafeMutablePointer(mutating: rep), nil]
        guard let fts = fts_open(&paths, FTS_PHYSICAL | FTS_NOCHDIR, nil) else { return false }
        defer { fts_close(fts) }
        while true {
            errno = 0
            guard let entry = fts_read(fts) else {
                if errno != 0 { failed = true }
                break
            }
            let info = Int32(entry.pointee.fts_info)
            switch info {
            case FTS_DNR, FTS_ERR, FTS_NS:
                failed = true
            case FTS_D, FTS_DC, FTS_DOT:
                continue
            default:
                guard let sp = entry.pointee.fts_statp else { failed = true; continue }
                let s = sp.pointee
                if let bytes = allocatedSize(of: s, seen: seen, pending: &pending) { total += bytes }
            }
        }
        return true
    }
    if !opened || failed { onError() }
    return total
}

/// 目录项本身始终计入；非目录项一律先查去重表，只有 nlink > 1 才写入。
private func allocatedSize(of stat: stat, seen: Set<FileID>, pending: inout Set<FileID>) -> Int64? {
    if (stat.st_mode & S_IFMT) == S_IFDIR {
        return Int64(max(0, stat.st_blocks)) * 512
    }
    let id = FileID(dev: stat.st_dev, ino: stat.st_ino)
    if seen.contains(id) || pending.contains(id) { return nil }
    if stat.st_nlink > 1 { pending.insert(id) }
    return Int64(max(0, stat.st_blocks)) * 512
}

/// 同上，但有任何一处读不了（没权限、读出错）就返回 nil：每日记录用，免得把「没量到」记成 0
/// 目录里最后修改早于 `cutoff` 的普通文件一共占多少（日志只清旧的那部分，报的数要和真会删的对得上）
public func allocatedSize(_ url: URL, olderThan cutoff: Date) -> Int64 {
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .totalFileAllocatedSizeKey]
    guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [], errorHandler: { _, _ in true }) else { return 0 }
    var total: Int64 = 0
    for case let u as URL in e {
        guard let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, let at = v.contentModificationDate, at < cutoff else { continue }
        total += Int64(v.totalFileAllocatedSize ?? 0)
    }
    return total
}

/// 进程表
public enum ProcessTable {
    /// `ps -axo command` 的输出。失败、空的、只有表头的、全是空行的、最后一行没收尾（可能被截断）的都算查不到，返回 nil；
    /// 调用方当作在用，不当作没人用（G-39）。要看「有没有程序在用」的地方都从这里读，不各自判断（issue #47）
    public static func list(_ runner: CommandRunner) -> String? {
        let r = runner.run(["ps", "-axo", "command"], cwd: nil)
        let lines = r.output.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return r.status == 0 && r.output.hasSuffix("\n") && lines.contains(where: { $0 != "COMMAND" }) ? r.output : nil
    }
}

/// 本用户的程序现在打开着哪些文件
public enum OpenFiles {
    /// 查不到（`lsof` 起不来、超时、什么都没输出）时返回 nil，调用方当作在用，不当作没人用（G-39）。
    /// 退出码 1 是有进程没读到，输出不全，也算查不到。本机正常时是 0（2026-12-11 实测 633 个进程、5 万行，连跑三次都是 0）
    public static func list(_ runner: CommandRunner) -> [String]? {
        let r = runner.run(["/usr/sbin/lsof", "-n", "-w", "-u", String(getuid()), "-Fn"], cwd: nil)
        let paths = r.output.split(separator: "\n").filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
        return r.status == 0 && !paths.isEmpty ? paths : nil
    }

    /// 不能清的原因；nil 表示没人在用
    static func inUse(_ urls: [URL], open: [String]?) -> String? {
        guard let open else { return "查不到有没有程序在用，先不清" }
        let roots = urls.flatMap { [$0.path, $0.resolvingSymlinksInPath().path] }
        return open.contains { p in roots.contains { p == $0 || p.hasPrefix($0 + "/") } } ? "应用开着，退出后再清" : nil
    }
}

public func allocatedSizeIfReadable(_ url: URL) -> Int64? {
    var failed = false
    var pending = Set<FileID>()
    let size = measureSize(url, seen: [], pending: &pending) { failed = true }
    return failed ? nil : size
}

/// 目录和往下 `depth` 层里最新的修改时间（不往深处走，免得扫整个镜像）
public func latestModification(_ url: URL, depth: Int = 2) -> Date? {
    let keys: Set<URLResourceKey> = [.contentModificationDateKey]
    var latest = (try? url.resourceValues(forKeys: keys))?.contentModificationDate
    guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys), options: [],
                                                 errorHandler: { _, _ in true }) else { return latest }
    for case let u as URL in e {
        if e.level >= depth { e.skipDescendants() }
        if let d = (try? u.resourceValues(forKeys: keys))?.contentModificationDate, d > (latest ?? .distantPast) { latest = d }
    }
    return latest
}

/// 目录在、但被系统隐私保护拦住（EPERM，要「完全磁盘访问权限」）。不存在、普通的权限位读不了（EACCES）都不算
public func blockedByPrivacy(_ url: URL) -> Bool {
    do {
        _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
        return false
    } catch let e as NSError {
        let posix = (e.userInfo[NSUnderlyingErrorKey] as? NSError) ?? e
        return posix.domain == NSPOSIXErrorDomain && posix.code == Int(EPERM)
    }
}

/// 跨进程互斥：在 `<文件>.lock` 上拿排他 flock，把一次「读 → 改 → 写」包起来（应用和命令行可能同时写同一个记录文件）
public func withFileLock<T>(_ url: URL, _ body: () throws -> T) rethrows -> T {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    let fd = open(url.path + ".lock", O_CREAT | O_RDWR, 0o644)
    if fd >= 0 { flock(fd, LOCK_EX) }
    defer { if fd >= 0 { flock(fd, LOCK_UN); close(fd) } }
    return try body()
}

/// 每次都读最新值：Foundation 把读过的卷容量缓存在 URL 上，同一个 URL 在同一轮里再读会拿到旧数，
/// 清理前后两个数因此一字节不差（issue #38）。
public func diskStatus(of url: URL) -> DiskStatus? {
    var url = url
    url.removeAllCachedResourceValues()
    guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityKey]),
          let total = v.volumeTotalCapacity, let available = v.volumeAvailableCapacity else { return nil }
    return DiskStatus(totalBytes: Int64(total), availableBytes: Int64(available))
}

// MARK: - 外部命令

/// 跑 git / gh / ps 等命令。测试里换成假的。
public protocol CommandRunner {
    /// 返回退出码和标准输出；命令不存在时退出码非 0。
    func run(_ args: [String], cwd: URL?) -> (status: Int32, output: String)
}

public struct ProcessRunner: CommandRunner {
    /// 超时就结束进程并返回退出码 124，免得 gh 卡在网络上时扫描一直转圈
    let timeout: TimeInterval

    /// 原有的 PATH；nil 时用本进程的。`diskslim doctor` 传应用从访达启动时的短 PATH，查到的才和应用里一样
    let basePath: String?

    public init(timeout: TimeInterval = 120, basePath: String? = nil) {
        self.timeout = timeout
        self.basePath = basePath
    }

    public func run(_ args: [String], cwd: URL?) -> (status: Int32, output: String) {
        var env = ProcessInfo.processInfo.environment
        // 从访达、登录项、驿窗挂件启动时 PATH 很短：并上登录 shell 的 PATH（uv 在 ~/.local/bin、pnpm 在 nvm 目录下）和 Homebrew 的位置（L-16）
        env["PATH"] = mergedPath(basePath ?? env["PATH"], LoginShell.cached())
        // 从访达 / 登录项启动时没有区域设置，ps 会把路径里的中文转义成 M-dM-8…，和路径对不上（L-09）
        env["LC_ALL"] = "en_US.UTF-8"
        return execute(URL(fileURLWithPath: "/usr/bin/env"), args, env: env, cwd: cwd, timeout: timeout)
    }
}

/// 跑一个程序，读完标准输出；超时就结束它、返回退出码 124，起不来返回 127
func execute(_ executable: URL, _ args: [String], env: [String: String], cwd: URL? = nil,
             timeout: TimeInterval) -> (status: Int32, output: String) {
    let p = Process()
    p.executableURL = executable
    p.arguments = args
    if let cwd { p.currentDirectoryURL = cwd }
    p.environment = env
    let out = Pipe()
    p.standardOutput = out
    p.standardError = FileHandle.nullDevice
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (127, "") }
    // 在后台读完输出，避免输出塞满管道卡死；主线等读完或超时。
    // 单开线程，不用系统公用的线程池：同时跑的命令多到把池子占满时，读的活排不上，所有命令一起等到超时（2026-12-10 测试里碰到）
    var data = Data()
    let done = DispatchGroup()
    done.enter()
    Thread.detachNewThread {
        data = out.fileHandleForReading.readDataToEndOfFile()
        done.leave()
    }
    if done.wait(timeout: .now() + timeout) == .timedOut {
        // 命令自己是一个进程组的头：整组结束，不留下它开的子进程接着跑、占着输出管道。两秒不肯走就强制结束
        let group = p.processIdentifier
        kill(-group, SIGTERM)
        if done.wait(timeout: .now() + 2) == .timedOut {
            kill(-group, SIGKILL)
            _ = done.wait(timeout: .now() + 2)
        }
        return (124, "")
    }
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

/// 合并 PATH：原有的在前，再接登录 shell 里有、原来没有的，最后补 Homebrew 的两个位置；重复的、空的、不是绝对路径的去掉
public func mergedPath(_ current: String?, _ login: String?) -> String {
    var seen = Set<String>()
    var parts: [String] = []
    for dir in [current ?? "/usr/bin:/bin", login ?? "", "/opt/homebrew/bin:/usr/local/bin"].flatMap({ $0.split(separator: ":") }) {
        let d = String(dir)
        guard d.hasPrefix("/"), seen.insert(d).inserted else { continue }
        parts.append(d)
    }
    return parts.joined(separator: ":")
}

/// 用户的登录 shell 里 PATH 是什么。应用不是从终端启动时拿不到这些（L-16）。
public enum LoginShell {
    static let marker = "__DISKSLIM_PATH__"
    /// 应用从访达启动时的 PATH（没有登录 shell 那些）
    public static let appBasePath = "/usr/bin:/bin:/usr/sbin:/sbin"

    /// 进程里共用的一份（第四批 ①）。只在后台跑命令时用到（扫描、清理、撤销都在 `Task.detached` 里），第一次最多等 `path` 的超时
    static let shared = Cache()

    public static func cached() -> String? { shared.get(now: Date()) { path() } }

    /// 取成功就一直用；取失败隔 10 分钟再试：开机自启那一刻机器忙、超时很常见，
    /// 不能一次失败就整个运行期间都找不到 uv、pnpm（审查建议 3）
    final class Cache: @unchecked Sendable {
        static let retryAfter: TimeInterval = 600
        private let lock = NSLock()
        private var hit: String?
        private var missedAt: Date?

        func get(now: Date, resolve: () -> String?) -> String? {
            lock.lock(); defer { lock.unlock() }
            if let hit { return hit }
            if let missedAt, now.timeIntervalSince(missedAt) < Self.retryAfter { return nil }
            hit = resolve()
            missedAt = hit == nil ? now : nil
            return hit
        }
    }

    /// 跑 `<shell> -l -c` 打印 PATH，只取标记后面的部分（配置文件往标准输出打的字不算）。
    /// 不用 `-i`：交互式配置（nvm 等）在本机要 9 秒，还可能等输入。10 秒没回来、退出码不是 0、结果不像 PATH 时返回 nil。
    public static func path(shell: String? = ProcessInfo.processInfo.environment["SHELL"], timeout: TimeInterval = 10) -> String? {
        let sh = (shell?.hasPrefix("/") == true) ? shell! : "/bin/zsh"
        var env = ["HOME": NSHomeDirectory(), "USER": NSUserName(), "SHELL": sh, "LC_ALL": "en_US.UTF-8"]
        if let p = ProcessInfo.processInfo.environment["PATH"] { env["PATH"] = p }
        let r = execute(URL(fileURLWithPath: sh), ["-l", "-c", "printf '\\n\(marker)%s' \"$PATH\""], env: env, timeout: timeout)
        guard r.status == 0, let range = r.output.range(of: marker, options: .backwards) else { return nil }
        let value = r.output[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.hasPrefix("/"), !value.contains("\n") else { return nil }
        return value
    }
}

/// 从 `root` 往下到 `path` 的每一层里，有没有符号链接。`includingLast` 为 false 时不看最后一层本身。
/// `root` 自己是不是链接不管（那是用户配置的位置）。
public func hasSymlink(_ path: String, under root: URL, includingLast: Bool = true) -> Bool {
    let rootParts = root.standardizedFileURL.pathComponents
    let parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
    guard parts.count > rootParts.count, Array(parts.prefix(rootParts.count)) == rootParts else { return true }
    let last = includingLast ? parts.count : parts.count - 1
    var current = root.standardizedFileURL
    for i in rootParts.count..<parts.count {
        current.appendPathComponent(parts[i])
        guard i < last else { break }
        if (try? FileManager.default.destinationOfSymbolicLink(atPath: current.path)) != nil { return true }
    }
    return false
}

// MARK: - 显示格式

/// 界面上的日期统一按北京时间显示（全局坑 G-02）。
public enum BeijingTime {
    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "M 月 d 日"
        return f
    }()

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let shortDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "zh_CN")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        f.dateFormat = "M/d"
        return f
    }()

    public static func monthDay(_ date: Date) -> String { formatter.string(from: date) }
    /// 北京时间的日期，按天归并记录用，如「2026-11-05」
    public static func dayKey(_ date: Date) -> String { dayFormatter.string(from: date) }
    /// 北京时间第几天（从 1970-01-01 算起）。北京没有夏令时，按 +8 小时整除即可；用来算相隔几天
    public static func dayNumber(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 + 8 * 3600) / 86_400).rounded(.down)) }
    /// 北京时间几点（0–23）
    public static func hour(_ date: Date) -> Int { Int(((date.timeIntervalSince1970 + 8 * 3600) / 3600).rounded(.down)) - dayNumber(date) * 24 }
    /// 把 `dayKey` 的写法读回日期（当天北京时间 0 点）；格式不对返回 nil
    public static func date(dayKey: String) -> Date? { dayFormatter.date(from: dayKey) }
    /// 图表横轴用，如「11/5」
    public static func shortDay(_ date: Date) -> String { shortDayFormatter.string(from: date) }
    public static func hourMinute(_ date: Date) -> String { timeFormatter.string(from: date) }
}

/// 按 1024 进位，和 `du -h` 一致（访达按 1000 进位，同一块盘在访达里的数更大）：「43 MB」「6.2 GB」。
public func formatBytes(_ bytes: Int64) -> String {
    let mb = Double(bytes) / 1_048_576
    if mb < 1 { return "\(max(bytes / 1024, bytes > 0 ? 1 : 0)) KB" }
    if mb < 1024 { return "\(Int(mb.rounded())) MB" }
    return String(format: "%.1f GB", mb / 1024)
}

/// 带正负号的变化量：「+2.8 GB」「−340 MB」
public func formatDelta(_ bytes: Int64) -> String {
    (bytes < 0 ? "−" : "+") + formatBytes(bytes == .min ? .max : abs(bytes))
}
