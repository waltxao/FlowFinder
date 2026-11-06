---
name: flowfinder-ledger-claims-audit
description: "FlowFinder（flowfinder-native）台账/R4 声称与当轮实测的逐条对账：先在 /tmp 镜像复跑 Rust、分批 XCTest、FF_SELFTEST 三条基线，再用独立 Bundle ID 副本与 /tmp 夹具逐项真机取证，固定输出「冲突 C1..Cn（附实测值与台账原话）/ 声称成立 / 未验（含阻塞原因）」三段，并在收尾核对共享偏好 md5、verify.* 域与临时副本后清理。用于用户说“继续扫未验项”“逐条核对台账”“真机实测”“声称成立吗”“接手复核后要实跑”或准备改文档前；不用于只读基线体检（flowfinder-handover-baseline-audit）、静态需求审计（requirement-docs-code-audit）或通用 UI 驱动（macos-isolated-app-ui-verification）。"
---

# FlowFinder 台账声称 · 真机实测对账

## 目标与边界

把台账、R4 审计、`REQUIREMENTS.md` 里的「已完成 / 已验证 / 净 0 失败」当作待验证声明，用当轮自动化基线与真机证据逐条判定，输出可直接排期的冲突、成立与未验清单。

本 Skill 负责「实跑 + 取证 + 三段式对账 + 收尾复原」。审计阶段源码只读，不改文档、不提交。

## 何时使用

- 用户说「继续扫未验项」「逐条核对台账」「真机实测」「这些声称成立吗」「接手复核后实跑一遍」。
- 准备把 R4 / 台账结论写进文档前，需要当轮证据。
- 已有审计报告，但需要确认哪些条目只停留在文档、代码或旧轮次。
- 交接后基线可信，进入真机验收阶段。

不适用：

- 只做交接前只读体检：用 `flowfinder-handover-baseline-audit`。
- 只做需求 / 代码 / 测试静态漂移：用 `requirement-docs-code-audit`。
- 只学 AX、截图、PID 定位：用 `macos-isolated-app-ui-verification`。
- 改完代码后同步文档：用 `flowfinder-docs-sync`。本 Skill 默认不改文档。

## 与已有 Skill 的分工

| Skill | 负责 | 本 Skill 如何衔接 |
|---|---|---|
| `flowfinder-handover-baseline-audit` | 接手前只读体检、声明与证据链差异 | 先跑它的六组体检，或按本 Skill 的步骤 0 自检；不依赖它的脚本 |
| `flowfinder-docs-sync` | 改代码后同步台账与交接 | 对账完成且用户明确要求写文档后调用 |
| `requirement-docs-code-audit` | 需求、代码、测试的静态漂移 | 提供待验声明；本 Skill 负责运行证据 |
| `macos-isolated-app-ui-verification` | 独立副本、PID 定位、AX 几何、截图 | 复用其机制；本 Skill 增加 FlowFinder 对账契约与清理 |
| `macos-bundle-id-isolation-verification` | 构建源 / 产物 / 运行副本三层隔离判定 | 镜像构建后核对产物 ID；本 Skill 的脚本只负责运行副本创建与断言 |
| `macos-app-crash-hang-forensics` | `.ips` 解析、`atos` 符号化、`sample` 卡死定性 | C15 / C1 类崩溃或卡死需要根因时调用；本 Skill 只记录结果 |
| `macos-app-ui-verification` | 通用截图、像素测量、Computer Use 纪律 | 需要像素级测量时调用 |

## 铁律

1. **源码只读。** 不在源仓库 `make build`、不改源 `Info.plist` / pbxproj、不 commit、不 push。所有构建与测试在 `/tmp` 镜像内完成。
2. **文档是待验证声明。** 每条结论必须有当轮命令输出、日志、截图或 AX 证据；找不到证据写「未验」，不写「应该」。
3. **只认当次实测。** 不沿用旧台账、旧审计、记忆或本 Skill 参考文件里的数字。当前仓库未提交条数、测试总数、构建号每轮重测。
4. **自动化与真机分开。** 【断言】【实机】【静态】【未验】四档不得混写；测试全绿不等于用户旅程通过。
5. **不碰用户实例。** 真机验证只用 `/tmp` 下独立 Bundle ID 副本；按完整可执行路径取 PID；不按名字 `pkill`，不覆盖桌面副本。
6. **共享偏好先快照。** FlowFinder 副本与桌面共享 `~/Library/Preferences/com.flowfinder.native.json`；每轮开始 `shared_state_guard.sh snapshot`，收尾 `verify`，md5 必须一致。
7. **一次一问。** 需要用户物理操作时，一次只给一个动作，写清目标与预期，等「好了 / 没反应 / 崩了」；用户说测不了就记未验，不勉强。
8. **未验必须写阻塞原因。** 「未验」不是失败，也不是通过；必须写清缺的是权限、设备、用户操作、工具还是被崩溃阻塞。
9. **审计阶段不改文档。** 对账报告默认只输出到对话；写台账 / 交接必须等用户明确指令，并改用 `flowfinder-docs-sync`。

## 输入

开始前从当前仓库读取，不照抄示例数字：

| 项 | 来源 | 记录 |
|---|---|---|
| 仓库根 | 当前工作区 / HANDOVER | 绝对路径 |
| 分支 / HEAD | `git` | branch、short HEAD |
| 未提交范围 | `git status --short` | 当次条数、untracked、stash |
| 当前基线 | 台账 §0、HANDOVER 顶部 | XCTest 总数/批数、自检、Rust |
| 待验声明 | R4 审计、台账 R-xx、`REQUIREMENTS.md` J-xx | 原文 + `file:line` |
| 桌面副本 | 台账 / HANDOVER | 版本、构建号、路径、是否运行 |
| 证据目录 | 最新审计记录 | 当轮证据写到 `/tmp`，用户要求归档时才复制进 `docs/images/` |

先跑：

```bash
git status --short | wc -l
git stash list
git log -1 --format='%h %ad %s' --date=short
~/.qoder-cn/skills/flowfinder-ledger-claims-audit/scripts/shared_state_guard.sh snapshot
```

## 工作流

### 步骤 0 · 锁定声明与现场

1. 读 `docs/HANDOVER.md` 顶部、最新 `§1.x`、`docs/REQUIREMENTS-LEDGER.md` §0 与最新 R-xx、`docs/REQUIREMENTS.md` 对应 J-xx、最新 `docs/AUDIT-*.md`。
2. 把每个待验项写成 `ID / 原文 / 文档声称 / 声称证据 / 待测子项`。一个 ID 含多个子项时必须拆分，例如「入口存在」与「点击后行为」。
3. 记录当前桌面副本版本、构建号、路径、是否运行；不要启动它来读版本。
4. 先跑只读体检（`flowfinder-handover-baseline-audit` 或本 Skill 步骤 0 命令）；发现假隔离且桌面实例在运行，先报告风险，不启动测试。
5. 记录共享偏好快照路径；后续每轮副本复用同一快照。

### 步骤 1 · 复跑三条基线

严格按 [references/baseline-rerun.md](references/baseline-rerun.md)：

1. **Rust**：镜像内 `cargo test`，记录 passed / failed / 耗时。
2. **Swift XCTest**：镜像内按测试类分 5 类一批、17 批量级执行；每批保存完整日志；失败类单独复跑并保存日志。不得用 `make swift-test`（含 `pkill -f "MacOS/FlowFinder"`）。
3. **FF_SELFTEST**：`FF_SKIP_PERMISSION_GATE=1 FF_SELFTEST=1` 跑镜像产物，记录 7 类汇总、落点 `①–⑩`、20 轮布局压力与 `FAIL` 计数。

先在镜像内同时改 `project.pbxproj` 的 App target 与 `FlowFinder/Resources/Info.plist` 的 `CFBundleIdentifier`，构建后读取产物 Info.plist，确认实际 ID 不等于 `com.flowfinder.native`。只改 pbxproj 是假隔离。

### 步骤 2 · 建独立副本与夹具

1. 用 `scripts/make_verify_copy.sh` 从**构建产物**创建副本；脚本会改副本 Info.plist、ad-hoc 重签并断言实际 ID 不同。
2. 夹具统一放 `/tmp/flowfinder-audit.<timestamp>/`：左右栏、深路径、可安全删除的重复文件、不同尺寸文件、symlink、长文件名。不要用真实 `~/Desktop` / `~/Documents` 做大部分测试。
3. 预置路径（只写必要键，不导入整域偏好）：

```bash
defaults write "$VERIFY_ID" last_left_path -string "$FIXTURE/left"
defaults write "$VERIFY_ID" last_right_path -string "$FIXTURE/right"
```

4. 首启受保护目录（TCC / iCloud）的行为必须用**全新身份、不预置路径**的单独副本测；否则会复现不了 C1 类 `open(2)` 卡死。
5. `open -n "$APP_COPY"`，按完整路径找 PID，记录构建号、窗口 ID、AXPosition/AXSize。

### 步骤 3 · 逐项驱动与取证

按 [references/live-audit-runbook.md](references/live-audit-runbook.md)：

- 测试菜单 / 快捷键前先关掉设置、任务中心、查重等所有工具窗口，并确认主窗口是键窗口。
- 文件列表不要用 AX 设置 `AXSelectedRows`：2026-10-23 实测会在 `FileListView.swift:153` 触发 SIGTRAP；需要选中时请用户单击一次。
- Qoder 或其他窗口压住副本时，用窗口 ID 截图；坐标点击不可用就转人工单步，不要盲点。
- 用户物理操作一次只给一个；每次操作后重新读 AX 几何、窗口 ID 和文件系统，不复用旧坐标。
- 涉及文件变更的动作，同时核对两栏计数、源文件是否消失 / 新位置是否存在、有无重复或残影。
- 一个声称只验证了入口、没验证行为时，判「部分成立」，不得写「通过」。

### 步骤 4 · 判定与编号

| 判定 | 条件 |
|---|---|
| 冲突 | 当轮实测与台账/R4 原话矛盾；必须同时有实测值和原话 `file:line` |
| 文档口径错误 | 行为存在但机制、文案或定性写错（如 tooltip vs 内联提示、全屏项存在 vs 工程未声明） |
| 声称成立 | 原始声称的每个子项都有当轮证据 |
| 部分成立 | 只验证了部分子项；写清已验证 / 未验证 |
| 未验 | 没有执行证据；必须写阻塞原因 |
| 待定 | 证据互相矛盾或只差一次物理动作 |

- 沿用项目现有 `C1..Cn` 编号；新发现接续最大编号，禁止复用或重排。修复后仍保留原编号。
- 环境类失败与产品失败分开；测试宿主抖动、TCC、废纸篓服务超时先按环境处理，但必须给出单跑复核。

### 步骤 5 · 收尾与共享状态复原

1. 按 PID + 完整路径退出副本；确认进程不存在。
2. 删除 `/tmp` 副本与夹具；保留截图 / 日志到当轮证据目录。
3. 删除 `com.flowfinder.native.verify.*` 域（逐个 `defaults delete`），不删用户真实域。
4. 跑：

```bash
~/.qoder-cn/skills/flowfinder-ledger-claims-audit/scripts/shared_state_guard.sh verify \
  --snapshot "$SNAPSHOT_DIR"
```

5. 若共享 JSON 或裸 ID defaults 的 md5 变了：先 `diff` 快照备份与当前值，确认是测试点击导致还是用户操作；测试导致才恢复，恢复后重跑 `verify`。不得在未确认原因时覆盖用户偏好。
6. 清理后再核对：**本轮新增** `verify.*` 域 0、`/tmp/flowfinder-verify.*` 0、残留进程 0、桌面副本 PID/路径未变。环境原有的 verify 域 / 副本只报告，不擅自删除（可能是其他会话正在使用）。

### 步骤 6 · 输出三段式报告

按 [references/report-contract.md](references/report-contract.md) 输出，固定顺序：

1. **与台账/R4 结论冲突（实测优先）**：C 编号表，每条带实测值、台账原话 `file:line`、证据路径。
2. **声称成立（本轮复核通过）**：分自动化 / 真机 / 部分成立。
3. **本轮未验（不冒充通过）**：逐条写阻塞原因与所需条件。

报告末尾固定附清理结论：共享 JSON md5、裸 ID defaults md5、`verify.*` 域数量、临时副本 / 夹具、残留进程、桌面副本是否未被触碰。

用户随后要求写文档时，改用 `flowfinder-docs-sync`；保留历史轮次，只改当前态。

## 判定口径

- **「净 0 失败」**：只有两种成立方式——单轮所有批次都有完整汇总且无失败；或明确写成「拼接」并给出失败批次、单跑日志、单跑耗时。不能只引用最终 summary。
- **153 vs 163**：153 是 7 类汇总；163 = 153 + 10 条 `[SELFTEST] ①…⑩` 独立 PASS 行。日志结构与换算不符时先查日志，不要当冲突。
- **`mode=error`**：自检日志里的 `[STATE-OVERLAY] mode=error` 是覆盖层状态，不等于断言失败；以 `FAIL` 计数、7 类汇总和布局压力行为准。
- **同尺寸 ≠ 同内容**：先 `md5` 再 `diff`；不能因为字节数相同就当重复文件。
- **应用内刷新 vs 外部变更**：应用内拖拽 / 删除会刷新列表；只有外部终端变更不刷新。C4 类结论必须限定「外部变更」。
- **入口存在 ≠ 行为成立**：全屏菜单项可能存在但工程未声明支持；按钮存在但点击无动作；tooltip 声称可能实际是内联标签。逐项拆开。
- **用户不测 ≠ 通过**：VoiceOver、高对比度、60fps 等需要用户或仪器的项，写成未验 + 阻塞原因。

## 已知阻塞与假象

| 现象 | 根因 | 处理 |
|---|---|---|
| 镜像「已隔离」但测试宿主仍被单实例策略结束 | 只改 pbxproj，`Resources/Info.plist` 仍硬编码基础 ID | 镜像内同时改 Info.plist；构建后读产物 ID 复核 |
| 测试宿主秒退 / `test runner hung` | 桌面实例在运行且产物 ID 相同 | 先确认产物 ID 不同；必要时先让用户决定是否退出桌面实例 |
| 菜单 / 快捷键无响应 | 工具窗口为键窗口 | 关闭所有工具窗口，确认主窗口为键窗口后重试 |
| AX 选行崩溃 | `unsafeBitCast` + `accessibilityIndex()` | 不使用 AX 设置选中行；请用户单击一次；记为 P1 |
| 首启两栏「目录响应超时」 | 新 TCC 身份下 `open(2)` 卡死，权限门却显示已授权 | 单独用全新副本测；其余测试预置 `/tmp` 路径避开 |
| 共享 JSON 的 `appearance.theme` 被改 | 副本与桌面共享 `com.flowfinder.native.json` | 每轮快照 / 核对 md5；测试导致则恢复 |
| 截图截到 Qoder | 副本未置顶，`-R` 取最上层 | 用窗口 ID 截图；遮挡严重时该项记未验 |
| 关错窗口 / 点错目标 | 用「左边 / 新窗口」口头定位 | 用标题、AXPosition/AXSize、窗口 ID 精确描述，操作前再确认 |
| BATCH 1 超时 | 废纸篓类异步等待、测试宿主抖动 | 单类单跑并记录；只有单跑通过且同型环境失败才按环境处理 |
| 文档数字与实测差 1 | 会话并行、未提交条数或测试数已变 | 重新测量，禁止把旧数字写进当前基线 |

## 输出模板

```text
对账日期 / 仓库 / HEAD / 未提交条数
构建 / 副本 ID / PID / 证据目录
当轮基线：Rust N/N · XCTest N 批 N 条 N 失败 · 自检 7 类 N + 落点 10 + 20 轮 N 失败

## 一、与台账/R4 结论冲突（实测优先）
| # | 实测 | 台账/文档原话（file:line） | 证据 |

## 二、声称成立（本轮复核通过）
- 自动化：...
- 真机：...
- 部分成立：...

## 三、本轮未验（不冒充通过）
| 项 | 阻塞原因 | 所需条件 | 现有证据 |

清理：共享 JSON md5 前/后 · 裸 ID defaults md5 前/后 · 本轮新增 verify.* 域 0（环境原有 N）· 临时副本 0 · 残留进程 0 · 桌面副本未触碰
```

## 完成检查清单

- [ ] 当前 HEAD、未提交条数、stash 是当轮实测
- [ ] 三条基线都在当轮跑过，原始日志可查
- [ ] 镜像产物实际 Bundle ID 与桌面副本不同（不是只看 pbxproj）
- [ ] 每个待验声明都有原文和 `file:line`
- [ ] 多子项声明已拆分，部分通过没有写成全通过
- [ ] 每个冲突都有实测值与台账原话
- [ ] 每个未验都有阻塞原因，没有「应该」
- [ ] C 编号接续现有清单，未重排、未复用
- [ ] 收尾已删本轮副本 / 夹具；本轮新增 verify.* 域 0，环境原有域已标注且未误删，无残留进程
- [ ] 共享 JSON 与裸 ID defaults 的 md5 与快照一致
- [ ] 桌面副本未被退出、覆盖或改偏好
- [ ] 审计阶段未改源码 / 文档、未提交

## 资源

- [references/baseline-rerun.md](references/baseline-rerun.md)：镜像、Rust、分批 XCTest、`FF_SELFTEST` 的具体命令与失败处理。
- [references/live-audit-runbook.md](references/live-audit-runbook.md)：独立副本、夹具、AX / 截图、物理动作与清理。
- [references/report-contract.md](references/report-contract.md)：三段式报告、C 编号、证据等级与已核实样例。
- `scripts/make_verify_copy.sh`：创建真实独立 Bundle ID 副本并验证。
- `scripts/shared_state_guard.sh`：共享偏好 md5 快照与收尾核对。

## 来源

- 来源会话：`faddf2ae-84bd-4742-83fa-2491ffc4dd72`（2026-10-23，四轮真机实测）。
- 当轮归档：`docs/HANDOVER.md` §1.28、`docs/REQUIREMENTS-LEDGER.md` 2026-10-23 行、`docs/images/audit-2026-10-23-takeover/`。
