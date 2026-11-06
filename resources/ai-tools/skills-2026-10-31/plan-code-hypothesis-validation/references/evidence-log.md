# 证据台账：计划代码缺陷 5 例

来源会话：`0f8980f7-74b8-43b3-969e-8c06b2d8dc7c`（标题「全面审查项目代码与UI」，2026-10-26 起）。
`read_chat_session` 只返回最后两轮且 `hasMoreBefore=true`，因此改读
`~/.qoder-cn/projects/-Volumes-Iris-Data-------/0f8980f7-74b8-43b3-969e-8c06b2d8dc7c.jsonl`，
按 role 提取用户消息、按关键词定位报告与裁定，再回磁盘核对计划与台账原文。

- 计划：[docs/superpowers/plans/2026-10-27-flowfinder-v1-b0-reliability.md](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/docs/superpowers/plans/2026-10-27-flowfinder-v1-b0-reliability.md)
- 台账：[.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/progress.md](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/progress.md)

事实边界：本会话的用户消息只有「继续」「点了」「好了吗」等短句，没有对“计划代码应先验证”的直接纠正。以下证据全部来自实现者报告、独立审查和控制者裁定，不把推断写成用户原话。

## E1 · Task 1：clamp 的落点假设

- 计划位置：Task 1 Step 3（实现片段，计划 87–105 行）与 Step 5（接入落点）。
- 计划假设：把 clamp 追加在 `applyPaneMode()` 末尾即可覆盖双/单栏切换。
- 实测：
  - 片段原样不编译，需要 `let window = window` 绑定（[task-1-report.md:27](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-1-report.md#L27)）。
  - `FFPaneModeAnimator.animate` 的 `changes()` 同步执行，`applyPaneMode()` 读到的是动画前旧 frame，clamp 成为 no-op；1400pt 窗口在 x=945、1920 屏上仍出屏（[task-1-report.md:144](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-1-report.md#L144)）。
- 偏离：在 `resizeWindowKeepingSidebar` 的目标 frame 上夹紧，并加 2 条端到端回归。
- 裁定：审查者独立核对 animator 同步时序，确认是必要修正、非超范围；台账 30 行只记录了 Step 6 真机检查延后，未单独记此裁定。
- 教训：编译错误不是行为验证；“在哪个函数末尾追加”是必须在真实调用时序上验证的假设。

## E2 · Task 2：活动索引与 MRU

- 计划位置：Task 2 Step 3–4，计划 199–243 行；计划测试 157–191 行。
- 假设 1：用过滤后的 `keptRight` 配原始 `rightActive` 索引取活动标签。
- 实测：`testDropsUnusedAutoCreatedDefaultTab` 里 auto 标签在 index 0，过滤后 `/c` 移到 0，而 `rightActive=1`，片段回退到左栏，计划自己的测试会失败（[task-2-report.md:165](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-2-report.md#L165)）。
- 假设 2：活动标签 = 右栏当前活动标签。
- 裁定：活动标签取可见/幸存栏的活动标签，MRU 只决定顺序；计划两条测试被改写（台账 37–39 行；[task-2-report.md:339](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-2-report.md#L339)）。
- 假设 3：`lastUsedAt` 只在 select/new/insert 打点足够。
- 实测：栏内导航不刷新，MRU 会失真；记为 M2 延后（台账 33 行）。
- 教训：原测试无法区分“rightActive”和“MRU”（两者恰好相同），非判别性测试会让错误实现通过。

## E3 · Task 3：`URL.resourceValues` 缓存

- 计划位置：Task 3 Step 3，计划 373–395 行。
- 计划假设：撤销时对同一 `URL` 实例调用 `resourceValues` 能读到当前状态。
- 实测：`URL.resourceValues` 按 URL 实例缓存；同一实例永远返回复制时的 size/mtime/identifier，文件删除后也不报错。brief 原样实现后，brief 自带的 `testUndoSkipsWhenDestinationChanged` 与 `testUndoSkipsWhenDestinationMissing` 失败，加上新增的凭证盒用例共 3 个用例失败，输出 `Executed 5 tests, with 6 failures`（[task-3-report.md:111](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-3-report.md#L111)）。
- 独立探针：`/tmp/rvtest.swift`、`/tmp/rvtest2.swift` 证实改内容后 size 5→8、mtime 变化；删除后新建 URL 读取抛错。
- 修法：`read` 内部每次新建 `URL(fileURLWithPath:)` 实例。
- 另一条数据安全缺陷：批量复制“部分失败 + 替换冲突”会把用户原文件当复制凭证；裁定“整批成功才捕获”（台账 48 行）。
- 教训：平台缓存语义必须实测；文字规则“不要在撤销时读取”不能替代缓存行为验证。

## E4 · Task 4：路径规范化与系统标志

- 计划位置：Task 4，计划 560–587 行。
- 假设 1：子路径可直接用 `child.path`。
- 实测：Foundation 把 `/tmp` 标准化成 `/private/tmp`，`FileEntry.path` 与恢复选中的字符串比较全部失配；`/private/` 命中系统过滤，`showHiddenFiles=false` 时整个 `/tmp` 被过滤为空。首轮接入 24 个测试失败，含 loading 不结束与 index out of range（[task-4-report.md:56](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-4-report.md#L56)）。
- 修法：用入参目录拼接 `lastPathComponent`，新增 `testKeepsInputDirectoryPrefixForSymlinkedTmp`。
- 假设 2：`isSystemImmutable` 足以代表系统路径。
- 实测：对 `/System`、`/usr`、`/bin` 全为 false（它是 schg/uchg 标志，不是 SIP）。
- 修法：前缀过滤 `|| isSystemImmutable`，前缀逐条镜像 `rust-core/src/core/utils.rs`（台账 65 行）。
- 教训：平台标志语义要实测；路径规范化会同时打爆字符串比较和过滤器两处。

## E5 · Task 7：只测新 helper 的测试

- 计划位置：Task 7 Step 1，计划 778–818 行。
- 假设：两条 helper 测试足以证明修复。
- 实测：只能证明新 helper 行为，不能证明旧 `copy_single` 会删目标。实现者另加 `test_copy_single_failure_keeps_existing_destination` / `replaces_existing_destination`，临时关掉 helper 测试、用旧实现跑出 RED（[task-7-report.md:99](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/.superpowers/sdd/2026-10-27-flowfinder-v1-b0-reliability/task-7-report.md#L99)）。
- 教训：修复既有行为的任务必须有旧实现反事实测试；新 helper 的单元测试不算行为验证。

## 计划未回写

`git log -- docs/superpowers/plans/2026-10-27-flowfinder-v1-b0-reliability.md` 只有 `cce4df8`（建计划）和 `2a937c2`（补 Task 7）。Task 2/3/4 的缺陷代码仍在计划正文：计划 379–395 行仍是缓存式 `read`，572 行仍是 `isSystemImmutable ?? false`。二次执行会再次照抄，因此本 Skill 把“回写 errata”列为硬规则。

## 与宿主 Skill 的冲突点

- subagent-driven-development 将“计划含完整代码”视为 transcription、建议最低档模型（其 SKILL.md 212–214 行），与本台账 5 例冲突。
- 其预检要求“任务自身文字自洽”，但本次预检 8 行没有发现 E2/E3；API 存在性检查不等于自洽检查。
- 评审侧已有 plan-mandated finding 裁定（其 SKILL.md 366–371 行），但属事后；实现者侧没有“先证伪计划代码”的职责。
- writing-plans 要求代码步骤必须有代码块（其 SKILL.md 138 行），但没要求测试具备判别力（149 行只查类型一致性）。
