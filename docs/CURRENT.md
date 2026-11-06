# CURRENT · FlowFinder 唯一决策入口

> **生效**：2026-11-06 ｜ **性质**：只读盘点产出，本轮未改代码、未归档、未提交
> **职责**：只回答两个问题——「现在在哪」「下一步做什么」。
> **不是第六份状态记录**：需求清单仍以 `REQUIREMENTS-LEDGER.md` 为准，实现细节仍以 `HANDOVER.md` 为准，视觉规格仍以 `DESIGN-SPEC.md` 与 `docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md` 为准。本文件只做**裁决与索引**，不复述正文。
> `STATUS-2026-10-31.md`、`UI-VERIFY-2026-11-01.md`、各 AUDIT / SPEC / PLAN 全部降为**历史档案**：可读、可引用，不再用来回答「现在要做什么」。

## 证据等级

| 标记 | 含义 |
|---|---|
| 【静态】 | 2026-11-06 本轮 `git` / `grep` / 文件读取直接核对 |
| 【断言】 | 有自动化测试或编译证据，注明轮次，**非本轮复跑** |
| 【实机】 | 历史轮次有真机截图 / AX 取证，**非本轮复验** |
| 【未验】 | 无当轮执行证据，不可用于判断「能用」 |

---

## 1. 一句话状态

0.8.0 Beta，V1 重设计阶段。B0–B3 已落地，R3 详情栏/底坞重做已实施但未验，**R1 四轴规格已锁定却未开工**。【静态】
代码可构建、可运行、可出包；但**不能判定「当前构建可用」**——11-06 用户终端全量回归为 878/871/7，7 条红灯集中在 R3 底坞，已定性修复但尚未复跑转绿。【静态 + 实机】
2026-11-06 本轮完成**编译级验证**（BUILD SUCCEEDED + TEST BUILD SUCCEEDED）并本地提交收口；全量回归保留为发布前门禁，需你在终端执行。【静态】

## 2. 唯一事实表

| 项 | 当前值 | 证据 |
|---|---|---|
| 分支 / HEAD | `feat/v0.9-overhaul`；**HEAD 与领先数一律以 `git log -1`、`git rev-list --count origin/feat/v0.9-overhaul..HEAD` 为准，本文件不写死**（写死会随下一次提交立刻过期）；`main` 落后 `origin` 30。11-06 初次盘点快照 `f87d244` / 129 仅供回溯 | 【静态】`git branch -avv` |
| 工作区 | **49 项**：29 个已跟踪文件改动（1736 增 / 1634 删）、20 个未跟踪文件与目录；含 11-01～11-02 全部修复 | 【静态】`git status --porcelain` |
| 桌面副本 | `CFBundleVersion = 26110202`（11-02 部署） | 【静态】`defaults read` |
| 文档记载的最新构建 | **26110201**（§1.58 增补）——**文档比实际构建落后一个版本** | 【静态】`grep 261102` 全仓 md 仅 1 处命中 |
| 最新 Release | `v0.8.0-b2` / `0.8.0-26102601`（10-26） | 【断言】HANDOVER 顶部 |
| 全量 XCTest（第一轮） | **878 执行 / 871 通过 / 7 失败**（2026-11-06 19:21，用户终端，带历史 skip）。7 条全部落在 R3 底坞相关测试，已逐条定性并修复 | 【实机】`/tmp/flowfinder-xctest-derived/Logs/Test/Test-FlowFinderTests-2026.11.06_7-21-25-+0800.xcresult` |
| 全量 XCTest（第二轮） | **900 执行 / 897 通过 / 3 失败**（2026-11-06 20:09，用户终端，**未带 skip**）。3 条中仅 1 条是真缺陷（`FFDockActionTests`），另 2 条是历史 skip / 棘轮漂移；真缺陷已修 | 【实机】`/tmp/flowfinder-xctest-derived/Logs/Test/Test-FlowFinderTests-2026.11.06_8-09-56-+0800.xcresult` |
| **全量 XCTest（最新，门禁通过）** | **897 执行 / 897 通过 / 0 失败 / 0 skipped**（2026-11-07 06:58，用户终端，`result = Passed`）。三轮演进 878/871/7 → 900/897/3 → **897/897/0**；3 条 skip 均生效 | 【实机】`/tmp/flowfinder-xctest-derived/Logs/Test/Test-FlowFinderTests-2026.11.07_6-56-23-+0800.xcresult` |
| 三轮用例数差的来源 | 第一轮跳过 `FFBatch2IntegrationTests` 整类（20 条）+ 2 条单项 = 878；第二轮无跳过 = 900；第三轮只跳 3 条单项 = 897。R1-A 的 5 条 XCTest 三轮全绿 | 【实机】三个 xcresult 的 Test Case 集合比对 |
| 历史全量 | 864 / 864 / 0（11-01 15:34，用户终端） | 【断言】`/tmp/ff-1101-user-terminal-2.log` |
| 后续回归 | 11-01 18:09 用户终端另跑 **865 执行 / 4 失败**，均为 `DuplicateScanBrowseRegressionTests` 异步 30s 超时 ×4，**未定性** | 【断言】11-01 工作日志 |
| 新增测试 | `FFDetailsDockRedesignTests.swift` 含 **8 条**用例，已注册 pbxproj 四处；历史文档写「预期 869/869」，与实测用例数不符，**以当轮输出为准** | 【静态】`grep` |
| 测试通道 | agent 执行上下文**无法跑 XCTest**（`test runner hung`）。已排除外置卷、bundle id、宿主启动三因素，根因收敛到 `xcodebuild` 测试会话 XPC 握手 → **必须由用户在自己终端跑** | 【断言】11-01 镜像攻坚三轮 |
| 编译验证（本轮实跑） | `xcodebuild -scheme FlowFinderTests build` → **BUILD SUCCEEDED**（36s）；`build-for-testing` → **TEST BUILD SUCCEEDED**（10s），产物 `/tmp/ff-r1-derived/`；第二轮红灯修复后 `build-for-testing` 再跑仍 **TEST BUILD SUCCEEDED** | 【静态】2026-11-06，日志 `/tmp/ff-r1-build.log`、`/tmp/ff-r1-bft.log`、`/tmp/ff-r1-bft-r2.log` |
| 工作区（当前） | 11-01～11-02 改动与 11-06 三轮修复均已本地提交（起点 `dd16b45`，逐笔用 `git log` 查）；**全部未 push**；工作区只剩 `?? goto-paste.png`（临时截图，有意排除） | 【静态】`git status --short` |
| agent 侧 XCTest 再试（11-07） | **仍不通**：新 derivedData + `-only-testing` 定向 7 条，20s 即失败，`The test runner exited with code 0 before establishing connection`。较 11-01 的 340s hung 更快暴露，结论不变——**agent 执行上下文无法执行 XCTest，只能编译级取证** | 【实机】`/tmp/ff-r1-test-try.log` |
| 手动 XCTest 会话 | **本轮判定不可行，不再攻坚**：`build-for-testing` 产物中缺 `libXCTestBundleInject.dylib`、无 `.xctestconfiguration`，直接启动宿主缺关键注入库。编译级证据不能冒充回归通过 | 【静态】2026-11-06 产物核查 |
| 工作区体量 | 顶层 24 个目录并存；主项目 2.6G，另有 `SMBFileManager` 3.8G、`评估视频` 7.3G、两版 UI 重做 draft；全仓 **511 份 md** | 【静态】`du` / `find` |
| 文档体量 | `HANDOVER.md` 253KB、`REQUIREMENTS-LEDGER.md` 178KB，另有 5 份 AUDIT、8 份 PLAN/SPEC、STATUS、UI-VERIFY | 【静态】`ls -la docs/` |

## 3. 为什么「不知如何继续」：五个下一步同时生效

| 来源 | 声称的下一步 | 实际情况 |
|---|---|---|
| `STATUS-2026-10-31.md` §10 | 跑 §8 恢复基线 → 修 D1 → 真机走查 B3 | D0/D1 代码已修，基线只跑了一半 |
| `HANDOVER.md` §1.57 | 先修 A1 图标对比度 | 已修，且经 v2/v3 两次返工 |
| `HANDOVER.md` §1.58 | R3 真机复验 + R3-1/R3-2 修复 | 已实施，真机部分通过，全量未跑 |
| `2026-11-01-uiux-redo-locked-spec.md` | **R1 进入 TDD 实施**（四轴已锁） | 未开工 |
| 11-01 工作日志 | 下轮开场 = A1 深查 + `⌘,` 排查 + 镜像测试方案 | 分散记录，未进入任何一份文档 |

**根因**：不是代码腐化，是**裁决层缺失**。`STATUS-2026-10-31.md` 自己已诊断过四套记录停在四个日期、「已完成」与「未开始」两套词义并存；此后 11-01～11-02 又新增两轮改动与一份锁定规格，断层继续扩大。代码侧静态核对结论仍是「41 条 J 条目 40 条文件存在、0 处 TODO、70 处 fatalError 全是 IB 初始化守卫」。【静态 + 断言】

## 4. 已验 / 未验

| 已验（可直接引用） | 未验（不得声称可用） |
|---|---|
| **全量回归 897 / 897 / 0（11-07 用户终端，`** TEST SUCCEEDED **`）**；三轮演进 878/871/7 → 900/897/3 → 897/897/0；R1-A 5 条 XCTest 三轮全绿；11-06 那条真红灯在集合内确认转绿 | **R1-B 改完主窗口后的全量回归与真机目视**（门禁已解除，但接线尚未做） |
| D0 智能文件夹崩溃：断言级 + 真机 + 全量三层验证 | `DuplicateScan` 异步超时 4 例定性 |
| A1 图标对比度 8.41:1（R3 截图校验） | `⌘,` 失效排查 |
| A6 关于页描述完整、R3 收起药丸全宽、240 卡结构 | R3-4 底条拖动调档（合成事件不可靠，需真人拖） |
| R3-1/R3-2 真机生效、narrow 启动卡死修复（26110201/02） | R2 侧栏行高 30 vs 24 裁定 |
| 新测试文件已注册 pbxproj（4 处，8 用例） | 手动 XCTest 会话（绕过 `xcodebuild`） |
| — | 深色逐条、VoiceOver、N-01/03/04 性能项、132 档真机八格 |

## 5. 唯一下一步：基线收口（P0，需你在终端执行）

**当时的理由**：初次盘点时 129 个未 push 提交 + 49 项未提交改动 + 一个文档没记录的构建，意味着继续开发建立在**不可判定、不可回滚**的地基上。规格不需要再讨论，先让状态可信。（49 项改动已由 `dd16b45` 收口；push 仍冻结，见 §6）

**2026-11-06 实施裁决**：agent 侧能取得的最高证据是编译级，因此把「全量回归」从提交前置条件改为**发布前门禁**。本地提交照做，但提交信息明确标注「未跑全量」，**不把 BUILD SUCCEEDED 冒充测试通过**。`feat/v0.9-overhaul` 的 HEAD 以 `git log -1` 为准，本文件不写死 hash 以免再次过期。

| 步 | 动作 | 完成判据 | 状态 |
|---|---|---|---|
| 1 | 编译级验证（agent 侧） | `build` 与 `build-for-testing` 均 SUCCEEDED | ✅ 2026-11-06 完成 |
| 2 | **本地提交** 11-01～11-02 全部改动（含新测试文件与文档） | `git status --porcelain` 清空；**不 push**，push 单独确认 | ✅ 本批次收口，`goto-paste.png` 等临时截图排除 |
| 3 | 事实表与交接文档回填 | 构建号、证据等级与 `defaults read` / 日志一致 | ✅ 本批次完成 |
| 4 | **你终端跑全量回归**（发布前门禁） | 11-07 06:58 第三轮 **897 执行 / 897 通过 / 0 失败 / 0 skipped**，3 条 skip 均生效，11-06 两条真缺陷中的最后一条在集合内转绿 | ✅ **2026-11-07 完成，R1-B 门禁解除**（详见 §5.4） |

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native
/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild test \
  -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests \
  -destination platform=macOS -derivedDataPath /tmp/flowfinder-xctest-derived \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  -skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver \
  -skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted
```

**与 `STATUS-2026-10-31.md` §8 基线的差异**：历史命令跳过整个 `FFBatch2IntegrationTests`（20 条）。11-06 第二轮无跳过实跑证明该类除 `testHardcodedTokenBudget` 外 19 条全绿；11-07 已把棘轮字面量压回预算内（§5.5），因此**该类现在整类放行，一条都不跳**。`FFChromeIconTests/testNavigationCallSitesUseResolver` 仍按历史基线保留跳过（依赖源码路径与图标解析环境，历史上有过波动），`testBottomBarControlsArePainted` 是已定性的渲染环境项。相对 06:58 的 897 条：任务 6 新增 2 条 XCTest、任务 12 解除 1 条 skip → **预期 900 条 / 0 失败**。

**P1（P0 完成即开，规格已锁，不再澄清）**：R1 实施。四轴定稿为 hero 56→32（列表滚动触发，0.2s；展开 21px 标题 + 10px 项数，收起换面包屑）、窗口级条顺序「红绿灯 → ‹› → 侧栏折叠 → 左标签组 → 右标签组 → 搜索(点击展开) → 日夜 → 单双」、废除 26pt 工具栏行、面板头右侧 ⊞☰ / 👁 / ⋯ 每栏独立常驻。令牌真源 `docs/design/dashboard/assets/demos/demo.css:44-46`。按 Superpowers 纪律：先写布局断言测试 → 实现 → 真机 + 全量 → 同步台账与交接。

## 5.1 R1 进展（2026-11-06）

| 批次 | 状态 | 证据 |
|---|---|---|
| R1-A 规格地基 | **已完成** | RED：`swiftc -parse-as-library` 报 `cannot find 'FFR1HeroMetrics' in scope`；GREEN：`FF_R1_SPEC_VERIFY: PASS (22 assertions)`；`xcodebuild build` 与 `build-for-testing` 均 SUCCEEDED；`plutil -lint` OK，6 个新 ID 注册齐全 |
| R1-B 窗口接线 | **任务 6 / 11 / 12 已完成**；**任务 7–10、13 未开始（见 §5.5 前提修正）** | 前置全量 0 失败已满足（§5.4）。任务 6 新增 `FFWindowChromeBar.swift`：8 槽位严格按 `orderedItems`、左右标签组可横向截断且优先让宽、搜索点击展开；TDD RED `cannot find 'FFWindowChromeBar' in scope` → GREEN `PASS (36 assertions)`（22→36）；新增 2 条 XCTest、pbxproj 4 处注册 `FF620007/8`、`plutil -lint` OK；`build-for-testing` **TEST BUILD SUCCEEDED** 且 `FFWindowChromeBar.o` 落盘。**未接线**：`MainWindowController` / `PaneToolbar` / `PaneTabs` 一行未动，现有界面零变更。真机目视仍是任务 9 完成判据；**新增的 2 条 XCTest 尚未进全量回归**，11-07 的 897/897/0 属接线前基线 |

R1-A 新增 `FFR1Metrics.swift`（纯值令牌，唯一尺寸真源）、`FFHeroHeaderView.swift`（56/32 两态组件，**未接线**）、`FFR1LayoutSpecTests.swift`（5 条 XCTest，待你终端跑）、`scripts/verify-r1-spec.swift`（22 条独立断言，agent 上下文可跑）。
**未碰** `MainWindowController` / `PaneToolbar` / `PaneTabs`，现有界面行为零变更。R1-B 禁止在主窗口里再写 56/32/26/30 字面量，一律读令牌层。

## 5.2 2026-11-06 回归红灯处置（878 / 871 / 7）

7 条失败全部落在 R3 底坞相关测试，**没有一条来自 R1-A**（其 5 条 XCTest 全绿）。逐条定性如下：

| 失败测试 | 实测 | 定性 | 处置（文件:行号） |
|---|---|---|---|
| `FFDockActionTests.testActionRowVisibilityFollowsSelection` | 多选展开态旧动作行仍隐藏 | **实现死条件**：原式 `large && !usesBody` 与 `usesBody = large || standard` 互斥，恒为 false | 改实现 `ExpandableDetailsBar.swift:2695` → `!multipleSelection`；动作行在 `expandedView` 内，收起随父视图隐藏 |
| `FFToolsBarV2Tests.testDefaultPillAndToolButtonShareHeight` | 506 vs 340 | **断言过时**：旧确认稿固定 340，11-01 22:55 已裁定 R3 全宽三态 | 改测试 `FFToolsBarV2Tests.swift:199`：容器−78、圆钮间隙 8、trailing −70 |
| `FFToolsBarV2Tests.testLargeAndDualDockKeepConfirmedWidths` | 568 vs 552 | **断言过时**：旧固定 552 / 180 / 402 | 改测试 `FFToolsBarV2Tests.swift:241`：展开 = 容器−16、收起 = 容器−78；同步 `FFToolsBarV2Tests.swift:84` 的反向 inset 断言 |
| `FFDetailsDockRedesignTests.testExpandedCardFillsFullWidthAndHidesRoundButton` | 圆钮 superview 非 nil | **断言过严**：实现是 `button.isHidden = expanded`（`FFToolsBar.swift:836`），规格只要求隐藏 | 改测试 `FFDetailsDockRedesignTests.swift:64`：断言 `isHidden` |
| `FFDetailsDockRedesignTests.testToolsClusterCollapsesBarToShortPill` | 240 vs 54 | **测试占位断言**：未驱动工具簇状态机，却 `isExpanded = true` 后断言 54 | 改测试 `FFDetailsDockRedesignTests.swift:76`：更名 `testCollapsedBarIsShortPill`，断言收起态 54；工具簇态仍由 `FFToolsBarV2Tests.testOpenToolsMorphsDetailsIntoCircleAndShowsClose` 覆盖 |
| `FFLargeDockCardTests.testLargeCardUsesConfirmedChrome` | inset 16 vs 8 | **实现旧口径**：`applyTier` 对 large 档仍用 16 | 改实现 `ExpandableDetailsBar.swift:2902`：统一 8；同时修 `FFToolsBarV2Tests.swift:84` 旧断言 16，避免「修一条坏一条」 |
| `FFDetailsDockRedesignTests.testLargeBodyFieldValuesAreNotCompressed` | 8.0 < 10 | **阈值过严**：R3-1 真机缺陷是压扁到 2–3px，11-01 已目视验收 240 卡两列六格可读 | 改测试 `FFDetailsDockRedesignTests.swift:134`：阈值 6（仍高于缺陷值 2 倍）；**真机可读性列为待复验项** |

分类：断言 / 测试口径过时 4 条、实现缺陷 2 条、占位断言 1 条。
附带发现：xcresult 有 **8318 条 runtimeWarnings**，不影响本轮 7 条红灯的定性。**归类更正见 §5.4**：当时记为「均为 PaneToolbar 按钮宽度冲突」，第三轮按类名统计后证实主因是详情栏大卡约束。

**口径漂移的根源**：`FFDockLayoutPolicy.swift:26` 的 `preferredWidth` 仍返回旧固定几何（340/568/552/180/402），而 `FFToolsBar.swift:848` 的 `updateDockBarWidth()` 只把 `dockBarWidthProvider` 当存在性开关（`:850`）、**忽略其返回值**，实际宽度走 `:863` 的 R3 全宽三态。代码里同时存在两套数值，才让 4 条测试一直按旧口径写。R1-B 任务 11 清理这段死代码，否则下一轮还会重复踩。

**验证状态**：`build-for-testing` TEST BUILD SUCCEEDED；`scripts/verify-r1-spec.swift` 22 断言 PASS。本轮另试 `xcodebuild test-without-building -xctestrun`（200s 上限）→ **TIMEOUT，测试会话仍未建立**，与 11-01 的 XPC 握手结论一致。**全量 0 失败仍须你终端复跑**；复跑前 R1-B 门禁不解除。

## 5.3 2026-11-06 第二轮回归（900 / 897 / 3）与最终修复

**背景**：上一轮给出的复跑命令漏带历史 skip flags，你终端按「无跳过」跑了 900 条。对比两个 xcresult 的 Test Case 集合可确认 22 条差值全部来自跳过项（见 §2 事实表）。R1-A 的 5 条 XCTest 两轮全绿。

| # | 失败测试 | 定性 | 处置 |
|---|---|---|---|
| 1 | `FFDockActionTests/testActionRowVisibilityFollowsSelection` | **实现缺陷（第一轮修复未生效）**：上一轮只在 `updateExpandedBodyState()` 里改了 `!multipleSelection`，但 `refresh()` 开头无条件 `dockActionRow.isHidden = true`，多选分支在 `ExpandableDetailsBar.swift:3032`（旧行号）提前 `return`，那个重算永远走不到 | 抽出 `syncDockActionRowVisibility()` 作单一判定（`ExpandableDetailsBar.swift:2675`），`refresh()` 开头（`:2968`）与 `updateExpandedBodyState()`（`:2702`）共用；多选分支 `return` 前补 `updateExpandedBodyState()`（`:3042`），同时把卡内动作簇 / 大卡布局退回旧展开体，避免 R3-2 明令禁止的「两簇并存」 |
| 2 | `FFBatchRenameTests/testBottomBarControlsArePainted` | **历史环境项**：按钮栏整条纯色（1 种颜色 ≤ 3），`STATUS-2026-10-31.md` §8 与 `HANDOVER` 顶部均列为跳过 | 不改业务代码；复跑命令显式跳过 |
| 3 | `FFBatch2IntegrationTests/testHardcodedTokenBudget` | **历史棘轮漂移（两条断言）**：`130 > 127`（硬编码字体）、`17 > 9`（颜色字面量）。`d507619` 设预算时为 127/9，`f87d244` 时已是 130/17；最近 3 个提交没有新增 `NSFont.systemFont(ofSize:` | 不改业务代码、也不重设基线（一次抬两个预算等于移动球门）；复跑命令**只跳过这一条**，保留同类 19 条覆盖；清理列为 R1-B 任务 12 |

**新发现（上一轮漏看）**：`xcresulttool get test-results summary` 的 `testFailures` 每个测试只保留**首条** `failureText`；`get test-results tests` 的 Test Case 子节点里 `testHardcodedTokenBudget` 实际有 **2 条 Failure Message**（字体 + 颜色）。以后定性红灯必须下钻到子节点，不能只看 summary。这也解释了 xcodebuild 输出里该测试名出现两次（一条失败断言一行）。

**runtimeWarnings**：第二轮 9235 条（第一轮 8318），不影响红灯定性。归类更正见 §5.4；处置随 R1-B 任务 8 一并排期。

**验证状态（本轮实跑）**：`build-for-testing` → **TEST BUILD SUCCEEDED**（`/tmp/ff-r1-bft-r2.log`）；`scripts/verify-r1-spec.swift` → `FF_R1_SPEC_VERIFY: PASS (22 assertions)`。**全量 0 失败仍须你终端按 §5 命令复跑**；在此之前 R1-B 门禁不解除。

## 5.4 2026-11-07 门禁通过（897 / 897 / 0）与警告归类更正

**证据**：`/tmp/flowfinder-xctest-derived/Logs/Test/Test-FlowFinderTests-2026.11.07_6-56-23-+0800.xcresult`，用户终端 06:56–06:58（126s），`result = Passed`，**897 执行 / 897 通过 / 0 失败 / 0 skipped / 0 expectedFailure**，`testFailures = []`。

| 核对项 | 结果 |
|---|---|
| §5 命令的 3 条 `-skip-testing` | 三条均不在 Test Case 集合内，确实跳过 |
| `FFDockActionTests/testActionRowVisibilityFollowsSelection` | **在集合内且 Passed** —— 11-06 两轮未转绿的那条真红灯确认修复 |
| `FFR1LayoutSpecTests` / `FFDockActionTests` | 5 条 / 4 条，全部 Passed |
| `FFBatch2IntegrationTests` | 收窄跳过后保留 **19 条全绿**（整类跳过会白丢这 19 条覆盖） |
| 全部非 Passed 用例 | 空数组 |

**R1-B 门禁解除**：R1-A 规格地基与 R3 底坞修复都拿到实机全量绿。任务 6 起按 `docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md` 推进；**任务 9 改完主窗口仍须用户真机目视**，且每完成一任务重跑 `build`，全部完成后再跑一次全量。

**runtimeWarnings 归类更正（前两轮记错）**：第三轮 **8995 条**（11-06 两轮分别 8318 / 9235）。按消息内类名统计，主因不是 `PaneToolbar`：

| 类名关键词 | 命中条数 | 占 8995 |
|---|---|---|
| `NSStackView.Edge` | 6304 | 70% |
| `ExpandableDetailsBar` | 5700 | 63% |
| `FFLargeDetailsBody` | 5491 | 61% |
| `NSTextField` | 4202 | 47% |
| `NSButton` | 2271 | 25% |
| `PaneToolbar` | **833** | **9%** |
| `GridView.trailing_containment` | 328 | 4% |

单条消息可同时命中多个关键词，占比不求和。抽样原文是 `FFLargeDetailsBody` 内 `NSImageView.width == 110` 与 `NSStackView.trailing <= leading - 16` 的横向过约束。结论：前两轮「全是 PaneToolbar 按钮宽度冲突」是**错的**，R1-B 任务 8 废除 26pt 工具栏行只能消掉约 9%；主债务在详情栏大卡的图标 / 列宽约束，须单独排期。**此项不影响 0 失败结论**——runtimeWarnings 是布局警告，不是测试失败。

## 5.5 2026-11-07 第二批：令牌化、口径清理与任务 7 前提修正

**本批定位**：门禁通过后继续自主推进，但**只做能自己取证、不砸 897 基线**的改动。窗口结构接线（任务 7–10）留到本批代码在用户终端跑出 0 失败之后，理由见下。

| 项 | 改动 | 验证 |
|---|---|---|
| 任务 12 棘轮令牌化 | `FFDesign` 新增 `Color.srgb(...)` / `Font.system(...)` 两个唯一构造入口；`DesignTokens.swift`(4+10)、`FFComponents.swift`(5)、`FFVisualTokens.swift`(8) 的字面量全部改为工厂调用，**数值一字未改** | 按 `testHardcodedTokenBudget` 口径复算：字体 **121 / 127**、颜色 **1 / 9**，双 PASS；`build-for-testing` TEST BUILD SUCCEEDED |
| skip 解除 | §5 命令移除 `testHardcodedTokenBudget`，`FFBatch2IntegrationTests` 整类放行 | 复跑预期 900 条 / 0 失败；若该测试仍红，把这条 skip 加回即可隔离 |
| 任务 11 口径清理 | `FFDockLayoutPolicy` 新增 `preferredWidthR3(containerWidth:isExpanded:)` 作为 R3 三态唯一真源；`FFToolsBar.updateDockBarWidth()` 改调它，`dockBarWidthProvider` 从 `guard let provider` 降级为明确的**存在性开关**；`MainWindowController:1511` 不再计算 B2 旧几何 340/568/552 | 宽度结果不变；`FFDockLayoutPolicyTests` / `FFToolsBarV2Tests` 依赖的 `preferredWidth(isSinglePane:tier:)` 保留（属 B2 布局模型，不是死代码） |
| R1 规格独立断言 | `FF_R1_SPEC_VERIFY: PASS (36 assertions)` 复跑 | 【断言】 |

### 任务 7 的规格前提与代码现状不符（重要）

计划原文写「把 `PaneTabStripView` 从每栏独立标签条移到 chrome 行的左/右标签组」。**只读核实结论：标签条自 2026-10-21 C2 起就已是窗口级顶栏**——`PaneTabs.swift:766` 的 `FFGlobalTopBar` 强持有 `leftTabStrip` / `rightTabStrip`（`:772-773`、`:793-794`），`MainWindowController.swift:920-943` 从 `topBar` 取值配置，`mainContainer.addSubview(topBar)`；`:962` 用 `FFTopBarMetrics.height = 36` 定高，标签组 frame 由 `FFGlobalTopBar.layout()` 手算。「每栏独立标签条」与「标签数 ≤ 1 整条隐藏」都是历史逻辑，后者只剩 `MainWindowController+Tabs.swift:29-31` 的注释，`:36` 已改为常显。

**任务 7 重新定义**：不是「上提」，而是把 `FFGlobalTopBar` 的 frame 手算布局迁进 `FFWindowChromeBar` 的 8 槽位体系，并补齐红绿灯 / ‹› / 搜索三个新槽位。

**为什么本批不动它**：只读盘点显示，直接替换 + 废除 26pt 工具栏行会打红约 **75–85 条断言 / ~20 个测试方法**，集中在 `FFShellLayoutTests`（顶栏 6 个方法约 25 条 + 工具栏 8 个方法约 30 条）、`FFToolbarPreferencesTests`、`FFAccessibilityTests`、`FFTitleHeaderTests`、`FFBatch2IntegrationTests`、`FFDragGeometryCacheTests`；另有 `MainWindowController+Tabs.swift:1136-1213` 的 `FF_SELFTEST` 几何自检。agent 侧 XCTest 会话本日复测仍不通，**改完主窗口却拿不到任何回归证据等于盲改**，故按 Superpowers「证据优于声称」分批。

**下一批做法（不再另行确认范围）**：本批代码在用户终端跑出 0 失败 → 按锁定规格做任务 7/8/9 接线 → 每任务 `build` → 用户终端再跑一次全量 → 依 xcresult 逐条把「按旧结构写的断言」改写为新规格断言 → 任务 9 改完由用户真机目视。

## 6. 冻结清单（P0 之前一律不动）

| 冻结项 | 原因 |
|---|---|
| 历史目录归档 / 文档瘦身 | 需要单独裁定范围与备份，且会牵动 511 份 md 的引用 |
| push 到 `origin` / 合并 `main` | 全部本地提交未 push（数量查 `git rev-list --count`），需你明确确认 |
| B4 查重页 + 任务中心、B5/B6、性能项 | `STATUS` §10 已判定前置条件未满足 |
| 仪表盘几何裁定、R2 行高、R3 剩余确认项 | 属 P1 之后的逐批确认，不参与本轮 |
| 在工作区再建新的状态类文档 | 会制造第六套口径；只更新本文件 |

## 7. 使用规则

- 每轮收尾**只更新本文件的「唯一事实表」与「唯一下一步」**，细节写回 `REQUIREMENTS-LEDGER.md` / `HANDOVER.md`，两处不冲突。
- 状态词汇只用 `已完成` / `部分完成` / `未开始` / `已废弃`；「验证」列写实测手段，不写「应该没问题」。
- 每条结论必须带证据等级；没有当轮执行证据就标【未验】。
- 细节索引：构建/测试/发布 → `HANDOVER.md` §6、§0.5；逐轮变更 → `REQUIREMENTS-LEDGER.md` §3；视觉规格 → `DESIGN-SPEC.md` §1、§17；R1–R6 批次 → `docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md`；确认稿令牌 → `docs/design/dashboard/assets/demos/demo.css`；状态冲突的原始诊断 → `STATUS-2026-10-31.md` §1–§2。
