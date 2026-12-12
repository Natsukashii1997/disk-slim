import Foundation

/// 命令行的通用选项。`--home`、`--work` 写错（缺目录、写成等号、重复、拼错）一律报错退出，
/// 不悄悄当成没给、落到真实电脑上（issue #45 第 2 轮审查 P0-3）
public struct CommandLineOptions: Equatable {
    public var home: URL?
    public var work: URL?
    /// 去掉 `--home`、`--work` 之后剩下的：子命令和开关
    public var rest: [String]

    public struct Failure: Error, Equatable { public let message: String }

    /// 认得的开关；别的以 `-` 开头的都当写错
    static let switches: Set<String> = ["--json", "--yes"]

    public static func parse(_ args: [String]) -> Result<CommandLineOptions, Failure> {
        var o = CommandLineOptions(home: nil, work: nil, rest: [])
        var i = 0
        while i < args.count {
            let a = args[i]
            if a == "--home" || a == "--work" {
                guard (a == "--home" ? o.home : o.work) == nil else { return .failure(Failure(message: "\(a) 给了不止一次")) }
                guard i + 1 < args.count, !args[i + 1].isEmpty, !args[i + 1].hasPrefix("-") else {
                    return .failure(Failure(message: "\(a) 后面要跟一个目录"))
                }
                let url = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
                if a == "--home" { o.home = url } else { o.work = url }
                i += 2
                continue
            }
            if a.hasPrefix("-") && !switches.contains(a) {
                let hint = a.hasPrefix("--home=") || a.hasPrefix("--work=") ? "（目录用空格隔开，不用等号）" : ""
                return .failure(Failure(message: "认不出 \(a)\(hint)"))
            }
            o.rest.append(a)
            i += 1
        }
        // 只换项目目录、不换主目录时，下载文件夹和清理命令还是真实电脑上的：不允许这样半个沙盒
        if o.work != nil && o.home == nil {
            return .failure(Failure(message: "--work 要和 --home 一起用（只给 --work 时，下载文件夹和清理命令仍然作用在真实电脑上）"))
        }
        return .success(o)
    }
}
