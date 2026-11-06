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
代码可构建、可运行、可出包；但**不能判定「当前构建可用」**——最后一次可信全量回归为 11-01 15:34 的 864/864，此后 11-01 晚间至 11-02 的改动未跑全量。【静态 + 断言】
2026-11-06 本轮完成**编译级验证**（BUILD SUCCEEDED + TEST BUILD SUCCEEDED）并本地提交收口；全量回归保留为发布前门禁，需你在终端执行。【静态】

## 2. 唯一事实表

| 项 | 当前值 | 证据 |
|---|---|---|
| 分支 / HEAD | `feat/v0.9-overhaul` / `f87d244`；领先 `origin` **129 提交未 push**；`main` 落后 `origin` 30 | 【静态】`git branch -avv` |
| 工作区 | **49 项**：29 个已跟踪文件改动（1736 增 / 1634 删）、20 个未跟踪文件与目录；含 11-01～11-02 全部修复 | 【静态】`git status --porcelain` |
| 桌面副本 | `CFBundleVersion = 26110202`（11-02 部署） | 【静态】`defaults read` |
| 文档记载的最新构建 | **26110201**（§1.58 增补）——**文档比实际构建落后一个版本** | 【静态】`grep 261102` 全仓 md 仅 1 处命中 |
| 最新 Release | `v0.8.0-b2` / `0.8.0-26102601`（10-26） | 【断言】HANDOVER 顶部 |
| 全量 XCTest | **864 执行 / 864 通过 / 0 失败**（11-01 15:34，用户终端） | 【断言】`/tmp/ff-1101-user-terminal-2.log` |
| 后续回归 | 11-01 18:09 用户终端另跑 **865 执行 / 4 失败**，均为 `DuplicateScanBrowseRegressionTests` 异步 30s 超时 ×4，**未定性** | 【断言】11-01 工作日志 |
| 新增测试 | `FFDetailsDockRedesignTests.swift` 含 **8 条**用例，已注册 pbxproj 四处；历史文档写「预期 869/869」，与实测用例数不符，**以当轮输出为准** | 【静态】`grep` |
| 测试通道 | agent 执行上下文**无法跑 XCTest**（`test runner hung`）。已排除外置卷、bundle id、宿主启动三因素，根因收敛到 `xcodebuild` 测试会话 XPC 握手 → **必须由用户在自己终端跑** | 【断言】11-01 镜像攻坚三轮 |
| 编译验证（本轮实跑） | `xcodebuild -scheme FlowFinderTests build` → **BUILD SUCCEEDED**（36s）；`build-for-testing` → **TEST BUILD SUCCEEDED**（10s），产物 `/tmp/ff-r1-derived/` | 【静态】2026-11-06，日志 `/tmp/ff-r1-build.log`、`/tmp/ff-r1-bft.log` |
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
| 全量 864/864（11-01 15:34 用户终端） | **11-01 晚～11-02 改动后的全量回归** |
| D0 智能文件夹崩溃：断言级 + 真机 + 全量三层验证 | `DuplicateScan` 异步超时 4 例定性 |
| A1 图标对比度 8.41:1（R3 截图校验） | `⌘,` 失效排查 |
| A6 关于页描述完整、R3 收起药丸全宽、240 卡结构 | R3-4 底条拖动调档（合成事件不可靠，需真人拖） |
| R3-1/R3-2 真机生效、narrow 启动卡死修复（26110201/02） | R2 侧栏行高 30 vs 24 裁定 |
| 新测试文件已注册 pbxproj（4 处，8 用例） | 手动 XCTest 会话（绕过 `xcodebuild`） |
| — | 深色逐条、VoiceOver、N-01/03/04 性能项、132 档真机八格 |

## 5. 唯一下一步：基线收口（P0，需你在终端执行）

**理由**：129 个未 push 提交 + 49 项未提交改动 + 一个文档没记录的构建，意味着继续开发建立在**不可判定、不可回滚**的地基上。规格不需要再讨论，先让状态可信。

**2026-11-06 实施裁决**：agent 侧能取得的最高证据是编译级，因此把「全量回归」从提交前置条件改为**发布前门禁**。本地提交照做，但提交信息明确标注「未跑全量」，**不把 BUILD SUCCEEDED 冒充测试通过**。`feat/v0.9-overhaul` 的 HEAD 以 `git log -1` 为准，本文件不写死 hash 以免再次过期。

| 步 | 动作 | 完成判据 | 状态 |
|---|---|---|---|
| 1 | 编译级验证（agent 侧） | `build` 与 `build-for-testing` 均 SUCCEEDED | ✅ 2026-11-06 完成 |
| 2 | **本地提交** 11-01～11-02 全部改动（含新测试文件与文档） | `git status --porcelain` 清空；**不 push**，push 单独确认 | ✅ 本批次收口，`goto-paste.png` 等临时截图排除 |
| 3 | 事实表与交接文档回填 | 构建号、证据等级与 `defaults read` / 日志一致 | ✅ 本批次完成 |
| 4 | **你终端跑全量回归**（发布前门禁） | 输出 0 失败；若 4 条 `DuplicateScan` 超时复现，记为环境类并单跑复核，不改业务代码 | ⬜ 待执行，命令见下 |

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native
/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild test \
  -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests \
  -destination platform=macOS -derivedDataPath /tmp/flowfinder-xctest-derived \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  -skip-testing:FlowFinderTests/FFBatch2IntegrationTests \
  -skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver \
  -skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted
```

**P1（P0 完成即开，规格已锁，不再澄清）**：R1 实施。四轴定稿为 hero 56→32（列表滚动触发，0.2s；展开 21px 标题 + 10px 项数，收起换面包屑）、窗口级条顺序「红绿灯 → ‹› → 侧栏折叠 → 左标签组 → 右标签组 → 搜索(点击展开) → 日夜 → 单双」、废除 26pt 工具栏行、面板头右侧 ⊞☰ / 👁 / ⋯ 每栏独立常驻。令牌真源 `docs/design/dashboard/assets/demos/demo.css:44-46`。按 Superpowers 纪律：先写布局断言测试 → 实现 → 真机 + 全量 → 同步台账与交接。

## 5.1 R1 进展（2026-11-06）

| 批次 | 状态 | 证据 |
|---|---|---|
| R1-A 规格地基 | **已完成** | RED：`swiftc -parse-as-library` 报 `cannot find 'FFR1HeroMetrics' in scope`；GREEN：`FF_R1_SPEC_VERIFY: PASS (22 assertions)`；`xcodebuild build` 与 `build-for-testing` 均 SUCCEEDED；`plutil -lint` OK，6 个新 ID 注册齐全 |
| R1-B 窗口接线 | **未开始（有门禁）** | 前置：你终端全量回归 0 失败 + 真机目视。任务 6–10 见 `docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md` |

R1-A 新增 `FFR1Metrics.swift`（纯值令牌，唯一尺寸真源）、`FFHeroHeaderView.swift`（56/32 两态组件，**未接线**）、`FFR1LayoutSpecTests.swift`（5 条 XCTest，待你终端跑）、`scripts/verify-r1-spec.swift`（22 条独立断言，agent 上下文可跑）。
**未碰** `MainWindowController` / `PaneToolbar` / `PaneTabs`，现有界面行为零变更。R1-B 禁止在主窗口里再写 56/32/26/30 字面量，一律读令牌层。

## 6. 冻结清单（P0 之前一律不动）

| 冻结项 | 原因 |
|---|---|
| 历史目录归档 / 文档瘦身 | 需要单独裁定范围与备份，且会牵动 511 份 md 的引用 |
| push 到 `origin` / 合并 `main` | 129 提交未验证，需你明确确认 |
| B4 查重页 + 任务中心、B5/B6、性能项 | `STATUS` §10 已判定前置条件未满足 |
| 仪表盘几何裁定、R2 行高、R3 剩余确认项 | 属 P1 之后的逐批确认，不参与本轮 |
| 在工作区再建新的状态类文档 | 会制造第六套口径；只更新本文件 |

## 7. 使用规则

- 每轮收尾**只更新本文件的「唯一事实表」与「唯一下一步」**，细节写回 `REQUIREMENTS-LEDGER.md` / `HANDOVER.md`，两处不冲突。
- 状态词汇只用 `已完成` / `部分完成` / `未开始` / `已废弃`；「验证」列写实测手段，不写「应该没问题」。
- 每条结论必须带证据等级；没有当轮执行证据就标【未验】。
- 细节索引：构建/测试/发布 → `HANDOVER.md` §6、§0.5；逐轮变更 → `REQUIREMENTS-LEDGER.md` §3；视觉规格 → `DESIGN-SPEC.md` §1、§17；R1–R6 批次 → `docs/superpowers/plans/2026-11-01-uiux-redo-locked-spec.md`；确认稿令牌 → `docs/design/dashboard/assets/demos/demo.css`；状态冲突的原始诊断 → `STATUS-2026-10-31.md` §1–§2。
