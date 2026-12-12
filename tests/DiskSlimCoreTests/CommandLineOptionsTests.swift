import Foundation
import Testing
@testable import DiskSlimCore

/// 命令行通用选项：写错的一律报错，不悄悄当成没给、落到真实电脑上（issue #45 第 2 轮审查 P0-3）
@Suite struct CommandLineOptionsTests {
    func parse(_ a: [String]) -> CommandLineOptions? { try? CommandLineOptions.parse(a).get() }

    @Test func 正常写法() throws {
        let o = try #require(parse(["clean", "--yes", "--home", "/s/home", "--work", "/s/home/work"]))
        #expect(o.home?.path == "/s/home" && o.work?.path == "/s/home/work")
        #expect(o.rest == ["clean", "--yes"])
        let plain = try #require(parse(["scan", "--json"]))
        #expect(plain.home == nil && plain.work == nil && plain.rest == ["scan", "--json"])
        #expect(parse([])?.rest == [])
        for ok in [["scan"], ["scan", "--json"], ["clean"], ["clean", "--yes"], ["undo"], ["inventory"], ["growth"], ["memory"], ["doctor"],
                   ["--home", "/s/h", "clean", "--yes"], ["clean", "--yes", "--home", "/s/h", "--work", "/s/h/w"]] {
            #expect(parse(ok) != nil, "\(ok)")
        }
    }

    @Test func 写错的都报错() {
        for bad in [["clean", "--yes", "--home"],
                    ["clean", "--yes", "--home=/s/home"],
                    ["clean", "--yes", "--home", "--work", "/s/w"],
                    ["clean", "--home", "/a", "--home", "/b", "--yes"],
                    ["clean", "--yes", "--hom", "/s/home"],
                    ["clean", "-y"],
                    ["clean", "--yes", "--work", "/s/w"],
                    ["clean", "--yes", "--work=/s/w", "--home", "/s/home"],
                    // 第 3 轮审查 P0-3：长横线、全角横线、漏横线、带空格、多余的位置参数、不属于这个子命令的开关
                    ["clean", "--yes", "\u{2014}home", "/s/home"],
                    ["clean", "--yes", "\u{FF0D}\u{FF0D}home", "/s/home"],
                    ["clean", "--yes", "home", "/s/home"],
                    ["clean", "--yes", " --home", "/s/home"],
                    ["clean", "--yes", "--json", "/s/home"],
                    ["clean", "--json"],
                    ["clean", "--yes", "--yes"],
                    ["scan", "--yes"],
                    ["undo", "extra"]] {
            #expect(parse(bad) == nil, "\(bad)")
        }
    }
}
