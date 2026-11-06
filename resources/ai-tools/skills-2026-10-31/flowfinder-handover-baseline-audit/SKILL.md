---
name: flowfinder-handover-baseline-audit
description: "FlowFinder 接手/交接前的只读基线体检：核对分支/HEAD/未提交条数与 stash、桌面副本版本与文档记录的 PID 是否仍存活、Xcode/Rust 工具链与 /tmp 镜像持有者、证据汇总文件的 Executed 合计与 TEST-FAILURES 批次、台账/HANDOVER 的『当前基线』旧数字与跨文档状态冲突、以及镜像隔离是否真实（Info.plist 硬编码 Bundle ID）。只输出差异清单，不改代码/文档、不提交、不杀进程；随后一次一问确认复跑力度。Use when asked to 接手/交接 FlowFinder、复跑前先体检、核对文档当前态与实机/证据是否一致、文档说已启动但 PID 不在、台账与 REQUIREMENTS 判定冲突。Not for 跑测试、修文档、UI 走查。"
---

# FlowFinder 接手基线体检（只读）

## 目标与边界

接手 FlowFinder 后、复跑基线或继续开发前，用一次只读体检回答三件事：

1. 交接文案说的分支、构建号、未提交范围、PID、测试基线，哪些现在仍然成立？
2. 证据文件与文档口径能否支撑「净 0 失败」「已完成」这些声明？
3. 继续跑测试或改代码前，有哪些会误导判断或影响用户实例的风险？

只做体检，不做修复。跑测试、改文档、UI 走查分别交给对应 Skill。

## 何时使用

- 用户说「接手」「交接」「先复跑确认基线」「看看文档和实际对不对」。
- 文档写「已启动 / 已验证 / 净 0 失败」，但怀疑 PID 已退出、证据被拼接或数字过期。
- 台账、HANDOVER、REQUIREMENTS、审计报告之间对同一项给出不同状态。
- 准备跑 XCTest / 自检 / 真机验证前，先确认镜像、工具链、桌面实例和磁盘状态。
- 发现同一缺陷在不同文档分别标「已完成」和「部分完成」。

不适用：

- 真正执行测试：用 `flowfinder-xctest-batch-verification`。
- 修改台账/HANDOVER：用 `flowfinder-docs-sync`。
- 需求、代码、测试三方全量审计：用 `requirement-docs-code-audit`。
- 覆盖桌面副本：用 `flowfinder-desktop-copy-deploy`。
- 截图、AX、像素测量：用 `macos-isolated-app-ui-verification` / `macos-app-ui-verification`。

## 铁律

1. **只读。** 不改代码、不改文档、不 commit、不 push、不 build、不 `make demo`、不跑 `make swift-test`、不启动或结束 FlowFinder。
2. **文档是待验证声明。** 每条结论必须带 `file:line`、命令或日志证据；找不到证据写「未验」，不写「应该」。
3. **只认当次实测。** 不沿用记忆、旧台账或本 Skill 参考文件里的数字作为当前基线。
4. **不重写历史。** 发现旧数字只列为待裁定差异；历史轮次的当轮数字保留。
5. **不替用户决定下一步。** 体检完成后一次只问一个问题，等用户选择复跑力度；在回答前不动手。
6. **不碰用户实例。** 进程只按完整可执行路径识别；不按名字 `pkill`；不为了读版本启动桌面副本。
7. **证据链可复跑。** 记录命令、时间、commit、证据路径；另一个人按同样步骤应得到同样结果。
8. **P0 先停。** 若镜像隔离是假的且桌面实例正在运行，先报告风险，不启动任何测试。
9. **防并行会话。** 体检前后各记一次 `git status` 与 `git diff --stat`；条数或差异变化时标 `CONCURRENT-CHANGE` 并重跑，不把半途快照当基线。

## 输入

开始前从当前交接文案提取，不从本 Skill 的快照硬编码：

| 项 | 来源 | 示例 |
|---|---|---|
| 仓库根 | HANDOVER「本地路径」 | `/Volumes/Iris-Data/文件管理系统/flowfinder-native` |
| 分支 / HEAD | HANDOVER 顶部、`git` | `feat/v0.9-overhaul` / `925e109` |
| 未提交范围 | HANDOVER「未提交/未推送」 | `108` 条 |
| 桌面副本构建号 | 台账「桌面副本」行 | `26102301` |
| 文档记录的 PID | 台账/HANDOVER 最新一轮 | `16478` |
| XCTest 总数/批数 | HANDOVER「验证基线」 | `516 / 17` |
| 自检基线 | HANDOVER / 台账 §0 | `153 + 20 轮` |
| 证据目录 | 台账证据路径 | `docs/images/audit-2026-10-23-r4fix/` |

## 流程

### 步骤 0 · 锁定现场与声明

读以下内容，摘出「当前态」声明（不是历史轮次）：

1. `docs/HANDOVER.md` 顶部（当前版本、验证基线）与最新 `§1.x`。
2. `docs/REQUIREMENTS-LEDGER.md` §0、顶部同步纪律段、最新 R-xx、变更记录最后一条。
3. `docs/REQUIREMENTS.md` 中与最新 R-xx 对应的 J-xx 状态。
4. 最新审计报告里仍未修/未验的条目。
5. `git status --short`、`git stash list`，记录体检开始时的工作区状态。

把声明写成 `文档声明 / file:line / 待核项` 三列，后续逐条对账。

### 步骤 1 · 跑只读体检脚本

```bash
REPO="/Volumes/Iris-Data/文件管理系统/flowfinder-native"
bash ~/.qoder-cn/skills/flowfinder-handover-baseline-audit/scripts/handover_audit.sh \
  --repo "$REPO" \
  --evidence-dir "$REPO/docs/images/audit-2026-10-23-r4fix" \
  --expected-dirty 108 \
  --expected-build 26102301 \
  --expected-tests 516 \
  --documented-pid 16478
```

参数值必须来自步骤 0 读到的当前文档，不是照抄示例。脚本只读，不写仓库；可在用户实例运行时安全执行。输出保存到对话或 `/tmp` 下的证据文件，不写入仓库。

### 步骤 2 · 六组对账

逐组判定，不跳项：

| 组 | 必查 | PASS 条件 | 常见 DIFF |
|---|---|---|---|
| 工作区 | 分支、HEAD、dirty 条数、untracked、stash、最近提交 | 与交接文案逐字一致；没有未声明的 stash | 文档说 108 条，实际多/少；有 stash 未记录 |
| 产物与实例 | 桌面副本短版本/构建号、`codesign`、mtime、完整路径进程、文档 PID 存活 | 构建号一致；签名通过；文档 PID 仍存活且路径归属正确 | 构建号对但 PID 已退出；进程在但路径不是桌面副本 |
| 工具链与环境 | `xcode-select -p`、`DevToolsSecurity -status`、`rustc --version`、磁盘余量、`/tmp` 镜像/derivedData、其他会话持有者、test-home | 工具链可用；无其他持有者；磁盘足够 | 开发模式 disabled；镜像被另一会话占用；磁盘不足 |
| 证据链 | 预期日志/汇总存在；每份 summary 的 tests 合计；`TEST-FAILURES` 批次数；同尺寸文件是否同内容；单跑日志；自检 7 类与落点 | 文件齐全；合计等于声明总数；失败批次有对应单跑通过日志；自检 153/0 + 20 轮 | 两份 summary 各有不同失败批次；「净 0」是拼接；同尺寸不同内容被误当重复 |
| 文档当前态 | 台账顶部旧数字、HANDOVER 收尾旧数字、§0 批次表最后一轮、最新 §1.x、J-xx 与 R-xx 判定 | 当前态只有一处来源且与顶部一致；§0 覆盖最近轮次；跨文档状态一致 | 台账仍写 430/163；§0 停在第二十八轮；J-xx 与 R-xx 状态不一致（如曾出现的 J4-08 ✅ vs R-26 部分完成） |
| 隔离契约 | 源 `Info.plist` Bundle ID、pbxproj 的 App/测试 ID、镜像构建产物 ID | 构建产物 ID 与基础 ID 不同；测试 bundle 保留 `.tests` | 只改 pbxproj，Info.plist 仍硬编码基础 ID → 假隔离 |

判定词只用：`PASS` / `DIFF` / `UNVERIFIED` / `BLOCKED`。

- `UNVERIFIED`：没有镜像、没有运行实例、没有对应证据，不能推断通过。
- `BLOCKED`：缺少必要输入或权限，无法继续该项。
- 环境类失败与产品失败分开；不确定时引用 `flowfinder-xctest-batch-verification` 的失败模型，不自行定性。

### 步骤 3 · 输出差异清单

按严重度输出表格，不直接改任何文件：

| 级别 | 判定 |
|---|---|
| P0 | 基线不可信，或继续跑测试可能影响用户实例（例：假隔离 + 桌面实例在运行） |
| P1 | 当前态文档冲突，会让接手方误判（例：净 0 失败证据不足、PID 已死仍写当前、J4-08 与 R-26 互斥） |
| P2 | 证据卫生或旧数字（例：同尺寸不同内容、§0 漏轮次、历史段缺「当轮实测值」语境） |
| UNVERIFIED | 没有证据的项目，单独列出，不混入 PASS |

每条至少写：

```text
# | 组 | 文档声明（file:line） | 实测（命令/输出） | 判定 | 影响 | 建议处置（待用户裁定）
```

建议处置只写「改文档」「补证据」「单跑复核」「先修隔离」「交需求审计」，不执行。

### 步骤 4 · 一次一问确认复跑力度

差异清单交付后，只问一个问题：

> 基线体检完成，下一步按哪种力度复跑？

选项固定为：

1. **全量复跑**：17 批 516 + 自检 153 + Rust 200；新建镜像，耗时最长。
2. **抽样复跑**：只跑受影响批次/单类，明确写「未全量重跑」。
3. **先补文档口径**：不改代码，先修当前态与证据链，再决定复跑。

用 `AskUserQuestion`，不要在同一轮追加第二个问题。用户回答前不启动测试、不改文档。

用户若选择「先扫完实测/未验项」，按用户偏好继续扫描，并保持「已验证 / 冲突 / 未验」三段式清单；不要提前写文档。

### 步骤 5 · 交接给执行 Skill

- 全量/抽样复跑 → `flowfinder-xctest-batch-verification`；只把本次体检报告作为输入。
- 先补文档口径 → `flowfinder-docs-sync`；只改被用户确认的当前态，不重写历史。
- 隔离风险未解决 → 先修镜像内 `Info.plist`/签名流程，再跑测试。
- 跨文档状态冲突需要判代码 → `requirement-docs-code-audit`。

## 判定口径

- **「净 0 失败」**：只有两种成立方式——单轮所有批次都有完整汇总且无失败；或明确写成「拼接」并同时给出失败批次、单跑日志、单跑耗时。不能只引用最终 summary 就写净 0。
- **「已启动」**：必须同时有 PID、完整路径归属、构建号、`codesign`。PID 已退出时，历史启动证据仍可保留，但不能写成当前态。
- **同尺寸 ≠ 同内容**：先 `md5` 再 `diff`；同尺寸不同内容要单独标记，不能当重复文件删。
- **153 vs 163**：153 是 7 类汇总；163 = 153 + 10 条落点断言。两者不是冲突，除非日志结构与这个换算不符。
- **`FAIL` 计数**：自检日志里 `[STATE-OVERLAY] mode=error` 是覆盖层状态，不等于断言失败；以 `FAIL` 计数、7 类汇总和 `布局压力自检 20轮 失败0` 为准。
- **假隔离**：`Info.plist` 硬编码 `CFBundleIdentifier` 时，只改 `project.pbxproj` 的 `PRODUCT_BUNDLE_IDENTIFIER` 不会改变构建产物身份。桌面实例运行时，测试宿主可能被单实例策略结束。
- **当前态 vs 历史**：只有「顶部验证基线」「§0 当前总览」「收尾当前态」算当前；§1.x 历史轮次里的数字保留当轮语境。

## 已知陷阱（FlowFinder，2026-10-23 实测）

- **文档会被并行会话更新。** 体检开始与结束各记录一次 `git status`；条数或 diff 变化时标 `CONCURRENT-CHANGE` 并重跑，不要把半途快照当基线。15:15 复核时文档已从 108 条变为 109 条，台账第 9 行已从 430 改为 516，J4-08 已从 ✅ 改为 🔧；同一天不同时刻的结论可能不同。
- 文档记录桌面副本 PID 16478；体检时该进程已不存在，但构建号 26102301 仍在。不要用「文档说已启动」代替 `ps`/`pgrep`。
- `xctest-516-batch-summary.txt` 与 `xctest-516-final-rerun-summary.txt` 同为 3226 字节，但内容不同：前者 BATCH 3 失败，后者 BATCH 1 失败；两份分别有单跑通过日志。文档的「17 批净 0」是拼接结果。
- 15:15 复核时台账 §0 仍停在第二十八轮；HANDOVER 收尾段仍写 430/163，顶部与同步纪律段已写 516/153。行号会漂移，按「当前态/历史」语义判断，不靠固定行号。
- `REQUIREMENTS.md` 的 J4-08 在一日内曾从 ✅ 改为 🔧；与台账 R-26「部分完成」对照时，以最新一版为准。
- `FlowFinder/FlowFinder/Resources/Info.plist` 第 14 行硬编码 `com.flowfinder.native`；15:15 复核时 `/tmp/flowfinder-xctest-derived` 的构建产物仍是该 ID，证实假隔离。
- `Makefile` 的 `swift-test` 目标含 `pkill -f "MacOS/FlowFinder"`；`make build`/`make demo` 会递增构建号。体检阶段两者都不跑。
- `selftest-153-final.log` 末尾可能出现多条 `[STATE-OVERLAY] mode=error`；这不是 `FAIL`，不要误记产品失败。

## 输出模板

```text
HANDOVER BASELINE AUDIT — <YYYY-MM-DD HH:MM>
repo / branch / head / dirty / untracked / stash
desktop: short_version / build / codesign / exact-path running / documented PID alive
toolchain: xcode-select / DevToolsSecurity / rustc / disk free / mirror holders / test-home
evidence: summary files / tests totals / failing batches / rerun logs / selftest 7-category + layout
docs: current-baseline candidates / §0 last batch / latest §1.x / status pair
isolation: source Info.plist ID / pbxproj App ID / mirror built ID
script_result: PASSES=.. DIFFS=.. WARNS=.. UNVERIFIED=..
severity: P0=.. P1=.. P2=.. (assign after reading the DIFF lines)
evidence_files:
next_question: 全量复跑 / 抽样复跑 / 先补文档口径
```

## 完成检查清单

- [ ] HANDOVER 顶部、最新 §1.x、台账 §0、最新 R-xx 已读。
- [ ] 体检脚本已跑，原始输出可查。
- [ ] 六组全部有 `PASS/DIFF/UNVERIFIED/BLOCKED` 结论。
- [ ] 证据链已重建；「净 0」是单轮还是拼接已写明。
- [ ] 桌面 PID、构建号、签名、进程路径已分别核对。
- [ ] 假隔离风险已核对；桌面实例运行时不启动测试。
- [ ] 差异表每条有 `file:line` 或命令证据。
- [ ] 未改代码/文档，未 build/test/启动/结束进程，未 commit。
- [ ] 只问了一个问题，用户回答前未开始复跑。
- [ ] 没有把历史数字当当前基线，没有改写历史轮次。

## Resources

- `scripts/handover_audit.sh`：只读体检脚本；六组检查，输出 `PASS/DIFF/WARN/UNVERIFIED` 汇总，不写仓库。
- `references/baseline-contract.md`：2026-10-23 基线快照、证据链含义、已知冲突与复跑前必须重测的提示。
- 项目内工具链快照：`resources/ai-tools/skills-2026-10-23/flowfinder-xctest-batch-verification/`、`resources/ai-tools/skills-2026-10-23/flowfinder-desktop-copy-deploy/`；同名 Skill 未注册时直接读其 `SKILL.md`。
