import Foundation

/// 认准一个待删目录是哪一个（issue #44）。安全检查按路径看，真正删除在后面，中间隔着几次查询、量大小，可能好几秒；
/// 这期间路径里有一层被换成链接，再按路径删就删到别处了。所以检查之前先记下它和上级目录是哪一个（设备号 + 节点号）；
/// 动手时从根目录重新按句柄走一遍，对不上就不删，对得上也只按句柄挪和删。
/// 只记身份、不一直开着句柄：一项里可能有近百个目录，应用能同时打开的文件有限。
struct PinnedDir {
    let name: String
    let id: TempProfiles.Identity
    private let parentID: TempProfiles.Identity
    private let parentParts: [String]

    /// `root`：从它往下不许有链接（`SafetyGuard.linkRoot`）。它自己和上面的层在用户配置里可以是链接，这里先换成真实路径，
    /// 之后真实路径上哪一层再被换掉都认得出。不是目录、打不开、路上有链接的为 nil
    init?(_ path: String, under root: URL) {
        let base = root.standardizedFileURL.pathComponents, parts = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard parts.count > base.count, Array(parts.prefix(base.count)) == base, let real = TempProfiles.realPath(root.path) else { return nil }
        parentParts = Array(URL(fileURLWithPath: real).pathComponents.dropFirst()) + parts[base.count..<(parts.count - 1)]
        name = parts[parts.count - 1]
        let fd = TempProfiles.openChain("/", parentParts)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard let parentID = TempProfiles.identity(fd: fd), let id = TempProfiles.identity(at: fd, name) else { return nil }
        (self.parentID, self.id) = (parentID, id)
    }

    /// 从根目录重新走到上级目录：一路没有链接、还是认准的那一个，才返回句柄（调用方关）；否则为 nil
    func openParent() -> Int32? {
        let fd = TempProfiles.openChain("/", parentParts)
        guard fd >= 0 else { return nil }
        guard TempProfiles.identity(fd: fd) == parentID else { close(fd); return nil }
        return fd
    }

    /// 上级目录还在原来的位置
    func parentInPlace() -> Bool { openParent().map { close($0); return true } ?? false }

    /// 上级目录还在原来的位置，`fd`（上级的句柄）里叫这个名字的还是认准的那一个
    func inPlace(_ fd: Int32) -> Bool { parentInPlace() && TempProfiles.identity(at: fd, name) == id }
}
