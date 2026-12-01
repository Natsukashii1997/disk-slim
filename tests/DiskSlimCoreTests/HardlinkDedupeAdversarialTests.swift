import Foundation
import Darwin
import Testing
@testable import DiskSlimCore

/// 针对跨路径去重、符号链接和清理前后口径的独立对抗用例。
@Suite struct HardlinkDedupeAdversarialTests {
    let fm = FileManager.default

    @Test func 指向共享硬链接文件的符号链接_不污染后续去重表() throws {
        let t = TempDir()
        let target = t.file("target.bin", bytes: 65_536)
        let otherHardLink = t.url.appendingPathComponent("other-name.bin")
        try fm.linkItem(at: target, to: otherHardLink)
        let symbolicLink = t.url.appendingPathComponent("symbolic-link")
        try fm.createSymbolicLink(at: symbolicLink, withDestinationURL: target)

        let meter = SizeMeter()
        _ = meter.size(symbolicLink)
        #expect(meter.size(otherHardLink) == allocatedSize(target),
                "符号链接不应把它指向的硬链接 inode 标成已计入")
    }

    @Test func 同一路径在一次清理批次里出现两次_只计一次() throws {
        let t = TempDir()
        let home = t.url.appendingPathComponent("home")
        let work = home.appendingPathComponent("work")
        let file = t.file("home/Downloads/same.bin", bytes: 65_536)
        let expected = allocatedSize(file)
        let finding = Finding(area: .downloads, category: "测试", title: "same.bin", detail: "",
                              paths: [file.path, file.path], bytes: 1, risk: .safe,
                              suggested: true, cleanup: .trash)
        let cleaner = Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: FakeRunner(),
                              trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")),
                              log: .standard(home: home))

        let batch = cleaner.clean([finding])
        #expect(batch.items.first?.outcome == .done)
        #expect(batch.trashedBytes == expected)
    }

    @Test func 读不了的子目录_可读大小返回nil() throws {
        let t = TempDir()
        let parent = t.dir("parent")
        let readable = t.file("parent/readable.bin", bytes: 65_536)
        let unreadable = t.dir("parent/unreadable")
        t.file("parent/unreadable/hidden.bin", bytes: 65_536)

        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: unreadable.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: unreadable.path) }

        #expect(allocatedSizeIfReadable(parent) == nil)
        #expect(allocatedSize(parent) >= allocatedSize(readable))
    }

    @Test func 清理命令前后跨路径共享硬链接_差值按共享块只算一次() throws {
        let t = TempDir()
        let home = t.url.appendingPathComponent("home")
        let work = home.appendingPathComponent("work")
        let first = t.file("home/one.bin", bytes: 65_536)
        let second = home.appendingPathComponent("two.bin")
        try fm.linkItem(at: first, to: second)

        let command = ["test-clean-shared-hardlink"]
        let place = Place("测试", "共享硬链接", ["one.bin", "two.bin"], risk: .safe,
                          cleanup: .command(command), detail: "测试")
        let runner = FakeRunner()
        runner.on(0, "") { args, _ in
            guard args == command else { return false }
            try? fm.removeItem(at: first)
            return true
        }
        let cleaner = Cleaner(safety: SafetyGuard(home: home, workRoot: work, places: [place]),
                              runner: runner, trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")),
                              log: .standard(home: home))
        let finding = Finding(area: .hidden, category: place.category, title: place.title, detail: "",
                              paths: [first.path, second.path], bytes: 1, risk: .safe,
                              suggested: true, cleanup: .command(command))

        let batch = cleaner.clean([finding])
        #expect(batch.items.first?.outcome == .done)
        #expect(batch.items.first?.freedBytes == 0,
                "删掉一个硬链接名后，共享数据块仍由另一个名字持有")
        #expect(fm.fileExists(atPath: second.path))
    }

    @Test func 可用空间起始值在首次逐项落盘后仍保留() throws {
        let t = TempDir()
        let home = t.url.appendingPathComponent("home")
        let work = home.appendingPathComponent("work")
        let file = t.file("home/Downloads/record.bin", bytes: 65_536)
        var readings: [Int64?] = [120_000, 150_000]
        let log = OperationLog.standard(home: home)
        let cleaner = Cleaner(safety: SafetyGuard(home: home, workRoot: work), runner: FakeRunner(),
                              trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")), log: log,
                              availableSpace: { _ in readings.removeFirst() })
        let finding = downloadsItem(file)

        _ = cleaner.clean([finding])
        let persisted = try #require(log.load().first)
        #expect(persisted.availableBefore == 120_000)
        #expect(persisted.availableAfter == 150_000)
    }

    @Test func 先量到共享文件但删除被跳过_后续成功删除仍应计入释放大小() throws {
        let t = TempDir()
        let home = t.url.appendingPathComponent("home")
        let work = home.appendingPathComponent("work")
        let lockDir = t.dir("home/Library/Caches/remove-a/build")
        let lockFile = lockDir.appendingPathComponent(".cargo-lock")
        fm.createFile(atPath: lockFile.path, contents: Data())
        let shared = t.file("home/Library/Caches/remove-a/shared.bin", bytes: 1_048_576)
        let secondDir = t.dir("home/Library/Caches/remove-b")
        try fm.linkItem(at: shared, to: secondDir.appendingPathComponent("shared.bin"))

        let lockFD = open(lockFile.path, O_RDONLY)
        guard lockFD >= 0 else { throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno)) }
        guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
            close(lockFD)
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        defer { flock(lockFD, LOCK_UN); close(lockFD) }

        let paths = ["Library/Caches/remove-a", "Library/Caches/remove-b"]
        let place = Place("测试", "共享硬链接", paths, risk: .confirm, cleanup: .remove, detail: "测试")
        let cleaner = Cleaner(safety: SafetyGuard(home: home, workRoot: work, places: [place]),
                              runner: FakeRunner(),
                              trasher: FakeTrasher(dir: t.url.appendingPathComponent("Trash")),
                              log: .standard(home: home))
        let findings = paths.map { path in
            Finding(area: .hidden, category: place.category, title: path, detail: "",
                    paths: [home.appendingPathComponent(path).path], bytes: 1, risk: .confirm,
                    suggested: false, cleanup: .remove)
        }
        let expectedFileBytes = allocatedSize(shared)

        let batch = cleaner.clean(findings)
        #expect(batch.items[0].outcome == .skipped)
        #expect(batch.items[1].outcome == .done)
        #expect(batch.items[1].freedBytes >= expectedFileBytes,
                "首项虽已测量但没有删除；后项最后删除该硬链接时仍应报告释放的文件块")
        #expect(fm.fileExists(atPath: shared.path))
        #expect(!fm.fileExists(atPath: secondDir.appendingPathComponent("shared.bin").path))
    }
}
