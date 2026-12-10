import Foundation
import Testing
@testable import DiskSlimCore

/// 2026-12-10 现场回放（issue #31）：磁盘只剩 2.5 GB，会话手工清出约 100 GB，而当时的扫描只默认勾选 51 MB。
/// 按当天的目录结构摆一遍（字节数缩小），手工清掉的每一类都要报得出来、归类对。再有一类漏掉，这里就红。
@Suite struct Replay20261210Tests {
    let t = TempDir()
    var work: URL { t.url.appendingPathComponent("work") }
    let big = 60 * 1_048_576

    func file(_ path: String, days: Double = 10) { t.file(path, bytes: big, modified: daysAgo(days)) }

    func report(open: String = "n/usr/bin/login\n") -> ScanReport {
        // 驿窗主目录：PR 早合了，11 月 30 日后没编译过
        t.file("work/postpane/Cargo.toml")
        file("work/postpane/target/debug/app")
        t.file("work/postpane/target/CACHEDIR.TAG", modified: daysAgo(10))
        for d in ["work/postpane/target/debug", "work/postpane/target"] { t.setModified(t.url.appendingPathComponent(d), daysAgo(10)) }
        // 应用缓存和旧日志
        for c in ["DoubaoWork", "Doubao", "puccinialin", "camoufox", "colima", "com.tencent.imamac", "manus-updater", "node-gyp",
                  "com.google.antigravity/pending", "Google/Chrome-headless", "claude-cli-nodejs/p"] { file("Library/Caches/\(c)/data") }
        // 驿窗证据里的旧安装包
        for i in 1...5 { file("Library/Application Support/postpane/evidence/2026-11-0\(6 - i)-install/PostPane-aaaaaa\(i).app/Contents/MacOS/PostPane", days: Double(i)) }
        // 归档
        file("Archive/repos/待删/旧项目/data")
        file("Archive/2026-10-26-retired/data")
        try! "到期可删：2026-10-25".write(to: t.url.appendingPathComponent("Archive/2026-10-26-retired/README.md"), atomically: true, encoding: .utf8)

        let run = FakeRunner()
        run.on(0, "") { a, _ in a.contains("check-ignore") }
        run.on(0, "login\n") { a, _ in a.first == "ps" }
        run.on(0, "/usr/bin/x\n") { a, _ in a.first == "which" }
        run.on(0, open) { a, _ in a.first == "/usr/sbin/lsof" }
        let swap = MemoryStatus(totalBytes: 24 << 30, level: .normal, usedPercent: 90, swapUsedBytes: 25 << 30, swapTotalBytes: 26 << 30,
                                bootedAt: daysAgo(6))
        return Scan(home: t.url, workRoot: work, meta: FakeMetadata(), runner: run, memory: { swap }).run(now: now)
    }

    @Test func 手工清掉的每一类都报得出来() {
        let found = report().findings
        func titles(_ b: Bucket) -> Set<String> { Set(found.filter { $0.area == .hidden && $0.bucket(now: now) == b }.map(\.title)) }
        #expect(titles(.picked).isSuperset(of: [
            "postpane", "豆包办公缓存", "豆包浏览器缓存", "临时 Rust 工具链", "Colima 镜像缓存", "ima 缓存", "Manus 更新包", "node-gyp 缓存",
            "Antigravity 更新包", "测试用 Chrome 缓存", "Claude 插件日志", "PostPane 旧安装包 2 份",
        ]), "没报的：\(titles(.picked))")
        #expect(titles(.ask).isSuperset(of: ["归档里「待删」的 1 个目录", "归档 2026-10-26-retired", "内存借走的硬盘"]))
        #expect(titles(.keep).contains("Camoufox 浏览器"))
    }

    @Test func 编译产物和缓存能自动清_用户的东西一样不自动动() {
        let auto = Alerts.autoCleanPicks(report().findings)
        #expect(auto.contains { $0.title == "postpane" })
        #expect(!auto.contains { [.oldCopies, .archive, .swap, .testBrowser].contains($0.kind) })
    }

    @Test func 应用开着时缓存先不清() {
        let path = t.url.appendingPathComponent("Library/Caches/DoubaoWork/data").path
        let f = report(open: "n\(path)\n").findings.first { $0.title == "豆包办公缓存" }
        #expect(f?.suggested == false && f?.cleanup == Cleanup.none && f?.detail == "应用开着，退出后再清")
        #expect(report(open: "").findings.first { $0.title == "豆包办公缓存" }?.suggested == false, "查不到有没有人在用，也不清")
    }

    /// 那天的提醒要说清两件能立刻做的事
    @Test func 提醒说得出能清多少_内存借走多少() {
        var state = AlertState()
        func due() -> [Alert] { Alerts.due(now: now, free: 2 << 30, samples: [], cards: nil, state: state, cleanable: 28 << 30, swap: 26 << 30) }
        let first = due()
        #expect(first.map(\.key) == ["lowSpace"])
        #expect(first[0].body.contains("一键能清 28.0 GB") && first[0].body.contains("借走了 26.0 GB") && first[0].body.contains("重启"))
        state.sent["lowSpace"] = first[0].day
        #expect(due().map(\.key) == ["danger"], "提醒过了还只剩 2 GB，再催一次")
        state.sent["danger"] = first[0].day
        #expect(due().isEmpty, "一天各一次")
    }
}
