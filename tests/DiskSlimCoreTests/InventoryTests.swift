import Foundation
import Testing
@testable import DiskSlimCore

/// 全盘盘点：清单外的大目录也要叫得出名字（issue #31）
@Suite struct InventoryTests {
    let gb: Int64 = 1_073_741_824
    let home = URL(fileURLWithPath: "/Users/me")

    func inv(_ sizes: [String: Double], at: Date = now, free: Int64 = 0, limited: Bool = false, missed: Int64? = nil) -> Inventory {
        Inventory(at: at, freeBytes: free, sizes: sizes.mapValues { Int64($0 * Double(gb)) }, limited: limited, missedBytes: missed)
    }

    @Test func 说到最里面那一层_清单里有的不重复算() {
        let i = inv(["/Users/me": 50, "/Users/me/Documents": 40, "/Users/me/Documents/a": 25, "/Users/me/Documents/b": 10,
                     "/Users/me/Documents/b/x": 9, "/Users/me/.codex": 8])
        let covered = ["/Users/me/Documents/a/target": 22 * gb, "/Users/me/.codex": 8 * gb]
        let bulks = InventoryRules.bulks(i, covered: covered, home: home, minBytes: 2 * gb)
        #expect(bulks.map(\.path) == ["/Users/me/Documents/b/x", "/Users/me/Documents", "/Users/me/Documents/a", "/Users/me"])
        #expect(bulks.map(\.bytes) == [9 * gb, 5 * gb, 3 * gb, 2 * gb])
        // 清单里的 30 + 单列的 19 + 不够大没列的 1（b 里剩的）= 总数 50
        #expect(bulks.map(\.rest) == [false, true, true, true])
    }

    @Test func 单列的加上清单里的_不超过总数() {
        let i = inv(["/Users/me": 30, "/Users/me/a": 12, "/Users/me/a/b": 7, "/Users/me/c": 10])
        let covered = ["/Users/me/c": 10 * gb, "/Users/me/a/b/deep/cache": 3 * gb]
        let sum = InventoryRules.bulks(i, covered: covered, home: home, minBytes: gb).reduce(Int64(0)) { $0 + $1.bytes }
        #expect(sum == 17 * gb)
    }

    @Test func du输出认得中文和空格_坏行跳过() {
        let out = "204800\t/Users/me/文 件/a b\nxx\t/bad\n-5\t/neg\n100\t/small\nnotab\n307200\t/Users/me\n"
        #expect(InventoryRules.parse(out) == ["/Users/me/文 件/a b": 204_800 * 1024, "/Users/me": 307_200 * 1024])
    }

    @Test func 超时或没量到主目录就作废_个别目录没权限照用() {
        for (status, output, ok) in [(Int32(124), "", false), (0, "", false), (127, "", false), (1, "9999999\t/Users/me\n", true)] {
            let run = FakeRunner()
            run.on(status, output) { a, _ in a.contains("/usr/bin/du") && a.last == "/Users/me" }
            let r = InventoryRules.measure(home: home, runner: run, free: 1, now: now, systemRoots: ["/Applications"])
            #expect((r != nil) == ok, "退出码 \(status)")
        }
    }

    @Test func 没量到多少要说出来() {
        let run = FakeRunner()
        run.on(0, "104857600\t/Users/me\n") { a, _ in a.contains("/usr/bin/du") } // 100 GB
        run.on(0, "Filesystem 1024-blocks Used Available Capacity iused ifree %iused Mounted on\n/dev/disk3s1 482344960 157286400 1 1% 1 1 1% /System/Volumes/Data\n") { a, _ in a.first == "/bin/df" }
        let i = InventoryRules.measure(home: home, runner: run, free: nil, now: now, systemRoots: [])!
        #expect(i.missedBytes == 50 * gb)
        let f = InventoryRules.findings(inv(["/Users/me": 1], limited: true, missed: 50 * gb), covered: [:], home: home)
        #expect(f.map(\.title) == ["没量到的地方"] && f[0].detail.contains("完全磁盘访问"))
        #expect(InventoryRules.findings(inv(["/Users/me": 1], missed: gb), covered: [:], home: home).isEmpty, "零头不提")
    }

    /// 命令行没权限，盘出来的是残缺的：不许盖掉应用盘的完整一份，也不许拿来比涨跌
    @Test func 残缺的不盖完整的() {
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 100], at: daysAgo(1)))
        r.add(inv(["/Users/me": 10], limited: true))
        #expect(r.latest?.sizes["/Users/me"] == 100 * gb)
        #expect(InventoryRules.growth(from: inv(["/a": 1], limited: true), to: inv(["/a": 90]), minBytes: gb).isEmpty)
    }

    @Test func 同一天重盘留着前一天的比() {
        var r = InventoryRecord()
        r.add(inv(["/a": 1], at: daysAgo(1)))
        r.add(inv(["/a": 2], at: now.addingTimeInterval(-60)))
        r.add(inv(["/a": 3]))
        #expect(r.previous?.sizes["/a"] == gb && r.latest?.sizes["/a"] == 3 * gb)
    }

    @Test func 涨幅说到具体目录_新冒出来的也算() {
        let old = inv(["/u": 50, "/u/a": 20, "/u/a/x": 10]), new = inv(["/u": 75, "/u/a": 32, "/u/a/x": 22, "/u/new": 13, "/z/lost": 40])
        let g = InventoryRules.growth(from: old, to: new, minBytes: 10 * gb)
        #expect(g.map(\.name) == ["/u/new", "/u/a/x"], "上一级没量到过的 /z/lost 说不准，不报")
        #expect(g.map(\.delta) == [13 * gb, 12 * gb])
    }

    @Test func 一天一次_掉得快就提前重盘() {
        #expect(InventoryRules.isStale(nil, free: nil, now: now))
        let fresh = inv([:], at: now.addingTimeInterval(-2 * 3600), free: 50 * gb)
        #expect(!InventoryRules.isStale(fresh, free: 45 * gb, now: now))
        #expect(InventoryRules.isStale(fresh, free: 40 * gb, now: now))
        #expect(!InventoryRules.isStale(inv([:], at: now.addingTimeInterval(-600), free: 50 * gb), free: gb, now: now), "刚盘过的不连着盘")
        #expect(InventoryRules.isStale(inv([:], at: daysAgo(1)), free: nil, now: now))
    }

    /// 2026-12-11：给了完全磁盘访问权限，当天已有一份残缺盘点，要等到第二天才重盘
    @Test func 给了权限_没权限时盘的不算数_马上重盘() throws {
        let soon = now.addingTimeInterval(60)
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 100], free: 50 * gb, limited: true))
        #expect(!r.isStale(canReadAll: false, free: 50 * gb, now: soon), "还没给权限：照旧一天一次，不然停不下来")
        #expect(r.isStale(canReadAll: true, free: 50 * gb, now: soon))

        // 早先版本写的记录没有 attemptedLimited 这个键
        var old = r
        old.attemptedLimited = nil
        let read = try JSONDecoder().decode(InventoryRecord.self, from: JSONEncoder().encode(old))
        #expect(read.isStale(canReadAll: true, free: 50 * gb, now: soon))

        r.add(inv(["/Users/me": 190], at: soon, free: 50 * gb))
        #expect(!r.isStale(canReadAll: true, free: 50 * gb, now: soon.addingTimeInterval(60)), "补盘一次就够")
    }

    /// 权限掉过：今天没权限盘的那次没记下来，手上完整的一份是昨天的
    @Test func 权限掉了又给回来_昨天那份完整的照旧算旧了() {
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 190], at: daysAgo(1), free: 50 * gb))
        r.add(inv(["/Users/me": 100], free: 50 * gb, limited: true))
        let soon = now.addingTimeInterval(60)
        #expect(!r.isStale(canReadAll: false, free: 50 * gb, now: soon))
        #expect(r.isStale(canReadAll: true, free: 50 * gb, now: soon))
    }

    /// 早先版本写的：最近一次没记下来，又没写是不是没权限盘的。分不清就按没权限算，补盘一次后就写明了
    @Test func 旧记录分不清最近一次有没有权限_补盘一次() {
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 190], at: daysAgo(1), free: 50 * gb))
        r.add(inv(["/Users/me": 100], free: 50 * gb, limited: true))
        r.attemptedLimited = nil
        let soon = now.addingTimeInterval(60)
        #expect(!r.isStale(canReadAll: false, free: 50 * gb, now: soon))
        #expect(r.isStale(canReadAll: true, free: 50 * gb, now: soon))
        r.add(inv(["/Users/me": 190], at: soon, free: 50 * gb))
        #expect(!r.isStale(canReadAll: true, free: 50 * gb, now: soon.addingTimeInterval(60)))
    }

    /// 终端没权限，跑一次 `diskslim inventory` 不该让应用把今天盘好的再盘一遍
    @Test func 今天已有完整的一份_命令行没权限盘过也不重盘() {
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 190], at: now.addingTimeInterval(-600), free: 50 * gb))
        r.add(inv(["/Users/me": 100], free: 50 * gb, limited: true))
        #expect(!r.isStale(canReadAll: true, free: 50 * gb, now: now.addingTimeInterval(60)))
    }

    /// 有权限了，补盘的那次又因为别的原因没记下来：等明天，不能盘完又盘
    @Test func 有权限补盘过但没记下来_不连着盘() {
        var r = InventoryRecord()
        r.add(inv(["/Users/me": 100, "/Users/me/a": 40], at: now.addingTimeInterval(-600), free: 50 * gb, limited: true))
        r.add(Inventory(at: now, freeBytes: 50 * gb, sizes: ["/Users/me": 60 * gb], blocked: ["/Users/me/a"]))
        #expect(r.latest?.limited == true)
        #expect(!r.isStale(canReadAll: true, free: 50 * gb, now: now.addingTimeInterval(60)))
    }

    @Test func 顶卡按放在哪分类_不笼统写清单外() {
        let i = inv(["/Users/me/Library/Application Support/x": 5, "/Users/me/Library/Containers/com.tencent.xinWeChat": 40, "/Applications": 9,
                     "/Users/me/Sandbox": 4, "/Users/me/Movies": 3, "/opt/homebrew": 3], limited: true, missed: 90 * gb)
        let g = Dictionary(uniqueKeysWithValues: InventoryRules.findings(i, covered: [:], home: home).map { ($0.title, InventoryRules.group($0)) })
        #expect(g == ["没量到的地方": "没量到的地方", "~/Library/Application Support/x": "应用数据", "~/Library/Containers/com.tencent.xinWeChat": "微信、飞书这些应用的资料",
                      "/Applications": "装的应用", "~/Sandbox": "临时试验目录", "~/Movies": "其他文件夹", "/opt/homebrew": "系统"])
    }

    @Test func 清单外的不进每日记录() {
        let f = InventoryRules.findings(inv(["/Users/me/x": 9]), covered: [:], home: home)
        let r = ScanReport(scannedAt: now, seconds: 0, disk: DiskStatus(totalBytes: 100, availableBytes: 10), findings: f)
        #expect(Usage.sample(from: r)?.parts == [:])
        #expect(f.allSatisfy { !$0.suggested && !$0.cleanup.runnable && $0.bucket(now: now) == .keep })
    }
}
