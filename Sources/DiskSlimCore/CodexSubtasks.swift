import Foundation

/// Codex 子任务的过程记录（2026-12-10 常浩定，issue #31）：主会话每派一个子任务就把自己的历史整份复制一遍，
/// 一个 800 MB 的会话派了 121 个子任务，复制出 17.5 GB。主会话永远不动，子任务只在用户点了确认后用 Codex 自己的命令删。
///
/// 哪些算子任务以 Codex 的状态库为准（只读查询），不看文件内容。都满足才列：来源写着是派出来的子任务、
/// 自己没有再派下级（删了会不会连带删下级没有说明）、自己和往上每一层上级都查得到、都一个月没动过（主会话还在用时删它的子任务有没有影响，没验过）、
/// 记录文件在 `~/.codex` 的会话目录里。
public enum CodexSubtasks {
    static let codex = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
    /// 后面接一个会话编号。不直接删文件：状态库、历史库里也有记录
    public static let command = [codex, "delete", "--force"]
    /// 每次最多删这么多份：官方命令一份要三四秒
    public static let batch = 100
    static let minEach: Int64 = 5 * 1_048_576

    struct Record: Equatable {
        let id: String
        let path: String
        let bytes: Int64
    }

    /// 大的在前。状态库没有、读不了、格式变了时返回空：少列不多列
    static func eligible(home: URL, runner: CommandRunner, now: Date) -> [Record] {
        let codexHome = home.appendingPathComponent(".codex")
        let dbs = ((try? FileManager.default.contentsOfDirectory(atPath: codexHome.path)) ?? []).compactMap { name -> (Int, String)? in
            guard let m = name.wholeMatch(of: #/state_(\d+)\.sqlite/#), let n = Int(m.output.1) else { return nil }
            return (n, name)
        }
        guard let db = dbs.max(by: { $0.0 < $1.0 })?.1 else { return [] }
        let cutoff = Int(now.timeIntervalSince1970) - Finding.unusedDays * 86_400
        // 上下级有两处记录：关系表，和下级自己来源里写的上级。关系表没补全时只看它会漏，两处都查。
        // `up` 是每个子任务往上的每一层上级：有一层在库里找不到、或一个月内动过，就证明不了能删，不列
        let sql = """
        with recursive t as (select id, rollout_path, updated_at, \
        case when json_valid(source) then json_extract(source, '$.subagent.thread_spawn.parent_thread_id') end as parent from threads), \
        up(id, anc) as (select id, parent from t where parent is not null union select up.id, t.parent from up join t on t.id = up.anc where t.parent is not null) \
        select id || char(9) || rollout_path from t where parent is not null and updated_at < \(cutoff) \
        and id not in (select parent_thread_id from thread_spawn_edges) and id not in (select parent from t where parent is not null) \
        and id not in (select up.id from up left join t as m on m.id = up.anc where m.id is null or m.updated_at >= \(cutoff))
        """
        let r = runner.run(["/usr/bin/sqlite3", "-readonly", codexHome.appendingPathComponent(db).path, sql], cwd: nil)
        guard r.status == 0 else { return [] }
        return r.output.split(separator: "\n").compactMap { line -> Record? in
            let c = line.split(separator: "\t", maxSplits: 1)
            guard c.count == 2, UUID(uuidString: String(c[0])) != nil else { return nil }
            let id = String(c[0]).lowercased()
            // 状态库里记的是压缩前的名字，文件可能已经压成 .zst；压缩前的还在就只看它，旁边的旧压缩包不作数
            let plain = String(c[1])
            var st = stat()
            let path = lstat(plain, &st) == 0 ? plain : plain + ".zst"
            guard self.id(of: path, home: home) == id, lstat(path, &st) == 0, st.st_mode & S_IFMT == S_IFREG,
                  Int(st.st_mtimespec.tv_sec) < cutoff else { return nil }
            let bytes = Int64(st.st_blocks) * 512
            return bytes >= minEach ? Record(id: id, path: path, bytes: bytes) : nil
        }.sorted { ($0.bytes, $1.path) > ($1.bytes, $0.path) }
    }

    /// 会话目录里的记录文件 → 会话编号；位置或名字不对、路径里有符号链接返回 nil
    static func id(of path: String, home: URL) -> String? {
        let inside = [".codex/sessions/", ".codex/archived_sessions/"].contains { path.hasPrefix(home.appendingPathComponent($0).path + "/") || path.hasPrefix(home.path + "/" + $0) }
        guard inside, !path.split(separator: "/").contains(".."), !hasSymlink(path, under: home),
              let m = URL(fileURLWithPath: path).lastPathComponent
                .wholeMatch(of: #/rollout-.*-([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.jsonl(\.zst)?/#) else { return nil }
        return String(m.output.1)
    }

    static func scan(home: URL, runner: CommandRunner, now: Date, minBytes: Int64 = 50 * 1_048_576) -> [Finding] {
        let all = eligible(home: home, runner: runner, now: now)
        let picks = Array(all.prefix(batch))
        let bytes = picks.reduce(Int64(0)) { $0 + $1.bytes }
        if picks.isEmpty || bytes < minBytes { return [] }
        let more = all.count > picks.count ? "这次先删最大的 \(picks.count) 份，还剩 \(all.count - picks.count) 份" : "一共 \(picks.count) 份"
        return [Finding(area: .hidden, category: Category.codexSubtasks, title: "Codex 子任务记录 \(picks.count) 份",
                        detail: "派子任务时从主会话复制出来的，一个月没动过。主会话不动；\(more)，要几分钟",
                        paths: picks.map(\.path), bytes: bytes, risk: .confirm, suggested: false, cleanup: .command(command))]
    }
}
