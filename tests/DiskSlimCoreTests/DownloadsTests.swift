import Foundation
import Testing
@testable import DiskSlimCore

@Suite struct DownloadsTests {
    // 小文件实际也占一个块（4 KB），默认阈值要远大于它，只有专门测大文件的用例才调小
    func scan(_ t: TempDir, _ meta: FakeMetadata, bigBytes: Int64 = 1_000_000_000) -> [String: Finding] {
        var rules = DownloadsRules()
        rules.bigBytes = bigBytes
        let found = DownloadsScanner(root: t.url, now: now, meta: meta, rules: rules).scan()
        return Dictionary(uniqueKeysWithValues: found.map { ($0.title, $0) })
    }

    @Test func 安装包超过七天建议清理_七天内不建议() {
        let t = TempDir()
        t.file("old.dmg"); t.file("new.pkg")
        let r = scan(t, FakeMetadata(added: ["old.dmg": daysAgo(10), "new.pkg": daysAgo(3)]))
        #expect(r["old.dmg"]?.category == "安装包")
        #expect(r["old.dmg"]?.suggested == true)
        #expect(r["old.dmg"]?.cleanup == .trash)
        #expect(r["new.pkg"] == nil)
    }

    @Test func 压缩包旁边有同名文件夹才算已解压() {
        let t = TempDir()
        t.file("skill-main.zip"); t.dir("skill-main")
        t.file("data.tar.gz"); t.dir("data")
        t.file("lonely.zip")
        let r = scan(t, FakeMetadata(added: ["skill-main.zip": daysAgo(2), "data.tar.gz": daysAgo(2),
                                             "lonely.zip": daysAgo(2), "skill-main": daysAgo(2), "data": daysAgo(2)]))
        #expect(r["skill-main.zip"]?.category == "已解压的压缩包")
        #expect(r["skill-main.zip"]?.suggested == true)
        #expect(r["data.tar.gz"]?.category == "已解压的压缩包")
        #expect(r["lonely.zip"] == nil)
        // 解压出来的文件夹本身是用户的，不建议
        #expect(r["skill-main"] == nil)
    }

    @Test func 三十天没打开列出但不勾选_从没打开时按下载日期算() {
        let t = TempDir()
        t.file("book.pdf"); t.file("audio.m4a"); t.file("fresh.pdf")
        let r = scan(t, FakeMetadata(
            added: ["book.pdf": daysAgo(40), "audio.m4a": daysAgo(60), "fresh.pdf": daysAgo(40)],
            used: ["audio.m4a": daysAgo(50), "fresh.pdf": daysAgo(5)]))
        #expect(r["book.pdf"]?.category == "久未打开")
        #expect(r["book.pdf"]?.suggested == false)
        #expect(r["book.pdf"]?.detail.contains("没打开过") == true)
        #expect(r["audio.m4a"]?.detail.contains("上次打开") == true)
        #expect(r["fresh.pdf"] == nil)
    }

    @Test func 最近的大文件只提示不勾选() {
        let t = TempDir()
        t.file("big.mp4", bytes: 50_000); t.file("small.mp4", bytes: 10)
        let r = scan(t, FakeMetadata(added: ["big.mp4": daysAgo(1), "small.mp4": daysAgo(1)]), bigBytes: 20_000)
        #expect(r["big.mp4"]?.category == "最近下载的大文件")
        #expect(r["big.mp4"]?.suggested == false)
        #expect(r["big.mp4"]?.cleanup == Cleanup.none) // PRD 4.1：只提示，不能勾选
        #expect(r["small.mp4"] == nil)
    }

    @Test func 打了保留标签的永远不建议_隐藏文件不看() {
        let t = TempDir()
        t.file("keep.dmg"); t.file(".DS_Store")
        let r = scan(t, FakeMetadata(added: ["keep.dmg": daysAgo(100), ".DS_Store": daysAgo(100)],
                                     tagged: ["keep.dmg": ["保留"]]))
        #expect(r.isEmpty)
    }
}

/// 数码世界的文件整理标了灰色的（issue #64）
@Suite struct GrayTagTests {
    let t = TempDir()
    var home: URL { t.url.appendingPathComponent("home") }
    func scan(_ meta: FakeMetadata) -> [Finding] { DownloadsScanner(root: home.appendingPathComponent("Downloads"), now: now, meta: meta).scan() }
    func finding(_ name: String) -> Finding {
        Finding(area: .downloads, category: Category.outdated, title: name, detail: "", paths: [home.appendingPathComponent("Downloads/\(name)").path],
                bytes: 1, risk: .safe, suggested: true, cleanup: .trash)
    }

    @Test func 标了灰色的普通文件默认勾选_只进废纸篓_进一键清理_不进自动清理() throws {
        t.file("home/Downloads/报告-旧版.pdf"); t.file("home/Downloads/报告.pdf")
        let found = scan(FakeMetadata(added: ["报告-旧版.pdf": daysAgo(1), "报告.pdf": daysAgo(1)], tagged: ["报告-旧版.pdf": ["紫色", "灰色"], "报告.pdf": ["绿色"]]))
        let f = try #require(found.first)
        #expect(found.count == 1)
        #expect(f.title == "报告-旧版.pdf" && f.category == "旧版或重复" && f.kind == .outdated)
        #expect(f.suggested && f.cleanup == .trash && f.risk == .safe && !f.irreplaceable)
        #expect(pickedLabel(f) == "下载里的旧版或重复")
        let report = ScanReport(scannedAt: now, seconds: 0, disk: nil, findings: found)
        #expect(report.oneClick(now: now, unpicked: [], kept: { _ in false }).map(\.id) == [f.id])
        #expect(Alerts.autoCleanPicks(found).isEmpty, "没人点就不能动用户的文件")
    }

    @Test func 灰色比别的规则先认_保留比灰色优先_文件夹和子文件夹里的不认() {
        t.file("home/Downloads/老.dmg"); t.file("home/Downloads/留着.pdf")
        t.dir("home/Downloads/灰文件夹"); t.file("home/Downloads/战略/里面的.pdf")
        let gray = ["灰色"]
        let found = scan(FakeMetadata(added: ["老.dmg": daysAgo(90), "留着.pdf": daysAgo(90), "灰文件夹": daysAgo(1), "战略": daysAgo(90)],
                                      tagged: ["老.dmg": gray, "留着.pdf": ["灰色", "保留"], "灰文件夹": gray, "里面的.pdf": gray, "战略": ["保留"]]))
        #expect(found.map(\.title) == ["老.dmg"])
        #expect(found.first?.category == "旧版或重复")
    }

    @Test func 动手前去掉了灰色或改标保留的不清() {
        t.file("home/Downloads/a.pdf")
        func recheck(_ tags: [String]) -> String? {
            Scan(home: home, workRoot: home.appendingPathComponent("work"), meta: FakeMetadata(tagged: ["a.pdf": tags]), runner: FakeRunner(), memory: { nil }, isolated: true).recheck(finding("a.pdf"), now: now)
        }
        #expect(recheck(["灰色"]) == nil)
        #expect(recheck([]) == "扫描后去掉了灰色标签，这次不清")
        #expect(recheck(["绿色"]) == "扫描后去掉了灰色标签，这次不清")
        #expect(recheck(["灰色", "保留"]) == "扫描后标了「保留」，这次不清")
    }

    /// issue #66：灰色标签改名叫「旧版重复可清理」，新旧名字都认；别的标签不认
    @Test func 改名后的灰色标签照样认_规则不变() {
        for name in ["新名.pdf", "旧名.pdf", "两个都有.pdf", "留着.pdf", "别的.pdf"] { t.file("home/Downloads/\(name)") }
        let tagged = ["新名.pdf": ["旧版重复可清理"], "旧名.pdf": ["灰色"], "两个都有.pdf": ["灰色", "旧版重复可清理"], "留着.pdf": ["旧版重复可清理", "保留"], "别的.pdf": ["最新版", "归类没把握"]]
        let found = scan(FakeMetadata(added: tagged.mapValues { _ in daysAgo(1) }, tagged: tagged))
        #expect(Set(found.map(\.title)) == ["新名.pdf", "旧名.pdf", "两个都有.pdf"])
        #expect(found.allSatisfy { $0.kind == .outdated && $0.suggested && $0.cleanup == .trash })
        func recheck(_ tags: [String]) -> String? {
            Scan(home: home, workRoot: home.appendingPathComponent("work"), meta: FakeMetadata(tagged: ["新名.pdf": tags]), runner: FakeRunner(), memory: { nil }, isolated: true).recheck(finding("新名.pdf"), now: now)
        }
        #expect(recheck(["旧版重复可清理"]) == nil, "扫描后标签改了名，也不算去掉")
        #expect(recheck(["归类没把握"]) == "扫描后去掉了灰色标签，这次不清")
        #expect(recheck(["旧版重复可清理", "保留"]) == "扫描后标了「保留」，这次不清")
    }

    /// 真标签走一遍：系统接口写上去，扫描认得，清理移到废纸篓，撤销放回来
    @Test func 真标签从扫描到清理再撤销() throws {
        var url = t.url.appendingPathComponent("home/Downloads/重复.txt")
        t.file("home/Downloads/重复.txt"); t.file("home/Downloads/原件.txt")
        try (url as NSURL).setResourceValue(["灰色"], forKey: .tagNamesKey)
        url.removeAllCachedResourceValues()
        let found = DownloadsScanner(root: home.appendingPathComponent("Downloads"), now: now, meta: SpotlightMetadata()).scan().filter { $0.kind == .outdated }
        #expect(found.map(\.title) == ["重复.txt"])
        let trash = t.url.appendingPathComponent("Trash")
        let cleaner = Cleaner(safety: SafetyGuard(home: home, workRoot: home.appendingPathComponent("work")), runner: FakeRunner(), trasher: FakeTrasher(dir: trash), log: .standard(home: home))
        _ = cleaner.clean(found)
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: t.url.appendingPathComponent("home/Downloads/原件.txt").path))
        _ = cleaner.undoLast()
        #expect(FileManager.default.fileExists(atPath: url.path))
    }

    @Test func 下载里增减过东西_或者只打了标签_都算变过() throws {
        t.file("home/Downloads/a.txt")
        let dir = home.appendingPathComponent("Downloads"), past = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: dir.path)
        #expect(DownloadsScanner.changed(dir, since: past.addingTimeInterval(-1)))
        Thread.sleep(forTimeInterval: 0.02)
        let scanned = Date()
        #expect(!DownloadsScanner.changed(dir, since: scanned))
        Thread.sleep(forTimeInterval: 0.02)
        try (dir.appendingPathComponent("a.txt") as NSURL).setResourceValue(["灰色"], forKey: .tagNamesKey)
        #expect(DownloadsScanner.changed(dir, since: scanned), "打标签不改文件夹的修改时间，也要认得出")
        Thread.sleep(forTimeInterval: 0.02)
        let again = Date()
        Thread.sleep(forTimeInterval: 0.02)
        try FileManager.default.removeItem(at: dir.appendingPathComponent("a.txt"))
        #expect(DownloadsScanner.changed(dir, since: again), "只把文件挪走，剩下的都没变，靠文件夹自己的时间认出来")
        #expect(!DownloadsScanner.changed(home.appendingPathComponent("没有"), since: past))
    }

    /// PR #65 审查 P1-01：加上或去掉灰色会让同一个文件换一类，取消过勾选的不能因此又被勾上
    @Test(arguments: ["老.dmg", "资料.zip"]) func 取消过勾选的_换了类也不清(_ name: String) throws {
        t.file("home/Downloads/\(name)"); t.dir("home/Downloads/资料")
        func report(_ tags: [String]) -> ScanReport {
            ScanReport(scannedAt: now, seconds: 0, disk: nil, findings: scan(FakeMetadata(added: [name: daysAgo(20), "资料": daysAgo(1)], tagged: [name: tags])).filter { $0.title == name })
        }
        let gray = report(["灰色"]), plain = report([])
        let a = try #require(gray.findings.first), b = try #require(plain.findings.first)
        #expect(a.suggested && b.suggested && a.category != b.category, "两边都默认勾上、又不是同一类，这条测试才有意义")
        for (before, after) in [(a, plain), (b, gray)] {
            #expect(after.preselected(unpicked: [before]).isEmpty)
            #expect(after.oneClick(now: now, unpicked: [before], kept: { _ in false }).isEmpty)
            #expect(!after.preselected(unpicked: []).isEmpty)
        }
    }
}

/// 独立测试员的对抗用例（2026-11-05 第 2 批审查）。断言写的是「期望的安全行为」：失败的用例就是发现的 bug。
@Suite struct DownloadsAdversarialTests {
    let t = TempDir()
    var home: URL { t.url.appendingPathComponent("home") }
    var work: URL { t.url.appendingPathComponent("home/work") }
    var trash: URL { t.url.appendingPathComponent("Trash") }
    let fm = FileManager.default

    func cleaner(_ run: FakeRunner = FakeRunner()) -> Cleaner {
        Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: run, trasher: FakeTrasher(dir: trash),
                log: .standard(home: home))
    }

    func finding(_ paths: [String], _ cleanup: Cleanup, risk: Risk = .safe) -> Finding {
        Finding(area: .hidden, category: "测试", title: "x", detail: "", paths: paths, bytes: 1,
                risk: risk, suggested: true, cleanup: cleanup)
    }

    // MARK: - 下载区边界

    @Test func 下载区边界() throws {
        let dl = home.appendingPathComponent("Downloads")
        t.file("home/Downloads/seven.dmg")
        t.file("home/Downloads/eight.dmg")
        t.file("home/Downloads/thirty.txt")
        t.file("home/Downloads/x.tar.gz")
        t.dir("home/Downloads/x")
        t.file("home/Downloads/kept.dmg")
        t.dir("home/Downloads/folder.zip")
        t.dir("home/Downloads/folder")
        var meta = FakeMetadata()
        meta.added = ["seven.dmg": daysAgo(7), "eight.dmg": daysAgo(7.01), "thirty.txt": daysAgo(30),
                      "x.tar.gz": daysAgo(1), "x": daysAgo(1), "kept.dmg": daysAgo(90),
                      "folder.zip": daysAgo(1), "folder": daysAgo(1)]
        meta.tagged = ["kept.dmg": ["保留"]]
        let found = DownloadsScanner(root: dl, now: now, meta: meta).scan()
        func cat(_ n: String) -> String? { found.first { $0.title == n }?.category }
        #expect(cat("seven.dmg") == nil)          // 恰好 7 天：不算「超过」
        #expect(cat("eight.dmg") == "安装包")
        #expect(cat("thirty.txt") == nil)         // 恰好 30 天：不算
        #expect(cat("x.tar.gz") == "已解压的压缩包")
        #expect(cat("kept.dmg") == nil)
        #expect(cat("folder.zip") == nil, "名字以 .zip 结尾的文件夹被当成已解压的压缩包建议清理")
    }
}
