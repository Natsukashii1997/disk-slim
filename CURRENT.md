# 当前状态

当前阶段目标：常态维护。第 6 批已收尾：2026-11-19 常浩定 `disk-space-guard` 停用（原目标「第 6 批试用一周收尾，定下 disk-space-guard 去留，之后转常态维护」，2026-11-08 常浩确认，digital-twin#114）。

更新：2026-12-11 19:20。该重启时主动提醒（issue #34）已随 PR #35 squash 合并（`6ba2252`），19:17 已装机。装好的应用回读：首页收起时显示「重启电脑，能拿回 15.0 GB」，和硬盘上 15 个 1 GB 的交换文件一致；`--test-notify` 五条都已发送、通知权限「已允许」；重装没掉权限。同日核实两项旧的「未验」：自动清理 14:51 真实触发，清掉 9.5 GB；周报通知 18:01 真实送达，`doctor` 的「提醒送达」已转正常。没有要常浩做的事。未验：真实条件触发的重启通知（可用低于 60 GB 或开机满 3 天时会发）、「今晚提醒我」到点送达、低空间提醒。回滚：旧版在 `evidence/2026-12-11-restart-hint/DiskSlim-efeb949.app`，退出应用后拷回 /Applications。

之前：2026-12-11 10:40。「给了权限要等第二天才重盘」已修，随 PR #33 squash 合并（`efeb949`，常浩要求「把那个重盘的小毛病也修了」），10:36 已装机。真机重放：放回给权限前那份残缺记录、重启应用，8 秒内开始补盘，约一分半盘完，「没量到」94.6 → 13.7 GB，之后没有接着盘。换签名后第一次重装，完全磁盘访问和通知权限都没掉。没有要常浩做的事。未验：真实的低空间提醒和自动清理触发，要等空间真的掉下去。

之前：2026-12-11 10:09。常浩回「权限给好了」后在已装的应用上核对，两个权限都已生效：`--test-notify` 四条都已发送、最后一行「通知权限：已允许」（11-05 以来第一次）；应用重新盘点后「没量到」从 94.6 GB 降到 13.6 GB（剩下的是系统保护的位置），不再标残缺，首页不再提示废纸篓读不了。issue #31 收尾完成，没有要常浩做的事。未验：真实的低空间提醒（`doctor` 的「提醒送达」要等第一条真提醒送达才转正常）、自动清理实际触发（低于 60 GB 才会动）、重装不掉权限（下次装机时核对，10:39 已核对，见上）。

之前：2026-12-11 00:50。issue #31 已随 PR #32 squash 合并（`f2f8e63`，常浩 2026-12-11 在应用内问答框勾选「审查通过后合并并装机」；项目在名册里是冻结，合并执行器返回「名册里没有」，所以由会话锁定版本合并），00:41 已装机，固定签名已生效，自动清理已打开。唯一下一步：请常浩在系统设置里打开磁盘瘦身的「允许通知」，并在「完全磁盘访问权限」里用「−」删掉旧条目再加一次；给完后重跑 `--test-notify` 和全盘盘点，看送达记录和「没量到」降到多少。

之前：2026-11-26 22:20。按常浩「打开磁盘瘦身开机自启」「Multica 执行器直接关闭，colima delete multica」：删了 Colima 的 multica 虚拟机（连数据盘，df 实测 +10.3 GB，可用 41.6 → 51.9 GB）；磁盘瘦身已加进系统登录项（走系统事件，不是应用里的开关，应用设置页的「开机自动打开」仍显示关）；随后按「都关掉」关了 digital-twin 的 PR #173、#187 和 issue #135、#172，删了 Hermes 里暂停的 multica 夜跑定时任务。唯一下一步：请常浩重启电脑（交换文件 21.7 / 22.5 GB），重启后看磁盘瘦身有没有自己起来。

之前：2026-11-26 11:55。按常浩「清 1、2、3」（经 Agent HUD）清了三项：Chrome 旧签名克隆 142 份、Sandbox 里闲置的 Rust 构建产物、五个更新器缓存；可用空间 15.1 → 23.2 GB（df 实测净增 8.0 GB）。Chrome 克隆显示 222 GB，实际几乎没腾出空间（APFS 共用块，L-17）。唯一下一步：请常浩定「先不动」里的大项要不要清（postpane 三个 worktree 构建产物 29.4 GB 等 PR 合并、Colima 虚拟机 9.9 GB、Cowork 虚拟机 11.7 GB），以及重启电脑腾出交换文件（VM 卷 22.6 GB）；通知权限仍是「已拒绝」（上一轮遗留）。

之前：2026-11-25 18:16。常浩回「完成」后核对第四批装机后的权限：完全磁盘访问已生效（`open -n` 起，首页不再提示废纸篓读不了）；通知仍是「已拒绝」。可用空间 11.8 GB，「先不动」里 postpane 三个在编译、PR 未合并的 worktree 构建产物共 28.8 GB。唯一下一步：请常浩在「系统设置 › 通知」里再看一次磁盘瘦身（或 DiskSlim）的「允许通知」。

之前：2026-11-22 23:56。第四批（issue #26）已随 PR #28 squash 合并（`953ddbd`，常浩经 Agent HUD 回「Merge」），23:53 已装机（常浩经 Agent HUD 回「装机」；已装版本提交 `0b6b084`）：已定内容登记表 `docs/DECIDED.md`；启动时并上登录 shell 的 PATH；通知被拒时首页提示；`diskslim doctor` 自检；打包写入提交号。同日按常浩「做 1 和 4，清」清掉默认勾选 5 项（报 36.2 GB，`df` 只多了 13.3 GB，原因一部分是量大小没按硬链接去重，另开 issue #27）。唯一下一步：签名又换了，请常浩重给完全磁盘访问；通知仍是「已拒绝」，要常浩在系统设置里打开；AGENTS.md「范围外不顺手修」那条的改动确认待单独发。

之前：2026-11-22 14:25。常浩回「权限开好了」后核对：完全磁盘访问已生效（按应用平时的启动方式 `open -n` 起，首页不再提示废纸篓读不了）；通知仍是「已拒绝」（`--test-notify` 三次都是），系统设置里的通知开关还没开成。唯一下一步：请常浩在「系统设置 › 通知」里找到「磁盘瘦身」，把「允许通知」打开，再回一句，我重跑自测。

之前：2026-11-21 12:17。第三批整改（issue #22）两个 PR 已合并（#23 `c5d1d2b`、#24 `ee67fb0`），12:17 已装机（常浩在拍板清单里回「A 组都按推荐」，即「只装机」，经数字分身会话转达；本会话再问时常浩经 Agent HUD 回「装机」）。两个第三批 worktree 已于 16:00 删掉（常浩经 Agent HUD 回「删掉」）。唯一下一步：请常浩在系统设置里重给完全磁盘访问（签名又换了，首页已提示废纸篓读不了）、打开通知（第一、二批遗留）；可用空间 12:17 已降到 24.6 GB（低于 30 GB 告急线）。

之前：2026-11-21 上午。第三批整改（issue #22）：PR-A（五份记录文件统一读写、操作记录逐项落盘）已随 PR #23 squash 合并（`c5d1d2b`，常浩经 Agent HUD 回「两个都合」）；PR-B（结构拆分、不改行为）已随 PR #24 squash 合并（`ee67fb0`），issue #22 已关闭。都未装机。唯一下一步：常浩定要不要装机第三批；另请常浩在系统设置里重给完全磁盘访问、打开通知（第一、二批遗留）。

之前：2026-11-21。第二批整改（结构简化，issue #20）已随 PR #21 squash 合并（`b1100f7`，常浩经 Agent HUD 回「合并」），2026-11-21 09:27 已装机（常浩经 Agent HUD 回「确认装机」）：文件拆分、阈值和重复代码去重、显示文字不再当判断条件（`Category`、`Finding.kind`）、测试按被测对象重组。唯一下一步：请常浩在「系统设置 › 通知 › 磁盘瘦身」里打开通知（第一批遗留），并在「完全磁盘访问权限」里先用「−」删掉磁盘瘦身再重新加（本机签名换了，首页已提示废纸篓读不了）；打开后重跑 `--test-notify`，最后一行要是「已允许」。

之前：2026-11-20。整体评估后的第一批整改（issue #18）已随 PR #19 squash 合回 main（`e35d96a`），2026-11-20 23:17 已装机：找不到清理命令的项不再默认勾选、清理命令加「正在装依赖就不清」、构建产物执行前复核补查 Rust 构建目录、文档收口。同一天查实：已装版本的通知权限是「已拒绝」，11-05 以来一条提醒都没发出去；06:03 重启后应用没起来，19:34 已手动启动。钩子的三个 PR（#14、#15、#16）都已合并，`core.hooksPath` 已装回 `scripts/hooks`；#16（commit-msg 钩子换 project-starter 0.5.0，`ccff96c`）当时没写交接节，以 PR 描述为准。Puppeteer 经改动确认后也照 Playwright 改成了需确认。唯一下一步：请常浩在「系统设置 › 通知 › 磁盘瘦身」里打开通知，打开后重跑 `--test-notify`，最后一行要是「已允许」；本机签名变了，下载访问和完全磁盘访问多半也要重给。

之前：2026-11-19。`disk-space-guard` 定为停用（任务保持关闭、不删）。菜单栏图标已去掉，入口只留驿窗侧栏挂件，已随 PR #12 squash 合回 main（`8deed49`）、已装机。之前：2026-11-18。第 0–11 批、缩小键、面板尺寸固定和按钮手感都已合回 main（PR #1、#5、#6、#7、#8）。第 11 批「内存」：「磁盘 | 内存」切换、内存页（定稿一二结合）、一键退出、要你说一句（Claude 会话 / 浏览器 / 重启）、强制退出页，已装机。11-18 19:12 交接会话补做了真屏验收：内存页、强制退出页「退出」和「强制退出」点两下都通过；验收中发现面板切到内存页会长出屏幕底边，已修（`FloatingBall.swift`）并重装复验。常浩看过截图说「开 PR」，开了 PR #7，常浩说「合并」后已 squash 合回 main（`e862639`，2026-11-18 20:00）。20:00 后在新分支 `claude/panel-fixed-size` 做了「面板尺寸固定 + 磁盘顶卡谁占着」和「顶栏按钮点击手感」，已随 PR #8 squash 合回 main（`af6f2a2`，2026-11-18 20:58；PR #7 合并后才做，所以单开了 #8）。（当时的唯一下一步「`disk-space-guard` 要不要停」已在 2026-11-19 定为停用，见下面对应一节。）

## 该重启时主动提醒，写明能拿回多少（2026-12-11，Claude，常浩要求「告诉我重启能释放多少，我来操作」「没有就做」；issue #34，PR #35 已合并 `6ba2252`，19:17 已装机）

- 时间：开工 `2026-12-11 15:33`。★ 来由：重启提示原来藏在内存页，要连开 3 天才出、要先点「今晚提醒我」才发通知；磁盘首页那条排在最后，按钮是对不上的「还要用，留着」。
- 改了哪些文件：新增 `RestartAdvice.swift`（该不该重启、能拿回多少，首页、内存页、通知都从这里取）；`Alerts.swift`（多一种提醒和开关）、`MemoryPlan.swift`、`MemoryRules.swift`、`System.swift`（北京时间几点）；应用 `Store+Memory.swift`、`Store.swift`、`Views.swift`（首页「要你说一句」第一条、提醒设置多一个开关）、`MemoryViews.swift`、`Notifier.swift`（示例多一条）、`Snapshot.swift`；命令行 `memory`；PRD、GLOSSARY、AGENTS 同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 478 tests in 62 suites passed`（原 466，新增 12 条；`MemoryTests` 改了 2 处：示例状态的交换文件总大小跟着参数走，重启那条断言换成新类型，天数和字节数的期望值没变）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。故意改坏六处（按用掉的算、重启过照催、半夜也发、空间提醒后再催、空间提醒一律压掉重启、约了今晚自动那条不让开），测试都变红。
- 审查：ChatGPT 第 1 轮返修（受审 `f6d5b55`）：P1 两条（空间提醒没提重启也把重启提醒压掉；「今晚提醒我」先划掉约定再发，没发出去就丢了）、P2 一条（到点时自动和约好的两条可能一起弹），都已修。第 2 轮通过（受审 `769a828`，未决 P0、P1 都是 0），新提 P2 一条（等系统回话时可能重复弹、冲掉新约定），已补改，未复审。两轮回信驿窗都没自动收回，由会话打开 ChatGPT 对话读到。
- 顺带修好的：内存页的「能拿回」原来按用掉的算（当天 11.4 GB），实际占着硬盘的是 13 个 1 GB 的交换文件，共 13.0 GB；「今晚提醒我」到点不看是否已经重启过，重启完仍会催。
- 没测到的：真实条件触发的重启通知，要等开机满 3 天，或可用低于 60 GB 且开机满 1 天。
- 截图：`evidence/2026-12-11-restart-hint/before/`、`after/`。
- 与授权不一致之处、遗留问题、范围外发现：无。
- 本轮新坑：无。★

## 给了权限当场补盘，不等第二天（2026-12-11，Claude，常浩要求「把那个重盘的小毛病也修了」；PR #33 已合并 `efeb949`，10:36 已装机）

- 时间：开工 `2026-12-11 10:13`。★ 来由：issue #31 装机后核对权限时发现，当天已有一份残缺盘点时，给了完全磁盘访问权限也要到第二天才重盘。
- 改了哪些文件：`Inventory.swift`（记录里多一个 `attemptedLimited`：最近一次盘的时候有没有权限；`InventoryRecord.isStale` 在有权限时不认没权限那次；权限改成量之前问；判断收成一个 `canReadAll`）、`Store.swift`、`main.swift` 换成新入口；PRD、GLOSSARY 同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 466 tests in 61 suites passed`（原 461，新增 5 条，原有测试没改；修之前其中三条红）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。
- 顺带修好的同类：权限掉过又给回来时，手上完整的一份是前一天的，也要等第二天；命令行没权限盘一次，不会让应用把当天盘好的再盘一遍。
- 没测到的：`canReadAll` 依赖系统隐私权限，单元测试造不出「被系统拦住」；装机后用给权限前那份残缺记录在真机上重放，通过（见顶部）。
- 审查：ChatGPT 第 1 轮通过（受审 `27432a9`，未决 P0/P1 都是 0）。P2 两条：旧格式记录分不清最近一次有没有权限，已补改（`ff81797`，未复审）；补盘失败后重启会再试一次，没改，改之前就是这样，重启后重试合理。
- 回滚：旧版整份在 `evidence/2026-12-11-install/DiskSlim-f2f8e63.app`，退出应用后拷回 /Applications。
- 与授权不一致之处、遗留问题、范围外发现：无。
- 本轮新坑：无。★

## 做到一次专业清理的效果：扫全、判准、叫得住人（issue #31）（2026-12-10，Claude，常浩要求「希望通过磁盘瘦身实现在这个会话里的同样效果」；PR #32 已合并 `f2f8e63`，2026-12-11 00:41 已装机）

- 时间：开工 `2026-12-10 17:48`。★ 来由：当天磁盘只剩 2.5 GB，会话手工清到 102 GB；同一时刻 `diskslim scan` 默认勾选只有 51 MB。
- 改了哪些文件：新增 `BuildScanner.swift`（项目主目录、worktree 的 `.build/`、Sandbox 里的编译产物）、`LeftoverScanner.swift`（证据目录里的旧安装包、说好要删的归档）、`Inventory.swift`（全盘盘点）；`KnownPlaces.swift`（应用缓存、旧日志、应用开着就不清）、`System.swift`（`OpenFiles`、只算旧文件的大小）、`SafetyGuard.swift`、`Scan.swift`、`Alerts.swift`（提醒里写明能清多少、内存借走多少，10 GB 以下再催）、`Doctor.swift`（签名、盘点、提醒没送到算有问题）、`Kind.swift`、`Model.swift`、`Usage.swift`；命令行加 `inventory`；应用后台每天盘点、涨幅页列「其他」里是谁、顶卡按放在哪分类；`scripts/bundle.sh` 改用固定证书签名；PRD、GLOSSARY、LESSONS（L-18）、AGENTS 同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 461 tests in 61 suites passed`（原 365，原有断言没改；测试支架改了两处：`healthyRunner` 的假进程表和 worktree 列表不再是空的；`FakeRunner` 没配回复时 `ps`、`lsof` 给出「查到了、没人在用」，原来一律失败；其中 22 条是独立审查留下和返修补的）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。`Replay20261210Tests` 把当天现场摆了一遍：手工清掉的每一类都要报得出来。
- 验证：只读，不删任何真实文件。真机 `diskslim inventory` 76 秒、之后 `diskslim scan` 3.3 秒。数据卷已用 331 GB 全部有着落，其中 94 GB 写明「没有完全磁盘访问权限，没量到」（命令行没权限；应用有权限，装机后由它量，未验）。
- 独立审查（L-06，另一个 agent 只读审查加对抗用例 19 条，16 条红）：P0 一条（查「谁在用」的命令超时被当成没人用，照删，L-19）、P1 五条（没权限时盘点停不下来；刚清掉的又列成清单外；废纸篓和清单里的报成清单外涨了；升级当天误报一天涨了；重新拷贝的旧包把新版挤进待清）、P2 七条、P3 六条，全部修完转绿。第二轮（0455d08，专审「直接删」，22 条用例 15 条红）：P0 一条（`lsof` 空输出时 worktree 的 `target/` 仍会删）、P1 五条、P2 九条，也都修完转绿；没改的：`CODEX_HOME` 固定（应用环境里没有这个变量，对不上时命令只会失败）、排除置顶或起过名的子任务（本机 0 个）。子任务现在连主会话近一个月在用的也不列，删子任务对主会话能否续上没验。
- 送审第 1 轮（702fb0f，返修）：P1 三条（上级不在库里也列；逐份删前没查有没有人打开着；`lsof` 退出码 1 的残缺输出当完整）、P2 六条，都已修，用例在 `ReviewRound1Tests` 和 `CodexSubtasksTests`。第 2 轮（fddc04f，返修）：P1 一条（旧安装包、归档整批只查一次有没有人打开着），改成和子任务一样逐份查，应用缓存同一处理。
- 截图：离屏截图核对过首页、替你挑好的、先不动三页，布局没变。
- 发布与回读：第 3 轮送审通过（a10c22b，未决 P0/P1 都是 0）后合并装机。`diskslim doctor` 回读：版本 `f2f8e63`、固定签名、应用在跑；`alerts.json` 的 `autoClean` 重启后回读为 true。通知和有完全磁盘访问权限时的盘点，2026-12-11 10:15 给权限后已核对通过（见顶部）。回滚：旧版整份在 `evidence/2026-12-11-install/DiskSlim-a1c241a1.app`，退出应用后拷回 /Applications；提醒设置的旧文件在同一目录。
- 与授权不一致之处、遗留问题、范围外发现：① 常浩 2026-12-10 回「都按推荐」定了三项，已登记 DECIDED：旧安装包和归档在确认页点了后直接删；Codex 子任务记录（`CodexSubtasks.swift`）确认后用官方命令删；打开自动清理。② 本仓库没有 CI，项目在名册里是冻结，合并执行器不管，由常浩这次的回话授权合并。③ 顺手修：同时跑很多外部命令会互相卡到超时（L-20）。④ 已知小问题，同日已修（见上一节）：当天已有一份残缺盘点时，给了权限也要到第二天才重盘（`InventoryRules.isStale` 不看 `limited`）；这次是把旧记录移到 `evidence/2026-12-11-install/inventory-给权限前.json` 后重启应用触发的。
- 本轮新坑：L-18、L-19、L-20。★

## 量大小跨路径、跨条目也按硬链接去重，清理前后记可用空间（issue #27 收尾）（2026-12-01，Codex 写代码、Claude 派单审查，协调会话派单「修 #27」；PR #30 已 squash 合并 `a1c241a`（常浩经驿窗回「合并」），18:15 已装机）

- 时间：开工 `2026-12-01 14:30`。★ 来由：#29 只在同一次测量内去重；一个条目多个路径、一批清理里多个条目共享硬链接时仍会重复计，「已释放」「移到废纸篓」合计偏大；issue 第 2 项要求下次真实清理留下前后对照数。
- 改了哪些文件：`Sources/DiskSlimCore/System.swift`（新增 `SizeMeter` 量具和多路径 `allocatedSize(_ urls:)`；根路径是普通文件时也进去重表；非目录项一律先查表、nlink>1 才写入，先量后删时剩下那个名字 nlink 变 1 也不重复计）；`KnownPlaces.swift`（多路径条目合起来去重，注入改成 `([URL]) -> Int64`）；`Cleaner.swift`（一次清理共用一把量具量移到废纸篓和直接删除的大小；清理命令前后各用新量具；`Batch` 新增可选 `availableBefore` / `availableAfter`，清第一项前、全部清完后各读一次 home 所在卷的可用空间）；`Sources/DiskSlimCLI/main.swift`（`clean --yes` 结果后多打一行「可用空间：清理前 X → 清理后 Y（多了 Z）」）；测试 `SystemTests`、`KnownPlacesTests`、`CleanerTests` 共新增 9 条，`HardlinkDedupeAdversarialTests` 6 条（独立审查的对抗用例）；本文件。返修（独立审查 P1、P2）：`SizeMeter` 拆成「量」和「确认」两步，清理时只有这一路径真的移到废纸篓 / 删掉之后才记进去重表（原先拿不到 cargo 锁跳过时已记表，同批后面另一个硬链接名字真删了会少报）；直接删除改成拿到锁之后再量；`availableBefore` 改在补删旧暂存之前读。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 365 tests in 52 suites passed after 3.251 seconds.`（原 350；返修前 357，对抗用例里 P1 那条在返修前失败、返修后通过）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」；`swift build -c release` 原样 `Build complete! (144.51秒)`。★ Codex 沙箱里编译不了 Swift（SwiftPM 缓存不可写），测试都由 Claude 在本机跑。
- 验证：只读，不删任何文件。真实目录 `postpane/.claude/worktrees/peaceful-jones-7b7040/target`：`diskslim scan --json` 量出 6,287,892 KB = `du -sk` 6,287,892 KB（不去重 `du -skl` 8,216,456 KB；其后该目录 16:56 被编译改写，复测两边都是 6,278,704 KB）；多路径版本量 `postpane/target` + 上述目录合计 29,322,236 KB = `du -sk a b` 合计 29,322,236 KB（临时探针测试跑完已删，未进提交）。返修后复测 `postpane/target` 23,043,532 KB = `du -sk` 23,043,532 KB（不去重 `du -skl` 28,189,128 KB）；`peaceful-jones-7b7040` 已被别处删掉，没能复测多路径。这两个真实目录之间当前没有共享硬链接，跨路径去重靠合成目录的测试锁住。
- 截图：无界面改动，无。
- 发布与回读：2026-12-01 18:11 合并（`gh pr merge --squash --match-head-commit ee04db7`，执行器返回 3「不在覆盖范围」，按例外由常浩回「合并」），issue #27 自动关闭；主目录已 `pull --ff-only` 到 `a1c241a`；`scripts/install.sh` 装机，`diskslim doctor` 回读：已装版本提交 `a1c241a`、应用在跑、状态文件 18:16 更新。本机签名又换了，常浩重给了完全磁盘访问（经驿窗回「已重给」）；19:06 用 `open -n` 起已装应用离屏截图回读，首页没有「废纸篓读不了」提示，下载文件夹里 165 个久未打开的文件读得到（证据 `evidence/permissions-2026-12-01/snapshot-open/1-首页.png`）。回滚：主目录检出上一版 `2dc4590` 后重跑 `scripts/install.sh`。
- 与授权不一致之处、遗留问题、范围外发现：① 扫描结果的「能拿回」合计、每日记录按位置合计、提醒和周报卡片的合计，仍是各条目大小直接相加；各条目单独显示的大小要保持独立，跨条目共享硬链接在本机暂未见实例，本次不改。② issue 第 2 项「查清剩下约 15 GB 差距」要等下一次真实清理：这次起 `clean --yes` 会打印、操作记录会留下清理前后的可用空间，到时对照「已释放」即可（APFS 克隆共用块见 L-17）。③ Codex 派活四次：第 1 次 14:33–14:45 被协调会话因本机过载终止、零改动；第 2 次 16:51–17:01 写代码；第 3 次 17:49–17:56 全新会话独立审查（不通过：P1、P2，附 6 条对抗用例）；第 4 次 17:59–18:05 原会话返修。返修后未再送审（常浩今晚「先不送审查、不合并」，经协调会话转达），合并明天统一做。
- 本轮新坑：无。★

## 量大小按 (设备, inode) 去重硬链接（issue #27 第 1 项）（2026-11-28，Antigravity，用户本轮授权只做第 1 项；已推送开 PR #29、未合并、未发布）

- 时间：开工 `2026-11-28 00:22`。★ 来由：issue #27 第 1 项，`measure` 原先逐文件累加 `totalFileAllocatedSize`，未对硬链接去重，导致 cargo `target/` 等含硬链接目录虚高。
- 改了哪些文件：`Sources/DiskSlimCore/System.swift`（新增 `FileID(dev:ino:)`，`measure` 改用 `lstat` + `fts_open(FTS_PHYSICAL | FTS_NOCHDIR)` 按 `st_blocks * 512` 统计，仅对 `st_nlink > 1` 的非目录项按 `(st_dev, st_ino)` 去重，保持单文件、`onError`、不跟随符号链接等行为不变）；`tests/DiskSlimCoreTests/SystemTests.swift`（新增 `MeasureSizeTests` 7 条测试，覆盖同目录/子目录硬链接、多组硬链接混普通文件、目录外硬链接、单文件/空目录/不存在路径、符号链接与悬空链接、不可读目录 `onError`、`FileID` 跨设备区分）；本文件。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 350 tests in 51 suites passed after 0.770 seconds.`（原 343 项，新增 7 项）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」；`swift build -c release` 原样 `Build complete! (44.42秒)`。★
- 验证：用 `.build/release/diskslim scan --json` 对照 `du -sk` 与 `du -skl`（未去重）：① 沙盒含硬链接目录（60 MB×3 份硬链接 + 10 MB 普通文件）：diskslim `73,400,320` B、`du -sk` `73,400,320` B（差 `0` B；未去重 `du -skl` `199,229,440` B）。② 本机真实目录只读扫描（12.62 s）：`postpane` 5 个静置 worktree `target/`（`133-shared-hooks` 4,377,528 KB、`542-close-tabs` 8,540,092 KB、`558-agy-hub` 11,646,144 KB、`559-handoff-one-tag` 10,375,096 KB、`peaceful-murdock-ad7fd0` 8,762,464 KB）及 `pnpm` 存储（500,640 KB）与 `du -sk` 全部差 `0 KB`（5 个 `target/` 未去重合计多算约 17.6 GB）；另 1 个 `reply-one-per-session/target` 正在编译中，前后 `du -sk` 从 5,414,008 KB 涨到 5,476,792 KB，diskslim 落在中间 5,469,132 KB。
- 截图：无界面改动，无。
- 发布与回读：未发布、未装机。分支已推为 `agent/27-hardlink-dedupe`，开了 PR #29（Claude 会话评审：测试复核通过、自建目录与真实 `postpane/target` 均与 `du -sk` 一致）；disk-slim 不在合并执行器覆盖范围、没有 CI，等常浩说「合并」。
- 与授权不一致之处、遗留问题、范围外发现：① issue #27 其余两项（记录删前后三个数、PR 里单列会变的数字）按要求未做。② APFS 克隆（`clonefile`）有不同 inode，与 `du` 一样无法按 `(dev, ino)` 去重（见 L-17）。③ 按 `AGENTS.md` 规定，合并前还应由独立 agent 做只读审查和对抗测试（L-06），本轮未发起。
- 本轮新坑：无。★

## 删 Colima multica 虚拟机、打开开机自启（2026-11-26，Claude，常浩原话「打开磁盘瘦身开机自启。然后Multica 执行器直接官迷。colima delete multica」；无代码改动、未发布）

- 时间：开工 `2026-11-26 22:10`。★ 来由：上一轮建议重启前先不清 Colima，常浩改定直接关掉 Multica 执行器。
- 改了哪些文件：只改本文件。
- 测试：未跑新测试（无代码改动）。★
- 验证：① Colima：删前核对 `colima list` 只有 `multica`（Stopped，4 GB 内存、20 GB 盘），Hermes 里的「multica 夜跑主控」定时任务从 11-09 起就是暂停的，`cn.digital-twin.egress` 是 agent-autoloop 工人的出网代理、和 Multica 无关；配置留底 `evidence/cleanup-2026-11-26/colima-multica.yaml.bak`。`colima delete multica --force --data`（加 `--data` 才会删数据盘），df 41.61 → 51.93 GB（+10.3 GB，`df-before-colima.txt`、`df-after-colima.txt`）；`~/.colima` 剩 36 KB；顺手删了指向已不存在 socket 的 docker 上下文 `colima-multica`。② 开机自启：想用应用里提醒设置页的开关（`SMAppService.mainApp.register()`），带位置参数的 `diskslim://panel/toggle` 发了三次，面板窗口都没上屏，后台控制也抓不到，换成 `System Events make login item`；回读登录项列表里有 `DiskSlim`（`/Applications/DiskSlim.app`）。结论：部分。登录项已加上；重启后真的自己起来要等常浩重启才能看。
- 截图：无界面改动。
- 发布与回读：未发布。
- 与授权不一致之处、遗留问题、范围外发现：① 自启走的是系统的旧式登录项，不是应用自己的开关，所以提醒设置页「开机自动打开」仍显示关；以后在应用里再打开，会多一个同样的登录项（两个都只会拉起同一个应用）。默认值没改，`docs/DECIDED.md`「开机自启保持默认关」不受影响。② Multica 其余部分：常浩接着回「都关掉」后，digital-twin 的 PR #173、#187 已关闭（留了说明评论，分支保留），issue #135、#172 按「不做了」关闭；Hermes 里暂停的「multica 夜跑主控」定时任务（`6fafbfe09d8d`）已删除，删前查过没有未处理的失败记录（G-14），`jobs.json` 留底在 `evidence/cleanup-2026-11-26/hermes-jobs.json.bak`；都已回读。和 Multica 夜跑有关、还开着的 issue #92、#134 不在这次范围里，没动；digital-twin 的 CURRENT.md 里写 #173「先挂起」的那几行已经过期，没改（别的项目）。③ 这一轮删 Colima 前可用空间已经从 23.2 涨到 41.6 GB，不是本会话删的，没查。④ 带位置参数的面板链接发了没打开面板，没查原因（驿窗挂件点击时能不能打开没验）。
- 本轮新坑：无。★

## 本机空间盘点与清理（2026-11-26，Claude，常浩经 Agent HUD 回「清 1、2、3」；无代码改动、未发布）

- 时间：开工 `2026-11-26 11:47`。★ 来由：常浩说「电脑的储存空间不够，请帮我盘点清理」；11-25 先做只读盘点（`diskslim scan` 默认勾选 0 项，另用 `du` 查到本应用不扫的地方），列出 3 项建议和 6 项先不动的，常浩选了 1、2、3。
- 改了哪些文件：本文件；`docs/LESSONS.md`（新增 L-17）。
- 测试：未跑 Swift 测试（无代码改动）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。★
- 验证：真实磁盘，`df -k /System/Volumes/Data` 逐项前后对比。① Chrome 签名克隆（`/var/folders/19/…/X/com.google.Chrome.code_sign_clone`）：共 153 份，11-24 之前的 143 份里，正在运行的 Chrome（11-20 06:04 启动）用着 11-23 的 `tHOaca`（用 `lsof -p` 查到），所以留下它，删了 142 份；删完可用空间 15.12 → 13.82 GB，没有腾出空间（共用块，L-17）。② `~/Sandbox/2026-11-22-postpane-508-red/target`：11-23 起没有改动、`lsof +D` 显示没有程序在用；删完 13.82 → 19.88 GB（+6.1 GB，显示的是 21 GB）。③ `~/Library/Caches` 下 `@guanjia-openclawelectron-updater`、`@deepseek-aidsh-desktop-updater`、`orca-updater`、`@opencode-aidesktop-updater`、`electron`（显示共 3.1 GB），删前对应应用都没在跑；删完 19.88 → 23.17 GB（+3.3 GB）。合计 15.12 → 23.17 GB。三项都是直接删除，不能撤销（临时目录和可再生产物，放进废纸篓腾不出空间）。
- 截图：无界面改动。
- 发布与回读：未发布。
- 与授权不一致之处、遗留问题、范围外发现：① 盘点时报给常浩的 Chrome「估计 1～100 GB」、Sandbox「约 21 GB」都偏高，实测分别约 0 和 6.1 GB。② 那三个应用待装的更新包已删除，下次检查更新时会重新下载。③ 先不动、等常浩定的：postpane 三个 worktree 构建产物 29.4 GB（PR 未合并）、Colima 虚拟机 9.9 GB、Cowork 虚拟机 11.7 GB、Codex 备份 4.2 GB、`~/Archive/repos` 11 GB、`~/Documents/Codex` 按日期命名的文件夹约 10 GB、npx 1.2 GB；系统交换文件（VM 卷 22.6 GB）重启后能腾出。④ 11-23 一天 Chrome 留下 131 份签名克隆，多半有自动化反复启动 Chrome 又强行结束；虽然不占实际空间，但没查是谁。
- 本轮新坑：L-17。★

## 核对第四批装机后的权限（2026-11-25，Claude，常浩回「完成」；无代码改动、未发布）

- 时间：开工 `2026-11-25 18:14`。★ 来由：第四批装机后签名换了，请常浩重给完全磁盘访问、打开通知。
- 改了哪些文件：只改本文件。
- 测试：未跑新测试（无代码改动）。★
- 验证：真实已装应用（提交 `0b6b084`，进程 18:14:07 重新启动过）。① 通知：`open -n … --args --test-notify` 最后一行「通知权限：已拒绝」（`evidence/permissions-2026-11-25/test-notify.txt`）。结论：不通过。② 完全磁盘访问：`open -n … --args --snapshot` 首页不再提示废纸篓读不了，「要你说一句」能列出下载文件夹里很久没打开的文件。结论：通过（真实应用、离屏渲染；常驻那份的面板没在真屏看）。
- 截图：`evidence/permissions-2026-11-25/snapshot-open/1-首页.png`、`6-先不动的.png`。无界面改动。
- 发布与回读：未发布。
- 与授权不一致之处、遗留问题、范围外发现：① 通知开关还是没开成，常浩说「完成」可能只做了完全磁盘访问。② 可用空间 11.8 GB（这周 −30.9 GB）；「先不动」56.7 GB，其中 postpane `codex-434-433` 14.6 GB、`motion-polish` 9.1 GB、`524-find-tell` 5.1 GB 都是 PR 未合并、2 小时内编译过，Colima 虚拟机 9.9 GB 11-15 后没用过，Cowork 虚拟机 11.7 GB；都没动。③ 本会话的第四批 worktree `.claude/worktrees/26-batch4` 已合并、还没删，里面 3 个文件这期间被改过（不是本会话改的），没看。
- 本轮新坑：无。★

## 第四批：已定内容登记表 + 登录 shell PATH、首页通知提示、doctor 自检、打包写提交号（2026-11-22，Claude，常浩经 Agent HUD 回「做 1 和 4，清」；已随 PR #28 squash 合并（`953ddbd`）、已装机（2026-11-22 23:53）、未发布）

- 时间：开工 `2026-11-22 21:47`。★ 来由：「牛马之家」会话转来常浩「全部按推荐去做」，本会话把待办和推荐逐项列给他本人后，他经 Agent HUD 回「做 1 和 4，清」（issue #26）。
- 改了哪些文件：`docs/DECIDED.md`（新建，登记雾光首页、只留浅色、面板尺寸固定、入口只留挂件四项，和「开机自启默认关、④～⑧ 先不做」）；`Sources/DiskSlimCore/System.swift`（`LoginShell`：`<SHELL> -l -c` 取 PATH、取成功一直用、失败隔 10 分钟再试；`mergedPath`；`ProcessRunner` 并上登录 shell 的 PATH，可传 `basePath`；抽出 `execute`；`BeijingTime.date(dayKey:)`）、`KnownPlaces.swift`（注释）、`Alerts.swift`（`AlertState.deliveredAt`：系统真收下提醒才记；`AlertSettings.wantsNotifications`）、新文件 `Doctor.swift`（`diskslim doctor`、`AppBuild`）；`Sources/DiskSlimCLI/main.swift`（`doctor` 子命令）；`Sources/DiskSlimApp/Views.swift`（首页通知提示、提醒设置页底部版本行、两处应用名统一）、`Store.swift`（打开面板重查通知权限、`openNotificationSettings`、送达时记 `deliveredAt`）、`Snapshot.swift`（新增截图 20）；`scripts/bundle.sh`（写 `DiskSlimCommit`、`DiskSlimBuiltAt`）；测试 `LoginShellTests.swift`（7 项）、`DoctorTests.swift`（7 项）；`AGENTS.md`、`GLOSSARY.md`、`docs/PRD.md`、`docs/LESSONS.md`（L-16）同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 343 tests in 50 suites passed`（main 上 329 项，新增 14 项）；`node --test tests/*.test.mjs` 原样 `ℹ pass 11` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。★ 验红：`ProcessRunner` 不并登录 shell 的 PATH 时「跑命令时真的用上登录shell的PATH」变红（`evidence/batch4-2026-11-22/red-loginpath.txt`），还原后哈希一致。
- 验证：① 模拟应用的短 PATH（`env -i … PATH=/usr/bin:/bin`）真实只读扫描：main 版 pnpm 写「没找到 pnpm 命令，这里清不了」，本分支找得到（`scan-appenv-before.txt`、`scan-appenv-after.txt`）。③ 真跑 `diskslim doctor`，数据目录前后不变（`doctor.txt`、`doctor-2.txt`）。⑨ 打包脚本写提交号那几行对 Info.plist 副本跑过（`plist-test/`），完整打包没跑。② 离屏截图 `snapshot/20-首页-示例-通知被拒.png`、`13-提醒设置.png`（替身：示例状态 + 离屏渲染；没在真屏面板看、没点系统设置链接）。
- 独立审查（L-06）：只读审查员报必须修 2、建议修 4，全部已改：① doctor「提醒送达」原来看 `sent`，首次运行预填、周报没卡片都会写它，故障时会误报 ✓ → 改成只认新加的 `deliveredAt`；② doctor 查清理命令用的是终端 PATH，抓不到「应用里找不到」→ 改成按应用的短 PATH + 登录 shell 查；③ 登录 shell 取失败后整个运行期间都按失败 → 只缓存成功、失败隔 10 分钟重试，超时 5 → 10 秒，测试超时放宽；④ 漏列的行为变化（见下）；⑤ 三个提醒都关时首页不再提示，两处应用名统一；⑥ `bundle.sh` 不在 git 仓库时提交号写「未知」。另补一条测试守「命令真的用上登录 shell 的 PATH」。证据 `evidence/batch4-review-2026-11-22/`。
- 截图：`evidence/batch4-2026-11-22/snapshot/`。界面改动：首页顶部多一条提示（只在通知被拒且有提醒开着时）、提醒设置页底部多一行版本。只做了电脑版。
- 发布与回读：未发布。装机（2026-11-22 23:53，常浩经 Agent HUD 回「装机」）：`scripts/install.sh` 退出码 0（release 编译 978 秒），输出「已打包：dist/DiskSlim.app（提交 0b6b084）」；Info.plist 写着 `DiskSlimCommit = 0b6b084`、`DiskSlimBuiltAt = 2026-11-22T15:53:04Z`；新进程 23:53:05 启动；`status.json` 23:53:06 更新；`diskslim doctor` 第一行「✓ 已装版本：0.1.0（提交 0b6b084），11 月 22 日 23:53 打包」。用 `open -n` 离屏渲染，提醒设置页底部「版本 0.1.0 · 提交 0b6b084」，首页又提示废纸篓读不了（签名换了，要重给完全磁盘访问）。证据 `evidence/batch4-install-2026-11-22/`。真屏面板没看。
- 与授权不一致之处、遗留问题、范围外发现：⓪ 改变已有行为的（都在常浩点头的四项里，PR 里单列）：从访达、挂件启动时 uv、pnpm 缓存从「不能清」变成能清、默认勾选（打开自动清理时会被自动清）；应用里跑的 npm 从 `/opt/homebrew/bin/npm`（node 22）换成 `/usr/local/bin/npm`（node 24），缓存目录都是 `~/.npm`；pnpm 由 `/usr/local/bin/node` 运行；`alerts.json` 多一个 `deliveredAt` 字段；提醒设置页的「通知 › DiskSlim」改成「通知 › 磁盘瘦身（有的系统显示 DiskSlim）」。① 系统设置里通知列表显示的是「磁盘瘦身」还是「DiskSlim」没在真机核实。② 清理报「已释放 36.2 GB」但 `df` 只多 13.3 GB：量大小不按硬链接去重（postpane/target 多算约 25%），其余约 15 GB 没查清，另开 issue #27。③ 可用空间清理后 31.1 GB，23:21 又降到 20.2 GB；本批两处编译产物合计约 1.1 GB，其余不是本会话占的，没查。④ AGENTS.md 第 19 行「范围外不顺手修」与全局第 3 节冲突，属已定规则，改动确认待单独发。
- 本轮新坑：无。★

## 核对常浩重给的权限（2026-11-22，Claude，常浩回「权限开好了」；无代码改动、未发布）

- 时间：开工 `2026-11-22 14:21`。★ 来由：第一、二、三批装机后签名换了，请常浩重给完全磁盘访问、打开通知。
- 改了哪些文件：本文件；`docs/LESSONS.md`（L-16 补充一条：核对已装应用的权限要用 `open -n` 起）。
- 测试：未跑 Swift 测试（无代码改动）；`node --test tests/*.test.mjs` 由推送前钩子跑。★
- 验证：真实已装应用（`/Applications/DiskSlim.app`，进程 31425 于 14:21:21 重新启动过）。① 通知：直接跑 `--test-notify` 两次、`open -n` 起一次，三次最后一行都是「通知权限：已拒绝」（`evidence/permissions-2026-11-22/test-notify*.txt`）。结论：不通过。② 完全磁盘访问：从会话终端直接跑 `--snapshot`，首页仍提示「废纸篓读不了」；改用 `open -n -W … --args --snapshot` 起（和平时启动一样，责任进程是应用自己），提示消失，「要你说一句」里多出「下载文件夹里 230 个很久没打开的文件」（`snapshot/` 与 `snapshot-open/` 对照）。结论：通过（真实应用、离屏渲染画面；常驻那份进程的面板没在真屏看）。
- 截图：`evidence/permissions-2026-11-22/snapshot-open/1-首页.png`。无界面改动。
- 发布与回读：未发布。
- 与授权不一致之处、遗留问题、范围外发现：① 通知开关没开成，要常浩再去系统设置里看一次。② 可用空间 14:22 是 25.3 GB（低于 30 GB），「替你挑好的」11.9 GB 没清：清理真实磁盘要常浩本轮明确同意。
- 本轮新坑：无（L-16 补充一条）。★

## 第三批装机（2026-11-21，Claude，常浩在拍板清单里回「A 组都按推荐」（这一问推荐「只装机」，经数字分身会话转达），本会话再问时经 Agent HUD 回「装机」；已装机、无代码改动、未发布）

- 时间：开工 `2026-11-21 12:03`。★ 来由：第三批两个 PR 合并后装机。
- 改了哪些文件：只改本文件。
- 测试：未跑新测试（无代码改动）；main `51c5b44` 合并后已跑过 `scripts/test.sh` `✔ Test run with 329 tests in 48 suites passed`，沿用那次结果。★
- 验证：`scripts/install.sh` 退出码 0（release 编译 838 秒），输出「已安装并启动：/Applications/DiskSlim.app」；已装可执行文件时间 12:17，新进程 3427 于 12:17:33 启动；`status.json` 12:17:34 更新（`level: critical`，可用 26.5 GB）；可执行文件里能找到第三批新增的 `PanelController`。用已装的可执行文件 `env -i` 短 PATH 离屏渲染 31 张，首页正常（可用 24.6 GB，顶部提示废纸篓读不了）。证据 `evidence/batch3-install-2026-11-21/`（`install.log`、`sha256.txt`、`snapshot/`）。验证环境：真实安装 + 离屏渲染替身；面板真实开关、点外面收起、Esc 没在真实面板验（computer-use 授权 11-20 被拒过）。
- 截图：`evidence/batch3-install-2026-11-21/snapshot/1-首页.png`。无界面改动。
- 发布与回读：未发布。回滚：`git checkout 4d7baf3 && scripts/install.sh`（第二批装机时的版本）。
- 与授权不一致之处、遗留问题、范围外发现：① 删 `.claude/worktrees/22-batch3`、`22-batch3-split` 和对应本地分支不在装机授权里；16:00 常浩经 Agent HUD 回「删掉」后已删（删前核对：都没有未提交改动，分支内容分别和 `c5d1d2b`、`ee67fb0` 完全一致；远端分支没动）。② 可用空间从 10:13 的 35.5 GB 降到 24.6 GB，「AI 写代码编出来的文件」32.2 GB；本机 `.build` 和两个 worktree 的编译产物是主要来源之一，未清。③ 签名换了，完全磁盘访问要重给；通知仍是第一批查到的「已拒绝」，要常浩在系统设置里打开。
- 本轮新坑：无。★

## 第三批 PR-B：判断下沉核心层、Store 状态分组、悬浮球拆出面板控制器（2026-11-21，Claude，常浩看过计划后回「按计划开工」；已随 PR #24 squash 合并（`ee67fb0`）、未装机、未发布）

- 时间：开工 `2026-11-21 09:43`（和 PR-A 同一次开工，PR-A 提交后接着做）。★ 来由：2026-11-20 接手成本评估里的「`Store` 29 个 `@Published`、判断写在界面层没测试、`FloatingBall` 太大」三条，第三批 PR-B 处理，不改行为。
- 改了哪些文件：`Sources/DiskSlimCore/Alerts.swift`（新增 `needsScan`、`mayAutoCleanNow`）、`MemoryGuard.swift`（新增 `mayTerminate`）；`Sources/DiskSlimApp/Store.swift`（29 个 `@Published` 收成 14 个：`ui: PanelUI`、`mem: MemoryPanel`，三处判断改为调用核心层）、`Store+Memory.swift`、`Views.swift`、`MemoryViews.swift`、`Snapshot.swift`、`DiskSlimApp.swift`（引用改成 `ui.` / `mem.`）；新文件 `PanelController.swift`（面板窗口），`FloatingBall.swift` 392 → 309 行；测试 `AlertsScheduleTests.swift`（8 项）；`AGENTS.md`、`GLOSSARY.md` 同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 315 tests in 46 suites passed`（main 上 307 项，新增 8 项）；变基到合并 #23 后的 main 再跑：`✔ Test run with 329 tests in 48 suites passed`（321 + 8）；`node --test tests/*.test.mjs` 原样 `ℹ pass 10` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。★
- 验证：离屏渲染（调试版 `--snapshot`，真实只读扫描）main 和本分支各跑一遍。main 自己连跑两遍就有 20 张字节不同（扫描时间、可用空间、内存读数），所以逐张对照：内存示例四张字节相同；`8-清理前确认` 两边只差顶栏扫描时间。证据 `evidence/batch3-split-2026-11-21/`。验证环境：替身（离屏渲染）；面板真实开关、点外面收起、Esc、插拔显示器没在真实环境验。
- 独立审查（L-06）：只读审查员核「有没有用户看得到的行为变化」：三个纯函数逐分支等价；脚本改名没有误伤（`page(of:)`、局部 `toast`、两个 `drawer` 都核过）；全仓只有 `$disk`、`$floatingBallOn` 两个单独订阅，都没收进分组；每次赋值仍各发一次变化通知；`PanelController` 开关顺序、弱引用、点外面判断和原来一致。它自己另编 main 对比 31 张截图，22 张逐字节相同，其余 9 张差在实时数据。结论：没有用户看得到的行为变化。建议的两处（词汇表和结构说明过期、`Snapshot.swift` 一处续行缩进）已改。证据 `evidence/batch3-split-review-2026-11-21/`。
- 截图：无界面改动。只做了电脑版。
- 发布与回读：未发布、未装机。
- 与授权不一致之处、遗留问题、范围外发现：① 本分支从 main 起，和 PR-A 都改了 `CURRENT.md` 顶部和 `GLOSSARY.md`；#23 合并后已变基，两边内容都保留。② `autoCleanIfDue` 原来是短路求值，现在参数先全部求值；`terminate` 现在先按 pid 查进程再判断名单。两处都只读属性、没有副作用，结果相同。③ 可用空间 10:13 离屏渲染时已降到 35.5 GB（低于 60 GB），「AI 写代码编出来的文件」31 GB，比早上多了约 10 GB，多半是本轮各 worktree 的编译产物，合并后清掉 worktree 会回来。
- 本轮新坑：无。★

## 第三批 PR-A：五份记录文件统一读写、操作记录逐项落盘（2026-11-21，Claude，常浩看过计划后回「按计划开工」，确认了五处行为变化；已随 PR #23 squash 合并（`c5d1d2b`）、未装机、未发布）

- 时间：开工 `2026-11-21 09:43`。★ 来由：2026-11-20 整体评估列出的五套手写记录文件读写、操作记录「整批做完才写」两项，第三批 PR-A 处理。
- 改了哪些文件：`Sources/DiskSlimCore/Persistence.swift`（新类型 `RecordFile`：读、坏了留底、加锁写、ISO 日期）；`Cleaner.swift`（`OperationLog` 改用它，新增 `put`，`Batch.unfinished`，清理逐项落盘）；`Alerts.swift`（`AlertStore` 改用它，`autoCleanAt` 两种格式都认）；`Decisions.swift`、`Usage.swift`、`MemoryRecord.swift`（各自的读写改用它）；测试 `RecordFileTests.swift`（9 项）、`CleanerJournalTests.swift`（6 项），`MemoryTests.swift` 改留底名；`GLOSSARY.md`、`AGENTS.md` 同步。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 321 tests in 47 suites passed`（第二批后 307 项，新增 14 项）；`node --test tests/*.test.mjs` 原样 `ℹ pass 10` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」。★ 验红：去掉逐项落盘、去掉 `put` 里保留已放回状态后，对应新测试都变红（`evidence/batch3-2026-11-21/red-journal.txt`、`red-merge.txt`）。
- 验证：只在单元测试里验（临时目录，假废纸篓）；「清到一半断掉」是把那一刻的磁盘记录写回去模拟断电，属于替身通过。没装机、没在真实面板里清理。
- 独立审查（L-06）：只读审查员核「行为变化是否只有说好的五处」。没有锁嵌套死锁；找到两处超出的：① 清理还没结束时命令行 `undo` 会撤到这批上，随后的落盘把撤销结果盖掉（必须修，已修：`put` 保留记录里的 `restored`、`undone`）；② 最后一次写失败但前面已记下几项时，提示说「不能用撤销」而常驻撤销按钮其实能放回一部分（已修：提示改成「只记下了前 N 项……」）。③ 两个进程同时清理时记录里的先后从「清完的先后」变成「开始的先后」，撤销先撤哪批跟着变：保留，在这里登记。证据 `evidence/batch3-review-2026-11-21/`。
- 截图：无界面改动。只做了电脑版。
- 发布与回读：未发布、未装机。
- 与授权不一致之处、遗留问题、范围外发现：⓪ 计划外新增一句提示文案「操作记录只记下了前 N 项（错误），撤销只能放回这几项里移走的，其余请到废纸篓里找」，是审查发现 ② 的修法。① 可接受的字节差异：alerts、usage、memory 三份 JSON 里斜杠不再转义；`autoCleanAt` 存 ISO 后丢小数秒（两次自动清理的 2 小时间隔最多早不到 1 秒）。② 退回旧版本时：旧版读 ISO 格式的 `autoCleanAt` 当没有；读 history.json 忽略 `unfinished`。③ 每次清理写盘次数从 1 次变成「项数 + 2」次（本机 history.json 19 KB）。④ alerts、decisions、memory 坏了又挪不走时仍会被覆盖，和改动前一样，没动。
- 本轮新坑：无。★

## 第二批整改：结构简化，不改行为（2026-11-20，Claude，常浩回「做第二批」，经 Agent HUD 送达；已随 PR #21 squash 合并（`b1100f7`）、已装机（2026-11-21 09:27）、未发布）

- 时间：开工 `2026-11-20 23:28`。★ 来由：当天接手成本评估列出的五类成本点，第二批做其中不改行为的部分（issue #20）。
- 改了哪些文件：四个提交。① 文件搬家（`814f42e`）：`Weekly.swift` 拆出 `Decisions.swift`、`Persistence.swift`，`MemoryPlan.swift` 拆成 `MemoryRecord.swift`、`MemoryRules.swift`、`MemoryPlan.swift`、`MemoryGuard.swift`，`SpaceLevel` 搬进 `Model.swift`，`MemoryStore.swift` 改名 `Store+Memory.swift`。② 去重（`0eb479e`）：30 / 60 GB 只留 `SpaceLevel.lowBytes`、`criticalBytes`；`total()`、`ScanReport.with(findings:)`、`lastBuilt` 复用 `latestModification`；`SessionTrack` 改名 `ActivityTrack`。③ 类型（`950ee00`）：新文件 `Kind.swift`（分组名常量 `Category`、`Finding.kind`、`friendlyName`、`pickedLabel`），`Usage.partName`、每周卡片、首页图标按类型判断；`WorktreeScanner` 落地原因改成枚举；撤销结果前缀提成常量。④ 测试重组：三个按来历命名的文件拆回各自的对象，三个文件改名，新增 `DecisionsTests.swift`、`SystemTests.swift`、`FindingKindTests.swift`。文档：`AGENTS.md` 结构说明、`GLOSSARY.md`、`docs/LESSONS.md`（L-09 里的测试名）、本文件。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 307 tests in 45 suites passed`（第一批后 300 项，新增 `FindingKindTests` 7 项；重组前后总数都是 307）；`node --test tests/*.test.mjs` 原样 `ℹ pass 10` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」；`swift build` `Build complete!`。每个提交后都跑过全量。★
- 验证：`FindingKindTests` 逐字锁住分组名、`usage.json` 里各位置的名字、首页名字和 `scan --json` 的字段。离屏渲染 31 张（`.build/debug/DiskSlimApp --snapshot`，证据 `evidence/batch2-2026-11-21/snapshot-after/`），看了首页：五个「谁占着」的图标和名字、颜色都对。验证环境：替身（调试版离屏渲染 + 真实只读扫描），未装机、未在真实面板里看。
- 独立审查（L-06）：只读审查员专门核「有没有悄悄改了行为」。四条说法里文件搬家、去重、测试重组三条成立（搬家提交删除行和新增行的集合完全相同；阈值约 200 万个输入 0 个不同；`memory.json` 新旧两版往返逐字节相同；测试 300 条名字和正文都在，多出的 7 条全在 `FindingKindTests`；真实磁盘上新旧两版 `scan --json` 240 项的字段、分组、勾选、说明全部相同）。「显示文字不再当判断条件」部分成立，找到两处差异：① `WorktreeScanner` 里我把 `!reasons.contains("2 小时内编译过")` 换成了重新读一次文件系统，中间隔着几条 git 命令，赶上开始编译时两次结果对不上，会把本该「暂时不能清」的列成「已合并、默认勾选」（审查员用假命令回复复现）。已改回用 `inUse` 当时的结果，原因文字提成常量 `recentlyBuiltReason`。② `friendlyName` 原来按标题开头判断，下载文件夹里碰巧叫「Codex 备份 · …」的文件会被显示成「Codex 备份」；现在按类型判断，显示真名。这是修了一个潜伏的错，保留新行为并加测试锁住，在 PR 里单列。审查证据 `evidence/batch2-review-2026-11-21/`。
- 截图：无界面改动。只做了电脑版。
- 发布与回读：已随 PR #21 squash 合并（`b1100f7`，2026-11-21），合并前在 worktree 重跑三套测试全过（证据 `evidence/batch2-merge-2026-11-21/`）；2026-11-21 09:27 用 `scripts/install.sh` 装机：可执行文件时间 09:27、新进程 733 在跑、`status.json` 09:27 更新；用短 PATH 离屏渲染 31 张，首页正常（证据 `evidence/batch2-install-2026-11-21/`）。真实面板没验（computer-use 授权 11-20 被拒过）。未发布。
- 与授权不一致之处、遗留问题、范围外发现：⓪ 说好不改行为，实际有一处改了：上面的 `friendlyName`（下载文件夹里名字以「Codex 备份 · 」开头、又落在「先不动」的文件，首页抽屉里从显示「Codex 备份」变成显示真名）。① `AlertsAdversarialTests.swift` 里还混着每周卡片和决定的套件，它们共用一组文件内私有的帮手，没拆。② `Finding.kind` 是从分组名算出来的，没有做成存进 JSON 的字段：存进去要改 `scan --json` 的输出，属于行为变化。`Snapshot.swift` 里编示例记录时还有一处按名字里含「worktree 构建产物」找位置，只用于示例截图，没动。③ `Finding.selectable`（应用层）和 `Cleanup.runnable`（核心层）仍是两个，对解码出来的异常数据判断不同，没合并。④ 两个 `learning`、三个 `busy` 的命名没动，记在 `GLOSSARY.md`。⑤ 范围外发现：离屏渲染时可用空间 47.8 GB，比白天的 67 GB 少了约 20 GB，低于 60 GB。
- 本轮新坑：无。★

## 第一批整改：清不掉却默认勾选的项、三处安全缺口、文档收口（2026-11-20，Claude，常浩看过两份评估后回「做第一批」，Puppeteer 一项单独确认后回「改」，之后回「合并」（经 Agent HUD 送达）；已随 PR #19 squash 合并（`e35d96a`）、已装机（2026-11-20 23:17）、未发布）

- 时间：开工 `2026-11-20 19:33`。★ 来由：当天做了接手成本评估和 Fable 5.2 High 的整体方案评估，合并成三批整改，常浩选先做第一批（issue #18）。
- 改了哪些文件：`Sources/DiskSlimCore/KnownPlaces.swift`（Puppeteer 改成需确认；`applyAvailability`：清理命令找不到的项不勾选、不能勾，说明写去终端怎么清；四条清理命令加 `busyWhen`；新类型 `Busy` 按词解析进程命令行）、`Scan.swift`（扫描接上 `applyAvailability`；执行前复核补查 Rust 构建目录）、`WorktreeScanner.swift`（抽出 `notRustBuild`，扫描和复核共用）、`Cleaner.swift`、`SafetyGuard.swift`（在用特征改用 `Busy`）、`Model.swift`（`Finding.revised`，`History.swift`、`Weekly.swift` 两处重复的重建改用它）、`tests/DiskSlimCoreTests/CleanupCommandTests.swift`（新增 9 项）；文档：`GLOSSARY.md`（新建）、`AGENTS.md`、`docs/PRD.md`、`docs/LESSONS.md`（L-16）、本文件（旧节归档到 `docs/history/CURRENT-2026-11-05至11-07.md`、修正三处过期状态）；过期注释和文案：`Alerts.swift`、`Store.swift`、`System.swift`、`Notifier.swift`（示例通知文案对齐真实文案）、`Package.swift`、`scripts/bundle.sh`。
- 测试：`scripts/test.sh` 原样 `✔ Test run with 300 tests in 39 suites passed`（原 290 项，新增 10 项；新测试先写，实现前编译不过）；`node --test tests/*.test.mjs` 原样 `ℹ pass 10` / `ℹ fail 0`；`node scripts/check-rules.mjs`「通用规则检查通过」；`swift build -c release` `Build complete!`。★
- 验证：真实磁盘只读扫描两次（本 worktree 编出的发布版命令行）。模拟应用的环境 `env -i HOME=$HOME USER=$USER PATH=/usr/bin:/bin:/usr/sbin:/sbin .build/release/diskslim scan`：uv 缓存、pnpm 存储写「没找到 … 命令，这里清不了」，默认勾选 2 项 11.5 GB；终端环境：uv 照常勾选，默认勾选 3 项 11.7 GB。证据 `evidence/batch1-2026-11-20/scan-app-env.txt`、`scan-terminal-env.txt`。验证环境：命令行是真实磁盘上的真实扫描；「应用里」是用命令行加短 PATH 模拟的替身，未在已装应用的面板里看（没装机）。「正在装依赖就不清」「复核补查」只有单元测试（替身通过），没在真实环境里撞一次。
- 通知诊断（真实环境）：`/Applications/DiskSlim.app/Contents/MacOS/DiskSlimApp --test-notify` 四条都是「没有通知权限：Notifications are not allowed for this application」，最后一行「通知权限：已拒绝」（`evidence/batch1-2026-11-20/test-notify.txt`）。19:34 `open -a` 启动应用，`status.json` 恢复更新。打开通知权限要常浩在系统设置里做。
- 独立审查（L-06）：只读审查员没找到会删错东西的问题，报中 3、低 7。已修：中 1（uv 的假设反了：有 `uv run`、uvx 在跑时 `uv cache clean` 会一直等锁，用隔离缓存目录实测到「Cache is currently in-use, waiting…」，改成只要有 uv 进程就先不清；证据 `evidence/batch1-2026-11-20/uv-lock-realtest.txt`）、中 2（在用特征漏掉 `pnpm --filter web install`、`pip3.12 install`、`python -m pip -q install`、`npm add` 等形态：改成按词解析并补全别名）、低（去掉 `pnpm dlx`；`check-ignore` 改查 `target/`，目录已不在时不再误报「没被忽略」，临时仓库实测；`revised` 拆成两个重载，`.none` 不会被当成「不改」；说明文字改成「没找到 … 命令，这里清不了」；补一条用真实 `ProcessRunner` 跑 `which` 的测试）。没修、记为遗留：中 3（应用里 `which pip3` 找到的是命令行工具自带的旧 pip 21.2.4，它不认新 pip 的缓存目录，清不掉；pip 缓存现在只有 2 MB、没列出来，没触发；修法是改成直接删目录，属于换清理方式，等常浩定）；命令行里只是提到安装命令的进程（如 `sh -c "npm install && vite"`）也会拦；变成清不了的项在涨幅排行里点不进下钻页；用假 runner 跑整次扫描的旧测试里命令类项都成了「找不到」，目前没有断言受影响。审查证据 `evidence/batch1-review-2026-11-20/`。
- 装机与验收（2026-11-20 23:17，常浩回「装机」，经 Agent HUD 送达）：`scripts/install.sh` 退出码 0，已装的可执行文件时间 23:17:55，进程在跑，`status.json` 23:17:56 更新（`evidence/batch1-2026-11-20/install.txt`）。验收句「面板『先不动』里 uv、pnpm 两项的说明」：替身通过。用已装的可执行文件离屏渲染，`env -i` 短 PATH 下两项标「不能清」、说明是「没找到 … 命令，这里清不了；装了的话可以在终端里运行 …」，「替你挑好的」里缓存只剩 npm（`snapshot-installed-appenv/`）。没在真实面板上看：控制磁盘瘦身窗口的授权被拒。★ 装机后发现一处和之前说法不一致：经 `open` 启动的应用会带上调用方的 PATH，这时 uv、pnpm 找得到、照常勾选（`snapshot-installed-launchservices/`）；现在运行的这一份就是 `install.sh` 用 `open` 启动的，多半属于这种。「已装应用里 uv、pnpm 一直清不掉」是推断，`history.json` 里没有这种跳过记录；从访达、登录项、驿窗挂件启动时才是短 PATH。已更正 L-16。范围外发现（只在离屏渲染里看到，未在真屏核实）：「先不动的」页里不能勾选的行上下有大块空白。
- 截图：无界面改动，无。只做了电脑版。
- 发布与回读：未发布、未装机。装机后要看：面板「先不动」里 uv、pnpm 两项的说明；打开通知权限后再跑一次 `--test-notify`。
- 与授权不一致之处、遗留问题、范围外发现：① 「Puppeteer 照 Playwright 改成需确认」碰到已定内容（`KnownPlacesTests` 写着 2026-11-19 积压清单组 6「Puppeteer 这次不动，仍是安全、默认勾选」），单独发了改动确认，常浩回「改」后才做：现在是需确认、不默认勾选、不进自动清理，说明改成「删了不会自动重新下载」（按 Puppeteer 的已知行为判断，本机没有 `~/.cache/puppeteer`，没实测）。② 「测试文件按被测对象改名」没做，挪到第二批：几份审查测试里混着多个被测对象，只改文件名不解决问题，要按对象拆开重组。③ 事前没列、做的时候补报的行为变化：在用特征从「含这段字」改成按词解析（先认出程序，再看后面的词里有没有安装类子命令），也作用在 Homebrew 判断上（真实 brew 进程照常命中）。④ 没解决：通知被拒时首页看不到提示；应用没在跑时没有东西会发现；找不到的命令没有去登录 shell 里再找。都列在评估的后续批次里。⑤ `AGENTS.md`「范围外的问题不顺手修」与全局规则第 3 节相反、要不要建 `docs/DECIDED.md`，等常浩定。⑥ 主目录 `.claude/worktrees/` 下还有 `4-decide-for-me`、`agent-abadd0feb190ef9b2` 两个旧 worktree，没动。
- 本轮新坑：L-16。★

## 推送前钩子：从 worktree 推送不再把测试的 git 操作落到本仓库（2026-11-20，Claude，常浩回「停用并修」；已随 PR #15 squash 合并（`457c09d`），无需发布）

- 时间：开工 `2026-11-20 11:36`。★ 来由：今天装的推送前钩子（骨架 0.4.0）从 worktree 推送时，git 把本仓库的位置（`GIT_DIR`）带进钩子，钩子跑的 `tests/hooks.test.mjs` 在临时目录建仓库、提交、推送都继承了它。临时仓库实测：推送的分支多出测试的 3 个提交，主目录变成裸仓库、不能用，测试却全过。本仓库 11:36 检查时还没中招，钩子已临时停用。
- 改了哪些文件：`scripts/hooks/pre-push`（跑检查前 `unset $(git rev-parse --local-env-vars)`）、`tests/hooks.test.mjs`（自己的 git 调用不继承这些变量；新增一条从 worktree 真推的用例，旧钩子下失败）。和骨架 0.4.1（my-skills#116）一致。
- 测试：在本 worktree 里 `sh scripts/hooks/pre-push`（规则检查加本项目的测试命令）退出码 0：`通用规则检查通过`，`node --test tests/*.test.mjs` 原样 `ℹ pass 9` / `ℹ fail 0`，`scripts/test.sh` 通过；`node --test tests/hooks.test.mjs` 单跑 `ℹ pass 4` / `ℹ fail 0`，换回旧钩子时新用例失败（在骨架上验证，见 my-skills#116）。
- 验证环境：替身（临时 git 仓库、本机裸仓库、真实的 worktree 和推送）。本仓库的 `core.hooksPath` 现在是停用状态，本 PR 合并、主目录更新后再装回，装后从 worktree 真推一次再算验收。（2026-11-20 晚复核：PR 已合并，`git config core.hooksPath` 返回 `scripts/hooks`，已装回。）
- 外部前提与实测：依赖 git 在 worktree 里给钩子带 `GIT_DIR`、以及 `git rev-parse --local-env-vars` 列出要清的变量，都在临时仓库实测过。
- 与授权不一致之处、遗留问题、范围外发现：停用钩子用的是 `git config --unset core.hooksPath`，装回是 `git config core.hooksPath scripts/hooks`。
- 本轮新坑：无（跨项目的坑，已向常浩提全局坑提案，未写入）。

## 装提交、推送前的必经检查钩子（2026-11-20，Claude，常浩批复盘 P4、P6「批（按改过的）」；已随 PR #14 squash 合并（`2d1d978`），无需发布）

- 时间：开工 `2026-11-20 11:02`。★ 来由：跨项目复盘 P6「检查脚本接进必经环节」：没有 CI 的仓库装 pre-push 钩子；P4 的 commit-msg 钩子一起装。钩子来自起步骨架 0.4.0（my-skills#112）。
- 改了哪些文件：`scripts/hooks/pre-push`（推送前跑 `node scripts/check-rules.mjs` 和 `node --test tests/*.test.mjs && scripts/test.sh`）、`scripts/hooks/commit-msg` + `commit-msg.mjs`（修复类提交正文要有「同类：」一行）、`tests/hooks.test.mjs`（单测 + 临时仓库真跑）、`AGENTS.md`（加安装命令 `git config core.hooksPath scripts/hooks`）；本文件。
- 测试：`node --test tests/hooks.test.mjs` 原样 `ℹ pass 3` / `ℹ fail 0`；在本 worktree 里 `sh scripts/hooks/pre-push` 退出码 0（证据 `~/session-retro/2026-10-18_2026-11-18/evidence/p6-hooks/disk-slim.txt`）。
- 验证环境：替身（临时 git 仓库、本机裸仓库）；本仓库的 `core.hooksPath` 合并后才在本机装，装后真推一次再算验收。
- 外部前提与实测：依赖 git 的 `core.hooksPath` 和钩子退出码，已在临时仓库实测。
- 与授权不一致之处、遗留问题、范围外发现：无。
- 本轮新坑：无。

## 定下 disk-space-guard 停用（2026-11-19，Claude，常浩问「停不停是啥意思」，听完解释说「就停，记下来」；已提交、无需发布）

- 时间：开工 `2026-11-19 15:50`（按会话记录；写交接时 `date '+%F %H:%M'` 为 15:58）。★ 来由：PRD 第 6 批约定试用一周后问常浩要不要停每日巡检任务 `disk-space-guard`（Claude 桌面应用定时任务，`~/.claude/scheduled-tasks/disk-space-guard`，每天 10:05 查空间、低于 60 GB 自动清构建产物和包缓存）。
- 改了哪些文件：本文件（阶段目标改为常态维护、本节）、`docs/PRD.md`（第 7 节第 6 批一行补结论）。没改定时任务本身。
- 测试：`node --test tests/*.test.mjs` 原样结果 `ℹ pass 5` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。没改代码，Swift 测试未跑。
- 验证：`list_scheduled_tasks` 读到 `disk-space-guard` 为 `enabled: false`，最后一次运行 `2026-11-15 10:05`（北京时间）；之后是谁关的查不到，推断是常浩在定时任务里手动关的。文档原写「还没停」，和现状不符，这次以常浩的决定为准，统一成「停用」。
- 截图：无。
- 发布与回读：无需发布。任务保持关闭、没删，想恢复在 Claude 桌面应用的定时任务里重新打开即可。
- 与授权不一致之处、遗留问题、范围外发现：
  - 停用后没有任何东西会每天自动清理：磁盘瘦身的「自动清理缓存和构建产物」默认关，空间少了只发通知。要保留每天自动清，常浩自己在提醒设置里打开。
  - 老任务清的 `brew cleanup -s`、Playwright 浏览器，磁盘瘦身的自动清理不包括（Playwright 自 PR #9 起是「需确认」）。
  - 验收标准「用户使用一周无误删」：常浩没报过误删，我没逐条核对操作记录。
- 本轮新坑：无。

## 去掉菜单栏图标，入口只留驿窗侧栏挂件（2026-11-19，Claude，常浩发截图说「取消上面这个，不用呈现，只保留我侧边的按钮一个入口就行」，之后说「提交并开 PR」「合并」；已随 PR #12 squash 合并（`8deed49`）、已装机、未发布）

- 时间：开工 `2026-11-19 11:45`（按会话记录；写交接时 `date '+%F %H:%M'` 为 12:01）。★ 来由：菜单栏上的「57G」和侧栏挂件重复，常浩只要侧边的扫帚浮游兽一个入口。
- 改了哪些文件：
  - `Sources/DiskSlimApp/DiskSlimApp.swift`：去掉 `MenuBarExtra` 和 `MenuBarLabel`；不再用 SwiftUI `App`，改成 `@main enum DiskSlimMain` 直接跑 `NSApplication`（用空设置场景占位会弹出透明的「Settings」窗口，L-15）；`Store`、悬浮球、每日循环改在 `AppDelegate` 启动完时建。
  - `Sources/DiskSlimApp/FloatingBall.swift`、`Views.swift`：删掉只给菜单栏弹窗用的收起代码（`collapse`、`WindowBox`、`WindowReader`、`dismiss`），缩小键直接 `closePanel()`；提醒设置页三处说明改掉菜单栏说法。
  - `Sources/DiskSlimCore/Alerts.swift`、`Sources/DiskSlimApp/Notifier.swift`：通知文字「点菜单栏的磁盘瘦身」改成「点侧边的扫帚浮游兽」。
  - 注释、命令行提示、一个测试名里的「菜单栏」：`FloatGeometry.swift`、`System.swift`、`Scan.swift`、`DiskSlimCLI/main.swift`、`FloatGeometryTests.swift`。
  - `docs/PRD.md`（第 3 节开头、3.1、3.4、3.5）、`AGENTS.md`、`docs/LESSONS.md`（L-15）、本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 290 tests in 37 suites passed`（`test-2.log`）；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 5` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」；`--snapshot` 离屏截图照常出 31 张、退出码 0。
- 验证（装机后真屏）：
  - 菜单栏：辅助功能查进程的菜单栏条数，磁盘瘦身为 0（对照：菜单栏有图标的微信是 2）。截图对比不可靠：常浩的菜单栏有收纳工具，装前「57G」被收在「«」里。
  - 第一次装机发现多了「磁盘瘦身 Settings」透明窗口（900×450），改成 AppKit 启动后重装，刚启动时按进程号列全部窗口为空。
  - 用挂件发的同一种链接 `diskslim://panel/toggle` 连发 3 次，`status.json` 的 `panelOpen` 按 true → false → true 交替；面板开在 x=70 y=60、368×810，扫描结果正常（`panel-open.png`）。中途两次对不上，是采样那几秒常浩在点别处，面板按「点了外面」收起。
  - 真实鼠标点顶栏「—」：悬停有淡灰底（`minus-zone.png`），点下 `panelOpen` true → false。
  - 没在驿窗里亲手点挂件验，只用了它发的同一条链接。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-19-no-menubar/`。
- 发布与回读：未发布。`scripts/install.sh` 两次退出码 0（`install-1.log`、`install-2.log`），只有一个进程。签名又变了，「完全磁盘访问权限」要删旧条目再加。
- 与授权不一致之处、遗留问题、范围外发现：
  - 驿窗没开、悬浮球又关着时，面板没有入口（以前还能点菜单栏）。没加别的补救入口，等常浩定。
  - 没有 `docs/DECIDED.md`；菜单栏图标原是 PRD 3.1 定的，这次按常浩本轮点名去掉。
- 本轮新坑：L-15。

## 顶栏 ↻ 和 — 加点击手感（2026-11-18，Claude，常浩说「右上角按钮点击要有点击的质感，现在都不知道有没有点」，看过三版预览说「选甲 系统灰底」，之后说「看过了，提交」「开新 PR」「合并」；已随 PR #8 squash 合并（`af6f2a2`）、已装机、未发布）

- 时间：开工 `2026-11-18 20:30`（按会话记录；写交接时 `date '+%F %H:%M'` 为 20:51）。★ 来由：点 ↻、— 没有任何按下的变化，扫描要十几秒，看不出点上没有。三版预览 `docs/design/ui-v10-button-press.html`（https://claude.ai/artifact/TDMgKsbAfgmMDVwmtrnAY5），三版平时样子都不变（缩小键定稿「同款线条、无底」不动），选甲。
- 改了哪些文件：
  - `Sources/DiskSlimApp/Views.swift`：新增 `TopBarButton`（22×22 圆角 6 的底，悬停黑 6%、按下黑 14%，图标变深；上下各收回 4 点，顶栏不变高；悬停状态用 `@StateObject`，因为 `@State` 宏插件用不了）和 `Spinning`（`TimelineView` 一圈 0.9 秒）；顶栏 ↻ 和 — 改用它，缩小键原来手写的 18×18 点击区由样式统一给 22×22。
  - `Sources/DiskSlimApp/Store.swift`：加 `memReading`；`MemoryStore.swift` 的 `refreshMemory` 开始时置 true，最新一次读完、且满 0.8 秒后置 false（读内存往往不到半秒，太快看不出转）。
  - `docs/PRD.md` 3.2、`docs/design/ui-v10-button-press.html`、本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 289 tests in 37 suites passed`（`test-2.log`）；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。
- 验证：装机后真屏（面板开在左侧 x=74，点前 `topat` 确认最上层是磁盘瘦身），用新写的 `mouse` 分开发移动、按下、松开的真实事件：
  - 「—」平时无底 → 停上去淡灰底 → 按住灰底加深 → 拖出去再松手不触发、恢复无底，面板没收起（`real2/states-min.png`）。悬浮面板不在前台时悬停也有效（预览里担心的情况没出现）。
  - 内存页点 ↻：0.15 秒、0.45 秒两张截图图标角度不同（在转），约 2 秒后停在正位；鼠标移开灰底消失（`real2/states-refresh.png`）。
  - 磁盘页 ↻ 一直在转：重装后系统又弹「想访问“下载”文件夹」，扫描停在「正在扫描…」等授权，转圈如实反映这个状态。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-fixed-size/real2/`。
- 发布与回读：未发布。`scripts/install.sh` 退出码 0（`install-2.log`），只有一个进程。签名又变了，「下载」访问、完全磁盘访问权限、通知权限要常浩重给。
- 与授权不一致之处、遗留问题、范围外发现：
  - 内存页 ↻ 至少转 0.8 秒是我加的（预览里只写「扫描中一直转」），为了点了能看出来。
  - 每 5 分钟后台读一次内存时，内存页开着的话 ↻ 也会转 0.8 秒。
  - 下钻页左上「返回」没加同样的手感，这次没要求，没动。
- 本轮新坑：无。

## 面板尺寸固定 + 磁盘顶卡补「谁占着」（2026-11-18，Claude，常浩发截图要求「磁盘页和内存页大小一致，切换不变大小，多的折叠或滚动」并说磁盘页可补信息，之后说「看过了，提交」「开新 PR」「合并」；已随 PR #8 squash 合并（`af6f2a2`）、已装机、未发布）

- 时间：开工 `2026-11-18 20:00`（按会话记录；写交接时 `date '+%F %H:%M'` 为 20:12）。★ 来由：切「磁盘 | 内存」时面板在约 620 点和 754 点之间跳；常浩要两页同一尺寸，以后加内容也在这个尺寸里滚动。
- 改了哪些文件：
  - `Sources/DiskSlimApp/Views.swift`：新增 `panelHeight`（810 点，屏幕可用高度不够时让出上下各 12 点），`PanelView` 固定 368×810；`Scroller` 改成铺满剩余高度（`minHeight: 0`，L-14），加 `inset`、`spacing` 参数；首页顶栏、切换条、页脚钉住，中间放进 `Scroller`；磁盘顶卡下半加「谁占着」（`diskTop`：按用途合并、下载文件夹按整个文件夹、废纸篓有东西才列，取前 5）；抽出 `ShareBar`（和内存页共用的长短条）；提醒页设置列表放进 `Scroller`。
  - `Sources/DiskSlimApp/MemoryViews.swift`：内存页页脚抽成 `MemoryFooter`（钉在底部）；顶卡长短条改用 `ShareBar`；强制退出页列表放进 `Scroller`。
  - `docs/PRD.md` 3.2（尺寸固定规则、顶卡「谁占着」）、`docs/LESSONS.md`（L-14）、本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 289 tests in 37 suites passed`（`test-1.log`）；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。没给 `diskTop` 加单元测试：它在 App 目标里，测试目标只覆盖 DiskSlimCore。
- 验证：
  - 离屏截图：第一轮（`snap1`）内容多时顶栏页脚被挤掉，修后（`snap2`）27 张面板截图都是 1620 像素高（810 点），顶栏页脚都在；对照图 `compare-1.png`（磁盘首页 / 内存真实 / 内存示例 / 要你说一句展开 / 强制退出 / 提醒）。
  - 真屏（装机后用挂件链接把面板开在屏幕左侧 x=74，每次点前 `topat` 确认最上层是磁盘瘦身，点后 `pidwins` 读窗口）：磁盘页 → 点「内存」→ 展开「先不动」→ 真实滚轮往下滚 10 格 → 点「磁盘」→ 进「提醒」，窗口始终 `x=74 y=60 w=368 h=810`；内存页展开后在面板里滚动，顶栏、切换条、页脚不动（`real/03`～`08`、`pair-memory.png`）。
  - **磁盘页扫描完的真屏样子没验到**：重装后签名变了，系统弹「“DiskSlim”想访问“下载”文件夹中的文件」，扫描一直停在「正在扫描…」等这个回答；这是授权，要常浩自己点。磁盘页带「谁占着」的样子只有离屏截图。20:12:42 面板被收起（点了面板外面，推断是常浩在用电脑），之后没再点屏。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-fixed-size/`（`snap1`、`snap2`、`compare-1.png`、`real/`）。
- 发布与回读：未发布。`scripts/install.sh` 退出码 0（`install-1.log`），只有一个进程。签名变了：要在弹窗点「允许」，「完全磁盘访问权限」删旧条目再加，通知权限也要重开（提醒页已提示「系统没允许发通知」）。
- 与授权不一致之处、遗留问题、范围外发现：
  - 面板高度定 810 点而不是内存页原来的 754 点：磁盘页加了「谁占着」后约 791 点，内存页有一项「替你挑好的」时约 808 点，定 754 点这两种常见情况都要滚。内存页没东西挑时底下会空出约 50 点。
  - 刚扫描、内容少的时候（「扫描完就有」）白卡下面留白较多，属固定尺寸的代价。
  - 先在 `claude/memory` 上提交（a0a4ed0）时才发现 PR #7 已在 20:00 合并；常浩说「开新 PR」后，从最新 main 开 `claude/panel-fixed-size` 挑入，CURRENT.md 顶部一行冲突以 main 为准合并。
- 本轮新坑：L-14。

## 第 11 批：内存（2026-11-18，Claude，常浩提出「一键优化内存、直接替我判断，不行就一键打开强制退出窗口」，两轮预览后选「甲」、再发图定「一二结合」，看过分批计划说「按计划开工」；已随 PR #7 squash 合并（`e862639`）、已装机、未发布）

- 时间：开工 `2026-11-18 14:10`（`date '+%F %H:%M'` 记录）。★ 来由：常浩电脑 24 GB 内存，交换文件用到 29.6 / 30 GB，最大头是 43 个 Claude Code 会话；想要应用替他判断该关什么、一键处理，并且不用再记 ⌥⌘Esc。预览 `docs/design/ui-v8-memory.html`（https://claude.ai/artifact/XxVjd2mDXeJDiQAM8DnTcR，三版位置，选甲）、`docs/design/ui-v9-memory-polish.html`（https://claude.ai/artifact/54kvgJmwZH4iEmXzBcAv3h，常浩发图定「一二结合」）。
- 改了哪些文件：
  - 规则（DiskSlimCore）：新增 `Memory.swift`（读内存压力 / 交换 / 开机时间，列本用户进程的 phys_footprint 和 CPU 时间含已退出子进程，按父进程链和路径算回应用，Claude Code 会话连同插件合成一项，虚拟机单列）、`MemoryPlan.swift`（`MemoryRecord` 记曲线、最后使用、应用和会话忙闲、几个「别问」，`memory.json` 读写；三段规则；`MemoryGuard` 动手前核对）、`RunningApps.swift`。
  - 应用（DiskSlimApp）：新增 `MemoryStore.swift`（每 5 分钟采样、记切到前台、一键退出、浏览器退出、强制退出两下、收会话前隔 3 秒复查再发 SIGTERM、今晚 22:00 重启提醒）、`MemoryViews.swift`（切换条、内存页、强制退出页、图标转 sRGB 位图）；`Store.swift`（内存状态、启动时重置开始记录时间）、`Views.swift`（首页接切换条、顶栏内存页写「HH:mm 看过」、`Spark` 可铺满、`ChipButton` 加红色、截图里不挂取窗口的视图）、`DiskSlimApp.swift` 和 `FloatingBall.swift`（打开面板回磁盘页、读一次内存；真屏验收后又补：面板尺寸一变就收回屏内）、`Snapshot.swift`（30～37 号内存截图）。
  - 命令行：`diskslim memory`（只读）。
  - 测试：新增 `MemoryTests.swift`、`MemoryReviewTests.swift`（审查对抗测试，按修好后的规则断言）。
  - 文档：`docs/PRD.md`（3.6、4.4、第 5 节内存底线、第 7 节第 11 批）、`AGENTS.md`（简介、命令、结构、AI 接入里加 Claude Code 会话进程这个数据对象）、`docs/LESSONS.md`（L-13）、两份设计预览、本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 289 tests in 37 suites passed`；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。
- 验证：
  - 「收掉会话」实测（之二）：开测试会话「磁盘瘦身内存测试会话（可归档）」，回复后对它的进程（pid 2006，只有它是新开的 Haiku 进程，工作目录是本项目）发 SIGTERM，约 6 秒退出；再发消息，桌面版自动 `Resuming session`、载入原记录，回答里记得第 1 条（`evidence/2026-11-18-memory/kill-test*.txt`）。结束那一刻桌面版记了一条 error（退出码 143），对话记录里没有报错，界面上当时有没有红字没看到。
  - `diskslim memory` 只读跑真实机器，分段合理（`cli-memory-1.txt`）；刚开始记录时都写「刚开始记」，不会误挑。
  - 离屏截图两轮对照预览：`snap4`、`snap5`（真实与示例的内存页、展开态、强制退出点一下、退出后提示）。中途发现图标让整张截图发灰，改成重画 sRGB 位图（L-13）。
  - 真屏验收（11-18 19:12，交接会话；证据 `evidence/2026-11-18-memory/real/`，`notes.txt` 记了每一步）：每次点之前先截图确认是面板，再用新写的 `topat` 查点击位置最上层的窗口确实是磁盘瘦身；点完用 `pidwins` 和 `pgrep -x Calculator` 回读。① 挂件链接叫开，默认停在磁盘页，「内存」旁亮橙点（`01-open.png`）；② 切到内存页，和定稿「一二结合」一致（`04-memory-left.png`）；③ 页脚「强制退出…」打开列表（`05-forcequit.png`）；对自己后台打开的计算器点「退出」，`pgrep` 回读已退出，约 3 秒后列表刷新、计算器从列表消失（`08-after-quit-3s.png`）；④ 重开计算器，点「强制退出」第一下只变红色「确认强制退出」，计算器还在（`11-armed.png`），第二下后计算器退出（`12-after-force.png`）。全程只退出过自己开的计算器。
  - 验收中发现并修复：挂件在屏幕右上（链接 y=220）时，面板切到内存页从 691 点长到 754 点，顶边不动、往下长，底边到 974，超出 956 点高的屏幕，页脚「强制退出…」被切掉一半（`02-memory.png`）。原因：内容变高时窗口被 SwiftUI 直接撑高，没走 `placePanel` 里的收回屏内（推断：`preferredContentSize` 的 KVO 这时没触发，没加日志核实）。修法：`FloatingBall.swift` 监听面板 `NSWindow.didResizeNotification`，尺寸一变就按 `FloatGeometry.panel` 同一规则只挪位置（`keepPanelInside`）。重装后同样步骤复验：顶边收到 190，底边停在 944，页脚完整（`13-fixed-right.png`）。修后 `scripts/test.sh` `✔ Test run with 289 tests in 37 suites passed`（`test-5.log`），Node `ℹ pass 4` / `ℹ fail 0`，规则检查通过，`scripts/install.sh` 退出码 0（`install-2.log`）。
  - 真屏时的意外：屏幕右侧有 PostPane（`/Applications/PostPane.app`）的一个透明窗口（层级 26，x=413～1353，整屏高）盖在面板上面。第一下点「内存」生效了，之后两下点「磁盘」(1221,279) 没反应，推断落进了 PostPane 的窗口，点到了什么未查。发现后改为把面板开在屏幕左侧、每次点前查最上层窗口。
  - 装机后应用常驻、写出 `memory.json`（第一份：1 个曲线点、6 个会话、11 个应用）；用挂件链接开、关面板正常。**真屏点击没做**：前台是常浩的 WPS 文档，截面板区域截到的是文档，再按坐标点会点进文档里，停了；截到的那张图已删。没有退出过常浩的任何程序（只开过、关过自己开的计算器）。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-memory/snap5/`（30～37 号是内存页）。
- 发布与回读：未发布。`scripts/install.sh` 退出码 0（`install-1.log`），只有一个进程。签名变了，「完全磁盘访问权限」要删旧条目再加。
- 独立审查（L-06）：只读审查员报高 2、中 5、低 5。已修：高 1（收会话前复查忙闲）、高 2（ChatGPT 桌面版的 bundle id 就是 `com.openai.codex`，里面跑 Codex 任务，改为不挑；应用也按进程树记忙闲，4 小时内在后台忙过的不挑）、中 3（每次启动重新看满 4 小时）、中 4、中 5（采样间隔过长或 CPU 合计变小当忙过，CPU 含已退出子进程）、中 7（Docker、OrbStack、UTM、OBS、JetBrains 等归「可能有任务在跑」）、低 8～11。中 6 改的是 PRD 文字：强制退出页和系统 ⌥⌘Esc 一样列系统自带应用，一键退出照旧不挑它们。没改：低 12（切到别的应用就写一次 `memory.json`，文件只有几 KB）。审查员中途误覆盖并删掉了已提交的 `ReviewAdversarialTests.swift`，已从 HEAD 恢复，`git status` 核对过。
- 与授权不一致之处、遗留问题、范围外发现：
  - 计划里写「默认停磁盘页」，照做；替你挑好的要等应用常驻满 4 小时、且记到程序 4 小时没在后台忙，第一次装好后这段时间里内存页「替你挑好的」是空的，属预期。
  - 内存页没有「留着」按钮（磁盘页有），计划没写，没做。
  - 测试会话「磁盘瘦身内存测试会话（可归档）」还在侧栏，等常浩同意后归档。
  - 挂件链接在应用刚重启后第一次发不出面板、连发时会「再开一次」，缩小键那批就记过，没查。
- 本轮新坑：L-13。

## 面板顶栏加缩小键（2026-11-18，Claude，常浩在驿窗会话里提出要缩小键，三版预览选甲「同款线条」后说「选甲，按计划开工」，之后说「你现在就查」；已提交到 `claude/minimize-button`、PR 待合并、已装机、未发布）

- 时间：开工 `2026-11-18 11:09`（`date '+%F %H:%M'` 记录）。★ 来由：常浩想在面板右上角刷新键旁加一个缩小键，点了面板收回去；三版预览 `docs/design/ui-v7-minimize.html`（线上 https://claude.ai/artifact/XB74D2pfX8Kb6Wn43iX91o），选甲：和 ↻ 一样的灰色细线「—」，无底。
- 改了哪些文件：
  - `Sources/DiskSlimApp/Views.swift`：首页顶栏 ↻ 右边加缩小键（`minus`，`.help("缩小")`，label 给 18×18 点击区）；`WindowBox` + `WindowReader` 记下按钮所在的窗口；`@Environment(\.dismiss)` 给菜单栏弹窗用。
  - `Sources/DiskSlimApp/FloatingBall.swift`：`collapse(_:dismissMenu:)`：在悬浮面板（挂件或球叫开的）里点的就 `closePanel()`，状态文件 `panelOpen` 写回 false；在菜单栏弹出的面板里点的交给 `dismiss()`。
  - `docs/design/ui-v7-minimize.html`（三版预览）、`docs/PRD.md` 3.4（收起方式补一句缩小键）、`docs/LESSONS.md`（L-12）、本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 253 tests in 34 suites passed`；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。
- 验证：装机后在真屏上用 CGEvent 发真实点击（L-11），每次先截图定位「—」、点前再确认窗口在屏上，窗口用 `CGWindowListCopyWindowInfo` 按进程号回读：
  - 诊断版（临时加日志，记录点击是否送到面板、按钮是否收到、走哪一支）：挂件叫开的面板 10/10 收起（含菜单栏与挂件交替、重启应用后第一次打开），菜单栏弹出的面板 3/3 收起，日志里两条路各走各的分支。
  - 最终版（去掉日志后重装）：菜单栏与挂件交替各 3 轮，全部收起；菜单栏面板每轮点一下图标就能再打开；`panelOpen` 跟着写回 false；只有一个进程。
  - 过程中的失败及处理：① 第一版按鼠标位置找窗口，时灵时不灵，改成记下按钮所在窗口；② 菜单栏面板用 `window.close()` 收起后，下次点图标要点两下，`performClick`、`deactivate` 都不行，改用 `dismiss()`；③ 横线太细点不中，加点击区（L-12）；④ 加点击区后最终版挂件面板有两次没收起（其中一次是接手的子 agent 补验），诊断版在同样顺序下复现不出来；当时常浩同时在用电脑，原因未查清。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-minimize/`（`final-A-open.png` 挂件面板、`final-B-open.png` 菜单栏面板、`snap/` 离屏截图、`final-realscreen.txt` 每轮结果、`diag-log.txt` 诊断日志、`click` `pidwins` `findmin.py` 测试脚本）。
- 发布与回读：未发布。`scripts/install.sh` 最终一次退出码 0（`install-final-2.log`），`pgrep` 只有一个进程。本轮重装了多次，每次签名都会变，「完全磁盘访问权限」要常浩删掉旧条目再加回。
- 与授权不一致之处、遗留问题、范围外发现：
  - 补验时接手的子 agent 没先确认面板在屏上就点了一下 (1579,303)，落在常浩屏幕上别的窗口里，点到了什么未查。
  - 测试中多次移动了常浩的鼠标、开关了面板。
  - 范围外：重启应用 3 秒内发第一次挂件链接，有一次面板没出来（第二次正常），原因没查，和缩小键无关。
- 本轮新坑：L-12。

## 第 10 批之三：删掉深色、重扫期间文案、色带跟着变色（2026-11-18，Claude，常浩看过分批计划说「按计划开工，直接删除深色模式就行，我只保留目前这一个模式」，之后说「跳过，直接合并」；已提交并随 PR #5 合并、已装机、未发布）

- 时间：开工 `2026-11-18 11:05`（按会话记录；测试完 `date '+%F %H:%M'` 为 11:11）。★ 来由：PR #5 收尾。看完彩带离屏截图（1.3、2.4 秒、放完、深色，动效都没问题），修清理后重扫期间的文案；深色截图里发现两处毛病（扫描中「一键清理」看着能点、提示条和面板一样黑），常浩决定不修，直接删掉深色。
- 改了哪些文件：
  - `Sources/DiskSlimApp/Views.swift`：`Tone` 只留浅色，删掉深色配色和 `colorScheme` 读取；`PanelView` 固定浅色（`.environment(\.colorScheme, .light)` + `.preferredColorScheme(.light)`）；新增 `Tone.level`，色带可用那段低于 30 GB 红、低于 60 GB 橙、60 GB 以上绿（顶卡大数字不变：60 GB 以上仍是正文色）；还没有扫描结果时「要你说一句」「先不动」写「扫描完就有」、「先不动」不显示 0 KB，页脚写「对话记录 · 扫描完就有」。
  - `Sources/DiskSlimApp/FloatingBall.swift`：悬浮球叫开的面板窗口固定浅色外观。
  - `Sources/DiskSlimApp/Snapshot.swift`：只出浅色，文件名不再带「-浅色 / -深色」；彩带截图带上「正在扫描」状态（之前截图写「还没扫描」是因为没模拟这个状态，应用里清理后本来就显示「正在扫描…」）；新增 18、19 号示例截图看 72 GB（绿）、22 GB（红）。
  - `Sources/DiskSlimCore/Model.swift`：`DiskStatus` 加公开的构造函数，给截图用示例数字。
  - `docs/PRD.md` 3.2、第 7 节第 10 批；`AGENTS.md` 截图命令说明；本文件。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 253 tests in 34 suites passed`；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。改 `Model.swift` 后又全量跑了一遍，结果相同。
- 验证：离屏截图 `snap5-light-only/` 两轮：彩带 0.5 / 1.3 / 2.4 秒与放完、首页、要你说一句、清理前确认、72 GB / 22 GB 示例都看过——重扫期间顶部「正在扫描…」、两段和页脚「扫描完就有」，色带与数字同色（橙 / 绿 / 红），浅色界面其余部分与改前一致。装机后用 `diskslim://panel/toggle` 在真屏打开面板（`real-2-light-only.png`）：浅色，47.8 GB 橙色数字、色带橙色。真屏彩带未看：刚清理过，「替你挑好的」为空、「一键清理」点不了；常浩说「跳过，直接合并」，凭离屏截图验收，下次真实清理时顺便看。没有运行任何真实清理。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-decide-for-me/`（`snap5-light-only/`、`real-2-light-only.png`；`snap4-confetti/` 是删深色前的旧图）。
- 发布与回读：未发布。`scripts/install.sh` 退出码 0（`install-light-only.log`），`pgrep` 只有 `/Applications/DiskSlim.app` 一个进程。签名变了，面板上「废纸篓读不了」，要常浩在「完全磁盘访问权限」里删旧条目再加。
- 与授权不一致之处、遗留问题、范围外发现：
  - 计划里「深色两处小毛病」改成整个删掉深色，按常浩这轮的话做。
  - 「要你说一句」扫描中原来写「现在没有要问你的」，同属扫描中误报「没有」，一并改成「扫描完就有」（计划里没列，顺手改）。
  - 离屏「清理前确认」截图在「替你挑好的」为空时画出「确认清理 0 项」，只是截图直接塞了空列表；应用里列表为空时不会弹确认框，没改。
  - 菜单栏图标和数字跟着系统菜单栏走，不在「只留浅色」范围内。
- 本轮新坑：无。

## 第 10 批之二：清理完成放彩带（2026-11-18，Claude，常浩在三版动效预览里选「二版 彩带雨」；已提交到 `claude/4-decide-for-me`、未装机、未发布）

- 时间：开工 `2026-11-18 11:00`（按会话记录）。★ 来由：常浩清完一次后说「如果完成清理，可以放个烟花什么的」；三版预览 `docs/design/ui-v6-celebrate.html`（线上 https://claude.ai/artifact/L8TBXp9sWYfSwiJec2XoNJ），选二版。
- 改了哪些文件：`Store.swift`（`Celebration`：手动清理腾出了空间才放，清完马上重读可用空间，结果提示晚 1.2 秒弹，彩带放完刷新一次停帧，约 9 秒后收掉「+X GB」；自动清理不放）、`Views.swift`（`ConfettiView` 彩带雨 90 片、`CelebrationClock` 按真实时间或离屏定格、顶卡数字 1.4 秒从清理前滚到清理后、「+X GB」标签、「刚腾出 / 废纸篓里还有」；系统「减少动态效果」时只换数字）、`Snapshot.swift`（14～17 号彩带定格截图）、`docs/design/ui-v6-celebrate.html`。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 253 tests in 34 suites passed`；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`。
- 验证：离屏截图 `evidence/2026-11-18-decide-for-me/snap4-confetti/`，0.5 秒那张看过（彩带在飘、数字滚到一半、「+45.3 GB」出来）；1.3、2.4 秒和放完、深色那几张还没看。没装机，真屏没看过动效。
- 截图：同上。
- 发布与回读：未发布，未装机。
- 与授权不一致之处、遗留问题、范围外发现：
  - 常浩那次清理（10:54）11 项全部成功，直接腾出 45.3 GB、6.7 GB 进废纸篓；之后驿窗新开 `384-hermes-jobs` 几分钟编出 5.2 GB，`nostalgic-bartik-8bdeee` 也在长，可用空间回落到 37 GB。根治要驿窗各 worktree 共用编译目录，属驿窗项目。
  - 清理后重扫期间：顶部写「还没扫描」应为「正在扫描…」，「先不动」写「没有 · 0 KB」、对话记录 0 KB，应写「扫描完就有」；顶卡色带里可用那段固定红色，数字是橙色时应跟着变。
- 本轮新坑：无。

## 第 10 批「替你判断」：三条规则 + 首页雾光两块式（2026-11-18，Claude，常浩选定逻辑甲、排版「一黑一白」、顶卡「雾光」，规则①②③改④不改，说「雾光，按计划开工」；已提交到 `claude/4-decide-for-me`、已装机、未发布）

- 时间：开工 `2026-11-18 10:20`（`date '+%F %H:%M'` 记录）。★ 来由：常浩不懂技术，面板上「要你决定 89.7 GB」「本周待决定 28 GB」没法判断，要应用替他做 99% 的判断（issue #4）。设计预览四轮都在 `docs/design/ui-v2～v5-*.html`，定稿 v5「雾光」。
- 改了哪些文件：
  - 规则（`8af91d9`）：`WorktreeScanner.swift`（没在用的编译文件，PR 没合并或有未提交改动也默认勾选，标需确认、不进自动清理；`git status` 失败仍不清；删掉不用的 `idleSince`）、`KnownPlaces.swift`（Codex 备份按修改时间留最新一份、30 天前的旧份默认勾选；虚拟机记最近使用日期）、`Model.swift`（`Finding.lastUsed`、三段归类 `Bucket`）、`Weekly.swift`（周报只问「要你说一句」里能执行的）、`Alerts.swift`（周报文案）。
  - 界面（`b802bd2`）：`Views.swift`（首页雾光顶卡 + 白卡「替你挑好的 / 要你说一句 / 先不动」，删本周待决定页和 4 个不用的旧配色）、`Store.swift`（页面换成 picked / downloads / keep / records，按三段取数据，`openTrash` 只打开不清空）、`Snapshot.swift`、`DiskSlimApp.swift`、`FloatingBall.swift`（开面板时收起抽屉）。
  - 审查修复（`a6cbaef`）：「替你挑好的」每项加「留着」，「要你说一句」补回「下周再问」，扫描时间统一传入，虚拟机说明与分段同一判断、最近使用看到第三层，「先不动的」页与首页同一批，`applyHistory` 保住 `lastUsed`。
  - 文档：`docs/PRD.md`（3、3.2、3.3、4.2、第 7 节加第 10 批）、`AGENTS.md`（结构说明）、本文件。测试：`WorktreeTests`、`AlertsTests`、`AlertsAdversarialTests` 按新规则改写，`KnownPlacesTests` 新增 8 条。
- 测试：`scripts/test.sh` 原样结果 `✔ Test run with 253 tests in 34 suites passed`；`node --test tests/*.test.mjs` 原样结果 `ℹ pass 4` / `ℹ fail 0`；`node scripts/check-rules.mjs` 输出「通用规则检查通过」。
- 验证：`diskslim scan` 只读扫描真实磁盘：默认勾选 10 项共 51.8 GB（4 个 worktree 编译文件 45.0 GB、5 份旧 Codex 备份 6.7 GB、npm 缓存 123 MB），和预览一致；Colima、Cowork 都显示 11 月 15～18 日用过、归「先不动」。离屏截图三轮浅色、深色对照预览。装机后用 `diskslim://panel/toggle` 在真屏打开面板，新首页正常渲染、正在扫描；系统弹出「DiskSlim 想访问文稿文件夹」，要常浩自己点「允许」，所以带真实数据的真屏截图还没拍到。没有运行任何真实清理。
- 截图：`~/Library/Application Support/disk-slim/evidence/2026-11-18-decide-for-me/`（`snap1`～`snap3` 离屏截图，`real-1-home.png` 真屏，`install.log`）。
- 发布与回读：未发布（GitHub 只推分支、开 PR）。`scripts/install.sh` 退出码 0，`pgrep` 只有一个进程（88871）。
- 独立审查（L-06）：只读审查员报中 1、低 9，无高。已修 M1、L1、L2、L3、L5、L8、L9；未改：L4（最新一份不到 50 MB 时会多留一份，偏保守，可接受）、L6（首页角标含「下周再问」的和虚拟机，周报不含，按设计）、L7（「让我挑」进下载页时安装包已勾着，旧行为，确认框只列数量；都进废纸篓可撤销，记作后续）。
- 与授权不一致之处、遗留问题、范围外发现：
  - 「下周再问」原来在本周待决定页，删页后补到「要你说一句」里；确认框的「需确认」提示改成只在自己从「先不动」挑了需确认项时出现。
  - 扫描中「先不动」写「没有」、对话记录写 0 KB，应写「扫描完就有」，下次顺手改。
  - 磁盘只剩约 2.6 GB（10:47），别的程序在持续写入；驿窗测试证据两周 21 GB，建议另开驿窗任务处理。
- 本轮新坑：无。

---

更早的交接（2026-11-05 至 11-07：第 0–9 批、审查修复 B1–B12、「AI 接入」一节）归档在 [docs/history/CURRENT-2026-11-05至11-07.md](docs/history/CURRENT-2026-11-05至11-07.md)。
