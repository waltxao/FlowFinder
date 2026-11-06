# FlowFinder 交接文档

> **2026-11-06 状态更正（唯一入口已迁移）**：本文件顶部及 §1.x 的版本号、回归数字均为各轮历史值，**当前状态的唯一入口是 `docs/CURRENT.md`**。本轮核实：桌面副本 `26110202`（11-02 部署，本文件 §1.58 只记到 26110201）、最后一次可信全量回归 864/864（11-01 用户终端）、`feat/v0.9-overhaul` 有 49 项改动未提交（**该 49 项已于 2026-11-06 由 `dd16b45` 一次性本地提交收口，随后 `c43360c` / `f50e51d` 续提交；当前状态一律以 `docs/CURRENT.md` 为准**）。历史章节保留不改，只作实现细节索引。

> **整理日期：** 2026-10-18（基线）· **2026-10-20 增补**（交互大改五轮，见 §1.5）· **2026-10-21 增补**（0.8.0 Beta 顶栏修复，见 §1.9）· **2026-10-22 增补**（第二轮整改见 §1.11；AX 行虚拟化见 §1.18；批量整理见 §1.21；UI 缺陷逐条修复见 §1.25–§1.26）· **2026-10-23 增补**（第四轮 UI/UX 审计 R4 全量修复，见 §1.27；接手复跑 + 四轮真机实测见 §1.28；缺陷修复 + macOS 26 液态玻璃适配见 §1.29）· **2026-10-24 增补**（详情栏重做见 §1.30；工具模块第一版见 §1.31，已被 §1.32 取代；药丸详情栏 + 独立圆形工具簇见 §1.32）· **2026-10-25 增补**（侧栏/搜索真机审计 + 两个导航缺陷修复 + 剩余测试项收口，见 §1.34）· **2026-10-26 增补**（v0.8.0-b2 发布，见 §1.35）· **2026-10-27 增补**（B0 可靠性批次 + 真机验收，见 §1.36）· **2026-10-28 增补**（B1 壳与标签系统，见 §1.37；B2 主窗口部分验收，见 §1.38）· **2026-10-30 增补**（底坞深色 A 见 §1.47；B2 深色走查见 §1.48–§1.49；**B3 标签系统见 §1.50；智能文件夹见 §1.51**）· **2026-10-31 增补**（B3 收口复跑与仪表盘/交接数据统一，见 §1.52；技能快照与接手指引见 §1.53；**完整交接指引见 §0**）· **2026-11-01 增补（第二次）**（**D0 智能文件夹崩溃 + D1 详情栏吞行已改代码，待全量验证**，见 §1.55）  
> **当前版本：** **0.8.0-26103101 Beta**（版本规则 `A.B.C-yymmddxx`，见 §1.11 D-09；**2026-10-24 起 `make build` 每次构建后自动覆盖桌面副本并重启**；桌面副本已于 2026-10-31 部署为 **26103101**，旧 26102804/26102901/26102902/26102903/26103001/26103002/26103003/26103004 备份在 `/tmp/ff-desktop-backup/`；**首启触发「可移除宗卷」TCC 弹窗，仍需用户点允许**）；**当前分支：`feat/v0.9-overhaul`（B2 已合并；B3 标签系统已本地提交 `9aba2e8..fb4faa6`，智能文件夹 `a32a2b3..19d5422`，均已收口；当前 HEAD `f87d244`；设计仪表盘 v1 已合并；132 校准 `79886b8`、列宽 `2340ae4`、工具栏单行 `6e23d52`、标题 32pt `8e39841`、滚动偏移 `8cc4209`、底坞深色 A `4e6341d` 已提交；未 push）**  
> **最新 Release：** <https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b2（0.8.0> Beta · 构建 0.8.0-26102601）  
> **本地路径：** `/Volumes/Iris-Data/文件管理系统/flowfinder-native`  
> **代码规模：** Swift 118 文件 / 46,900+ 行（2026-10-24 工具模块后，未逐个文件复核）；Rust 24 文件 / 13,529 行（不变）  
> **AI 资源快照：** `resources/ai-tools/`（2026-10-22 起；**2026-10-31 当前快照 `skills-2026-10-31/` 27 个 FlowFinder/macOS/设计/交付/Skill 维护类 Skill，988 KB，27/27 与 `~/.qoder-cn/skills/` diff 一致**；旧 `skills/` 15 个、`skills-2026-10-23/` 19 个标为历史），清单、按任务选 Skill 指引与运行时来源见 `resources/ai-tools/MCP-AND-SKILLS.md`——接手 Agent 的工具链从这里恢复  
> **验证基线（2026-10-31，B3 收口复跑）：** 全量 Swift **863 条执行 / 861 通过 / 2 条既有失败**（`/tmp/ff-final-full-regression.log`；失败为 `FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange` 与 `FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`，自 `3665842` 起既有，非 B3 引入；跳过 `FFBatch2IntegrationTests`、`FFChromeIconTests/testNavigationCallSitesUseResolver`、`FFBatchRenameTests/testBottomBarControlsArePainted` 三项环境/既有项）；B3 新增 200 条（663→863，含智能文件夹 94 条），其中 `/Volumes` watcher 纯函数测试 13 条。`make build` 产物 **0.8.0-26103101**；`/Volumes` 与主目录 watcher 在桌面副本启动日志中均进入 running（§1.50）。Rust **206 项**（未重跑）。历史基线：Swift 846/844（2026-10-30 智能文件夹 Task 5 当轮，`/tmp/ff-b3sf-regression.log`）、763/761（2026-10-30 B3 标签 Task 10 当轮，`/tmp/b3-t10-full.log`）、663（2026-10-28，`/tmp/ff-b3-full.log`）、542（2026-10-24）；**应用内自检 `FF_SELFTEST=1` 153 / 失败 0 + 布局压力 20 轮 0 失败**（2026-10-24 复跑，26102407 后未重跑）。**Release 包 `0.8.0-26102601`：CFBundleVersion 26102601、codesign 通过、DMG/ZIP sha256 校验 OK（2026-10-26）**。  
> **推送状态（2026-10-26）：** 历史 §1.x 中的「未提交 / 未推送」均为当轮状态；R-25…R-39 与本轮修复已推送到 `origin/feat/v0.9-overhaul`（功能提交 `1ccba73`），并随 `v0.8.0-b2` 快进 `main`（发布提交与 tag 见 §1.35）。**2026-10-27 起 B0 在 `feat/v1-b0` 上按任务本地提交（Task 1–7），未 push；2026-10-28 本地 ff 合入 `feat/v0.9-overhaul`（HEAD `a3986e6`）并删除 `feat/v1-b0`，仍未 push。B1 在 `feat/v1-b1` 上按 T1–T7 本地提交，2026-10-28 本地 ff 合入 `feat/v0.9-overhaul`（HEAD `e876e10`）并删除 `feat/v1-b1`，仍未 push。**&#x42;2 在 `feat/v1-b2` 上按 T1–T6 本地提交，底坞展开卡片仍有一个未解视觉缺陷，暂未合并。\**

本文档是**唯一交接入口**。产品定义看 `PRODUCT.md`，视觉看 `DESIGN-SPEC.md`，  
验收看 `ACCEPTANCE.md`，功能清单看 `REQUIREMENTS.md`。

> **同步纪律（2026-10-21 起，强制）：** 每次代码 / 行为 / 版本修改，必须在**同一轮**更新  
> `REQUIREMENTS-LEDGER.md`（ID、状态、验证证据）与本文件（当前版本、验证基线、§1.x 轮次、未验项）；  
> 需要时同步 `SPEC-*.md` / `PLAN-*.md` / `CHANGELOG.md`。**没有更新这两份文档视为任务未完成。**  
> 只认当次实测数字，不复用旧数字。历史章节 §1.5–§1.10 中的 190 / 258 / 282 / 135 / 335 / 164 是当轮实测值；  
> **当前基线以顶部「验证基线」一行为准**（不在本段重复数字）。

---

## 0. 交接指引（先读这一节）

> **适用对象**：第一次接手 FlowFinder 的工程师或 Agent。  
> **交接快照**：2026-11-01（真机走查更新）· `0.8.0-26103101` · 分支 `feat/v0.9-overhaul` · HEAD `f87d244` · 桌面副本 `26103101` · 最新 Release `v0.8.0-b2`（`26102601`）。  
> **唯一入口**：本文件。需求状态的唯一清单是 `docs/REQUIREMENTS-LEDGER.md`；不要另建交接文档。

### 0.1 一句话交接

FlowFinder 是一个 macOS 原生双面板文件管理器（Swift/AppKit UI + Rust core FFI），当前处于 0.8.0 Beta 的 V1 重设计阶段。B0–B3 已落地并本地提交（B2/B3 仍有未验项），B4 查重与任务中心尚未开始。代码可构建、可运行、可出包；全量 XCTest 当前为 **864 执行 / 864 通过 / 0 失败**（2026-11-01，用户终端）。

> **✅ P0 已收口（2026-11-01 接手轮）**：零条件智能文件夹崩溃（`NSMetadataQuery (FALSEPREDICATE)`）**已修复并三层验证**——断言级（单文件实测 + 对照组复现）、真机（26110101 点击显示空结果页）、全量（864/864）。D1 详情栏吞行同轮修复收口。详见 §1.55。
> **接手者注意**：① 全量 XCTest 在 agent 环境跑不了（`test runner hung`），必须由用户在自己终端按 §0.5 执行（约 100s）；② GUI 测试凡触 `UserDefaults.standard` 都隐式依赖真机使用痕迹——判断测试为何变红先 `defaults read com.flowfinder.native`；③ B4 查重与任务中心是下一批次。

### 0.2 先读顺序（约 45 分钟）

| 顺序 | 文档                                                                                                                                    | 重点                     |
| -- | ------------------------------------------------------------------------------------------------------------------------------------- | ---------------------- |
| 1  | 本文件 §0、§1、§6、§7、§8、§11                                                                                                                | 当前状态、构建/测试、平台坑、债务、接手清单 |
| 2  | `docs/REQUIREMENTS-LEDGER.md` §0、§2.5 C、§3 最近 10 条                                                                                    | 当前基线、发布/工作区状态、逐轮变更     |
| 3  | `docs/PRODUCT.md`、`docs/DESIGN-SPEC.md` §1、`docs/ACCEPTANCE.md`                                                                       | 产品取舍、视觉基准、验收口径         |
| 4  | `docs/superpowers/specs/2026-10-30-b3-tags-design.md`、`docs/superpowers/plans/2026-10-30-b3-tags.md`、`2026-10-30-b3-smart-folders.md` | B3 标签与智能文件夹的设计、任务、勘误   |
| 5  | `resources/ai-tools/MCP-AND-SKILLS.md` §六                                                                                             | 按任务选 Skill；本机工具链恢复方式   |
| 6  | `docs/design/dashboard/index.html`                                                                                                    | UI 设计仪表盘；模块差距与证据       |

### 0.3 当前状态（只认这份快照）

| 项          | 当前值                                                                                                                                                           |
| ---------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 版本 / 构建    | `0.8.0-26110101 Beta`；桌面副本已部署 26110101（含 D0/D1 修复；旧包备份 `/tmp/ff-desktop-backup/FlowFinder-26103101.app`）                                                |
| 分支 / HEAD  | `feat/v0.9-overhaul` / `f87d244`；本地领先 origin，未 push（工作区含未提交的 D0/D1 修复 + 4 个测试修复）                                                                  |
| 最新 Release | `v0.8.0-b2`，构建 `0.8.0-26102601`（2026-10-26）                                                                                                                   |
| 全量 XCTest  | **864 执行 / 864 通过 / 0 失败**（2026-11-01 15:34 用户终端复跑，`/tmp/ff-1101-user-terminal-2.log`）。原 2 条既有失败已修（§1.55），另有 4 个测试文件偏好受控化修复 |
| 既有失败       | **已清零**。原 2 条（`testTypeSpecificRowsSurviveRepeatedRearrange`、`testExpandedInfoScrollsInsteadOfHidingRows`）随 D1 修复转绿；全量首跑暴露的 6 失败为共享偏好域污染 ×3 + 断言过时 ×1，已修（§1.55 第五次增补） |
| **P0 崩溃**   | **已修复并验证（2026-11-01 接手轮，构建 26110101）**：①断言级——真实代码区间单文件编译实测 `NSMetadataQuery` 完整接受修复谓词（含 `start()`），对照组精确复现 crash.log 同文异常；②真机——点击零条件智能文件夹显示空结果页「没有匹配项」，不再退出（§1.55 第四次增补） |
| 全量复跑能力   | **agent 环境不可用**（4 次尝试 0 用例：沙箱 2 次 + 非沙箱 Bash 2 次，均 `test runner hung before establishing connection`）——**全量必须由用户在自己的终端按 §0.5 跑**（用户终端实测约 100s）。本轮日志 `/tmp/ff-1101-full-regression.log`、`/tmp/ff-1101-user-terminal{,-2}.log` |
| 全量跳过项      | `FFBatch2IntegrationTests`、`FFChromeIconTests/testNavigationCallSitesUseResolver`、`FFBatchRenameTests/testBottomBarControlsArePainted`（环境/既有项）                |
| 应用内自检      | 153 项 + 20 轮布局压力 0 失败（2026-10-24，未重跑）                                                                                                                         |
| Rust       | 206 项（未重跑）                                                                                                                                                    |
| B3 状态      | 标签系统与智能文件夹已收口；真机 UI/深色/AX、SMB 未索引、TCC `/Volumes` 逐文件事件仍未验                                                                                                     |
| 下一批次       | **B4 查重页 + 任务中心标签页**；之后 B5 设置/欢迎/预览/Sheets/五状态，B6 可访问性/10k 性能/回归                                                                                              |

### 0.4 第一天接手清单（按顺序执行）

1. **只读体检**：`git status --branch --short`、`git log --oneline -5`。确认未提交文件、ahead 状态与 HEAD；不要清理未知改动、不要 stash 用户工作区。
2. **读文档**：按 §0.2 顺序读；先读本文件 §1.50/§1.51 的 B3 未验项，再决定要不要动代码。
3. **确认版本**：`make version`；`plutil -extract CFBundleVersion raw ~/Desktop/FlowFinder.app/Contents/Info.plist` 应为 `26103101`。
4. **跑全量测试**：不要跑 `make swift-test`（内含 `pkill`，会杀掉用户正在用的实例）。使用 §0.5 的 xcodebuild 命令，跑完还原预编译 Rust 库。
   > **2026-11-01 第二次更新**：此前记的 2 条既有失败（详情栏两条）本轮已改代码修 D1，
   > **预期转绿**。若仍红，说明 §1.55 的修法无效，先看 §1.55 的「验证要点」再动手。
   > **沙箱内跑不了**（`test runner hung`），必须在非沙箱终端执行。
5. **启动桌面副本**：双击 `~/Desktop/FlowFinder.app`。确认版本走 **`设置 → 关于`**，应显示 `版本 0.8.0-26103101 Beta`。
   > **2026-11-01 更正**：此前写「确认**侧栏版本标签**」是错的——`SidebarView.swift` 里已无任何版本标签，
   > AX 树中侧栏只有「个人收藏 / 位置 / 标签 / 智能文件夹」。按旧步骤会找不到而误以为启动错包。
   > `F-11` 因此只满足「关于页」一半，侧栏一半失效（见 `docs/STATUS-2026-10-31.md` §4.1）。

   首启可能弹「可移除宗卷」TCC 提示，**不要代用户点击系统弹窗**。
6. **走主旅程**：双栏导航 / 跨栏复制 / 标签筛选 / 搜索 / Quick Look；再走 B3：标签管理、规则、智能文件夹、只读结果页、SMB 会话降级。
7. **对照基线**：任何新失败先与 §0.3 的 2 条既有失败区分；不要把手动操作异常直接写成代码回归。
8. **汇报后再改代码**：先向用户报告「当前基线 / 差异 / 建议」，确认范围后再进入设计或实现。

### 0.5 验证命令卡

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native

# 版本与桌面副本
make version
plutil -extract CFBundleVersion raw ~/Desktop/FlowFinder.app/Contents/Info.plist

# 全量 XCTest（约 95s；跳过 3 项环境/既有项）
/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild test \
  -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests \
  -destination platform=macOS -derivedDataPath /tmp/flowfinder-xctest-derived \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  -skip-testing:FlowFinderTests/FFBatch2IntegrationTests \
  -skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver \
  -skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted

# xcodebuild 会重写预编译 Rust 库；跑完必须还原，避免把二进制改动带进提交
git restore --source=HEAD -- \
  FlowFinder/FlowFinder/Libraries/libflowfinder_core.a \
  FlowFinder/FlowFinder/Libraries/libflowfinder_core.dylib
```

> `make build` 会递增构建号并自动覆盖/重启 `~/Desktop/FlowFinder.app`；只做测试或小改时优先用 xcodebuild。`make demo` 会再次递增构建号，`make build` 后不要接着跑。

### 0.6 工作方式（用户长期约定）

1. **一次一问**：执行前先问，一次只问一个；追问到 99% 信心再动手。
2. **可视化确认**：凡用户可见的布局/交互/设置取舍，先做 1:1 可切换 HTML 对比稿；不要只用文字选项。
3. **TDD**：先写失败测试看到红，再写最小实现变绿；跑相关测试与全量回归。
4. **SDD / 子代理**：多任务实施按 SDD 拆分；子代理必须用 `flowfinder-sdd-build-isolation` 的 xcodebuild 隔离方式，避免递增构建号或杀用户实例。
5. **文档同轮**：改代码/测试/版本/行为，同一轮更新 `REQUIREMENTS-LEDGER.md` 与本文件；行为或版本变化同步 `CHANGELOG.md`；UI/版本数据同步设计仪表盘。
6. **不主动 commit / push**：默认只改工作区；用户明确要求才提交或推送。提交前还原 xcodebuild 重写的预编译库。
7. **不碰用户实例**：真机验证优先用独立 Bundle ID 副本；绝不代点 TCC/系统弹窗；绝不跑会 `pkill` 用户的命令。
8. **不碰用户数据**：测试只用临时目录与合成 `.savedSearch`；不要读写用户真实 `~/Library/Saved Searches`，不要删除用户文件。

### 0.7 代码与文档地图

| 区域                    | 入口                                                                                                                   |
| --------------------- | -------------------------------------------------------------------------------------------------------------------- |
| 窗口 / 双栏 / 底坞          | `FlowFinder/FlowFinder/UI/MainWindowController*.swift`、`PaneState.swift`、`FileListView.swift`                        |
| 侧栏 / 标签条              | `SidebarView.swift`、`PaneTabs.swift`、`FFPaneContentHostView.swift`                                                   |
| 标签系统                  | `Model/TagSystem.swift`、`Model/TagRules.swift`、`UI/FFTagManagerPage.swift`、`UI/FFTagManagerSheets.swift`             |
| 智能文件夹                 | `Model/SmartFolder.swift`、`UI/FFSmartFolderSheets.swift`、`SidebarView.swift`、`PaneState.swift`                       |
| FSEvents / `/Volumes` | `App/AppDelegate.swift`、`Service/FFVolumesFSEventsWatcher.swift`                                                     |
| Rust core             | `rust-core/`（B3 未改 Rust；见 §3、§7.3）                                                                                   |
| 测试                    | `FlowFinder/Tests/FlowFinderTests/`；B3 重点 `TagSystemTests`、`TagRuleTests`、`SmartFolderTests`、`FFVolumesWatcherTests` |
| 文档                    | 本文件、`REQUIREMENTS-LEDGER.md`、`PRODUCT.md`、`DESIGN-SPEC.md`、`ACCEPTANCE.md`、`REQUIREMENTS.md`                         |
| 设计仪表盘                 | `docs/design/dashboard/`（`data.js` 为模块/证据数据）                                                                         |
| AI 工具链                | `resources/ai-tools/MCP-AND-SKILLS.md`（当前快照 `skills-2026-10-31/`）                                                    |

**交接物清单**

| 交接物     | 位置 / 状态                                                                                            |
| ------- | -------------------------------------------------------------------------------------------------- |
| 源码与分支   | `/Volumes/Iris-Data/文件管理系统/flowfinder-native`，`feat/v0.9-overhaul`，HEAD `f87d244`（本地 ahead，未 push） |
| 桌面可运行副本 | `~/Desktop/FlowFinder.app`，`0.8.0-26103101`                                                        |
| 旧版备份    | `/tmp/ff-desktop-backup/`（`/tmp` 可能被系统清理，长期留存需自行转存）                                                |
| 全量测试证据  | `/tmp/ff-final-full-regression.log`（863/861/2）；同目录可查 B3 轮次日志（`/tmp` 可能被清理，重要日志请转存）                 |
| 需求与交接   | `docs/REQUIREMENTS-LEDGER.md`、本文件                                                                  |
| 设计仪表盘   | `docs/design/dashboard/`（`data.js`、证据、模块清单）                                                        |
| 设计与计划   | `docs/design/mocks/`、`docs/superpowers/specs/`、`docs/superpowers/plans/`                           |
| AI 工具链  | `resources/ai-tools/skills-2026-10-31/`（27 个，27/27 diff 一致）                                        |
| 发布资产    | GitHub Release `v0.8.0-b2`（`26102601`）；当前开发构建 26103101 未发布                                         |
| SDD 工作区 | `.superpowers/sdd/2026-10-30-b3-tags/`、`.../2026-10-30-b3-smart-folders/`（gitignored，本地证据与裁定）      |

> 不含：用户真实文件、个人收藏、真实 `~/Library/Saved Searches`、TCC 授权状态、`/tmp` 之外的临时副本。这些属于用户环境，接手时不要清理或覆盖。

### 0.8 风险与坑（交接必读）

- **TCC 可移除宗卷**：未授权时 `/Volumes` 读写可能超时，桌面副本可能显示读取失败；不要把它当代码回归，也不要代点授权。
- **智能文件夹格式**：必须是 XML plist + `FinderInfo`（32 字节，byte[9]=0x10）并放在 `~/Library/Saved Searches`；binary plist 或无 FinderInfo 会被 Finder 当普通文件。外部非无损 `.savedSearch` 改名走字节级移动，不要重写。
- **标签 xattr**：唯一数据源是 `com.apple.metadata:_kMDItemUserTags`；Finder 索引映射是 1 灰、2 绿、3 紫、4 蓝、5 黄、6 红、7 橙，不要再用旧的反向映射。旧 `com.flowfinder.tags` 只作迁移来源。
- **全量测试的 2 条失败**：详情栏两条是既有失败，不是 B3 回归；修它们要单独开轮并先复现。
- **构建副作用**：`make build` 递增版本并覆盖桌面副本；xcodebuild 重写 `Libraries/libflowfinder_core.{a,dylib}`，提交前必须还原。
- **已知未修小问题**：外部删除已选目录后详情栏可能残留已删项；末项「下移」菜单未置灰。验证时不要误判。
- **仪表盘证据版本**：部分模块截图来自 26102804/26103001/26103002/26103004，与当前 26103101 不一致会触发过期提示；这是真实证据版本，不要为了消除提示伪造版本号。


### 0.9 交接验收（下一位接手者自检）

- [ ] 能说出当前版本、HEAD、桌面副本、最新 Release 与全量测试基线。
- [ ] 能复现 863/861/2，并指出 2 条既有失败与 3 项跳过。
- [ ] 能启动桌面副本并确认版本标签；知道 TCC 弹窗不能代点。
- [ ] 能找到标签系统、智能文件夹、FSEvents 的代码与测试入口。
- [ ] 能说明 B3 已完成范围与未验项；知道下一批次是 B4。
- [ ] 知道改代码必须同轮更新台账/交接/仪表盘，且默认不 commit/push。
- [ ] 知道 `make build`、`make demo`、`make swift-test`、xcodebuild 的副作用与隔离方式。

### 0.10 每轮交接结束前

1. 更新本文件顶部「当前版本 / 验证基线」与对应 §1.x 轮次。
2. 更新 `REQUIREMENTS-LEDGER.md` §0 与 §3 变更记录。
3. 行为/版本变化同步 `CHANGELOG.md`；UI/版本数据同步设计仪表盘。
4. 若使用/更新了 Skill，同步 `resources/ai-tools/skills-2026-10-31/` 与 `MCP-AND-SKILLS.md`，并跑 `diff -rq`。
5. 记录未验项、已知限制、下一步；没有实测证据的内容不要写成「已完成」。

---

## 1. 一句话现状

能日常使用的双面板文件管理器；当前 **0.8.0 Beta（构建 `0.8.0-26103101`，分支 `feat/v0.9-overhaul`，HEAD `f87d244`）**，最新 Release **`v0.8.0-b2`**（构建 26102601）。  
2026-10-30–31 完成 B3：Finder 7 色 + 原生 xattr 单源、标签管理页、规则与历史撤销、FSEvents 外部改名同步（含 `/Volumes`）、SMB 会话降级；`.savedSearch` 智能文件夹 + Spotlight 只读结果页。  
XCTest 全量 **863 条执行 / 861 通过 / 2 条既有失败**（2026-10-31，日志 `/tmp/ff-final-full-regression.log`），自检 **153 + 20 轮**（2026-10-24，未重跑），Rust **206**（未重跑）。  
结构债务（巨型文件、双真值源）仍保留；B4 查重与任务中心未开始。推送与发布记录见台账 §2.5 C 和 §1.35。

### 1.5 2026-10-20 交互大改（五轮，接手必读）

今天在 v0.9 分支上完成五轮重做，规格 `docs/SPEC-2026-10-20.md`（§1.1–§1.14），  
**逐条台账 `docs/REQUIREMENTS-LEDGER.md`（R-01..R-14，含验证证据分级）**。  
CHANGELOG「未发版」段有完整记录。六个新模块：

| 新文件                            | 职责                                                                                  |
| ------------------------------ | ----------------------------------------------------------------------------------- |
| `UI/FFInteractionPolicy.swift` | **交互决策表**（区域 4 种 × 状态 4 维 → 意图 6 种，纯函数可穷举）——「按下去发生什么」的唯一真相源                         |
| `UI/FFRegionResolver.swift`    | 视图自我声明区域（`FFRegionAware`）→ 统一翻译成意图                                                  |
| `UI/FFPaneDrag.swift`          | 标签级跨窗口拖拽（窗口级 local monitor 自管；**不用 NSDraggingSession**——标签条在标题栏带内，mouseDown 会被系统先抢） |
| `UI/FFListColumns.swift`       | 列表列定义 / 可见性与列宽持久化 / 三个开列入口 / Finder 说明缓存                                            |
| `UI/FFWindowShape.swift`       | 窗口 12pt 连续曲率圆角（`cornerCurve = .continuous`；**CAShapeLayer 遮罩会让整窗空白，勿再试**）           |
| `UI/FFPaneModeAnimator.swift`  | 单双面板切换过渡（0.36s 弹性；面板本体无位移动画，NSSplitView 限制）                                         |

**交互模型速记**（详见台账 R-01/R-08/R-11）：

- **拖窗口** = 侧栏空白 + 标签条空白（卡片留白已移出白名单，只做调宽把手）
- **拖标签** = 搬这个标签：条内 20pt 缓冲重排；出缓冲 1:1 标签浮层；  
  落点分流（标签条=并入 / 操作区=单栏拆双栏·双栏并入 / 窗口外=新窗口）；  
  源面板搬空 → 面板折叠（跨窗口则源窗口关掉）
- **新面板按落点侧**（拖右出右、拖左出左），窗口向该侧加宽并钳制到屏幕内
- 调宽把手 = 中缝/侧栏缝的卡片外沿 ±6pt（标题带以下），优先级高于一切手势

**当日修掉的三个高危 bug**（复现手法记在台账/日志，勿回归）：

1. **点击失效（含全系统）**：press 类手势绝不能消费 mouseDown——吞掉后拖出窗口外  
   松手 mouseUp 回不来，系统认为鼠标还按着，**整个 OS 的点击都失灵**
2. **启动卡顿 1–2 分钟**：渲染路径禁止同步 xattr（`cachedTags` 只读缓存 +  
   预热完成后广播刷新），冷启动 → 内容就绪 4 秒
3. `addGlobalMonitorForEvents` **需要辅助功能权限**，本机未授予——别指望它兜底

**遗留（台账标明）**：① 面板切换「真位移」未做（裁定走自管布局，单独一轮）；  
② 跨窗口拖拽手感需人工复验（合成事件三重干扰：CGEvent y 为屏幕顶部原点 /  
TCC 弹窗 / 窗口遮挡）；③ 标签重命名、AI 整理卡等旧债务不变。

### 1.6 2026-10-20 回归修复与测试护栏（第六轮）

用户实测暴露的四个回归，**先写失败测试再修**；XCTest 通道实测可用  
（新增 18 条，修前 19 处失败，修后 162 条全绿）。

| 回归                          | 根因                                                          | 修法                                                                                                      | 护栏                                  |
| --------------------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------------------- | ----------------------------------- |
| 单标签拖回自己的标签条 → 出现「占位 + 标签」两个 | `PaneTabsStore.add/insert` 不清理只剩占位的列表                       | `removeLonePlaceholder()`：真实标签进来前清掉占位                                                                   | `PaneTabsStorePlaceholderTests` 4 条 |
| 拖出的新窗口继承当前双栏模式，右侧多一个空占位     | `detachTabToNewWindow` 用默认初始化，读全局 `single_pane_mode`        | `MainWindowController(startsWithSinglePane: true, showImmediately: false, runsSelfTests: false)`，装配完再显示 | 自检 ⑥（拖出新窗为单栏）                       |
| 标签条 20pt 缓冲内重排失效 / 指示线错位    | 判定与指示线在 stack / strip / window 三套坐标间混用                      | 抽出纯函数 `FFTabReorder.insertionIndex`；两处都先转到 strip 坐标                                                     | `FFTabReorderTests` 3 条             |
| 侧栏行、标签条按钮、发现药丸点不动           | 控件在 `.window` / `.title` 内被解析成 `dragWindow`，mouseDown 被当拖窗口 | `FFAreaResolver` 遇 `NSControl` / 点击手势只对 `.window` / `.title` 短路；`.panel` / `.tab` 保留（否则文件列表上的落点会丢）      | `FFAreaResolverControlTests` 6 条    |

顺带修掉：按压反馈取错面板侧（按命中视图反查 `paneSide(containing:)`）；  
窗口拖动加 4pt 阈值、未超阈值时 mouseUp 放行（标签条空白点击不再被吞）。  
另加 `FFInteractionPolicyTests` 5 条锁定决策表既有行为（缓冲内重排 / 出缓冲搬标签 /  
标题与窗口拖动 / 面板按压 / 把手优先），合计 18 条。  
测试文件：`FlowFinder/Tests/FlowFinderTests/InteractionRegressionTests.swift`。

**仍未验**：物理拖拽手感（同上三重干扰）、桌面副本上的控件点击。  
决策表里 `sidebarVisible` / `singlePane` 两个维度与 `.activateTab` /  
`.marqueeSelect` / `.handledByControl` 三个意图目前是「有定义、无消费」，  
清理留到真位移那一轮一起做。

### 1.7 2026-10-20 标签拖拽重做（第七轮，路线 B）

用户实测反馈：**拖标签/拖窗口严重卡顿；标签拖拽“感觉被改废了”**。审查确认：

- 单栏落点走错侧：`operationSide()` 单栏直接返回 `activePane`。
- 兄弟标签被清空：`acceptTabIntoPane()` 用 `replaceAll([session])` 覆盖活动面板。
- 自检 ③ 直接传 `side:`，绕过真实落点判定，所以全绿也测不到。
- 插入线每事件改 Auto Layout 约束 → 整窗布局失效 → `FileListView.layout → applyColumnFit → rebuildColumns`，一次真实拖动采样中主线程活跃样本 74% 落在这条链。
- 拖动每事件全窗口 hitTest、浮层 `orderFront`、高亮重绘；窗口拖动逐事件 `setFrameOrigin`，绕过系统合并。
- `updatePaneUI` 每次状态发射 reload 两个列表 + 同步 `attributesOfFileSystem`；每窗口鼠标监视器 deinit 不移除。

重做落地（详见 `SPEC-2026-10-20-DRAG-REDO.md` / `PLAN-2026-10-20-DRAG-REDO.md`）：

| 新模块                            | 职责                                                         |
| ------------------------------ | ---------------------------------------------------------- |
| `UI/FFDropResolver.swift`      | 纯落点决策：reorder / merge / split / newWindow / returnToSource |
| `UI/FFDragGeometryCache.swift` | 每窗口屏幕坐标几何；按 `NSApp.orderedWindows` 前到后排序                   |
| `UI/FFDragOverlay.swift`       | 完整胶囊浮层 + 1px 描边；frame-based，不参与 Auto Layout                |
| `UI/FFPaneDrag.swift`          | 60Hz 帧调度、几何快照、resolver 接入；窗口拖动改 `performDrag`              |

已确认行为：单栏拖右半 → 新面板在右、原面板保留其余标签；目标单栏拆双栏保留目标标签；  
窗口内无效区域（侧栏/红绿灯/标题空白/“+”）→ 回原位、不新建窗；最后标签允许拖出，  
无窗口时 Dock 点击重开；跨窗口标签条按指针左右半插入。

**验证**：`make swift-test` **190 条 0 失败**；`FF_SELFTEST=1` **135 项 0 失败**  
（拖拽 10 步 + 决策表 71 + 区域 7 + 行为 4 + 焊接 21 + 外壳 22）。  
**未验**：真实拖拽 60fps 采样、活动标签浮层/窗口拖动手感（合成事件在本机仍不可靠）。  
窗口拖动默认走原生 `performDrag`；`FF_NATIVE_WINDOW_DRAG=0` 回退到 60Hz 自管拖动。

### 1.6 2026-10-21 UI/UX 与结构整改（UIUX-REDO，历史）

> **布局/视觉部分已被 §1.7 取代；** `PaneStore`/`MetadataService`/任务/工具/性能层继续保留。

规格 `docs/SPEC-2026-10-20-UIUX-REDO.md`（D-01..D-12），计划  
`docs/PLAN-2026-10-20-UIUX-REDO.md`（Task 1–11）。本轮按「原地绞杀」分片落地，  
不提交、不推送，全部改动留在工作区。

**已落地模块**

| 模块    | 文件                                                                                                                                   | 作用                                                  |
| ----- | ------------------------------------------------------------------------------------------------------------------------------------ | --------------------------------------------------- |
| 视觉常量  | `UI/FFVisualTokens.swift`、`UI/FFContrast.swift`                                                                                      | 4/8/12/16/24 间距、28pt 状态栏/行高、系统强调色、对比度工具             |
| 快捷键契约 | `UI/FFKeyboardContract.swift`、`UI/FFShortcutSettings.swift`                                                                          | Finder 基线键位、设置页默认值/冲突检测；⌘1/⌘2 聚焦面板，⌥⌘1/⌥⌘2 切列表/图标   |
| 统一状态栏 | `UI/FFStatusBarText.swift`、`UI/FFStatusBarView.swift`                                                                                | 单行 Active/选择/磁盘摘要 + 仅选中时出现「详情 ⌘I」                   |
| 面板真值  | `Model/PaneStore.swift`、`UI/WindowFocusModel.swift`                                                                                  | 粒度变更（files/selection/filter/viewMode）、单一 activePane |
| 性能策略  | `UI/FFPerformancePolicy.swift`                                                                                                       | 标签计数只在目录/文件集合变化时刷新；任务仅变化时发布                         |
| 按需详情  | `Bridge/MetadataService.swift`、`UI/FFDetailsPopoverController.swift`                                                                 | ⌘I popover、generation token、关闭即取消；选中不再同步读媒体         |
| 工具协议  | `UI/FFToolProtocol.swift`、`FFToolRegistry.swift`、`FFToolPopoverController.swift`                                                     | `FFTool`/上下文/可用性/注册表；工具浮层显示活动面板与选择                  |
| 任务真值  | `Bridge/TaskService.swift`、`UI/TaskProgressBar.swift`、`UI/TaskPanelWindowController.swift`                                           | 复制/移动/查重/批量写进度；任务中心合并应用任务与系统任务                      |
| 协调器接缝 | `UI/PaneCoordinator.swift`、`ToolCoordinator.swift`、`TaskCoordinator.swift`、`SidebarCoordinator.swift`、`WindowShellCoordinator.swift` | 面板/工具/任务/侧栏状态所有权从 MainWindowController 分出           |
| 安全默认  | `UI/FFDestructivePolicy.swift`                                                                                                       | 冲突默认跳过；查重结果零勾选（需显式「选择重复项」）；永久删除明确不可撤销               |

**性能止血**

- 选中不再触发整表 reload；`PaneStore.apply` 用路径/数量/首尾路径签名，避免十万级数组深比较。
- 标签计数按签名门控；任务轮询 0.5s→空闲 2s，且数组不变不发布。
- `refresh()` 改用 `invalidateCacheAsync`，主线程不再等 FFI 信号量。
- 缩略图磁盘缓存文件名改为完整 key 的稳定 hash（不含 `/`），写盘前建目录，清理每 100 次写摊销。
- Debug 构建新增 signposts：`Render.list`、`PaneStore.apply`、`Details.show/load`、`Task.publish`。

**安全与一致性**

- 查重默认不再预勾选删除项；新增「选择重复项」显式批量操作；永久删除保持二次确认。
- 冲突解析默认 `.skip`；替换必须显式选择。
- 设置页移除两个无人读取的死开关（智能排序/保留选择位置），新增「删除前确认」；快捷键录制检测冲突并提示。
- 搜索框统一 28pt/13pt；双击搜索结果定位父目录并选中目标文件。
- 旧 `FFDiscoverPanel` 枚举/控制器退役，文件重命名为 `FFPillButton.swift`；工具入口改为注册表驱动。

**验证**

- 【已跑】`make build` BUILD SUCCEEDED；`make swift-test` **258 条 0 失败**；`FF_SELFTEST=1` **135 项 0 失败**（拖拽 10 + 决策表 71 + 区域 7 + 行为 4 + 焊接 21 + 外壳 22）。
- 【视觉已验（1400×900 浅色）】双栏主窗口、单↔双切换、⌘I 详情 popover、工具 popover、设置（通用/快捷键）、搜索面板。实测发现并修复：
  - 单→双切换后第二块面板宽度恒为 0（看起来仍像单栏）：插入子视图后强制 `adjustSubviews` + 同步 `setPosition`，并补回归测试；
  - 搜索面板搜索框被标题栏裁切：移除 `fullSizeContentView`；
  - 辅助窗口 ⌘W 无响应：`menuCloseTab` 先判断 key window；
  - 状态栏「61 GB 可用 可用」重复；文件夹选中时「计算中…」永不更新；详情日期英文——均已修。
- 【未验】1060×700、深色/高对比/Reduce Motion 截图；VoiceOver 人工走查（自动测试覆盖 label/hit target/对比度）。
- 【性能采样】`sample` 5 秒：主线程样本全部在事件循环/菜单跟踪，未出现应用侧 FFI、reload 或目录枚举长栈；拖拽 60fps、选中 <50ms、500 项首屏 <300ms 的精确数值仍未测。
- 【部分完成】Task 9 只完成 coordinator 接缝与状态所有权迁移；MainWindowController 仍持有布局/拖拽/标签装配，后续可按 coordinator 继续搬迁。

### 1.7 2026-10-21 双操作区结构回归（LAYOUT-ROLLBACK，接手必读）

用户在真机验收后判定 UIUX-REDO 的“单行工具栏 + 全局底栏 + 独立详情浮层”是失败改造。  
本轮以 HEAD `732a5f4` 为视觉参考，外科式恢复旧结构，保留后台/性能改造。

**恢复**

- 每侧固定 72pt 两行工具栏；搜索、排序、分组、列表/图标、新建文件夹常驻。
- 每侧操作区内 54pt `ExpandableDetailsBar` 浮层；无选择保持收起目录摘要。
- `⌘I` 展开当前面板详情栏，不再创建独立 popover。
- 移除横跨双栏的全局 28px 状态栏；`FFStatusBarView/FFStatusBarText/FFDetailsPopoverController` 已退役。

**新增**

- 第二行应用级逐项开关：`FFToolbarRow2Preferences`，视图选项齿轮内勾选，左右一致，默认全开。
- 三边微光：`FFPaneGlow` 原生 layer 阴影（无描边），向下偏移让底部/左右更明显，顶部标签区保持干净；  
  参数取 `FFGlowSpec`（blur 9 / opacity .50）。第一版渐变描边实测仍是硬边，已淘汰。
- 强调色唯一来源：`FFAccent`；首次启动清除旧粉色 `#ff375f`，默认系统强调色；  
  标签下划线、面包屑、选中行、拖拽浮层全部统一。
- 详情栏元数据异步化：PDF/AV/目录不再同步读取；图片分辨率由 `MetadataService` 后台读。

**保留**

`PaneStore`、`MetadataService`、`TaskService`、上下文工具浮层、原生标签/拖拽、异步 FFI、缩略图缓存、安全默认。

**验证**

- `make build` BUILD SUCCEEDED；`make swift-test` **258 条 0 失败**；`FF_SELFTEST=1` 135 项 0 失败。
- 1400×900 浅色真机走查：双栏结构、两行工具栏、两侧详情栏、⌘I、第二行配置、三边微光、无全局底栏均生效。
- 强调色迁移后默认系统蓝；旧粉色设置已清除。
- 未验：1060×700、深色/高对比/Reduce Motion 截图；VoiceOver；精确 60fps/首屏数值。

**已知取舍**

- 顶部不画强调线，活动面板完全由三边微光提示；若远看不够明显，可在下一轮增加 1px 中性分隔线而不是恢复发光。
- 详情栏图片分辨率/文件夹项目数为异步；PDF 页数/AV 时长未在默认 provider 中实现，字段缺省不显示，不阻塞 UI。

### 1.8 2026-10-21 UI/UX 全界面精修（第十轮，接手必读）

规格 `docs/SPEC-2026-10-21-UIUX-POLISH.md`，计划 `docs/PLAN-2026-10-21-UIUX-POLISH.md`，  
逐条台账 `docs/REQUIREMENTS-LEDGER.md`（R-17，U-01..U-13）。

**圆角与层级**

- 半径统一为窗口 12 / 面板 12 / 详情与卡片 8 / 控件 6，全部 `cornerCurve = .continuous`。
- 面板卡片从 16 收敛到 12；详情栏 10→8；活动面板阴影路径同步 12，不再出现内层大于外层。

**详情检查器**

- 默认展开高度 120pt；范围 120–面板 45%（上限 260）；超出内容进入纵向滚动。
- 预览图标由设置 > 外观“详情预览大小”控制（48–96，默认 64），图标区宽度随之收敛。
- 信息区按宽度 <480 单列、≥480 两列；路径单行中间省略 + tooltip；字段顺序保持“名称/类型/大小/日期/位置/标签/说明”。
- 旧 210pt 展开高度一次性迁移到 120pt。

**工具 / 搜索 / 查重**

- 工具浮层按“整理 / 任务 / 系统”分组，标题只写“工具”，副标题路径 + 选择摘要；批量重命名、查重提供上下文提示；工具行可键盘执行。
- 搜索窗口空态居中：图标、标题、说明、主按钮“构建内容索引”、次入口“只搜索文件名”；筛选区合并为单张卡片。
- 查重窗口四段：条件卡片（路径/浏览/开始停止 + 扫描方式/类型/最小大小）、结果（空态开始扫描）、预览（选择组提示）、动作栏（组数/文件数、可释放空间、选择重复项、取消选择、确认删除）。
- 查重默认零勾选与永久删除二次确认保持不变。

**辅助窗口与安全默认**

- 冲突弹窗按钮顺序改为 跳过 / 保留两者 / 替换…；跳过默认，替换危险色并置末。
- 标签关闭视觉 20、命中 24；侧栏最小宽度 180。
- 设置/批量重命名只做 token 与边距统一；不重排结构。

**本轮修掉的三个真机问题**

1. **旧粉色残留**：迁移键已置位后仍保留 `#ff375f`，活动面板发粉。改为按“用户是否显式选色”判断，旧默认色每次启动清除，显式选择保留；`FFAccentSourceTests` 增 2 条。
2. **⌘I 被右键菜单抢占**：右键“显示简介”带 Cmd+I，实际打开旧独立简介窗口。移除该键位，⌘I 回到区内详情栏；`FFAccessibilityTests` 增 1 条。
3. **辅助窗口白底白字**：搜索/查重/设置单例复用后静态 `cgColor` 不随主题刷新。新增 `FFSolidSurfaceView`，在窗口迁移/布局/外观变化时按有效外观解析背景与边框；幂等辅助窗口响应 ⌘W。


**验证**

- `make build` BUILD SUCCEEDED；XCTest **282 条 0 失败**；`FF_SELFTEST=1` **135 项 0 失败**。
- 浅色 1400×900 / 深色主窗口、紧凑详情、工具浮层、搜索空态、查重空态、设置卡片真机走查通过。
- `FFMotion.animationDuration` 继续读系统 Reduce Motion；浅色/深色/高对比主文本对比度由 `FFAccessibilityTests` 覆盖。
- **未验**：高对比模式逐屏截图（对比度已自动测试）、VoiceOver 完整走查、1060×700 全屏截图。

**P-01 圆角回归修复（2026-10-21 追加）**

真机像素扫描发现左面板左上/右上为直角、右面板左上圆角但右上直角：`SquircleView` 只设了 `cornerRadius`，而整幅工具栏/列表背景作为子视图盖住了圆角。新增 `FFPaneContentClipView`（12pt、`.continuous`、`masksToBounds = true`），工具栏/列表/网格进入裁切层；外层 `SquircleView` 保留背景与微光阴影，详情浮层留在裁切层外。自测中三处“直接子视图找 FileListView”的假设改为 `leftFileListView`，自检覆盖恢复 135 项。  
验证：XCTest **282 条 0 失败**；`FF_SELFTEST=1` **135 项 0 失败**；真机截图四个顶角均为连续曲率。

**P-04 1060 宽度修复（2026-10-21 追加）**

面板最小宽从 450 降到 400，split view 两处硬编码 450 改为 `FFDividerGlowMath.minPaneWidth`；窗口最小宽保留 1060×700。侧栏 180 + 两面板 400×2 + 留白/分隔线约 1012，1060 内成立。新增 2 条宽度约束 XCTest；1060×700 真机截图仍待补（当前 CUA 边缘拖拽未能稳定触发窗口缩放）。

**已知取舍**

- 详情展开高度仍可由用户拖拽调整，但被钳制在 120–260（且不超过面板 45%）；超出内容滚动而不是继续长高。
- 工具浮层中的 AI 工具仍为“即将推出”禁用态，不产生副作用。
- 查重窗口 `showWindow(scanPath:)` 每次打开会清空上一轮结果，保证空态/条件区从干净状态开始。

### 1.9 2026-10-21 0.8.0 Beta 顶栏与交互修复（第十一轮，接手必读）

规格 `docs/SPEC-2026-10-21-UI-FIX-BETA.md`，计划 `docs/PLAN-2026-10-21-UI-FIX-BETA.md`，  
台账 `docs/REQUIREMENTS-LEDGER.md`（R-18，D-01..D-09）。**版本按用户明确纠正为 0.8.0 (8001) Beta，  
不是 0.9.0**；分支名 `feat/v0.9-overhaul` 仅为历史命名。

**顶栏（A1 焊死式）**

- 标题带 36→30；活动标签 28 / 非活动 24；全部中心线 16pt（与红绿灯、侧栏三图标、＋ 对齐）。
- 活动标签与面板同色，由 `PaneTabStripBackdrop` + `FFTabSilhouette` 绘制 9pt 内凹肩线；  
  去掉下划线、整圈描边与标签自身背景；新增 12pt folder 图标。
- 关闭 × 只活动/hover 出现，＋ 与 × 统一 24pt 命中；侧栏三图标 hover 底色，间距 4pt。
- 隐藏侧栏：首个标签左缘 112（标签条容器 78），动画完成与 `splitViewDidResizeSubviews` 后重算；修掉停在 x=0 压红绿灯的根因。
- 操作区卡片顶边随标题带从 36 上移到 30，列表多 6pt 内容高度。

**行为**

- 红绿灯关闭：`FFWindowChrome` 在窗口级 mouseDown 监视器最前放行标准窗口按钮；  
  物理点击实测关窗成功、进程存活（`[WINDOWCHROME]`）。
- 同目录拖放：`FFFileDropPolicy` 过滤同父目录、自身、子目录；列表与网格都接入，不再弹冲突窗。
- 版本治理：启动检测同 Bundle ID 的其它进程（`FFInstanceGuard` + NSAlert）；关于页显示构建时间与路径；  
  `make swift-test` 改用 `/tmp/flowfinder-xctest-derived`；8 个旧副本已移入废纸篓。

**验证**

- `make build` BUILD SUCCEEDED；XCTest **301 条 0 失败**；`FF_SELFTEST=1` **153 项 0 失败**  
  （决策表 71 / 区域 7 / 行为 4 / 焊接 35 / 侧栏避让 4 / 外壳 22 / 落点 10）。
- AX 实测：＋ 新建标签；物理点击关窗（窗口数 1→0，进程仍存活）；隐藏侧栏后首标签左缘 112（容器 78）、>102；  
  侧栏读到 `0.8.0 (8001) Beta`；双开时 `[INSTANCE]` 检测到另一进程并返回 1000（继续打开）。
- 当前运行：`~/Desktop/FlowFinder.app`（0.8.0 / 8001），缓存构建同源。

**未验**

- A1 肩线、hover 底色、图标线宽的像素级目测：本机屏幕录制权限未授予，无法自动截图。
- 真实同目录拖拽手感（策略层已测，交互入口已接）。
- 1060×700、深色/高对比逐屏截图。

**接手提醒**

- 不要再从 Xcode 的 DerivedData 运行主 App；日常测试只用 `~/Desktop/FlowFinder.app`（`make demo` 生成）。
- 旧副本清单在 `/tmp/ff-old-builds-cleanup-*.txt`；如需恢复可从废纸篓取回。
- 隐藏侧栏的 112 是「首个标签左缘」；标签条容器在 78（= 112 − 卡片留白 8 − 标签退让 26）。不要再把 112 当成容器左缘，否则标签会被推到 146。

### 1.10 2026-10-21 后续 UI 重做 v2（设计已确认；Phase 0–7 已完成）

规格 `docs/SPEC-2026-10-21-UI-REDESIGN-V2.md`，实施计划  
`docs/PLAN-2026-10-21-UI-REDESIGN-V2.md`（Phase 0–7），台账 R-19。  
用户列了 12 项，设计已逐项确认。Phase 0 加 Debug 诊断与回归测试；Phase 1 落地尺寸三档、  
顶栏 token 与 SF/Phosphor 图标；Phase 2 完成全局顶栏 C2、隐藏侧栏修复；Phase 3 完成  
面板宽度模型、比例缩放、分栏把手与首帧定位；Phase 4 完成详情浮层 v2；  
Phase 5 完成文件标签系统；Phase 6 完成设置页视觉 A；Phase 7 完成构建/测试/自检/产物收口。  
图二 bug 两次 Record & Replay：一次只捕到 Qoder，一次捕到 FlowFinder 但 12 张截图均正常，  
未复现；诊断日志 + 20 轮压力保留。

**已确认**

- 顶栏改为窗口级全局栏：红绿灯 → 侧栏开关 → 面板 1 标签组 → 面板 2 标签组 → 分隔线 →  
  皮肤 → 单双栏。C2 密度：44pt 顶栏 / 38pt 标签 / 6pt 顶部空条 / 22pt 共用中线 /  
  13pt 标签文字 / 16pt 图标 / 10pt 内凹。侧栏隐藏时右侧按钮不再消失，面板内工具栏保持 8pt 缩进。
- 详情栏保留浮层：高度 132–300 可拖；左侧预览独立列 96–200 可拖（默认 132）；  
  基础字段 类型/大小/修改/创建/位置/标签/说明；去掉所有者/权限/磁盘与“在 Finder/更多”；  
  类型专属字段（文件夹项目数、图片尺寸、视频时长/分辨率、音频时长/比特率、PDF 页数、  
  应用版本、压缩包文件数）按类型显示。文件名换行可编辑，位置换行可复制，标签可删可加。
- 隐藏侧栏面包屑/搜索右移已在实机确认，根因是 `leadingInset=112` 同时作用于面板工具栏。
- 面板宽度：侧栏宽度只由侧栏缝决定；窗口缩放时两栏等比、侧栏不变；分栏拖拽不碰侧栏；  
  两栏首选 400、软最小到硬下限 360；单↔双按隐藏面板宽度收窄/恢复，侧栏宽度不变。  
  分栏把手命中/双击 50/50/吸附点待确认。
- 侧栏工具入口：移到全局顶栏最前（红绿灯 → 工具 → 折叠侧栏 → 标签组…）；侧栏品牌区  
  只保留名称/版本，不再有“工具”药丸；分组菜单保留。
- 视觉尺寸：设置 > 外观提供 紧凑/舒适/大 三档，默认舒适（正文 13 / 行 30 / 图标 18 /  
  标签 13）；顶栏 C2 44/38 固定，仅标签文字 12/13/14 随档位。
- 图标库：混合方案——系统 chrome 用 SF Symbols，文件类型/自定义图标用 Phosphor（MIT，  
  6 权重）；不采用 Lucide（现状）、Tabler（偏硬）、Iconoir（偏淡）、Remix（自定义许可）。
- 设置页：保留 7 分区与功能，只统一视觉；A 原生分组卡片（12pt 卡片 / 40pt 行 /  
  24–28pt 控件 / 正文 13 / 说明 11）；外观页新增界面尺寸三档。
- 文件标签：访达原生标签；设置 > 标签管理为唯一新建/改名/改色/删除/排序/合并入口；  
  改名/改色/删除同步所有已打文件（删除二次确认）；侧栏列表带计数、⌘多选 AND；  
  右键/⌥⌘T 选择器批量打标签，详情栏使用同一选择器。

**图二空白 bug（Phase 0 结果）**

- 触发面：隐藏/显示侧栏、切单/双栏、拖标签；用户不记得精确步骤。
- CUA 连续交替侧栏/单双栏压测：AX 表格/行数正常，未稳定复现。
- 新增 `FFLayoutDiagnostics`（`FFPaneModeAnimator.swift`）：侧栏显隐完成、单双栏应用、  
  拖出新窗口后及各自下一拍输出 `[LAYOUT]` 只读快照（window / split / wrapper / clip /  
  list / detailsBar / isHidden / superview）。**不触发布局、不重绘**。
- `FFShellLayoutTests` 新增 3 条：诊断零误报、`showImmediately:false` 新窗口布局、  
  20 轮交替侧栏/单双栏 × 左右活动面板；全量 **XCTest 305 条 0 失败**。
- `FF_SELFTEST=1`：既有 153 项 + 新增 `runLayoutStressSelfTest` **20 轮/80 快照 0 失败**；  
  日志 0 条 `ANOMALY`。
- **新证据**：拖出新窗口刚 `showWindow` 时，主分栏首帧 50/50（侧栏 700 / 面板 700），  
  随后才收敛到侧栏 220 左右；该帧内容与详情栏均正常。是否与空白 bug 同源尚未证实。
- **根因仍未确定**；禁止用延迟或强制重绘掩盖。Phase 2 重做全局顶栏时消除首帧瞬态，  
  真机若复现，直接读 `/tmp/ff-debug.log` 的 `[LAYOUT]` + `ANOMALY`。

**Phase 1 设计基础（已完成）**

- `FFSizeLevel` / `FFSizePreference`：紧凑 12/28/16、舒适 13/30/18、大 14/32/20  
  （正文字号/行高/图标）；默认舒适，持久化键 `ff_ui_size_level`；  
  `FFVisualTokens.rowHeight/iconSize/Font.body` 改为随偏好计算；设置 > 外观新增三档控件。
- `FFTopBarMetrics`：44 栏 / 38 标签 / 6 空条 / 22 中线 / 13 标签字 / 16 图标 / 10 内凹 / 16 边距。
- 图标：`FFIconResolver` 为全部 104 个 `FFIconName` 建立映射；系统 chrome 用 SF Symbols，  
  |  |  |  
  | --- | --- |  
  文件类型/文件夹用 Phosphor（`Resources/Icons/Phosphor/regular|duotone`，MIT 许可证随包）；  
  标签用 SF `tag`/`tag.fill`（Phosphor 无 tags）。`FFIcon.missingSymbols()` /  
  `missingAssets()` 作为自检；104 图标联系表人工核对无破图。
- 焊接自检的“＋/× 与标签中线对齐”改为比较 alignment rect，避开 NSButton 对 SF Symbol  
  自动加的内边距（raw frame 会比 24×24 大）。
- 验证：XCTest **312 条 0 失败**；自检 **153 项 + 20 轮/80 快照 0 失败**。
- **已知未联动**：文件列表行高仍由旧“列表密度”（26/30/36）控制，未与“界面尺寸”合并；  
  留到 Phase 6 统一。旧 Lucide SVG 已无调用点，暂留资源，Phase 7 清理。

**Phase 2 全局顶栏（已完成）**

- `FFGlobalTopBar`（`PaneTabs.swift`）：44pt 窗口级顶栏，顺序 工具→侧栏→左标签→右标签→  
  分隔线→主题→单双栏；标签组按左右面板实际 frame 手动对齐，跨分栏不再依赖 Auto Layout。
- C2 指标：标签 38 / 空条 6 / 内容 22 中线 / 内凹 10 / 顶栏键命中 28 / 图标 16。  
  活动标签内容相对标签框上移 3pt（NSStackView flipped，约束用负值）。
- 工具入口从侧栏品牌区迁到顶栏最前；侧栏品牌只留名称/版本；侧栏顶部控制行已删除。
- 隐藏侧栏：工具/侧栏键常驻，标签组右移让位；面板工具栏始终 8pt，面包屑/搜索不再右移。
- 新窗口：`prepareForInitialDisplay()` 在显示前完成侧栏/分栏定位；拖出新窗口首帧  
  从 700pt（50/50）变为 1120pt，`[LAYOUT]` 可验证。
- 验证：XCTest **316 条 0 失败**；自检 **155 项 + 20 轮/80 快照 0 失败**；  
  实机 1400 双栏/隐藏侧栏截图通过。
- **未验**：1060 窗口、深色主题、真实全屏（测试中快捷键被其它 App 抢走）；  
  `DuplicateScanBrowseRegressionTests` 依赖 NSOpenPanel，全量套件偶发 30s 超时（单独通过），  
  属已知抖动，与本轮顶栏改动无关。

**Phase 3 面板宽度（已完成）**

- `FFPaneWidthMath`：首选最小 400、硬下限 360，按窗口宽度软降；25/50/75 吸附（12pt），  
  双击 50/50。
- `FFSplitView`：12pt 热区、拖动 `pt` 浮标（挂在 mainContainer，不能放进 NSSplitView，  
  否则会被当成第 3 个面板）、双击/吸附；命中限制在分栏自身 bounds 内。
- 宽度记忆：侧栏宽度只由侧栏拖拽写；面板宽度/比例只由中缝拖拽/双击写；  
  窗口缩放、单双切换、程序化 setPosition 都不写 `sidebar_width`。
- 窗口缩放：侧栏按偏好宽度钉住，两栏按记忆比例伸缩；单↔双往返侧栏宽度不变。
- 启动/新窗：`applyInitialSplitPositions()` 在显示前同步设置分隔线，消除首帧 50/50。
- 验证：XCTest **322 条 0 失败**；自检 **164 项 + 20 轮/80 快照 0 失败**。
- 查重浏览 NSOpenPanel 全量套件抖动已在测试内激活 App 修复，全量稳定通过。
- **未验**：真实鼠标拖拽的浮标位置/吸附手感、1060 窗口、深色、真实全屏。

**Phase 4 详情浮层（已完成）**

- 展开高度 132–300（默认 132）；预览列 96–200（默认 132），图标随列宽缩放。
- 视觉改为实体表面（与面板同色）+ 12pt 连续圆角 + 0.5pt 边框 + 柔和阴影，去掉第二层玻璃。
- 名称两行换行、单击编辑、Enter 保存、Esc 取消；位置两行换行、点击复制。
- 字段：类型/大小/修改/创建/位置/标签/说明；移除文件来源、磁盘可用、EXIF/相机、编码/帧率/格式、  
  构建号/Bundle ID、字数等；类型专属保留并补齐 ZIP 内含文件数（读 EOCD，不调外部命令）。
- 列表底部按详情栏高度让位（FileListView 内部补 8pt），最后一行不被浮层盖住。
- 验证：XCTest **329 条 0 失败**；自检 **164 项 + 20 轮** 0 失败。
- **未验**：详情展开态实机截图（临时 App 前台控制不稳）、1060/深色/全屏。

**Phase 5 文件标签（已完成）**

- `TagCatalog`（`TagIndexStore.swift`）是标签定义/排序唯一真值：新建（同名合并）、  
  改名/改色/删除同步所有文件、上下排序；删除前异步统计影响文件数。
- `TagIndexStore.mutateTag` 跨文件改名/改色/删除；`removeDefinition` 只删定义（批量  
  删除完成后的收尾）。
- 侧栏 ⌘ 点选多标签 AND，再次点选取消；高亮改为集合；计数仍按当前目录。
- `TagSelectorDialog` 支持多路径：只应用增删差异，不覆盖各文件其它标签；  
  右键标签子菜单批量/混合态/清除所有/管理；⌥⌘T、文件菜单、详情栏标签按钮共用。
- 设置 > 标签管理：新建/改名/改色/删除/上下排序；改名到已存在名称时合并。
- 验证：XCTest **334 条 0 失败**（AND、跨文件改名/删除、批量、合并 5 条）；  
  自检 **164 项 + 20 轮** 0 失败。
- **未验**：设置页标签管理器视觉、真实 Finder 双向互通、全局计数（当前按目录）。

**Phase 6 设置视觉（已完成）**

- `FFSettingsMetrics`：12pt 卡片 / 40pt 行 / 26pt 控件（switch 24）/ 16pt 内边距 /  
  行距 2 / 标题 13 / 说明 11。
- 分区卡片 12pt 连续圆角、标题 13 semibold、图标 16；行 hover 8pt 圆角；  
  popup/segmented/textField/button 统一 26pt，switch/slider 24pt。
- 保留 7 分区与全部功能；标签管理接入 `TagCatalog`；外观“界面尺寸”三档沿用。
- 验证：XCTest **335 条 0 失败**；自检 164 + 20 轮 0 失败。
- **未验**：设置页浅/深色实机截图。

**Phase 7 收口（已完成）**

- `make build`：Rust + Swift Debug BUILD SUCCEEDED。
- XCTest **335 条 0 失败**；自检 **164 项 + 20 轮/80 快照** 0 失败。
- 产物：`/tmp/FlowFinder-0.8.0-Beta-r19.app`；**已按用户确认执行 `make demo`  
  覆盖桌面副本** `~/Desktop/FlowFinder.app`（2026-10-21 21:14，0.8.0 / 8001），并启动成功。
- 未运行 `make swift-test`（内含 `pkill -f "MacOS/FlowFinder"`，会杀用户副本）；等价使用  
  `xcodebuild test`。
- **未提交、未推送。**
- 未验：1060/深色/真实全屏/真实拖拽浮标/详情展开态/设置与标签管理器视觉/Finder 互通。

**待定实现细节**

- “界面尺寸”与“列表密度”的合并方式（未做）。
- 上述人工走查项。
- 其余 12 项设计均已确认，见上文「已确认」。

### 1.11 2026-10-22 第二轮整改（第十三轮 R-20，接手必读）

用户看完第十二轮产物后提 4 项：① 红绿灯没跟按钮/标签对齐；② 标签整体太高，操作面板上边缘要上移；  
③ 工具面板要重构并放回品牌隔壁；④ 移除操作面板的新建文件夹按钮，第二行显示设置按钮并入显示设置。  
按「可视化对比稿 → 一次一问 → 锁定 → TDD」推进，规格 `SPEC-2026-10-21-UI-ROUND2.md`，  
计划 `PLAN-2026-10-21-UI-ROUND2.md`（Task 1–4 全部执行）。实现跨 2026-10-21 深夜至 2026-10-22 凌晨。

**已确认决策（用户原话/选项）**

| ID   | 决策                                                                                 |
| ---- | ---------------------------------------------------------------------------------- |
| D-01 | 顶栏 36 / 活动标签 30 / 非活动 26 / 顶部空条 6 / 内容共用中线 18pt；红绿灯中心移到 18pt；操作面板上边缘上移 8pt（可视化选 A） |
| D-02 | 工具入口从顶栏删除，放回品牌右侧「工具」胶囊（「位置还是放回品牌隔壁」）                                               |
| D-03 | 工具页做成侧栏内页面（选 1 侧栏页 + 分组纵向列表），文件区保持可见                                               |
| D-04 | 「这个是工具页面的入口，其他操作是右键菜单负责的」——页面不显示路径/选中/活动面板                                         |
| D-05 | 工具页只列 5 个可用工具（查重 / 批量重命名 / 任务中心 / 设置 / 关于），AI 不进页面                                 |
| D-07 | 第二行删新建文件夹与齿轮，眼睛改名为唯一「显示设置」，菜单合并显示项 + 第二行显示 + 显示列（可视化选 A）                           |
| D-09 | 版本规则 `A.B.C-yymmddxx`：每次迭代构建自动更新内部构建号                                              |

**改了什么**

- 顶栏：`FFTopBarMetrics` 36/30/6/18 + `tabContentOffset 3`；`FFInteractionPolicy` 36/30/26/命中 28；  
  `FFGlobalTopBar` 去掉 `toolButton`，侧栏开关成为最左控件；`MainWindowController.alignTrafficLightsToTopBar()`  
  在 `windowDidBecomeKey` / `handleWindowLayout()` / `updateGlobalTopBarLayout()` / 首帧后重对齐系统按钮。
- 工具页：新增 `UI/FFToolPage.swift`（`FFToolPageCatalog` + `SidebarToolPageView` + `FFToolRowView`），  
  删除 `UI/FFToolPopoverController.swift`（浮层被侧栏页取代）；`SidebarView` 新增 `toolPill` 与  
  `toggleToolPage/showToolPage/closeToolPage`，胶囊位置随侧栏宽度在名称行/版本行之间换行（阈值 200pt）；  
  `FFPillButton` 新增 `isSelected`（强调色底/字）与可调高度；`FFIcon` 新增 `.wrench`。
- 第二行：`FFToolbarRow2Item` 删 `newFolder`（旧偏好值自动忽略）；`PaneToolbar` 删新建文件夹按钮、  
  齿轮按钮与悬停气泡，`displaySettingsButton`（眼睛）成为唯一入口，菜单由 `makeDisplaySettingsMenu()` 组装；  
  `MainWindowController` 删 `paneToolbarDidClickNewFolder` 与 `setFolderSelectionCount` 调用。  
  新建文件夹仍走文件菜单 / 右键菜单 / ⇧⌘N。
- 版本：新增 `scripts/bump-version.sh`（`CFBundleVersion = yymmddxx`，同日再构建自动 +1，旧值 `8001` 重置为当日 01），  
  `lib-version.sh` 导出 `FF_DISPLAY_VERSION`，`Makefile` 的 `build`/`release`/`beta` 前置递增并新增 `bump-version` 目标，  
  `FFBuildInfo.displayVersion` 改为 `0.8.0-26102201 Beta` 格式。


**当轮实测数字**

- XCTest **349 条 0 失败**（2026-10-22，`xcodebuild test -scheme FlowFinderTests -destination platform=macOS`）。
- 应用内自检 **163 项 0 失败**（POLICY 71 + REGION 7 + BEHAVIOR 4 + WELD 35 + AVOID 5 + WIDTH 9 + SHELL 22 + 落点 10）  
  **+ 布局压力 20 轮 0 失败**；AVOID 由 6 降为 5 是因为顶栏工具键已删除，对应断言随之移除。
- `make build` BUILD SUCCEEDED，输出 `✓ 版本 0.8.0-26102201`；产物 `~/Library/Caches/FlowFinderBuild/Products/Debug/FlowFinder.app`。
- 按用户指令执行 `make demo`：构建号递增为 **0.8.0-26102202**，已覆盖 `~/Desktop/FlowFinder.app` 并启动；  
  `codesign --verify` 通过（valid on disk / satisfies Designated Requirement）；在**最终产物**上重跑自检  
  **163 项 0 失败 + 20 轮布局压力 0 失败**（日志 `/tmp/ff-debug.log`）。
- 测试污染修复：`FFVisualTokensTests` 增加 `accent_color` 快照/恢复（用户曾在设置里选过石墨色，  
  使「默认跟随系统强调色」断言读到了真实偏好）。

**未验项（下一轮或人工必须补）**

- 真机走查已完成一半（2026-10-22，用户点「允许」后）：
  - 【实机】窗口截图 + 像素测量：红绿灯红色圆中心 **17.5pt**、活动标签文字中心 **17.5pt**（规范 18pt，误差 0.5）；  
    侧栏版本行实测 `0.8.0-26102201 Beta`；品牌旁为 24pt「工具」胶囊；第二行只剩一个「显示设置」按钮（AX `id 36`）。
  - 【实机】展开显示设置菜单：显示隐藏文件 / 隐藏文件标签 / 隐藏文件后缀 / 显示系统文件 + 「显示列」7 项 +  
    「第二行显示」4 项（搜索 / 排序 / 分组 / 列表 / 图标），**没有新建文件夹**。
- 【实机】工具页打开态（2026-10-22 补）：点品牌旁胶囊后 AX 读到 `工具 / 返回收藏` +  
  整理（重复文件扫描可用、批量重命名禁用「先选择文件」）/ 任务（任务中心）/ 系统（设置、关于 FlowFinder）共 5 行，  
  文件区与双栏不受影响；截图 `/tmp/ff-toolpage-26102202.png`。
- 【实机】窄侧栏（2026-10-22 补）：`sidebar_width=180` 重启后名称完整、版本号截断  
  `0.8.0-26102202…`、「工具」胶囊换到版本号所在行；截图 `/tmp/ff-narrow-180.png`（已恢复 206pt）。
- 需人工确认：红绿灯物理点击关窗、极矮窗口下工具页滚动、工具胶囊与工具行的 VoiceOver 可操作性。
- 桌面副本已覆盖为 `0.8.0-26102202 Beta` 并启动成功（`make demo`），用户可直接在桌面副本实测四项。
- **未提交、未推送。**
- 权限门槛备忘：启动后 macOS 首次会弹「访问桌面文件夹」的 TCC 授权框，它会让 Computer Use 超时；  
  `FF_SKIP_PERMISSION_GATE=1` 只跳过应用自己的权限门，挡不住系统 TCC。授权后即可正常自动化。

---

### 1.12 2026-10-22 批次 1：设置接线 / 终端入口 / 工具页无障碍（第十四轮 R-21）

用户要求「全部接线」并逐项确认行为。审计纠正：`startup_location` 与 `default_view_mode`  
原本已接线；真正失效的是 5 个控件 + 2 个孤儿键，完整会话只缺活动面板。

- 新增 `FFAppSettings`（集中读取 + 可注入 UserDefaults）、`FFDragBehaviorPolicy`、`FFSortPolicy`、  
  `FFSelectionRestore`、`MoveConfirmation`、`FFUpdateDecision`、`FFUpdateChecker`、  
  `FFSMBConnectionStore`/`FFSMBURL`/`FFSMBStatusText`。
- 设置：移动前确认（与既有删除确认拆分）、默认操作行为三选、文件夹优先排序、刷新保持选中、  
  启动检查更新（完整版本戳比较 + 24h 节流 + 关于页手动检查）、SMB 默认域（对话框新增域字段）、  
  SMB 自动重连（持久化 + 启动重连 + 底部状态条 + 重试）。
- 完整会话：`last_active_pane` 持久化并在「上次打开的位置」时恢复活动面板。
- 终端入口：`NSWorkspace` 打开 Terminal，删除 osascript。
- 无障碍：工具胶囊 AX button/label/pressed + Space/Return；工具行接入 keyViewLoop、焦点环。
- 验证：XCTest **368 条 0 失败**；自检 **163 + 20 轮**；`make build` 出 `0.8.0-26102203`；  
  设置页真机 AX + 截图 `/tmp/ff-batch1-settings.png`。
- 未验：真实 SMB 断线提示、更新提示（需新 Release）、移动确认/终端实际点击、工具页 Tab 人工走查。

### 1.13 2026-10-22 批次 2：功能回归测试 6 组（第十五轮 R-22）

- 新增 `FFBatch2IntegrationTests` 15 条：跨栏 ⌘⇧C/⌘⇧X/在另一侧打开、搜索过滤与清空、  
  ⌘F 聚焦、Tab 环含胶囊与工具行、文本编辑 ⌘C 隔离、Finder 标签 plist 写入/读回、  
  文件夹优先、刷新保持/清除选中、硬编码棘轮、隐私用途声明。
- 测试钩子：`FFSearchPolicy`、`PaneToolbar.searchFieldForTesting`、  
  `MainWindowController.keyViewLoopForTesting()`。
- 环境坑：测试目录必须用 `/tmp`；`/var/folders` 在 XCTest harness 下会被 Rust 枚举为 0 条。
- 验证：XCTest **383 条 0 失败**；自检 **163 + 20 轮**；`make build` 出 `0.8.0-26102204`。
- 未验：真实拖拽手感、真实 SMB 断线、更新提示。

---

### 1.14 2026-10-22 批次 3：文档与代码对齐（第十六轮 R-23）

- `REQUIREMENTS.md` 重写为 2.1：按 R-19…R-22 的实现更新状态，保留未实现项为 backlog，  
  新增本轮能力清单与宣称对照；`ACCEPTANCE.md` 重写为 1.1：侧栏 220/180–280、  
  详情 54/132–300、行高 26/30/36（标签 44/48/56）、顶栏 36/30/26/18，新增设置/更新/SMB/无障碍验收。
- `README.md` 修 5 处过期宣称；R-19 PLAN 的台账编号改为 R-19；代码规模更新为 Swift 111 文件 / 约 43,800 行。
- 本批无代码、无测试变更；基线仍为 XCTest 383 / 自检 163 + 20 轮 / 版本 0.8.0-26102204。

---

### 1.15 2026-10-22 批次 4：首次引导 / 崩溃日志 / Tab 环 / AI 命名（第十七轮 R-24）

- `OnboardingWindowController`：首次启动独立欢迎窗口（双栏图示、权限状态、⌘⇧C/⌘F/Space）；  
  「开始使用」写 `onboarding_completed`，「稍后再看」只关本次；帮助菜单可重开。
- `FFCrashLog`：未捕获异常写入 `~/Library/Logs/FlowFinder/crash.log`。
- keyViewLoop 接入侧栏收藏列表；工具注册表去掉 AI 字样（按类型自动打标签 / 自动整理）。
- 实机：首启弹窗正常，点击开始使用后二次启动不再弹；截图 `/tmp/ff-onboarding2.png`。
- 验证：XCTest **389 条 0 失败**；自检 **163 + 20 轮**；版本 `0.8.0-26102209`。
- 未验：帮助菜单重开引导的自动化点击；崩溃日志未人为触发。
- 收口（2026-10-22）：`make demo` 覆盖桌面副本为 `0.8.0-26102209`（签名验证通过），最终产物自检 **163 + 20 轮** 0 失败。
- 发布（2026-10-22）：GitHub Release `v0.8.0-b1`（Prerelease），产物 DMG / ZIP / SHA256；  
  <https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b1>

---

### 1.16 2026-10-22 真机走查问题修复（第十八轮 R-25）

- 名称列：自动布局下限改为「可用宽度 40% / 不低于 160pt」，500pt 面板不再截断成 80pt。
- 启动：改为立即加载 + 权限门并行，权限门最多 3s，失败/空目录在门完成后重试；首屏 30s → 1.08s。
- 详情栏：订阅 `$state.selectedFiles`，移动/删除后自动回到「未选择文件」。
- 工具页：返回收藏时焦点还给工具胶囊。
- 新增「前往文件夹…」（⇧⌘G），支持 `~` 与绝对路径。
- 验证：XCTest **393 条 0 失败**；自检 **163 + 20 轮**；桌面副本 **0.8.0-26102212**。
- AX 全量枚举 5000 行 RSS 183→792/893MB 的问题已由 §1.18 R-26 修复。

---

### 1.17 2026-10-22 未实现 / 未验证清单（接手先读）

#### 未实现

| 项                           | 现状                                       |
| --------------------------- | ---------------------------------------- |
| R-02 单双面板真位移动画              | 仅窗口宽度 + 透明度动画，面板 frame 无位移；用户已裁定自管布局，未实施 |
| J2-08 双栏同步导航 / J2-09 目录差异对比 | 未实现                                      |
| J3-10 按日期/类型批量整理            | ✅ 已完成（R-29，见 §1.21）                      |
| C-01 字体令牌                   | 两套令牌 + 122 处硬编码                          |
| R-06 图标线宽 1.75              | SVG 烘焙，不可参数化                             |

#### 未验证

真实拖拽手感/60fps、红绿灯物理点击、1060/深色/高对比/全屏、SMB 真实断线、更新提示、QuickLook、VoiceOver 完整走查（含文件列表逐行/列朗读）、详情/设置/标签管理器截图、冷启动与 10,000 行 ≥55fps 正式测量、Finder 标签/说明人眼互通。1 万行常驻内存已由 R-26 在 Release 实测 174.9→185.2MB；详情栏文件说明的界面文本输入手势未实机点击；J2-07 递归 500 条截断提示未加；J3-10 重名冲突「跳过」场景未单独实机构造验证。  
测试环境：`DuplicateScanBrowseRegressionTests.testBrowseSheetReappearsAfterDeleteAndRescan` 全量并发下偶发失败（单跑与复跑全量通过）；`testDeleteIsNonBlocking` 在测试宿主移动真实文件到废纸篓时曾超时。2026-10-22 R-29 复跑全量 422 条 0 失败。

#### 发布与工作区

- `v0.8.0-b1` 资产基于 **26102209**，不含 R-25…R-34。
- 桌面副本已于 2026-10-22 经用户授权覆盖为 **26102235**（含 R-25…R-35）并启动验证；上一次覆盖为 26102221（R-25…R-29）。Release 仍为 **26102215**。
- R-25…R-34 改动**未提交、未推送**。
- 基线：XCTest **434 条：分批 428 + 新增类 4 定向通过 + 2 条既有环境测试** / 自检 163 + 20 轮（26102224 基线；26102226/27 自检宿主窗口未创建）。

---

### 1.18 2026-10-22 AX 行虚拟化（第十九轮 R-26）

- 根因：默认 `NSTableView` 的 AX 树按行/列/cell 展开；AX 客户端深枚举 5000 行会反复触发 `viewFor`（独立探针实测 165 万次），FlowFinder 的 cell 创建含图标/缩略图/标签药丸，RSS 183→792/893MB。
- 实现：`FileListView.swift` 新增 `FFAXRowDataSource` 与 `FFAXRowElement: NSAccessibilityElement`；`FFQuickLookTableView` 覆写 `AXRowCount` / `AXRows` / `AXVisibleRows` / `AXSelectedRows` / `AXChildren` / `AXSelectedChildren`。每行只暴露「名称，类型，大小」摘要，`accessibilityChildren` 为空，不物化 cell；`AXSelectedCells` / `AXVisibleCells` / `AXRowHeaderUIElements` 返回空。`selectRowIndexes` 发 `selectedRowsChanged`；`reloadData` 与分页追加后调用 `invalidateAXRows()`。
- 代价：列级 cell 朗读被有意关闭，VoiceOver 走行级摘要；K-05 只要求侧栏名称/类型，未回退。
- 测试：新增 `FFAXVirtualizationTests` 4 条（5000 行完整代理、零 cell 创建、选中往返/按下、刷新失效）；全量 **397 条 0 失败**；自检 **163 + 20 轮** 0 失败（DEBUG 26102214）。
- 真机：Release `26102215` 独立 Bundle ID 副本，10,000 个零字节文件单栏 + 空右栏；正常 RSS **174.9MB**；外部 AX 全量枚举 **10,202 元素 / 10,006 行 / 120,329 属性** 后 **185.2MB**（+5.4MB）；`AXPress` 第 9999 行 → `AXSelectedRows=1, index=9999`，RSS 185.9MB。5000 行 Debug：216→220MB，AX 后 226MB。
- 未验：VoiceOver 人工逐行朗读/列朗读、移动/重命名后的听感确认；列级 AX 语义为有意取舍。
- **2026-10-22 R-30 审计纠偏（重要）**：独立副本用系统 AX 客户端复测时，表格仍暴露每行 4 个 cell；选中一行后还会额外出现一条同名、disabled 的轻量行。说明 `FFAXRowElement` 目前是并行附加而非替换默认行，R-26 不能按「已完成」计；下一批 P1 需用真实 AX 客户端重新验收，不能只依赖 4 条假数据源单测。

---

### 1.19 2026-10-22 文件说明迁移 Finder 注释（第二十轮 R-27 / J3-11）

- 问题：详情栏「文件说明」存 `UserDefaults["fileDescriptions"]`（绝对路径 key），列表「说明」列读 Spotlight `kMDItemFinderComment`；两个入口数据源不一致，改名/移动丢说明。
- 实现：`FFListColumns.swift` 新增 `FFFinderCommentStore`，用 `com.apple.metadata:kMDItemFinderComment` binary plist 读写；空值移除 xattr，兼容纯文本旧 xattr。详情栏优先读 Finder 注释、回退旧字典；列表说明列缓存改读 xattr。保存成功清旧字典并刷新；失败保留本地回退并中文提示。
- 迁移：首次启动 4s 后后台一次性迁移；路径存在且 Finder 注释为空才写；已有注释/失效路径/失败保留旧字典；成功条目删除；迁移标记 `fileDescriptionsMigratedToFinderCommentV1`。迁移跑完清缓存并刷新列表。
- 测试：新增 `FFFinderCommentStoreTests` 5 条（读写往返、纯文本兼容、迁移只写空注释、只跑一次、失败保留）；全量 **402 条 0 失败**；自检 **163 + 20 轮** 0 失败（DEBUG 26102216）。
- 真机：独立 Bundle ID 副本预置旧字典后启动；xattr 实际 **56 字节**，解码「旧说明迁移测试」；旧 `fileDescriptions` 键删除、迁移标记 1；展开详情栏 AX 读到「旧说明迁移测试」。
- 未验：详情栏描述字段在展开栏滚动区，自动化坐标点击受限；界面文本输入/回车保存未实机点击，store 写入与迁移已覆盖；Finder「显示简介」人眼确认待补。

---

### 1.20 2026-10-22 搜索范围（第二十一轮 R-28 / J2-07）

- 问题：搜索固定为当前栏递归 3 层 / 上限 500，没有范围 UI，无法只搜当前目录或两侧同时搜。
- 实现：`FFSearchScope`（本栏 / 含子目录 / 双栏）+ `PaneState.searchScope`。`本栏`/`双栏` 只过滤当前目录；`含子目录` 才调度递归（仍 3 层 / 500 条）；离开递归会取消挂起任务并清除追加结果。`PaneToolbar` 在搜索框右侧加 22pt 紧凑范围菜单（A 方案），带 AX label「搜索范围」，随搜索项隐藏，进入 keyViewLoop。`MainWindowController` 负责双栏镜像：任一侧搜索框驱动两侧；进入双栏同步两侧查询/范围，离开双栏清除对侧镜像并恢复完整列表；程序化更新不触发 delegate 循环。
- 测试：新增 7 条（范围枚举、工具栏菜单、三种范围过滤、双栏镜像/退出）；全量 409 条 407 通过（2 条测试宿主环境失败，见 §1.17）；自检 **163 + 20 轮** 0 失败（DEBUG 26102218）。字体 lint 手动核验 **127 / 9**，未超预算。
- 真机：DEBUG `26102217/18` 独立副本，左 `/tmp/ff-j207-left`、右 `/tmp/ff-j207-right`。
  - 双栏 + 输入 `alpha`：两侧搜索框都显示 `alpha`；左只剩 `alpha.txt`，右只剩 `alpha-right.txt`；子目录 `alpha-deep.txt` 不出现。
  - 左切「含子目录」：左出现 `alpha.txt + alpha-deep.txt`；右查询清空、范围回「本栏」，右栏 2 项恢复。
  - 左切「本栏」：左只剩 `alpha.txt`，右保持完整 2 项。
- 未验：递归命中 500 条时的「已截断」提示未加；搜索范围不跨启动持久化（每次启动回「本栏」）。

---

### 1.21 2026-10-22 批量整理（第二十二轮 R-29 / J3-10）

- 问题：Rust FFI `ff_organize_by_date/type` 已有但 Swift 无入口，无法按日期/类型整理当前目录。
- 实现（Swift 侧，Rust FFI 未使用、未改未删）：
  - `FFOrganizePlanner`（纯函数）：日期三档 `YYYY/MM/DD·YYYY/MM·YYYY` 默认 YYYY/MM、中文 9 类别；范围=当前目录全部顶层文件（子文件夹不动、排除隐藏文件）；目标重名→Conflict 不覆盖。
  - `FFOrganizeSheet`（FFModalSheet）：整理方式/日期格式弹出、统计「N 项移动 · M 项重名跳过」、计划清单（重名行橙色）、`执行后可 ⌘Z 一次撤销整批`；空目录/读取失败/无可整理文件走 sheet alert 中文提示。
  - `PaneState.performOrganize`：generation 计数防串批、后台 `moveItem`、`CoreBridge.invalidateCache`、发 `.paneFileOperationChanged`；`registerUndoOrganize` 整批一次 ⌘Z（右键菜单出现「重做批量整理」）。
  - 双入口：工具页 `batch-organize` 行（整理组，工具页共 6 工具）→ `menuBatchOrganize`；右键「整理当前目录…」→ `.fileListBatchOrganize` 通知（仅响应本窗口面板，Wave2 P0-4）。
- 真机发现并修复（TDD）：① Sheet body 塌陷成重叠一行——`buildBody` 子视图漏设 `translatesAutoresizingMaskIntoConstraints = false`，autoresizing 约束冲突被 `FFModalSheet` 量高时拆掉；② 工具页行是 AX button 但无 `accessibilityPerformPress`，AXPress 无效——补覆写（键盘路径原本就通）；③ 工具页断言 5→6 工具、Tab 环 6 行，新增 `testToolRowSupportsAXPress`。
- 测试：新增 13 条（12 条 FFOrganize 计划/执行/撤销 + 1 条 AXPress）；全量 **422 条 0 失败**（一次全量中 DuplicateScan 回归并发偶发失败，单跑与复跑通过）；自检 **163 + 20 轮** 0 失败（DEBUG 26102220）；新增文件 0 处裸 `NSFont`（存量 122）。
- 真机（DEBUG 26102220 独立 Bundle ID 副本，`/tmp/ff-org-test`）：AXPress 打开 Sheet 渲染完整；「按类型」→ /图片、/文档、/音频且日期格式弹出隐藏；执行后 3 文件实际位于 `2025/11/`、`sub` 未动、列表自动刷新；⌘Z 后文件回根目录；右键入口弹出同一 Sheet。
- 注意：独立 Bundle ID 副本与桌面副本**共享** `~/Library/Application Support/FlowFinder/`（缓存/索引/会话路径未按 bundle 隔离，既有行为），副本右栏会恢复用户真实会话——验证只在 `/tmp` 执行。
- 未验：重名冲突「跳过」行未单独实机构造验证；整理不含子文件夹内部（按定稿）；撤销不跨会话持久。

---

### 1.22 2026-10-22 项目文件夹整理与 AI 资源入库（用户指令）

- docs 归档：2026-10-18～10-21 的 11 份 PLAN、9 份 SPEC 及 `AUDIT-2026-10-19.md`、`交接文案-2026-10-20.md` 共 **21 份**移入 `docs/archive/2026-10/`（git mv 保留历史）；docs 根层只留 REQUIREMENTS / REQUIREMENTS-LEDGER / HANDOVER / ACCEPTANCE / DESIGN-SPEC / PRODUCT、当前批次 `PLAN/SPEC-2026-10-22-BATCH1.md`、`images/`、`index.html`。其中 `交接文案-2026-10-20.md` 已于 2026-10-31 随旧交接文档一并移除，当前只保留 `docs/HANDOVER.md`。
- 构建产物清理（用户确认）：删除 `build/`（127M）与 `build_stale_0021/`（135M）——Makefile 产物已改写 `~/Library/Caches/FlowFinderBuild/`，两目录不再被引用；`build-beta/`（v0.8.0-b1 发布资产）保留。释放约 262M。
- AI 资源入库：新增 `resources/ai-tools/`——`skills/`（15 个本项目相关用户级 Skill 快照，源自 `~/.qoder-cn/skills/`）、`plugins/grillme-matt/0.1.0`（插件完整拷贝）、`MCP-AND-SKILLS.md`（MCP 服务登记 + Skill 用途表 + 快照来源对照）。清单详见该文件。
- 未提交、未推送（连同 R-25…R-29）。


### 1.24 2026-10-22 P1 UI 状态与入口修复（第二十四轮 R-31）

- 工具栏：`PaneToolbar` 新增 `setSortField/setGroupBy`；`updatePaneUI` 同步 searchQuery/searchScope/sortField/groupBy，导航、切标签、列头排序后第二行不再停留在旧状态。
- 工具页：`SidebarToolPageView.updateContext` 按可用性签名增量重建；`SidebarView.refreshToolPageContext` 由 `updatePaneUI`/`activatePane` 触发；“返回收藏”纳入 Tab 环；焦点环绘制不再被 hover 守卫挡住。
- 标签/侧栏：单标签 `×` 关闭窗口；侧栏「在新标签页中打开」只按收藏有效性置灰，不再依赖被故意设为 `.disallowed` 的 `window.tabbingMode`。
- 右键：`ensureClickedItemSelected` 在复制/剪切/删除/跨栏/拷贝路径前先选中右键点击项；点击已选中项保留多选。
- 整理：右键「整理当前目录」按通知 source 视图路由到左/右面板，不再固定 activePane；按类型时「日期格式」标题同步隐藏。
- 显示设置：菜单改为固定名词 + 勾选态；隐藏的 Row2 控件移出 keyViewLoop。
- F-06 文案：右键菜单「AI 自动打标签」改为「按类型自动打标签」；关于页「AI 智能分类」改为「按类型自动分类」。
- 测试：新增 4 条 + 更新 3 条断言；全量 **430 条：分批 428 通过 + 2 条既有环境测试**；自检 **163 + 20 轮** 0 失败。
- 构建：`make build` 成功，版本 **0.8.0-26102224**；未执行 `make demo`，桌面副本仍为 26102221。
- 实机（DEBUG 26102223/26102224 独立 Bundle ID 副本）：显示设置菜单固定名词通过；工具页打开时全选 3 项后「批量重命名」即时可用；侧栏「在新标签页中打开」成功开出 Desktop 标签；单标签 `×` 关闭窗口；右键 clickedEntry 拷贝路径为 beta；非活动栏右键整理 Sheet 标题为右栏目录；整理 Sheet 按类型后「日期格式」标题消失；工具页 Tab 焦点环可见；P0 重命名冲突提示出现且未覆盖 beta。
- 未验：查重零保留 beep/行状态恢复（策略/单测已覆盖）、永久删除失败 sheet、右键删除/剪切后源/目标面板刷新的实机组合。

---

### 1.25 2026-10-22 全量 UI/UX 验收第一轮（R-32，进行中）

完整报告：`docs/AUDIT-2026-10-22-UX.md`；证据截图在 `docs/images/audit-2026-10-22/`。

- **F-01 P1 实时主题切换失配（已修复 R-33）**：R-32 复现深色→浅色后侧栏/顶栏/工具栏白字白底、列表头/详情栏仍深色；R-33 修复玻璃窗口显式外观与详情栏 cgColor 刷新，DEBUG 26102226 浅→深→浅实机通过。
- **F-08 P1 批量重命名（已修复 R-34）**：只处理文件，文件夹忽略并在标题提示；空扩展名不再追加点号；尾点清理。新增 4 条纯函数测试；窗口实机触发仍受菜单焦点限制。
- **F-02 P1 详情栏（已修复 R-35）**：展开后只剩「名称 + 创建日期」；根因是重排在同一轮布局遍历内读取尚未重排的信息区 frame（栏 132pt / 子视图仍 30pt），改为按栏自身 bounds 推导可用宽高；DEBUG 26102235 实机 3 种宽度 9 字段全部可见、无内部滚动条。磁盘可用空间仍未显示。
- **F-03 P1 网格**：文本文件全部棋盘格占位；单元偏挤。
- **F-04 P1 多标签**：12 个标签时后续标签与 `+` 被裁，无溢出处理。
- **F-05 P1/P2 查重**：Button 泄漏、组名 hash、`Zero KB`/`bytes`、右侧“删除”与底部 0 选择矛盾、筛选未接线。
- **F-06 P2 设置**：文件管理图标缺失、44pt 过期文案、指向不存在的“删除与安全”、界面尺寸未生效。
- **F-07 P2 列表**：修改日期列默认截断，长文件名尾部截断。
- **F-09 P2 设置分区**：“文件管理”实际只有“删除与安全”且缺图标；标签行多余“/”；网络存储空态重叠/无内容滚动条；快捷键重置行被搜索框裁切。
- **F-11 P1 1060×700**：Row2 控件重叠/裁切；列表类型、大小列消失，只剩名称/修改日期。
- 本轮通过：工具页上下文/焦点、侧栏新标签、单标签关闭、右键 clickedEntry、非活动栏整理、整理 Sheet 按类型、重命名冲突、关于页 AI 文案、冲突弹窗（跳过/保留两者/替换）。
- **Blocked（不冒充通过）**：删除确认、移动确认、标签弹窗、文件简介、QuickLook、引导/权限、高对比/VoiceOver/Reduce Motion、SMB 真实断线/更新、活动面板发光（窗口未 key）。补验方式见审计报告 §7。

---

### 1.26 2026-10-22 F-02 详情栏流动布局（第二十八轮 R-35，接手必读）

- **症状**：展开详情栏只剩「名称 + 创建日期」，其余 7 个字段不可见；无滚动条可救（`hasVerticalScroller` 已按 D-06 关闭）。
- **根因**：`rearrangeFlow()` 由 `layout()` 推迟到本轮布局遍历内执行，却用**子视图 frame**当可用空间——  
  实测栏 `bounds` 132pt、`contentModules` 108pt，而 `infoScrollView` 仍是折叠态 30pt（约束已 active，  
  引擎尚未把新 frame 下发到子视图）。`FFDetailsFlowLayout` 于是按 30pt 只给每列排 1 行；  
  遍历结束后没有任何事件再触发重排，错误布局固化。  
  教训：**布局回调里只能读自身 bounds 与已知常量，不能读后代 frame**；先前「改成读 clip 高度」无效正是踩同一坑。
- **修复**：新增 `infoAreaSizeForFlow`（高 = `bounds.height - 6 - 18`，宽 = `bounds.width - 8×2 - 图标区 - 8`），  
  行高改在脱离视图层级的 `flowMeasureRig` 里按该宽度测量，删掉布局内的递归 `layoutSubtreeIfNeeded()`，  
  把 8/8/6 缩进提成 `expandedSideInset` / `iconDividerWidth` 常量，让推导口径与约束同源。
- **回归**：`FFDetailsLayoutTests.testExpandedDetailsFlowFitsAllRowsIntoVisibleHeight`  
  ——刻意不 flush 布局、直接调 `rearrangeFlow()` 复现「子视图未重排」时刻；改前红（0 行 ≠ 8 行），改后绿。  
  既有 `testRowsStayAttachedWithScrollableOverflow` 仍断言「应具备纵向滚动能力」，与 D-06 冲突，  
  已按新契约改写（`hasVerticalScroller == false` + 可见列总高 ≤ 可视高度）并更名 `testRowsStayAttachedWhenBarShrinks`。
- **验证**：全量 16 批 **435 条 0 失败**；自检 153 通过 / 0 失败 + 布局压力 20 轮 0 失败；  
  独立副本（`com.flowfinder.f02.live`，DEBUG `0.8.0-26102235`）实机 760 / 1400 / 1600 三种宽度截图见  
  `docs/images/audit-2026-10-22/15~17-f02-after-*.png`。
- **未做**：磁盘可用空间（`_ = diskFree`）仍未展示；长名/长路径尾部截断归 F-07。
- **桌面副本（2026-10-22 用户授权后）**：覆盖为 **0.8.0-26102235** 并启动（PID 13208，窗口 1400×900，侧栏版本标签实测 `0.8.0-26102235 Beta`）。  
  部署方式：直接复制 `make build` 已产出的 Debug 包（`~/Library/Caches/FlowFinderBuild/Products/Debug/FlowFinder.app`，二进制 22:23 晚于全部源码），  
  未重跑 `make demo` 以免多递增一次构建号；`codesign --verify --deep` 通过（adhoc），旧 26102221 包备份在 `/tmp/ff-desktop-backup/`。

### 1.27 2026-10-23 第四轮 UI/UX 审计全量修复（R4-01…R4-32，接手必读）

审计：`docs/AUDIT-2026-10-23-UIUX-R4.md`（32 条确认 + 24 条通过 + 撤回/Blocked 各有记录）。  
用户指令「开始全量修复」→ 按审计 §9 的五批全部做完，**未提交、未推送、未覆盖桌面副本**。

- **第 1 批 R4-01 本地化根因**：工程此前**没有任何 `.lproj`**，中文界面里的 `Cancel`/`OK`/`bytes`/24 小时制  
  来自系统默认本地化与未指定 locale 的 formatter。新增 `Resources/zh-Hans.lproj/InfoPlist.strings`、  
  Info.plist 补 `CFBundleDevelopmentRegion` 与 `CFBundleLocalizations`，formatter 统一中文 locale；`FFLocalizationTests` 6 条。
- **第 2 批 R4-03/R4-02**：面板工具栏改「溢出分级」（`PaneToolbar.swift`，窄面板把分组/范围/排序收进「更多」，  
  下拉宽度由策略写死并有测试守住）；被宽度挤掉的列在「显示列」菜单标明原因；  
  任务中心终态成为事实终点，迟到进度不能把已完成任务改回「进行中」（`TaskService.swift:65`）。
- **第 3 批 R4-06/07/08/09/10/11**：新增 `FFNaming` 作为除侧栏/工具注册表外所有入口的唯一叫法来源；  
  侧栏开关改名避开 AppKit 保留的 `toggleSidebar:`（恒置灰的根因）；注册窗口菜单（`MainMenu.swift:24`）；  
  省略号统一 `…`；撤销/重做回「编辑」菜单并补校验；批量重命名入口禁用时写明阈值。`FFMenuContractTests` 17 条。
- **第 4 批 R4-04/05/13–18**：主题卡与设置侧栏选中态、未实现协议置灰 + tooltip、文件管理分区名/病句/伪设置行、  
  网络存储页容器与空态统一、快捷键页、关于页文案、全局搜索筛选与复选框外观、⇧⌘N 新建文件夹进入内联重命名并选中新项。  
  `FFSettingsPolishTests` 15 条、`FFNewFolderRenameTests` 2 条。
- **第 5 批 R4-21…R4-31 + R4-12/19/32**：详情栏位置 tooltip / 说明占位 / 目录大小异步汇总、任务面板条纹与按钮可用性、  
  「定位」按钮、侧栏「位置」去重、主题卡铺满、小字对比度 **2.26→5.89**、⌘⇧.、详情栏显隐归位「显示」菜单、  
  查重窗口只读路径框与最小尺寸 **600×400→720×480**、标签选择弹窗可点色点。
- **R4-32 是修 R4-12 时新抓到的独立缺陷类**（见 §7.2），影响面不止批量重命名。

**本轮三个必须带走的教训：**

1. **新测试文件没注册 pbxproj 会变成假绿**：症状是 `Executed 0 tests … ** TEST SUCCEEDED **`。  
   `FFMenuContractTests` 首跑即中招（见 §7.1）。任何新测试类跑完必须确认 `Executed N tests` 不是 0。
2. **`cacheDisplay(in:to:)` 不合成容器 `layer.backgroundColor`**：用它验背景色必得假绿，  
   但它适合验「子视图有没有画出来」——`FFBatchRenameTests.testBottomBarControlsArePainted` 就是这么用的  
   （整条按钮栏纯色即失败），绕开了窗口遮挡。
3. **动态色在构建期解析一次 = 钉死**（R4-32），已提为 `FFDynamicBackgroundView`，见 §7.2。

**本轮取证限制（下一个接手的人必须知道）**：本机被用户自有窗口完全遮挡，  
`NSRunningApplication.activate` + AXRaise 也无法把隔离副本置顶，所以**整屏目视截图与坐标点击不可用**；  
可靠手段只有 `screencapture -x -o -l<windowID>`（窗口自身 surface）、AX frame（`/tmp/ffgeom.swift`）  
和进程内位图。任何「看不见」的结论先怀疑遮挡，再怀疑布局。

**基线（2026-10-23 收口后以最终源码复跑实测）**：XCTest **17 批 516 条净 0 失败**（BATCH1 一条废纸篓类异步等待超时属环境抖动，单独复跑 16.8s 通过）、  
应用内自检 **153 通过 + 20 轮布局压力 0 失败**、Rust core **200 通过 0 失败**。  
**桌面副本（2026-10-23 用户授权后）**：`make build` 出 **0.8.0-26102301**（R4 全量），  
走 `flowfinder-desktop-copy-deploy` 门禁（新鲜度 + `codesign --verify --deep` 通过）备份旧包到  
`/tmp/ff-desktop-backup/FlowFinder-26102235.app` 后覆盖；实机取证 **PID 16478、窗口 260,30 1400×900、  
侧栏版本标签实测 `0.8.0-26102301 Beta`**。未重跑 `make demo`（避免多递增一次构建号）。

**本轮遗留观察（未修，已定性）**：

1. `FF_SELFTEST=1` 的 20 轮布局压力下，某栏目录加载会超过 10s 守卫并弹出「目录响应超时（磁盘或网络无响应），可重试」  
   （日志 `/tmp/ff-debug.log`：9:51:25.713 `mode=loading` → 9:51:35.657 `mode=error`，前置 `[CACHE-DIAG] listDirectory … cacheResult=-4`）。  
   同一副本**去掉自检、正常启动复跑：0 次超时**，两栏均到 `mode=content`；且直接执行二进制启动时系统报  
   `sandbox_extension_issue_file_to_process failed … (Operation not permitted)`，说明受保护目录的枚举在压力轮次里被拖住。  
   判定：**自检压力路径 + 非 LaunchServices 启动的环境产物，不是常规使用缺陷**。
2. 但暴露一个真实的诊断文案问题：10s 守卫无论根因是磁盘、网络、权限还是主线程排队，一律写「磁盘或网络无响应」，  
   会把用户往错方向引；同毫秒内 `[STATE-OVERLAY]` 被重复写 6–8 次，说明错误态在每轮布局里都被重设。  
   两条都归下一轮（提示分级 + overlay 幂等），本轮未改。
3. **R4-08 只修了一半**：注册窗口菜单后窗口清单已恢复（副本实测「窗口」菜单末尾出现 `FlowFinder` 条目），  
   但「进入全屏幕」实测仍不存在（只有系统注入的「填充 / 居中 / 全屏幕平铺」），且全库没有任何  
   `collectionBehavior` / `toggleFullScreen` 声明——要支持全屏得先确认自绘顶栏与 `titlebarAppearsTransparent`  
   在全屏下的行为，属独立改动，归下一轮。

**2026-10-23 接手复核修正（不改写上方当轮记录，以本节实测为准）**

| 上方原文                             | 复核结论（2026-10-23 接手轮实测）                                                                                                           |
| -------------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| 遗留观察 1「正常启动 0 次超时…不是常规使用缺陷」      | **定性不成立**。全新身份副本首启两栏同时「目录响应超时（磁盘或网络无响应）」，重试后仍超时；`sample` 显示工作线程 100% 停在 `open()`（`bulk_read.rs:114`），主线程空闲。见 §1.28 C1            |
| 遗留观察 2「10s 守卫文案一刀切」              | 可达性已证实（首启即触发），归 §1.28 C1 一并修                                                                                                     |
| 第 4 批 R4-18「进入内联重命名并选中新项」        | **半条不成立**：只选中新项，不进入行内编辑（两次新建、截图与 AX 均无编辑框）。见 §1.28 C3                                                                            |
| 遗留观察 3「『进入全屏幕』实测仍不存在」            | **记录不准确**：26102301 的「显示」菜单里有「进入全屏幕」（全库仍无 `toggleFullScreen`/`collectionBehavior`，即系统注入项）。应表述为「系统注入项存在、工程未声明全屏支持、行为未测」。见 §1.28 C2 |
| 第 4 批 R4-05「置灰并在 tooltip 写明尚未实现」 | **机制写错**：实测与代码都是**内联提示标签**（「FTP 暂未支持，目前只能连接 SMB 共享。」）+ 禁用「连接」按钮，`ConnectServerDialog.swift` 全文无 `toolTip`。见 §1.28 C16            |
| P3 R4-27「小字对比度 2.26→5.89」        | **待复算**：深色下实测侧栏分组标题 1.88、详情栏「46 项」1.84（同法对照选中项 9.30）。口径不同（1x 截图、取最暗/最亮 4% 均值），但明显低于 5.89，需按原口径复测后定性。见 §1.28 C14                  |

---

### 1.28 2026-10-23 接手复跑 + 四轮真机实测（接手实测轮，接手必读）

**范围**：基线全量复跑 + 五份独立 Bundle ID 副本、四轮真机实测，逐条核对 R4 审计与台账声称。  
本轮**未改产品代码、未 commit、未覆盖桌面副本**。证据：`docs/images/audit-2026-10-23-takeover/`（26 个文件）。

**基线复跑（当次实测）**：Rust **200 通过 / 0 失败**（3.49s）；Swift XCTest **17 批 516 条 / 失败测试 0 / 失败断言 0 / 挂起 0 / 构建失败 0 / COVERAGE complete**（BATCH1 本轮一次通过，未复现上轮的废纸篓类超时）；  
应用内自检 **7 类 153 + 落点 ①–⑩ 全 PASS + 20 轮布局压力 0 失败**。  
**153 与 163 的口径差已解释**：`[SELFTEST] ①…⑩` 是独立打印的 PASS 行，不在 7 类汇总里，**163 = 153 + 10**（本轮日志 `FAIL` 计数 0）。

**取证环境**：macOS 27.2；Qoder 窗口常年压在副本之上，`front-assert` 持续 `OWNERSHIP=MISMATCH`、**坐标点击全程不可用**；  
可用手段仍只有 PID-exact AX（`ax-window.swift` / 自定义 AX 工具）、`screencapture -l<windowID>`、进程内 `cacheDisplay`、`sample`。

**本轮必须带走的四条教训**

1. **AX 设置选中行会崩溃（P1）**：任何 AX 客户端（含 VoiceOver）对文件列表 `setAccessibilitySelectedRows` 触发  
   `EXC_BREAKPOINT/SIGTRAP` —— `FFQuickLookTableView.setAccessibilitySelectedRows(_:)` 的 `$0.accessibilityIndex()`  
   （`FileListView.swift:153`），2/2 独立副本复现、偏移一致。根因方向：`accessibilityRows()/accessibilitySelectedRows()`  
   用 `unsafeBitCast` 把 `FFAXRowElement` 伪装成 `NSAccessibilityRow`（`:134-149`），回写时收到的对象未必是自家元素。  
   这条同时**阻塞了 R4-21/31 等需要「先选中一行」的验收**。
2. **首启受保护目录卡在 `open(2)`（C1）**：`sample` 显示 `com.flowfinder.dirlist` 线程 1648/1648 采样停在 `open()` →  
   `bulk_read::list_dir_bulk_native`（`bulk_read.rs:114`）；主线程空闲、应用不卡死，但 10s 守卫先弹「磁盘或网络无响应」，  
   重试会再排一个同样会卡死的请求。预置 `/tmp` 路径的同一副本首帧即出内容 → 与受保护目录（TCC/iCloud）强相关。
3. **共享偏好会被副本改写**：副本与桌面共享 `~/Library/Preferences/com.flowfinder.native.json`（Rust 侧固定文件名）。  
   本轮一次误点把 `appearance.theme` 改成 `2`，收尾已 diff 并还原到原始 md5。**今后每轮收尾必须 diff + 还原该文件**。
4. **「工具窗口为键窗口 → 菜单/快捷键全废」本轮又绊了 3 次**（设置 ⌘,、工具 › 重复文件扫描…、⌘T）：  
   驱动前**先关掉所有工具窗口**并确认为主窗口为键窗口，再读菜单。


**与台账冲突（C 清单，修复队列见台账 §3「2026-10-23 接手实测」行）**

- 产品：C1 首启 `open()` 卡死 + 文案误导 · C3 ⇧⌘N 不进内联重命名 · C4 外部终端变更不刷新（应用内操作会刷新）·
  C7 查重组名仍 hash · C8 可释放量单位丢失/不一致 · C9 确认删除常亮且 0 选择点击无反馈 ·
  C10 查重列头字面「按钮」· C11 6 个标签即裁切无溢出 · C13 文件夹大小不递归汇总（4 KB vs 实际 1.3 MB）·
  C14 深色小字对比度待复算 · **C15 AX 选中必崩**。
- 文档口径：C2 全屏项存在 · C6 分批验证 Skill 的镜像**假隔离**（`Resources/Info.plist` 硬编码 bundle id，改 pbxproj 改不动产物身份）·
  C16 R4-05 是内联标签不是 tooltip · C18 `REQUIREMENTS.md:84` J4-08 标 ✅ 与 R-26「部分完成」冲突（已降级为 🔧）。
- 待定：C17 R4-31 色点 `AXPress` 返回不支持，需一次真实鼠标点击定性。

**复核通过（本轮实测成立）**：R4-01 本地化 · R4-02 任务终态（已完成 · 100%）· R4-04/R4-26 外观页选中态与铺满 ·
R4-05 FTP 内联提示 + 端口联动 · R4-06 命名统一 · R4-07 侧栏开关（菜单与 ⌥⌘S 均生效）· R4-08 窗口清单 ·
R4-09 省略号 · R4-10 撤销归位 · R4-11 阈值禁用 · R4-12 批量重命名窗口五项 · R4-13/14/15/16 设置四页 ·
R4-19 单面板无死标签 · R4-21 ①②（位置完整路径 help、说明「双击添加说明」占位）· R4-22/23/24 任务中心 ·
R4-28 ⌘⇧. · R4-29 详情栏显隐 · R4-30 只读路径 + 720×480 · R4-32 深色窗口背景（批量重命名与查重窗口）·
**J1-07 记住上次目录 · J2-03 跨栏拖拽（同盘移动、两栏即时刷新）· J4-06 QuickLook 空格/方向键/Esc · L-02 红绿灯关窗 ·
R-08 卡片留白只调宽（受控：位置与尺寸不变，仅左栏 457→446）· R-30 每组默认保留 + 独立确认弹窗（固定「无法撤销」、无「不再询问」）·
R-01/R-14 拖标签出窗成新窗（单栏、路径正确、源折单栏）· 主题重启持久化 · 空态文案**。

**C15 已于同日修复（TDD + 真机复验）**：setter 改为 `selectedRows as NSArray` → 只接受本表 `FFAXRowElement`；根因是 getter 侧 `unsafeBitCast` 造出的非法协议存在数组被 AppKit 回填。新增 2 条回归（外来行不改选中 / 本表行生效），全量 **17 批 518 条净失败 0**（唯一失败项单跑通过，判 ENV/ORDER-DEPENDENT），真机连续 3 次 AX 写选中不再崩溃。详见台账 §3。

**C1 部分修复（同轮）**：只修了「误导文案 + 授权误报」两条（超时文案列出权限/iCloud/网络三种原因；权限门超时显示「待确认」而非「已授权」），**Rust 侧 `open(2)` 阻塞本身未动**——阻塞 syscall 不可中断，可中断化需换非阻塞枚举或进程隔离，属独立改动；卡死时阻塞线程仍会泄漏。真机本轮未能复现卡死（新身份首启两栏直接载入 13/12 项），新文案的现场显示未取得真机证据。全量 17 批 **519 条 0 失败**。

**查重窗口簇 C7–C10 已修（同轮）**：组名去 hash、字节单位统一（`FFByteText`）、确认删除补 tooltip、组头补无障碍标签；`FFDuplicateLayoutTests` 5/5，全量 521 条（唯一失败项是详情栏布局 flaky，今日 2 败 2 过）。真机因查重窗口驱动不出（菜单/⌘D 无响应）未复核。

**修复队列现状（截至 2026-10-23 本会话结束）**

| 项 | 状态 | 证据/下一步 |
|---|---|---|
| C15 AX 选中必崩 | **已修** | 台账 §3；`FFAXVirtualizationTests` 6 条；真机 3/3 |
| C1 首启目录卡死 | **部分修**（文案 + 权限门状态机） | Rust `open(2)` 阻塞未动；真机卡死未复现 |
| C7–C10 查重簇 | **已修**（C9 降级为视觉问题） | `FFDuplicateLayoutTests` 5/5；真机未复核（窗口驱动不出） |
| C3 ⇧⌘N 不进内联重命名 | **已修** | 根因：`.ffTagCacheWarmed` 通知在重命名开始后 33-43ms 触发 `reloadData()` 销毁 textField。修复：`tagCacheWarmed`/`listColumnsDidChange`/Combine sink 三处加 `guard !isRenaming`；`isRenaming` 改 internal。`FFNewFolderRenameTests` 3/3；真机 0.8.0-26102305 ⇧⌘N 后输入「C3-fix-test」+ Return 成功重命名 |
| C13 文件夹大小不汇总 | **已修**（R4-21 已实现异步递归汇总） | 真机验证：`calculateFolderSizeAsync` 正确递归汇总——"照片 2026" 算出 32 KB（2 文件 31875 字节，`du -sh` 36K）；"子目录"（含嵌套子目录）算出 307 KB（2 文件 307200 字节，`du -sh` 300K）。`[DETAILS-DIAG]` 日志确认异步块被调用、守卫通过、sizeField 被回填 |
| C4 外部变更不刷新 | 待修 | 需在真实目录（非 /tmp）复测 FSEvents 是否启动 |
| C5 任务中心双空态 | **已修** | `TaskPanelWindowController.swift:211` 空态时 `statusLabel.stringValue = ""`（中央 `emptyLabel` 已传达空态） |
| C11 多标签溢出 | 待修 | 属布局取舍，动手前需先出 HTML 对比稿 |
| C14 深色小字对比度 | 待定 | 需按台账原口径复算 |
| C6 Skill 假隔离 | 待修 | 镜像内还需改 `Resources/Info.plist` 的 `CFBundleIdentifier` |
| flaky：详情栏行数 | 新增技术债 | `FFDetailsBarTypeRowsFlowTests.testRowsStayAttachedWhenBarShrinks` 今日 2 败 2 过，疑测试间状态污染 |

**本轮未验（原因明确，不冒充通过）**：VoiceOver 全走查（用户不测）· 高对比度（需改系统设置）· 60fps 手感采样（需 Instruments）·
SMB 真实连接（无服务器凭据）· 查重「实际执行删除 / 失败 sheet」· R4-31 色点可点性 · 长路径中段截断场景 · 拖拽手感评价（几何已过）。

### 1.29 2026-10-23 缺陷修复 + macOS 26 液态玻璃适配 + 真机 Bug 修复（第五轮审计后续）

**C5 修复**：任务中心空态时 `statusLabel`（右上角工具栏区）与 `emptyLabel`（中央覆盖层）同时显示「暂无任务」。修复：`TaskPanelWindowController.swift:211` 空态时 `statusLabel.stringValue = ""`，仅保留中央 `emptyLabel` 传达空态。

**右键菜单补全**：
- 「批量重命名…」缺失——`FFPaneMenuBuilder.buildMenu`（`FFCommon.swift`）在「重命名」后新增菜单项，`FFPaneActionsController.batchRenameSelected` 转发至 `MainWindowController.menuBatchRename`，`updateMainMenu` 按所选文件数（排除目录）控制可见/禁用 + tooltip。
- 「用所选项目新建文件夹」阈值从 `>= 2` 改为 `>= 1`（选中 1 个文件也可新建文件夹）。

**macOS 26 液态玻璃适配**：
- `MainWindowController.setupUI`（原 lines 873-885）窗口级背景改为 `#available(macOS 26.0, *)` 条件分支：macOS 26+ 用 `NSGlassEffectView(.regular, cornerRadius: 0)`，旧版保留 `NSVisualEffectView(.underWindowBackground)`。
- `FFGlassView` 已有完整液态玻璃封装（`.window`/`.panel`/`.component` 三级），panel/component 级早已使用 `NSGlassEffectView`。本次补全的是主窗口背景这一最后一个直接使用 `NSVisualEffectView` 的位置。
- `ThemeManager.findMainContainer()` 已支持 NSGlassEffectView 作为 contentView（lines 191-193），无需改动。
- 其他窗口（DuplicateScan/Settings/ModalSheet/TagRemovalSheet）已迁移至 `FFSolidSurfaceView`/`FFOpaqueContainerView`/`FFDynamicBackgroundView`，不涉及液态玻璃。

**按钮液态玻璃适配**：
- `FFPillButton`（发现功能药丸）：macOS 26+ 用 `NSGlassEffectView(.clear)` 胶囊背景替代自绘 `labelColor` 半透明底色；选中态叠 accent tint `CALayer`；焦点环保留。
- `FFHoverIconButton`（侧栏图标按钮）：macOS 26+ 用圆形 `NSGlassEffectView(.clear)` 作为 hover 背景，仅 hover/press 时显示。
- `FFSidebarRevealHost.button`（显示侧栏按钮）：macOS 26+ 用 28pt 圆形 `NSGlassEffectView(.clear)` 作为玻璃底座。
- 标准 `.rounded`/`.accessoryBarAction` 按钮由系统自动处理液态玻璃，无需改动。
- 面包屑/标签栏按钮在实体工具栏上（`FFDesign.operationAreaElevated`），不改。

**编译状态**：Swift 零错误。链接失败仅因 Rust FFI 库未针对当前架构编译（环境问题，非代码问题）。

**Bug 修复（真机测试反馈）**：
- **Bug 1（列表/网格单击变选择）**：`NSGlassEffectView` 直接作为 `window.contentView` 在 macOS 26 上拦截鼠标事件。修复：改用普通 `NSView` 容器作为 contentView，玻璃视图与 mainContainer 并列（玻璃底层、内容上层）。
- **Bug 2（网格文件夹图标尺寸异常）**：`itemSize` 高度初始 `+12` vs 缩放 `+20` 不一致（统一为 `+20`）；图标源 48pt 被拉伸到 88pt 显示（改为按 `thumbnailMaxEdge` 生成）。
- **Bug 3（列表选中框之间无间隙）**：根因是 `selectionHighlightStyle = .regular` 让系统先画满宽无间隙高亮，覆盖自定义 `drawSelection(in:)` 的 inset 间隙。修复：`selectionHighlightStyle` 改为 `.none`，`draw(_:)` 在 `super.draw` 之前手动调用 `drawSelection(in:)` 绘制 `insetBy(dx: 4, dy: 1)` + 5pt 圆角高亮，相邻选中行之间留出 2pt 间隙。

**改动文件**：`TaskPanelWindowController.swift`（1 行）、`FFCommon.swift`（新增菜单项 + FFHoverIconButton 玻璃适配）、`FFPaneActionsController.swift`（新增 action + 阈值修复）、`MainWindowController.swift`（液态玻璃分支 + FFSidebarRevealHost 玻璃底座 + Bug 1 视图层级重构）、`SidebarView.swift`（注释更新）、`FFPillButton.swift`（玻璃胶囊背景）、`FileGridView.swift`（Bug 2 itemSize 高度统一 + 图标源尺寸按 thumbnailMaxEdge 生成）、`FileListView.swift`（Bug 3 `selectionHighlightStyle` 改 `.none` + `draw(_:)` 手动调用 `drawSelection(in:)` + `dy: 0` → `dy: 1`）。

---

## 1.30 2026-10-24 详情栏重做（液态玻璃 + 三档小白条 + 完整内容）

规格与决策台账：`docs/SPEC-2026-10-23-DETAILSBAR.md`（10 项决策全部锁定）。最终 Debug **0.8.0-26102403**（真机证据采集于 26102402）；隔离副本 `com.flowfinder.native.detailsbarverify` 实机取证；**桌面副本已于 2026-10-24 用户授权覆盖为 26102403**（旧包备份 `/tmp/ff-desktop-backup/FlowFinder-26102308.app`，`codesign --verify --deep --strict` 通过）；**未提交、未推送**。

**用户决策**
- 空间关系 **C**：保持浮层；列表/网格 `contentInsets.bottom` + **`scrollerInsets.bottom`** 都 = 栏高 + 8，滚动条止于栏顶。
- 高度 **三档 54 / 132 / 240pt**，中点吸附 **93 / 186**；大档再受面板高 45% 约束。
- 小白条：白色胶囊 38×4pt、命中 120×16；**移除箭头按钮**；点击 = 折叠 ↔ 上次展开档；拖动 = 1:1 跟手、松手吸附；⌘I 与点击一致。
- 内容溢出：**栏内滚动**（`hasVerticalScroller = true`），全部行保留，不再隐藏末行。
- 图标：**A+B+C** 三入口（右下角手柄拖动 / 右键预设 64·48·96·200 / 触控板捏合）；上限 **200pt**；图标区宽 = max(132, 图标+32)，上限 **232pt**，信息区可退化为单列；设置页滑杆同步 48–200。
- 名称/路径：**不限行完整换行**；移除固定 `preferredMaxLayoutWidth=320`，按实际列宽回填。
- 玻璃：macOS 26 `NSGlassEffectView(.regular)`（旧系统 `NSVisualEffectView`）；玻璃作为底层兄弟视图，内容置上，避免再次拦截鼠标。
- 动画：0.28s `cubic-bezier(.32,.72,.28,1)`；拖动不插值；「减弱动态效果」降级。

**实现落点**
- `FFDetailsLayout.swift`：`FFDetailsTier` / `FFDetailsBarTierState` / 三档与吸附 / 图标边长三角夹紧 / 图标区宽 / 滚动列数 / 上次展开档持久化。
- `FFCommon.swift`：`FFDetailsFlowLayout.scrollLayout`（全部行分配、不截断）。
- `ExpandableDetailsBar.swift`：`FFDetailsGripHandle`（点击/拖动 4pt 分界 + AX Increment/Decrement）、`FFIconResizeHandle`、右键预设菜单、`magnify`、玻璃背景、滚动信息区、不限行换行、三档状态机。
- `FileListView.swift` / `FileGridView.swift`：`contentInsets` + `scrollerInsets` 同步。
- `SettingsWindowController.swift`：详情预览滑杆 48–200。

**验证**
- 新增 `FFDetailsBarV2Tests` **14 条**；详情三组 **33 条 0 失败**（2026-10-24 08:19）；Rust **200 通过 / 0 失败**。
- 全量 Swift **472 条：470 通过 / 2 条环境失败**（2026-10-24 实测）：`testHardcodedTokenBudget` 读取 `UI/` 目录 POSIX EINTR（shell 读同一目录正常）；`testDeleteIsNonBlocking` 删除通知 15s 超时（既有 flaky，未改 PaneState/TaskService）。代码相关失败 0。
- 真机：窗口 25115 @ (260,30) 1400×900；截图 `docs/images/audit-2026-10-24-detailsbar/`：
  - `01-collapsed-54.png` / `02-standard-132-image.png` / `03-large-240-icon200.png`。
- AX 拉手 `调整详情栏高度` pos (715,782) size 120×16，Value **54 → 132 → 240 → 132**（Increment/Decrement 各 `err=0`）。
- 点击拉手展开（54→132）与收起（按大档→54）各一次；右键图标菜单四项齐全，选「大」后标准档夹紧、大档 200。
- 大档下列表滚到底：最后一行完整在栏上方，列表滚动条止于栏顶。
- **桌面副本同步**：2026-10-24 用户授权覆盖为 26102403；启动 PID 49203、窗口 25479 @ (260,30) 1400×900，侧栏版本标签实测 `0.8.0-26102403 Beta`；重签名后 macOS TCC 权限被重置，Desktop/Documents 读取超时，需用户在系统设置重新授权（本轮未代点）。

**未验证/人工**
- 连续拖动 1:1 手感（合成拖拽事件未稳定送达）；触控板捏合真机手势；深色玻璃截图；信息区溢出后的实际滚动截图；设置页滑杆 48–200 真机拖动。

**踩坑**
- 新测试文件必须补 pbxproj 4 处条目（本轮首次用了与 `zh-Hans.lproj` 冲突的 FFFB ID，导致资源路径指向测试目录、构建报 `Tests/FlowFinderTests/zh-Hans.lproj` 不存在；改用 FFFC 后恢复）。
- 测试调用 `applyPreviewIconSize` 默认会写共享 `details_preview_size`，污染同进程后续测试与桌面 App；测试改为 `persist: false`，并已把被写成 120 的共享键恢复为默认。
- 全量串跑偶发 0% CPU 挂起（既有环境问题）；本轮改用 `-test-timeouts-enabled YES -maximum-test-execution-time-allowance 90` 重跑。

---

## 1.31 2026-10-24 工具模块合并到底栏

规格：`docs/SPEC-2026-10-24-TOOLSBAR.md`。最终 Debug **0.8.0-26102405**；**桌面副本已自动更新为 26102405**（2026-10-24 起每次构建自动覆盖）；隔离副本 `com.flowfinder.native.toolsverify` 真机取证；**未提交、未推送**。

**构建与桌面副本（2026-10-24 起强制）**
- `make build` 结束后自动执行 `scripts/deploy-desktop-copy.sh`：签名门禁 → 备份旧版到 `/tmp/ff-desktop-backup/FlowFinder-<旧版本>.app` → 覆盖 `~/Desktop/FlowFinder.app` → 校验签名/版本 → 重启桌面副本。
- 只覆盖不构建：`make desktop-copy`；只覆盖不重启：`FF_DESKTOP_RELAUNCH=0 make desktop-copy`。
- ad-hoc 重签每次都会改变代码签名，macOS TCC 可能重置文件访问权限；启动后若出现「需要文件访问权限」需用户在系统设置重新授权（未代点）。

**用户决策（7 项）**
- 详情栏右侧**外侧** 36pt 圆形扳手按钮；点击向左长成工具栏，详情栏缩成 **54pt 圆，只显示文件图标**（无文字、不可点）。
- 几何 **A**：详情圆 left 8，工具栏 left 70 → 右缘（右侧留 52pt 给圆钮），双列工具。
- 高度 **B**：工具栏继承详情栏当前档位（54/132/240），无拉手；54 档列表滚动。
- 返回 **自动**：执行任一工具后立即回详情（工具窗口/Sheet 继续）；切换选中文件、目录或活动面板也回详情；无手动返回。
- 工具栏**不自动缩回圆钮**；右端圆钮保留为蓝色高亮状态指示，**不可点**。
- 侧栏品牌旁工具胶囊与侧栏工具页入口退役。

**实现落点**
- 新增 `FFToolsBar.swift`：`FFRoundToolButton`（AXPress、整圆热区）、`FFDetailsCircleView`、`FFToolsBarRow`（整行热区、AXPress、可用性提示）、`FFToolsBarView`（玻璃、双列滚动）、`FFToolsModuleCoordinator`（open/close/自动回详情/高度常量同步）。
- `MainWindowController`：详情栏 trailing 改 -52；每面板安装协调器；`toolContext(for:)` 按面板取上下文；`updatePaneUI` 调 `contextDidChange`；`activatePane` 切换活动面板关闭所有工具；⌘I 先关工具再展开详情。
- `SidebarView`：胶囊不再加入视图层级（对象保留仅供旧测试直接调用）。
- 测试：新增 `FFToolsBarV2Tests` 7 条；删除侧栏工具页/胶囊的 12 条旧测试，`FFBatch4Tests`/`FFBatch2IntegrationTests` 去掉胶囊/Tab 环断言；全量 467 条（472 − 12 + 7）。

**验证**
- `FFToolsBarV2Tests` **7/7**；`FFToolPageCatalogTests` 3/3；全量 **467 条断言 0 失败**；Rust 200/0。
- 全量套件被判失败仅 2 条既有环境 flaky：`DuplicateScanBrowseRegressionTests.testBrowseSheetReappearsAfterDeleteAndRescan` 串跑 30s 谓词超时、**单独复跑 16.8s 通过**；`FFBatch2IntegrationTests.testHardcodedTokenBudget` 外部卷 POSIX EINTR（shell 读同目录正常）。
- 真机隔离副本（窗口 25587 @ 260,30 1400×900）：
  - `docs/images/audit-2026-10-24-toolsbar/01-tools-open-132.png`：详情先展开 132 → 工具栏 132、双列 6 工具、详情圆、右圆钮蓝色；
  - `02-tools-open-54.png`：详情收起 54 → 工具栏 54，列表滚动；
  - 点「任务中心」「设置」→ 对应窗口打开且底栏立即回详情；切换选中文件 → 底栏自动回详情并显示新文件摘要；
  - 可用性提示正常（批量重命名「至少需要 2 个文件」）；右端圆钮工具态为状态指示。
- 全量日志：`docs/images/audit-2026-10-24-toolsbar/full-suite-26102405.log`。

**未验证/人工**
- 活动面板切换的物理点击自动回详情（代码已接 `activatePane`，本轮用选中变化路径验证）。
- 54 档工具栏只有约 1 行可见，需滚动（用户选择 B 的直接结果）。
- 深色玻璃、减弱动态 morph、全部 6 个工具真实执行（本轮验证任务中心与设置）。
- 桌面副本已于 2026-10-24 自动更新为 26102405（`make desktop-copy` 首次执行，备份 26102404）；桌面 App 启动后因重签触发权限门，需用户重新授权。

**踩坑**
- 工具栏高度最初用 `heightAnchor == detailsBar.heightAnchor`，在无窗口测试容器里被内容固有高度把详情栏一起撑到 180；改为打开时同步常量（`toolsBarHeightConstraint.constant = detailsBar.currentHeight`）。
- 共享 `FFDetailsBarLastExpandedTier` 被真机操作写成 240，污染新测试（详情栏在 400 高容器扩到 180）；测试 setUp/tearDown 隔离并清理共享键。
- 自定义行的图标/文字子视图会截获点击；`FFRoundToolButton`/`FFToolsBarRow` 覆写 `hitTest` 让整圆/整行成为热区，并补 `accessibilityPerformPress`。

---

## 1.32 2026-10-24 药丸详情栏 + 独立圆形工具簇（推翻并取代 §1.31）

规格：`docs/SPEC-2026-10-24-TOOLSBAR.md`（第二轮）、`docs/SPEC-2026-10-23-DETAILSBAR.md`（本轮修订）。最终 Debug **0.8.0-26102408**（26102407 工具清单调整后重建）；`make build` 已自动备份 26102407 并覆盖/重启桌面副本；**未提交、未推送**。

**为什么推翻 §1.31**
用户判定第一版「36pt 圆钮 + 双列文字工具栏」理解错误：要的是「54pt 药丸详情 + 54pt 圆形工具」，展开隐藏工具按钮，工具态详情缩成 54 圆、工具变成 N 个**独立 54pt 圆**紧贴 54pt ×，而不是药丸容器/文字列表/状态指示圆钮。

**锁定模型（本轮）**
- 默认：54pt 药丸（半径 27）+ 54pt 圆形扳手，同高同心；栏 trailing −70。
- 展开：132/240 **卡片**（12pt 圆角，内边距 30/52；不再沿用高度/2 的药丸半径）；工具按钮自动隐藏，卡片铺到 trailing −8。
- 点击白色拉手或药丸/展开卡片空白区域都切换折叠展开。
- 工具态：仅折叠时可开；详情缩成 left 8 的 54pt 图标圆；原按钮变 54pt ×；N 个独立 54pt 玻璃圆右对齐紧贴 ×（默认间隙 8）。
- 仅列**当前可用的文件工具**：文件夹无选中 3、选中 ≥2 个 4、空路径 1；**设置/关于是应用命令，不进入工具簇**；执行后自动回默认；选中/目录/活动面板变化只刷新，不关闭；关闭只认 ×。
- 窄面板：间隙 8 → 2 → 横向滚动（内容右对齐）。


**实现落点**
- `ExpandableDetailsBar`：`updatePillShape()` 在布局/档位变化时把栏体、玻璃、描边圆角同步为**折叠 27 / 展开 12**；`compactView` 改为 `FFPillPassThroughView`（整块穿透命中），空白点击由 `FFMouseInterceptorView.onClick` → `handleGripClick()`；新增 `onExpansionChanged`；收起态隐藏状态栏；compact 填满 54 并垂直居中，左右 20；展开内边距按档位 30/52。
- `FFToolsBar.swift` 重写：`FFGlassCircleButton`（54pt 玻璃基类、hover、整圆热区、AXPress、隐藏/淡出时 hitTest 返回 nil、`acceptsFirstMouse`）、`FFRoundToolButton`、`FFCloseToolButton`、`FFToolCircleButton`、`FFDetailsCircleView`、`FFToolsClusterView`（滚动 + 8→2 压缩 + 右对齐）、`FFToolsModuleCoordinator`（打开/关闭/自动回默认/上下文刷新/展开隐藏按钮/trailing −70↔−8）。
- `MainWindowController`：详情栏 trailing 交由协调器管理；每面板一个协调器。
- `FFMiniThumbnailStackView.swift`：`FFMouseInterceptorView` 增加单击回调；新增 `FFPillPassThroughView`。

**测试**
- 先红后绿：`FFDetailsPillTests` 4 条（半径 27/12/12、内边距 30/52、内容居中、状态栏隐藏、空白点击）；`FFToolsBarV2Tests` 12 条（默认同高同心、展开隐藏并铺满、展开不可开、详情缩圆 + ×、3/4/1 刷新不关闭、独立 54 圆紧贴 ×、8→2→滚动、执行回默认、× 关闭、活动面板保持、AX、真实窗口 mouseDown）。
- 定向回归 **48 条 0 失败**（详情三组 26 + 工具 12 + catalog 3 + FFBatch4 7）。
- Rust `cargo test` **200 passed / 0 failed**。
- 全量 Swift **538 条 0 失败**（29.060s；`-skip-testing` 排除 2 条既有环境测试）。`DuplicateScanBrowseRegressionTests.testBrowseSheetReappearsAfterDeleteAndRescan` 单独复跑 **16.656s 通过**；`FFBatch2IntegrationTests.testHardcodedTokenBudget` 在 `timeout 150` 内 **Executed 0 tests**（测试宿主/外部卷阻塞；shell 直接读取同目录 87 个 UI 文件 0.04s，文件本身正常）。
- 应用内自检 `FF_SKIP_PERMISSION_GATE=1 FF_SELFTEST=1`：策略 71 + 区域 7 + 行为 4 + 焊接 35 + 避让 5 + 宽度 9 + 外壳 22 = **153 通过 / 0 失败**，独立落点 ①–⑩ 全 PASS，布局压力 **20 轮 0 失败**（26102406 日志 `/tmp/ff-debug.log`；进程检查完成后未自行退出，90s 超时终止，属既有行为；26102407/26102408 未重跑）。

**真机（桌面副本 `0.8.0-26102408`，窗口 26221 @ 260,30 1400×900）**
- 证据目录 `docs/images/audit-2026-10-24-pilltools/`：
  - `01-default-pill.png`：默认 54 药丸 + 54 圆扳手；
  - `02-tools-5.png`：历史（26102406）无选中 5 个工具圆 + ×；
  - `03-tools-6.png`：历史（26102406）选中 2 项 6 个工具圆（批量重命名出现）；
  - `04-expanded-132.png`：首版 132 胶囊（历史，暴露内容被半圆端裁切）；
  - `05-run-settings-returned.png`：执行「设置」后自动回默认，设置窗口独立；
  - `06-default-pill-26102407.png` / `07-expanded-card-26102407.png`：修复后默认药丸与 132 卡片（12pt 圆角、内容完整）；
  - `08-tools-3-26102408.png` / `09-tools-4-26102408.png`：26102408 无选中 3 个文件工具、选中 2 项 4 个（均无设置/关于）。
- AX：滑块「调整详情栏高度」Value 54 ↔ 132；工具态按钮依次为重复扫描/批量重命名/批量整理/任务中心/设置/关于 + 关闭工具；选中变化后批量重命名实时消失且工具不关闭。
- **物理点击（非 AXPress）26102408**：点工具钮 → 3 个工具圆；选中 2 项 → 4 个；点 × → 回默认。26102407 曾验证点设置圆打开设置并回默认，26102408 起设置/关于不在圆钮中。
- 点击药丸空白（窗口坐标约 500,741）实测 54 → 132。

**26102406 真机回归缺陷与根因（26102407 已修）**
- **工具钮物理点击无效**：工具钮与关闭钮共用同一 frame，关闭钮初始 `isHidden=true` 但 `FFGlassCircleButton.hitTest` 未判断 `isHidden`，仍返回自身；关闭钮后添加、层级更高，吞掉了工具钮的全部鼠标点击（AXPress 不经过 hitTest，所以此前误判为通过）。修复：隐藏或 `alphaValue ≤ 0.01` 时 hitTest 返回 nil；补 `acceptsFirstMouse`。新增 `testToolButtonReceivesPhysicalMouseDownInWindow`：先红在 `hitTest` 返回 `FFCloseToolButton`，修复后绿。
- **展开态被药丸圆角裁切**：`updatePillShape()` 一律使用 `bounds.height/2`（132→66），展开卡片内容被半圆端裁掉。修复：折叠 27、展开 12；单测由“半径 66/120”改为“12”。

**未验证/人工**
- 240 大档真机截图（单测覆盖半径 12/内边距 52）。
- 深色玻璃、减弱动态动效、捏合手势、窄面板横向滚动与全部 6 个工具的真实执行。
- 拖动拉手连续手感与背景点击收起（单测覆盖，真机以拉手收起）。
- 工具圆钮的 Tab 环未接（鼠标与 AXPress 可用）。
- 桌面副本启动即弹出「需要文件访问权限」应用内门；已点「稍后」继续验证，未代点任何 TCC 系统授权。


## 1.33 2026-10-24 任务按钮注水 + 弹性开合动画（26102409）

规格：`docs/SPEC-2026-10-24-TOOLSBAR.md` T-11…T-13。最终 Debug **0.8.0-26102409**；`make build` 已自动备份 26102408 并覆盖/重启桌面副本；**未提交、未推送**。

**任务按钮**
- 有新任务记录（App 任务 ∪ Rust 系统任务，含已完成/失败，直到清除）时，右侧 54pt 工具钮换成 `.listChecks` 任务图标；点击仍打开工具簇，不直接开任务中心。
- 图标注水：已完成进度从图标底部上升，100% 注满；默认任务钮与簇内任务中心圆共用同一百分比。
- 进度聚合：有活动任务 = 活动任务平均；无活动但有记录 = 100%；无记录 = 0。已完成历史不会拉高新任务进度。
- 任务中心圆只在有任务记录时出现；清除记录后消失。无任务计数 2/3/0，有任务 3/4/1（无选中/选中≥2/空路径）。

**弹性动画**
- 圆钮按下 0.94（0.08s），松开弹簧回 1.0（0.22s）；动作改在 mouseUp 触发，AXPress 不变。
- 详情栏缩成按钮：宽度约束从整栏 0.34s 弹性收缩到 54×54，圆角 27 自然成圆；内容淡出、左侧图标圆淡入；完成后隐藏详情栏。
- 工具圆从 × 一侧向左 `CASpringAnimation` 滑入（damping 14 / stiffness 190 / stagger 0.025s），关闭反向滑回。
- 详情栏 54↔132/240 高度 0.36s、`(0.22, 1.18, 0.36, 1.0)` 轻微过冲；关闭 0.26s；内容 0.12s 淡入。
- 减弱动态效果全部跳变；工具簇内容刷新不重播入场。

**实现落点**
- `TaskService.swift`：`FFTaskSummary` + `FFTaskPresence.summary`（合并两个任务源、活动平均、无活动=1）。
- `FFToolProtocol`：`FFToolContext.hasTasks`；`TaskCenterTool` 无任务返回 `.disabled("暂无任务")`。
- `FFToolsBar.swift`：`FFWaterFillIconView`（mask 水位，0.3s 注水）、`FFGlassCircleButton.showTaskProgress`（0.2s 图标交叉淡化、AX 值）、按下/松开弹簧、工具簇 stagger 入场/反向退出、协调器订阅两个 `@Published` 任务源并维护宽度/内容形变。
- `ExpandableDetailsBar`：`prepareForMorphOut/In`、`animateMorphContentIn`、高度弹性曲线。
- `MainWindowController`：`toolContext(for:)` 注入 `hasTasks`。

**验证**
- `FFTaskButtonTests` 3/3：进度聚合、任务中心条件显隐/注水、任务钮切换/恢复且仍能开工具簇。
- `FFToolsBarV2Tests` 13/13（新增真实窗口形变收敛测试）；`FFDetailsPillTests` 4/4；catalog 3/3；定向 23/0。
- 全量 Swift **542 条 0 失败**（29.243s；跳过 2 条既有环境测试）；Rust 200/0（未改 Rust）。
- 真机 26102409：AX 确认物理点击后工具簇打开且无任务时只有重复扫描/批量整理两个圆；详情栏在打开过程中保持可见，完成后隐藏。
- **真机动画录屏/TCC 阻塞**：取证时系统弹出「FlowFinder 想访问文稿文件夹」，按纪律未代点；录屏未捕捉到点击后的中间帧，弹性手感与任务注水尚未真机确认，需用户处理 TCC 后用真实任务复验。

**未验证/人工**
- 弹簧手感（按下、收缩、滑出、展开过冲）需真机目视/录屏确认。
- 有真实任务时的注水图标与进度推进；减弱动态效果；240 大档弹性。
- 260+ 条历史项不受影响；`FFTaskSummary` 只读快照，不改变任务执行逻辑。

## 1.34 2026-10-25 侧栏与搜索真机审计 + 两个导航缺陷修复（26102501）

最终 Debug **0.8.0-26102501**；`make build` 已自动备份 26102409 并覆盖/重启桌面副本；**已推送 `origin/feat/v0.9-overhaul`（功能提交 `1ccba73`，2026-10-25）**。

**审计结论**
- 侧栏实际只有 **个人收藏 / 位置 / 标签** 三段；早期截图里的「工作区 / 最近任务 / 站点 / 自动化 / 扩展 / 更多 / waltxx」是后面 Qoder 窗口透过液态玻璃的**透字**，把 FlowFinder 移到壁纸区后全部消失（`/tmp/ff-resume-261024/moved-right.png`）。后续审计不要再把这些当成缺失项。
- 已验：收藏单击导航（下载 / AI 生图）、位置行（Iris-Data / Parallels Desktop / Macintosh HD）、设备悬停信息（名称 / 文件系统 / 容量 / 可用 / 使用率）、标签筛选与再点恢复、收藏右键 6 项、搜索范围菜单、`含子目录` 真实递归（临时目录当前层 1 条 / 深层追加 1 条）、搜索清空后列表恢复。

**缺陷 1：收藏复点无效（已修）**
- 现象：当前目录在收藏的子目录内时，该收藏行保持选中；单击它一次不导航（需先点另一个收藏）。
- 根因：导航只挂在 `outlineViewSelectionDidChange`，选中行不变时没有事件。
- 修复：`SidebarView.swift` 的 `FFFNoDisclosureOutlineView` 增加 `onReselectRow`——`mouseDown` 记录点击行是否为“按下前已选中”，`super.mouseDown` 返回后若仍是单击、且鼠标位移 ≤3pt（排除拖动收藏重排），调用 `navigateToSelectedFavorite()`。接线在 `favoritesOutlineView` 初始化处，与 Enter 激活复用同一导航入口。

**缺陷 2：清空搜索后 Return 误入首项（已修）**
- 现象：搜索 → ⌘A/Delete 清空 → Return，列表恢复全量，同时同一个 Return 打开自动选中的首项，直接进入第一个文件夹（未命名文件夹 / sub 两次复现）。
- 根因：搜索框 Enter 固定走 `paneToolbarDidRequestOpenResult`；该方法在无选中时先落首项再 `menuOpen`，没有判断搜索词是否为空。
- 修复：`MainWindowController.paneToolbarDidRequestOpenResult` 在激活面板后先判 `searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty`，空/纯空白直接 return；非空仍保留“无选中落首项再打开”的原设计。

**验证**
- 新增 `FFBatch2IntegrationTests.testSearchEnterWithEmptyQueryDoesNotOpenFirstItem`：先搜 alpha 再清空，调用 Enter 打开入口，断言路径不变且 `selectedFiles` 为空。`xcodebuild build-for-testing` 通过；单测 **passed (0.914s)**；全套未重跑（最近全量 542 条 0 失败，2026-10-24）。
- 真机桌面副本 26102501：子目录内单击 AI 生图收藏一次即回 AI 生图根（`fix1-inside.png` → `fix1-after-reselect.png`）；搜索 Gemini → 清空 → Return 后仍在 AI 生图，未进入 `未命名文件夹`（`fix2-search.png` → `fix2-after-empty-return.png`）。临时目录与测试数据已清理，AI 生图 57 项完整、废纸篓为空。
- 重启后桌面副本弹出自身「需要文件访问权限」门与系统「FlowFinder 想访问『桌面』」TCC；按纪律未点允许，需用户选择“稍后/不允许/允许”后继续使用。

**后续补验（同版本 26102501）**
- 六个收藏逐个单击均跳转正确（桌面 / 文档 / 下载 / 应用程序 / AI 生图 / Cline）。
- 侧栏拖宽：从边缘条起拖可调宽，从列表内容区起拖无效；恢复后 outline 186 / 滚动区 208，跨重启持久化未验。
- 标签：新建（AX「创建」）、改色、删除均生效；无重命名菜单项。
- 收藏右键 6 项在临时收藏 `~/Downloads/ff-fav-test` 上逐项执行：显示简介（独立窗口，位置 `/Users/waltxao/Downloads`、0 字节 1 项）、新标签页、新窗口（面包屑与 `probe.txt` 行正确）、上移/下移（AX 顺序往返复原）、从边栏移除（余 6 项；`SidebarFavorites` 解码为 桌面/文档/下载/应用程序/AI 生图/Cline）。临时目录已删，Downloads 刷新后不再出现。
- 双栏搜索：首次进入右栏 Desktop 报「目录读取超时」，重试即载入；再次进入 3s 内正常（偶发，与 C1 同型，未取样）。范围「双栏」时两侧输入框同步，输入 `2026` 后左 9 行 / 右 6 行各自过滤；切「本栏」后解耦（左清空恢复 12 行、右保留 `2026`）；切回单栏 804×900，保留当前活动栏的标签。证据为本地 `docs/images/audit-2026-10-25-sidebar-search/`（含个人文件名，未随公开仓库上传）。

**补验发现（未修）**
- 末项「下移」菜单项仍为 ON，点击 no-op；首项「上移」边界未验。
- 外部删除已选目录并刷新后，详情栏仍残留 `ff-fav-test -- · 文件夹`；清空 `AXSelectedRows` 也不消失。与早前「误入后详情栏残留 sub」同型，已第二次复现——建议单独立项查详情栏/选中项同步。

**仍未验**
- 侧栏宽度跨重启；动画手感/减弱动态/240 弹性（仍是 26102409 的未验项）。

## 1.35 2026-10-26 v0.8.0-b2 发布（26102601）

- **发布**：GitHub prerelease [`v0.8.0-b2`](https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b2)，构建 `0.8.0-26102601`；产物 `FlowFinder-0.8.0-b2.dmg` / `.zip` / `.sha256`。
- **内容**：R-25…R-39 + 2026-10-25 侧栏/搜索修复与补验；已知问题（末项「下移」未置灰、外部删除后详情栏残留已删项）未修，随版说明。
- **打包**：`BETA_LABEL=b2 make beta`；产物在 `build-beta/`；打包改写的 `.a/.dylib` 已按路径还原，只提交版本号与文档。
- **验证**：CFBundleShortVersionString `0.8.0` / CFBundleVersion `26102601`；`codesign --verify --deep --strict` 通过；DMG/ZIP `shasum -a 256 -c` OK；XCTest 542（2026-10-24，全套未重跑）/ 自检 153 + 20 轮 / Rust 200。
- **分支**：发布提交推送到 `feat/v0.9-overhaul`，并快进 `main`；tag 用 `--target <40位SHA>` 固定到发布提交，发布后回读校验。
- **桌面副本**：2026-10-26 已用 Release 构建 `build-beta/DerivedData/Build/Products/Release/FlowFinder.app` 执行 `deploy-desktop-copy.sh`，桌面副本从 26102501 更新为 **26102601**（旧包备份 `/tmp/ff-desktop-backup/FlowFinder-26102501.app`）；重签后 TCC 权限被重置，应用启动弹出「需要文件访问权限」与系统「访问桌面」提示，待用户授权。

## 1.36 2026-10-27 B0 可靠性批次 + 真机验收（`feat/v1-b0`，接手必读）

- **分支/版本**：`feat/v1-b0`，Task 1–7 均有本地提交；**2026-10-28 已本地 ff 合入 `feat/v0.9-overhaul`（HEAD `a3986e6`）并删除 `feat/v1-b0`，未 push**；`make build` 产出 **0.8.0-26102701**，并按既有规则自动覆盖并重启桌面副本（旧 26102601 备份在 `/tmp/ff-desktop-backup/`；该副本早于 10-28 两处评审修复）。
- **本批代码**：

| 任务 | 文件 | 行为 |
|---|---|---|
| 1 窗口几何 | `UI/FFWindowGeometry.swift` + `MainWindowController` 接线 | 单/双栏与加宽目标帧按 `NSScreen.visibleFrame` 钳制；单测 5/5 |
| 2 标签合并 | `Model/FFTabMergePolicy.swift`、`PaneTabs.swift`、`MainWindowController+Tabs.swift` | 双→单按 MRU 合并两栏标签，活动标签取可见/最近使用，自动默认标签双端统一丢弃 |
| 3 复制撤销 | `Service/FFCopyUndo.swift` + 4 个复制入口 | 仅整批成功才捕获收据；撤销前校验 size/mtime/文件身份，目标被改则跳过；删除走废纸篓 |
| 4 目录枚举 | `Service/FFDirectoryService.swift` + `PaneState.loadDirectory` | 4 槽 OperationQueue、可取消、30s 超时、errno 中文文案；排序回 MainActor；代次守卫保留 |
| 5 焦点 | `PaneStoreTests` 新增 1 条 | 固定 activePane 单源 |
| 7 Rust 原子替换 | `rust-core/src/core/parallel_ops.rs` | 目标目录临时文件 + 备份 rename + 交换；失败恢复原文件；目录替换/回滚有测试 |

- **验证数字**：分支内全量 Swift **587 条 0 失败**（59.1s，`** TEST SUCCEEDED **`，EXIT 0，`/tmp/ff-b0-full-inrepo.log`）；Rust **206/206**；`make build` 成功。
- **真机五项**（桌面副本 PID 32108；1920×1080，visible `0,62,1920,988`）：

| 项 | 实测 |
|---|---|
| 1. AI 生图 57 项不误报超时 | 冷启动两栏各载入 57 项（日志 9:38:36.667/.669），无超时；独立脚本实测枚举 57 项 `listMs=0.9`。**首次例外**：重建后首次访问该卷的两次加载分别在 9:33:33/9:33:50 以 30s「目录读取超时」结束，期间没有任何 `loadDirectory 完成` 日志；系统权限授权完成后刷新与再次冷启动均正常——判为权限弹窗阻塞 syscall 的首轮场景（见风险 a） |
| 2. x=945 双栏不跑出屏幕 | AX 把窗口设到 x=945 后切双栏，实测 **x=520 / 1400×900 / 右缘 1920**，完全在屏内（钳制生效） |
| 3. 复制撤销 | `/tmp/ff-b0-accept` 夹具：改过目标的 ⌘Z 保留 29 字节文件，日志 `[UNDO] 目标已变化，跳过移入废纸篓`；未改副本 ⌘Z 后目标目录为空（按 `FFTrashMover.trashItem` 进废纸篓，单测覆盖） |
| 4. 双→单标签合并 | 合并前左 1（AI 生图，默认标签）+ 右 3（Applications 激活/Desktop/AI 生图）；合并后单栏 3 标签，Applications 保持激活，默认标签按策略丢弃 |
| 5. 20+ 轮切换稳定性 | 30 轮单双栏快速切换：线程 **6→7→6**、RSS 243→299MB（含 Applications 202 项）、窗口 894×900 始终在屏内，无崩溃/卡死 |

- **已知风险（转入 B1/B2）**：
  a) **权限弹窗期间仍会 30s 误报超时**：TCC「访问可移除卷宗」未响应时 syscall 阻塞，超时计时器先到，UI 落错误；用户授权后同一目录秒开。B1 需权限感知/延长或区分阻塞原因。
  b) 4 槽 OperationQueue 仍可能被挂起 syscall 占满；取消只放走调用方（Task 4 报告 §9.1/§9.7）。
  c) 原子替换的临时/备份文件无启动清扫；`move_single` 的替换未纳入本次 Rust 原子路径。
  d) `FFDirectoryErrorText` 的 ENOENT 文案用 Cocoa 260，与 errno 4 的口径讨论未改；错误文案里的超时秒数未统一。
  e) PaneState 绕过 Rust 目录缓存（B2 计划 Swift 侧缓存）；`isHidden` 语义变宽已在 Task 4 报告 §9.3 记录。
- **证据**：`/tmp/ff-b0-full-inrepo.log`、`/tmp/ff-debug.log`（`CACHE-DIAG` / `UNDO`）、`/tmp/ff-b0-screen4.png`、`/tmp/ff-b0-merge.png`；夹具 `/tmp/ff-b0-accept`（测试用临时目录）。真机测试期间用 AX 把窗口移到 x=945 取证，测试后窗口已回到屏内。

- **收尾评审（2026-10-28）**——整支评审又修两处：
  a) **目录撤销凭证**：目录自身 size/mtime/identifier 在子文件被编辑时不变（实测 `size=-1`、mtime 与 id 全不变），原凭证会把含编辑的整个文件夹移入废纸篓。`FFCopyReceipt` 现在记录 `isDirectory` + `capturedAt`，目录撤销递归核对后代 mtime，读取/枚举失败 fail closed；新增 4 条目录用例（未改目录可撤销、子文件修改/新增、嵌套子文件修改均跳过）。
  b) **首次双→单重复标签**：窗口初始标签原先未标记 `isAutoCreatedDefault`，首次收拢会留下两个同路径默认标签。`installTabStrips` 现在把两侧初始标签都标为自动默认（导航后由 `updateActiveState` 清除）；新增 1 条首次收起集成回归。
  验证：全量 Swift **592 条 0 失败**（51.4s，EXIT 0，`/tmp/ff-b0-full-review-fix4.log`）。一次 `testTextEditingCopyDoesNotTouchFileClipboard` 失败已取证为 UURemote 外部剪贴板文件 URL 污染（`~/Library/Application Support/com.netease.uuremote.server/Clipboard/...`），清理后单跑与全量均通过，非代码问题。

## 1.37 2026-10-28 B1 壳与标签系统（`feat/v1-b1`，接手必读）

- **分支/版本**：`feat/v1-b1`，T1–T7 本地提交；**2026-10-28 已本地 ff 合入 `feat/v0.9-overhaul`（HEAD `e876e10`）并删除 `feat/v1-b1`，未 push**；`make build` → **0.8.0-26102801**，桌面副本已自动覆盖并重启（旧 26102701 备份在 `/tmp/ff-desktop-backup/`）。
- **范围（本轮用户裁定）**：部署目标抬到 macOS 26；工具页只做框架 + 设置样板（其余 B5）；图标只换导航层；规格勘误已记录（`FFVisualTokens.Fixed` 不存在、令牌双源合并留 B2）。
- **代码**：

| 任务 | 文件 | 行为 |
|---|---|---|
| T1 部署目标 | `Makefile`、6 个 pbxproj configuration | 12.0 → 26.0；`FFDeploymentTargetTests` 读 `LSMinimumSystemVersion` + 实例化 `NSGlassEffectContainerView` |
| T2 导航图标 | `UI/FFChromeIcon.swift` + 6 个 UI 文件 | 导航动作走 SF Symbols（15 个调用点）；彩色收藏/文件类型图标保留 |
| T3 标签模型 | `Model/FFTabContent.swift`、`Model/FFToolTabPlacementPolicy.swift`、`PaneTabs.swift` | 6 类工具标签；落栏规则：已有标签 > 非焦点栏 > 单栏分栏；欢迎页不 split |
| T4a 内容宿主 | `UI/FFPaneContentHostView.swift`、`MainWindowController+Tabs.swift` | 每侧文件 UI ↔ 工具页切换，记住原 hidden 状态 |
| T4b 设置工具标签 | `UI/FFSettingsToolPage.swift`、`MainWindowController+ToolTabs.swift` | ⌘, 打开/复用设置标签；单栏自动分栏；关闭归还内容给设置窗口；旧入口激活已有标签 |
| T5 玻璃壳/chrome | `Model/FFChromeVisibility.swift`、`UI/FFGlassShell.swift` | 底坞/详情栏进 `NSGlassEffectContainerView`（26+，旧系统回退）；工具标签隐藏文件工具栏/详情栏/底坞；壳 hitTest 放行 |
| T6 Coordinator | `Core/Coordinator/{App,Window,Feature}Coordinator.swift` | 弱引用窗口注册、活动窗口、App→Feature→Window 路由；AppDelegate 注册/注销；未迁逻辑 |
| 测试隔离 | `MainWindowController` + `FlowFinderTests.xcscheme` | 测试宿主固定 `/tmp` 启动并跳过权限门；避免重签后 TCC 阻塞枚举楔死 4 槽队列 |

- **验证**：全量 Swift **625/625 0 失败**（69.1s，EXIT 0）；Rust **206/206**；`make build` 成功。
- **真机（26102801）**：导航层 SF 图标生效；⌘, 在双栏右栏打开设置标签、文件工具栏/底坞隐藏、侧栏保留、设置可交互；单栏关闭设置后再 ⌘, 自动切双栏并把设置放到另一侧；玻璃壳下文件行可正常点选；窗口 AX 移到 x=945 后单→双切换被钳制到 **x=520 / 1400×900 / 右缘 1920**。截图为 `/tmp/ff-b1-t7-launch.png` / `/tmp/ff-b1-t7-final.png`。
- **已知限制/未验**：
  a) 设置页是借用旧 `SettingsWindowController` 内容视图的适配器；B5 重做为真正设置标签页。
  b) 侧栏/顶栏当前无独立玻璃层（依赖窗口级背景玻璃），全导航层容器随 B2 主窗口收口。
  c) 工具标签参与双→单合并/拖拽只靠 `PaneTabSession.content` 透传，未单独做工具标签的拖拽/合并真机用例（B5 前补）。
  d) 测试宿主依赖 `FF_SKIP_PERMISSION_GATE` + `/tmp` 启动路径；若以后改启动解析需同步 scheme。
- **提交**：T1–T6 共 9 个本地提交（`805411c`…`878e858`），未 push。

## 1.38 2026-10-28 B2 主窗口（`feat/v1-b2` → 已 ff 合入 `feat/v0.9-overhaul`）

- **分支/版本**：`feat/v1-b2`，T1–T6 + B2-fix 本地提交（未 push）；本地快进合入 `feat/v0.9-overhaul`（HEAD `07ffe0f`）并删除分支；`make build` → **0.8.0-26102804**，桌面副本已部署并重启（旧 26102803 备份在 `/tmp/ff-desktop-backup/`）。
- **已完成**：
  | 任务 | 内容 |
  |---|---|
  | T1 度量/密度 | `FFMainWindowMetrics`；列表密度 30/36、34/40、38/44；侧栏行高 30 |
  | T2 侧栏 | 半高胶囊选中 + 半粗体；版本号移出；可移除/网络卷「推出」与区分图标；标签行可聚焦（空格/回车筛选）、可拖文件写入 Finder 标签 |
  | T3 标题区 | 每栏独立：单栏 22pt 大标题 + 项数 + 56pt 搜索胶囊；滚动 >24pt 收起、回顶恢复 0.2s；双栏隐藏 |
  | T4 列表/网格 | ≥520 三列（名称/大小/日期），<520 两列 + 合并「大小·日期」；列锁定；默认隐藏类型列；共享标签 chip；网格 112×124/16/13；全名 tooltip；焦点环 1.5pt |
  | T5 底坞 | `FFDockLayoutPolicy`；仅焦点栏显示；双栏 44 / 单栏 54 高；选中动作条（打开/复制/移动到另一栏/更多，已接线）；窄栏动作收敛策略 |
  | 修复 | 玻璃壳重新抬到内容裁切层之上（此前底坞被文件列表盖住）；拉手 Increment/Decrement 同步 `isExpanded` |
  | **B2-fix 底坞卡片** | 根因有两条：① `NSGlassEffectContainerView` 会把玻璃面合成到内容之上，详情卡片放进壳体后内容像素不可见；② 详情宿主加在 `contentClip` 之前，被文件列表整层遮住（药丸与卡片都不可见）。修复：详情栏移出玻璃容器，放进新增 `FFDockDetailsHostView`（`hitTest` 穿透，铺满操作区），在 `contentClip` 之后重新置顶到玻璃壳之上；工具圆钮留在容器内保证相邻玻璃合并。诊断开关 `FF_NO_GLASS_CONTAINER` 已删除 |
- **验证**：全量 Swift **659/659 0 失败（43.7s，TEST SUCCEEDED，`/tmp/ff-b2fix-tests2.log`）**；隔离真机副本 `com.flowfinder.b2fix`（0.8.0-26102803）：选中 `caseprobe` 后药丸显示名称·种类，点击药丸展开到 240，卡片完整渲染「预览图标 / 名称 / 种类 / 大小 / 位置 / 创建日期 / 修改日期 / 项目数 / 标签+编辑 / 文件说明」与底部项数；新增 1 条层序回归 + 改写 1 条旧契约测试（详情宿主高于内容裁切层与玻璃壳、工具仍在玻璃容器内）。桌面副本 **26102804**（合并后）双击展开复验：双栏 132 卡片完整显示真实缩略图、名称、种类、大小、位置、创建/修改日期、分辨率、标签与合计项数。真机 26102802/03 另确认：单栏大标题与搜索胶囊、滚动收起/回顶恢复、804 宽三列 / 700 宽两列合并、焦点栏底坞 + 双栏 44 高、侧栏无版本/胶囊选中/外置卷图标、1.5pt 焦点描边。
- **合并前剩余（设计对齐项，非阻塞）**：选中动作条（打开/复制/移动/更多）与固定宽度 provider 在 `eeb5f4a` 已回退，当前展开卡片为动态宽度且无动作行——与设计稿「B 占满内容宽 + 动作移入」仍有差距；预览尺寸仍为用户可调（默认 64），未强制 60/110；窄栏动作下移未在真机确认；深色模式未逐项复验。
- **未验**：工具标签拖拽/双→单合并不含工具标签的真机用例；深色模式逐项。
- **提交**：T1–T6 + 修复 + B2-fix + build stamp 共 16 个本地提交（`f4c36b4`…`07ffe0f`），未 push。

## 1.39 2026-10-28 240 展开卡片按确认稿 A 重构（`feat/v0.9-overhaul` 工作区）

- **基准**：2026-10-26 确认稿「240 档卡片 · A 大预览优先」（`ff-240-content.html` / `ff-pill-card-refine.html`），非旧的 `flowfinder-ui-redesign` v3 原型。
- **实现**：
  | 项 | 结果 |
  |---|---|
  | 大预览 | 240 档强制 110pt（离开大档恢复用户设定值，不落盘） |
  | 顶行动作 | 4 个 36pt 圆钮（打开/复制/移动/更多）进入卡片顶行；仅 240 档且已选中时显示 |
  | 字段 | 240 只保留 4 个核心字段：种类 / 大小 / 尺寸或项目数 / 修改日期 |
  | 双列 | 240 强制两列（宽 <240 退回单列） |
  | 底部拉手 | 新增 54pt 药丸（名称 + 大小·类型 + chevron），点击折叠、拖动调高；顶部小白条在 240 档隐藏 |
  | 让位 | 内容区顶部让位 44pt，避免字段/标签与动作圆钮重叠 |
- **验证**：全量 Swift **662/662 0 失败（45.5s，TEST SUCCEEDED，`/tmp/ff-a-card-full.log`）**；隔离真机副本（810×900，单栏 240）：大预览、顶部 4 动作、种类/大小/项目数 + 修改日期/标签、说明行、底部药丸（长文件名 + 2 字节 · 文件夹）全部可见，无重叠。
- **精修（同日第二轮）**：新增 `FFLargeDetailsBody`——2×2 字段改为「标签在上、值在下」（种类/大小/分辨率或项目数/修改）；标签区改为胶囊 + 「+ 编辑标签」幽灵按钮；说明改为圆角输入框（复用原字段与保存逻辑）；底部药丸名称可点击改名；240 档补充 AX slider 语义（折叠/拖动提示）。证据：`docs/images/b2fix-2026-10-28/dock-240-confirmed-a.png`。
- **仍未覆盖**：132 档沿用旧行样式（确认稿 B 的 3 列 + 内嵌动作未做）；其他页面与各自确认稿的整体保真度另开一轮审计。
- **提交**：两轮源码 + 3 条测试（`FFLargeDockCardTests`）+ 文档，未 push。

## 1.40 2026-10-28 主窗口三件套保真（密度 / 全玻璃 / 侧栏）

- **基准**：ff-rowheight B（单 40 / 双 34）、ff-glass-scope（全玻璃导航层）、ff-skeleton/glass-scope 侧栏（彩色标签胶囊 + 设备容量条）。
- **实现**：
  | 项 | 结果 |
  |---|---|
  | 行高 | `FFListDensity` 语义由 base/tagged 修正为按栏模式：紧凑 36/30、标准 40/34、宽松 44/38；`FileListView.setSinglePaneMode` 在 `applyPaneMode` 中接线 |
  | 玻璃底层 | 新增 `FFWindowCanvasGradientView`（浅色 #e9f1ff→#f3ecff→#e9fbf4；深色 #1a1a2e→#16213e→#0f3460→#1a1a3e），侧栏/顶栏保持透明叠在其上；列表卡片仍为不透明白底 |
  | 侧栏标签 | 18pt 胶囊、标签色 14% 底 / 悬停 22% / 筛选 30%，文字取标签色，计数后缀；左对齐、4pt 间距 |
  | 设备行 | 44pt：名称 + 「可用 X，共 Y」+ 2pt 使用率条（≥85% 橙色）；悬停气泡不变 |
- **验证**：全量 Swift **663/663 0 失败（`/tmp/ff-b3-full.log`；因 TCC 重授权耗时 830s）**；隔离真机 810×900 截图：单栏行高 40、渐变玻璃侧栏/顶栏、彩色胶囊标签、三条设备容量条与橙色告警。证据 `docs/images/b2fix-2026-10-28/main-window-glass-sidebar.png`。
- **未覆盖**：132 底坞仍为旧行样式；工具栏仍 30pt；设置/工具页群与搜索/Sheets/状态条仍待 B5；深色模式本屏未逐项复验。

## 1.41 2026-10-29 设计仪表盘 v1（docs/design/dashboard）

- **目标**：把确认设计、实现进度、台账、项目交接、归档与待确认决策合成一个本地双击可打开的可视化仪表盘，作为后续 UI/UX 的单一事实源。
- **结构**：总览 / 16 个模块页 / 批次 B0–B6 / 台账时间线（默认 V1，可看全部）/ 项目 / 归档 / 术语；模块页固定 7 段，设计与当前实现按三段式呈现。
- **数据**：`assets/data.js` 人工维护 16 模块、7 批次、8 决策、12 术语、归档 6 条；`ledger-data.js` 从 REQUIREMENTS-LEDGER.md 抽取 72 条（55 条映射到模块，17 条未分类）；`project-data.js` 由 HANDOVER + 旧交接补遗整理；`sync-data.js` 本地生成（gitignored）。
- **决策记录**：2026-10-29 第 2 张「工具栏密度」选定 **A 26pt 单行**（无「本栏」范围选择器）；top-bar 设计状态转 locked。
- **文案同步（2026-10-29）**：模块页的 mustMatch/gaps/交互与项目待办已按冻结决策更新；归档 spec/proto/handover 加「已归档，以仪表盘为准」横幅。
- **决策对账（2026-10-29）**：此前被错标为「待确认」的 7 项，按既有确认稿/对话回填为已确认——工具栏 26 单行、标签固定 7 色、元信息定宽 168/138、深色逐屏、单栏 hero-scroll 全局标签条、欢迎页占当前栏；底坞几何 340/568/552/60/110；网格沿用 B2 112×124/16/13（无独立确认稿，已标注，如需改再开新决策）。当前 **0 项待确认**，16 模块设计全部 locked，不再逐项重问。
- **决策记录**：2026-10-29 第 1 张「底坞几何」选定 **A 确认稿 340/568/552/60/110**（药丸 340、132 卡 568×132、240 卡 552×240、预览 60/110）；dock 模块设计状态转 locked，实现侧仍需按此校准 132。
- **决策卡预览**：8 张决策卡的 16 个选项均带 1:1 可视预览（底坞 / 工具栏 / 标签 / 列宽 / 网格 / 深色 / 单栏 chrome / 欢迎页），A/B 纵向堆叠，点选后标「待记录」。
- **演示**：`assets/demos/main-window.html` / `sidebar.html` / `dock.html` 为 live demo，数值取自确认稿（单 40/双 34、药丸 340、132 卡 568×132、240 卡 552×240、预览 60/110）；其余模块静态帧取自 ff-* 原稿；`grid` 缺独立确认稿，用决策卡占位。
- **验证**：`node --test docs/design/dashboard/tests/data.test.mjs` 17/17；`node docs/design/dashboard/tests/smoke.mjs` → `smoke ok`（含 16 路由、决策卡、令牌面板、台账 V1/全部、项目/批次/归档/术语、三 demo 几何）；`node docs/design/dashboard/scripts/check-sync.mjs` 通过。
- **决策状态**：8 项全部 confirmed，**0 项待确认**；16 模块设计全部 locked。原「待确认」列表已由 2026-10-29 决策对账清除，保留此注防止旧文档回潮。
- **边界**：仪表盘 v1 仅改 docs/design/dashboard 与文档，未 push；App 侧 132 校准则另见 §1.42（`79886b8`）。

## 1.42 2026-10-29 B2 132 底坞校准（固定宽度接回）

- **几何**：`FFMainWindowMetrics.Dock` 单栏药丸 300→**340**、132 卡 552→**568**、新增 240 卡 **552**；双栏保持 180/402。`FFDockLayoutPolicy.preferredWidth(isSinglePane:tier:)` 输出 340/568/552（单）与 180/402/402（双），`trailingConstant` 继续在窄栏夹到两侧 8pt。
- **132 卡片体**：`FFStandardDetailsBody` 由未提交稿转正——60 预览 + 3×2 六字段（种类/大小/尺寸或分辨率/修改/标签/位置）+ 卡内 4 动作（打开/复制/移动/更多）+ 底部 54pt 药丸拉手（32 缩略图 + 名称 + 大小·类型 + chevron）。双栏紧凑档：拉手 44、预览 50、动作 30、第三列隐藏（402 卡）。
- **宽度接线**：`FFToolsModuleCoordinator.dockBarWidthProvider` 签名改为按 `FFDetailsTier` 取宽，`install()` 首次计算；栏宽变化监听**延后到下一拍**再改约束，修复了在 AppKit 布局回调里同步 setConstant 导致的 `NSISEngine _flushPendingRemovals` 崩溃（选中、单双栏切换均可复现）。
- **布局稳定性**：移除 `layout()` 内对 `NSGridView` 列的同步显隐（同样造成布局引擎重入崩溃），改在卡片激活/紧凑切换时设置、并在 `setFrameSize` 后异步按落定宽度刷新列数；`currentTopEdge/currentStatusBar` 改为按「是否有单文件卡片体」推导，多选/空选仍走模块布局（132 可用高 100）。
- **验证**：聚焦 27/27（dock policy / metrics / tools v2 / details pill）；全量 Swift **664/665**，唯一失败为 **既有** `FFBatchRenameTests.testBottomBarControlsArePainted`（clean HEAD `fd8f394` 同样 1 色失败，`/tmp/ff-head-paint-test.log`），本轮未改该路径。
- **真机（隔离副本 `com.flowfinder.b2width`，临时 HOME `/tmp/ff-ui-home`，构建仍 26102804，桌面副本未重部署）**：单栏 810/840/860 窗口，药丸像素测量 **338.5pt**；132 卡片边框 **131.5pt 高**，860 内容宽下实测 **566.5pt**（被栏宽夹紧，策略首选 568），预览 60、六字段、4 动作；双栏 1400 下卡片 **402×132**、四字段、预览 50；选中行、切换单双栏均不再崩溃。深色下卡片仍是浅色玻璃与深字，未按逐屏深色稿切换（属深色逐屏项）。
- **证据**：`docs/images/audit-2026-10-29-b2-132/`（pill-340-single / card132-single-860 / card132-dual-1400 / dark-dual-after-toggle）；仪表盘对应 `assets/evidence/dock/2026-10-29-*`。
- **提交**：`79886b8`（App 132 校准）、`cd965a9`（仪表盘 preview-lab 宽度修正）；未 push。桌面副本仍为 26102804。

## 1.43 2026-10-29 元信息列定宽 + 桌面副本部署

- **列宽**：两列自适应模式的「大小 · 日期」合并列改为确认稿定宽——单栏 **168**、双栏 **138**；新增 `FFColumnAdaptivePolicy.combinedMetaWidth(isSinglePane:)`，`FileListView.applyColumnFit` 与 `rebuildColumns` 初值均走该口径；切换单/双栏后异步重算，不受用户历史列宽影响。锁定列模式仍按用户列宽。
- **验证**：`FFColumnAdaptivePolicyTests` 新增 168/138 断言，`FFColumnAdaptivePolicyTests + FFShellLayoutTests` 共 **45/45** 通过；部署后真机双栏 1060 窗口（pane 426）确认合并列出现且为窄版定宽（截图 `docs/images/audit-2026-10-29-b2-meta/dual-combined-meta.png`）。
- **部署**：`make build` 两次——**26102901**（132 校准上桌面）→ **26102902**（含元信息列定宽）；桌面副本 `/Users/waltxao/Desktop/FlowFinder.app` 已验证 `CFBundleVersion=26102902` 并重启。旧版备份在 `/tmp/ff-desktop-backup/`。
- **提交**：`2340ae4`（元信息列定宽）；未 push。
- **下一项**：工具栏 26pt 单行（含移除「本栏」范围选择器、搜索/排序/分组/视图同排）。

## 1.44 2026-10-29 工具栏 26pt 单行 + 标题区去重

- **工具栏**：`PaneToolbar` 由 72pt 两行改为 **26pt 单行**；导航（16pt 图标、22pt 按钮）+ 面包屑 + 搜索（22pt，最小 70）+ 排序/分组（22pt 高、`.small` 下拉）+ 列表/网格 + 显示设置同排；左右边距 **16**。面包屑宽度预算 ≤180pt，超出走整段省略。
- **移除「本栏」范围选择器**：`scopePopup` 始终隐藏，搜索范围移入「显示设置 → 搜索范围」子菜单；`FFToolbarRow2Fit` 槽位收窄为分组/排序，窄栏按 分组→排序 收进「更多」，搜索/视图/显示设置不收起。修复了 `applyRow2Fit` 早退导致「更多」按钮残留的问题（现在每次都同步显隐）。
- **标题区去重**：`FFPaneTitleHeaderView` 移除 56pt 搜索胶囊，只保留 22pt 标题 + 计数；`titleHeroHeight` 104→**56**；搜索统一由工具栏承担（⌘F 仍聚焦工具栏搜索）。删除 `setSearchContainerVisible` 与标题区搜索回调/镜像 query，避免单栏出现两个搜索框。
- **测试**：新增 `FFToolbarSingleRowTests`（26pt/同排/16 边距/范围选择器隐藏/搜索高 22）；更新 `FFShellLayoutTests` 的溢出分级与按钮宽度（22）、`FFTitleHeaderTests`（单栏显示工具栏搜索、无搜索胶囊）、`FFToolbarPreferencesTests`。**646/646 通过**（排除 19 项：`FFBatch2IntegrationTests` 与 `FFChromeIconTests.testNavigationCallSitesUseResolver` 在外部卷 TCC 下挂起、既有 `FFBatchRenameTests.testBottomBarControlsArePainted` 失败）。
- **真机（隔离 `com.flowfinder.singlerow`，构建 26102903）**：单栏 810 窗口工具行为一行、标题区无重复搜索；双栏 1400 左栏全控件同排，右栏 350 窄栏自动把分组/排序收进「更多」。证据 `docs/images/audit-2026-10-29-b2-toolbar/`。
- **部署**：`make build` → **0.8.0-26102903**，桌面副本已覆盖并重启；首启弹出「想访问可移除宗卷上的文件」TCC 弹窗，**未代用户授权**，两栏暂显示目录读取超时，需用户点「允许」后复验。提交 `6e23d52`；未 push。
- **剩余**：标题收起仍为 0（稿为 32pt）；240 固定宽度真机复验；深色逐屏（含底坞深色玻璃、工具栏深色）。

## 1.45 2026-10-30 大标题 56→32 收起 + 滚动偏移修复

- **标题收起**：`FFTitleHeaderPolicy.height(for: .collapsed)` 由 0 改为 **32pt**（`FFMainWindowMetrics.titleCompactHeight`）；单栏滚动超过 24pt 后标题区从 56 缩到 32 并保留紧凑标题+计数，工具栏随之上移 24pt；双栏/工具标签仍隐藏。
- **滚动偏移根因**：`FileListView.reportVerticalScrollOffset` 原先读 `verticalScroller.doubleValue`，overlay scroller 下恒为 0，真机滚动时大标题从不收起。改为读 `contentView.bounds.origin.y + contentInsets.top` 的绝对值（新增纯函数 `FileListView.verticalOffset(clipOriginY:topInset:)` 并加单测）。
- **验证**：`FFTitleHeaderTests` 7/7、滚动偏移 1 条、工具栏单行 2 条；全量 **647/647**（排除 19 项环境阻塞/既有失败）。隔离真机 26103001：40 个文件列表滚动后日志显示 `mode=collapsed target=32`，搜索框上移 24pt；截图 `docs/images/audit-2026-10-30-title-32/hero-56.png` / `hero-32.png`。
- **部署**：`make build` → **0.8.0-26103001**（跨日构建号），桌面副本已覆盖并重启；**TCC「可移除宗卷」仍未授权**，两栏仍可能显示读取超时，待用户允许后复验。
- **提交**：`8e39841`（32pt 收起）、`8cc4209`（滚动偏移）；未 push。
- **剩余 B2**：240 固定宽度真机复验、深色逐屏（含底坞深色玻璃/工具栏深色）。

## 1.46 2026-10-30 240 固定宽度桌面真机复验

- **验证**：桌面副本 **26103001** 单栏 900 窗口，左栏 Iris-Data 已获可移除宗卷读取权限；选中「文件管理系统」→ 药丸展开 132 → 上拖至 240。大卡按 `FFDockLayoutPolicy.preferredWidth(isSinglePane: true, tier: .large)` 取 **552pt**，六字段（种类/大小/项目数/修改/标签/位置）与卡内四动作（打开/复制/移动/更多）正常；卡面可见宽度约 540pt（两侧玻璃边/阴影内缘）。
- **权限现状**：Iris-Data 可读，右侧 Desktop 仍显示「目录读取超时」，仍未授予桌面/文件夹权限；因此未做双栏 240 与桌面深色复验。
- **证据**：`docs/images/audit-2026-10-30-b2-240/card240-desktop.png`；仪表盘 dock 模块已追加 26103001 证据。
- **剩余 B2**：仅深色逐屏验收（含底坞深色玻璃）；未见代码回归。

## 1.47 2026-10-30 底坞深色 A（深玻璃）实现与隔离真机复验

- **决策**：深色底坞三选一对比稿后用户选 **A 深玻璃**（深色半透明卡片 + 白字 + 细分隔线），否决 B 浅玻璃、C 深实底。
- **实现**：新增 `FFDetailsCardPalette`（dark/light 双套）——dark `background (0.133,0.149,0.180)`、tint `(0.110,0.130,0.170,0.72)`、text `#f2f5fa`、secondary `#a8b2c2`、边框 `white 0.16`、握把 `(0.169,0.184,0.220)`、动作底 `white 0.08`、输入底 `white 0.05`、输入边框 `white 0.14`、发丝线 `white 0.12`；`ExpandableDetailsBar` 在玻璃上加全尺寸 `cardTintView`（浅色隐藏），`refreshThemeColors` 同步 tint/边框/握把/图标手柄/说明框/底部发丝线，并在 `setupUI` 末尾补一次刷新（原先首次刷新早于 body 创建）。
- **测试**：`FFAccessibilityTests` 新增 `testDetailsCardDarkUsesSubtleInputBorderAndHairline`（dark 输入边框 ≤0.15、发丝线 ≤0.13、视图落地值 0.14/0.12；light 保持 >0.3），8/8 通过。全量 **650 条：648 通过 / 2 条既有失败**（`FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange`、`FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`；已在 HEAD `3665842` 临时 worktree 复跑，同样 2 败，非本轮引入，属既有排除项）。
- **真机（隔离 `com.flowfinder.darkcard`，源码重建）**：强制深色后双栏 1400 窗口，132 卡与 240 卡均通过——深玻璃底、白值/灰标签、动作图标可读；像素量测卡片底 `(39,42,49)`、发丝线 `(65,68,74)`=`white 0.12`、输入框边框 `(79,81,86)`≈`white 0.14`。证据 `docs/images/audit-2026-10-30-dark-dock/dark-132-dual.png` / `dark-240-dual.png`；仪表盘 dock 模块已追加两条 26103002 证据并把「深色仍浅玻璃」改为「A 深玻璃已验」。
- **说明**：卡片顶左上方 18×3pt 白色小条是**被底坞遮住的列表行文件图标露出的顶边**（隐藏详情栏即消失、露出完整行图标），不是卡片缺陷，未改代码。
- **部署**：`make build` → **0.8.0-26103002**，桌面副本已覆盖并重启；TCC「可移除宗卷」仍未授权，桌面深色逐屏（其余 15 模块）待后续。
- **提交**：`4e6341d`（深玻璃调色板 + 卡片刷新 + 测试 + 文档/证据）；未 push。
- **剩余 B2**：底坞深色已完成；其余 15 模块深色逐屏验收待做。

## 1.48 2026-10-30 B2 主窗口深色渲染走查（无代码改动）

- **范围**：隔离副本 `com.flowfinder.darkcard`（26103002 源码重建）双栏 1400 窗口、强制深色，逐一看侧栏、标签条、顶部工具栏/面包屑、列表、底坞。
- **结论**：五块均使用系统动态色或已有深色令牌，深色下无破版——侧栏深蓝渐变 + 白字/彩色标签胶囊、标签条深底白字、工具栏深灰 + 白图标/灰搜索框、列头与行文字对比正常、底坞 A 深玻璃已在前一轮验证。未发现需要改代码的深色缺陷。
- **观察**：① 面包屑在启动后带蓝色焦点环，属焦点态而非深色缺陷；② 列表首次点击（窗口刚激活）只切焦点、底坞偶发未同步，第二次点击即正常，未复现为稳定缺陷；③ 侧栏选中行在列表持焦点时呈灰底（非激活选中），符合系统行为。
- **证据**：`docs/images/audit-2026-10-30-dark-window/main-window-dark.png`；仪表盘 main-window / sidebar / tabs / top-bar / list 五个模块已追加 26103002 深色证据，gaps 改为「深色隔离走查通过；逐条深色定稿待确认」。
- **剩余**：设置、欢迎、预览、Sheets、任务中心、搜索、查重、空态等 11 个模块的深色逐屏验收与逐条深色定稿确认。

## 1.49 2026-10-30 网格 + 设置页深色走查（无代码改动）

- **范围**：隔离 `com.flowfinder.darkcard` 副本（源码重建，关于页显示 26103001，代码与桌面 26103002 一致）切网格视图，并逐一看设置页 7 个子页（通用/外观/安全与确认/标签管理/网络存储/快捷键/关于）。
- **结论**：网格深色通过——格子背景、白色文件名、蓝色选中描边与名称胶囊、底坞同步均正常；设置页 7 个子页稳态均深底白字、卡片/开关/分段控件/搜索框可读，无深色破版。
- **观察**：① 系统外观从深切浅的瞬间，设置页出现过一次浅色过渡帧，随后主题变更通知刷新恢复深色（稳态正常，记录为过渡态）；② 设置页旧版存在控件压住说明文字的布局问题（通用「默认操作」、网络存储「默认域」、快捷键「恢复默认快捷键」），与深浅色无关，随 B5 设置页重设计修复；③ 设置侧栏用合成点击未命中是因审计中窗口位置漂移，AX 选中正常，不是交互缺陷。
- **证据**：`docs/images/audit-2026-10-30-dark-window/settings-grid-dark.png`；仪表盘 grid / settings 模块已追加 26103002 深色证据。
- **剩余**：任务中心、查重、欢迎、Sheets、五状态、标签管理页等旧页面随各自重设计再做深色逐屏；B2 深色验收收口。

## 1.50 2026-10-30 B3 标签系统（xattr 单源 / 7 色 / 规则 / 撤销 / 同步 / SMB / /Volumes watcher）

- **范围**：B3 计划 Task 1–10。标签颜色改为 Finder 7 色 + 无色并修正索引映射（`TagColor`）；标签库落到 `~/Library/Application Support/FlowFinder/Tags/TagLibrary.json`（`TagLibraryStore`，旧 `sidebarTags` 迁移）；文件侧只读写 `com.apple.metadata:_kMDItemUserTags`（`TagService` + `NativeTagIO`，旧 `com.flowfinder.tags` 仅迁移来源）；`TagIndexStore` 全库计数（索引 ∪ Spotlight，异步）；标签管理工具标签页（`FFTagManagerPage`，窄 416 / 宽 800×560）含列表/详情/新建/合并/删除（`FFTagManagerSheets`、`TagManagerCoordinator`）；规则模型/引擎/运行记录/历史撤销（`TagRules.swift`、`TagRuleService`，保留 20 次，逐项校验后回滚，冲突 sheet）；目录加载自动运行（`.paneDidFinishLoading`，单次 ≤5000 项超限跳过并提示）；FSEvents 外部标签改名检测（按路径配对：恰好 1 个库标签消失 + 1 个库外新名出现）与「改名为/合并到/忽略」提示；SMB/只读卷会话覆盖层（每卷每会话提示一次，`TagSessionPromptGate`）；设置「标签」组直达标签管理器/标签规则；侧栏与文件右键「管理标签…」入口。
- **裁定 R9（本轮新增）**：进程级 FSEvents 原先只监听 `NSHomeDirectory()`，`/Volumes/...` 上的外部标签改名收不到事件。新增自包含 `Service/FFVolumesFSEventsWatcher.swift`（`FSEventStreamCreate` + `FileEvents` + 0.3s 延迟，私有串行队列；不改 Rust），在 `AppDelegate` 启动后监听 `/Volumes`，与主目录 watcher 共用 `deliverFileSystemChange` 投递同一 `.fileSystemDidChange`；`FFPathDeliveryDeduplicator` 按「路径 + 0.5s 窗口」跨 watcher 去重（主目录 watcher 的风暴批次也会被合并）。`FFVolumeWatchPolicy` 为纯函数（路径段匹配 `/Volumes2` 不算 `/Volumes`、根去重、规范化），可单测。
- **终审修复（2026-10-30，base `73b232b`）**：整分支评审 C1/I1/I2/I3/I4/I7/I8 已修——标签库全读写加锁并只在主线程广播、规则预览/运行改在派发线程快照标签可用集、外部同步改用独立串行队列（C1）；多文件外部改名按 `(旧名,新名)` 去重且 holder 检查扣减整批路径，只提示一次（I1）；目录加载自动运行加 1s/目录 trailing 防抖 + 在途合并，任何评估后记录目录活动，规则逐文件写入合并为一次 `.fileTagsDidChange`（I2）；TagLibrary/rules/runs 解码失败先隔离为 `<name>.corrupt-<timestamp>`，落盘升级为带 `version` 的信封并继续读旧裸数组（I3）；`mutateTag` 匹配/去重统一走 `normalize`，删除会清掉 `" Work "`/`"Work"` 全部变体（I4）；撤销仅在至少一项真正回滚时标 `.undone`，全部冲突保持 `.partial` 可重试（I7）；合并/删除完成提示回传 `N 个文件已更新 / M 个不可达已跳过`（I8）。本轮聚焦 `TagSystemTests + TagRuleTests + FFVolumesWatcherTests` **108/108**（`FFTagPhase5Tests` 8/8）；修复后全量重跑 **763 条执行 / 761 通过 / 2 条既有失败**，失败项与修复前相同。
- **测试（本轮实测）**：全量 **763 条执行 / 761 通过 / 2 条既有失败**（`FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange`、`FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`；两者在 `3665842` 起即失败，非 B3 引入；日志 `/tmp/b3-t10-full.log`）。按任务书跳过 `FFBatch2IntegrationTests`、`FFChromeIconTests/testNavigationCallSitesUseResolver`、`FFBatchRenameTests/testBottomBarControlsArePainted`。B3 累计新增 **100 条**（基线 663 → 763），其中本轮新增 `FFVolumesWatcherTests` **13 条**（12 条纯函数 + 1 条 start 前置条件），聚焦运行 13/13 通过（`/tmp/b3-t10-focused.log`）。
- **真机（隔离 `com.flowfinder.b3`，`CFFIXED_USER_HOME=/tmp/ff-b3final/home`，同源码构建 26103002）**：启动日志 `FSEvents 文件系统监控已启动，监控路径: /Volumes` 与主目录 watcher 同时出现，证明 `/Volumes` watcher 进入 running（`/tmp/ff-debug.log`）；去重日志在风暴批次中触发（同一路径 0.5s 内只投递一次）。深色（系统深色，走查后已恢复浅色）已截图：主窗口、设置「标签管理」区（标签管理器/标签规则入口 + 标签列表与 7 色点）、新建标签 sheet（7 色 + 无色）、文件简介标签点；证据 `docs/images/audit-2026-10-30-b3-final/`。浅色标签管理宽/窄、规则编辑、合并、删除 sheet 证据沿用 `docs/images/audit-2026-10-30-b3-tag-manager/`（Task 6/7 真机）。
- **未验 / 已知限制**（诚实口径）：
  1. **TCC 可移除卷**：隔离副本与桌面副本均未代用户点击系统授权；`/Volumes` watcher 能启动，但卷内逐文件事件是否全部送达取决于「可移除宗卷」授权。未能在真机验证「外部卷上 Finder 改名 → 提示」端到端链路。
  2. **多文件 Finder 改名**已修（终审 I1）：同批候选按 `(旧名, 新名)` 去重、holder 检查扣减整批路径，只提示一次；检测范围仍只覆盖 App 已浏览过的目录。
  3. **SMB / 只读卷真机降级**未验：仅有注入失败的单测与提示策略单测；无真实 SMB 卷截图。
  4. **深色/AX 覆盖不完整**：标签管理页本体的深色、规则编辑/预览、全部规则 + 运行历史、toast、SMB 提示未在本轮重新截图；AX 键盘可达性仅由既有 `FFAccessibilityTests` 与视图测试覆盖，未做逐控件 VoiceOver 走查。手工清单见 `docs/superpowers/specs/2026-10-30-b3-tags-design.md` §12.4。
  5. **智能文件夹**不在 B3 实现范围，转独立计划 `docs/superpowers/plans/2026-10-30-b3-smart-folders.md`。
  6. **会话覆盖层不进入索引/计数**：SMB/只读卷的标签仅内存可见，`TagCountService` 跳过 session-only 路径，全库计数不含这些文件；重启即失。
  7. 规则条件字段实现名为 `minSize/maxSize`（规格写作 `sizeMin/sizeMax`）；`pathContains` 为路径子串（大小写不敏感）；未设置任何条件的规则在编辑器中警告但允许保存。
  8. **I5 多窗口工具页单实例（控制器裁定延后）**：标签管理工具页仍是单例共享视图，第二个窗口打开该页可能显示空白；留待「工具标签架构」专项处理（README/台账已记）。
  9. **I6 `/Volumes` watcher 范围（控制器裁定延后）**：watcher 监听整个 `/Volumes`（含所有外接卷），没有按卷开关；卷多时开销偏高，且受「可移除宗卷」TCC 授权约束。
  10. **已接受的用户可见小问题**：多窗口下同一标签变更可能各窗各弹一次提示/重复 toast；来自 Finder 的未知标签在 App 首次改写时会按标签库预期颜色重写（规格 §8 已声明）；EACCES 与只读卷在提示上都归为「只读」；覆盖层归属卷查询失败时回退到父目录。其余内部项（movePath、isDirectory、counts fan-out、holder check 在主线程同步、死代码、sheet 尺寸、重复 run id、测试卫生）已记录为延后 minor。
- **部署**：`make build` → **0.8.0-26103003**，桌面副本 `~/Desktop/FlowFinder.app` 已覆盖并重启；旧版备份在 `/tmp/ff-desktop-backup/`（备份 26103002）。首启仍可能弹出「可移除宗卷」TCC 提示，**未代用户授权**。
- **提交**：B3 功能链 `9aba2e8..fb4faa6`（12 个本地提交）+ 收口提交 + 终审修复提交（C1/I1/I2/I3/I4/I7/I8 与文档）；未 push。

## 1.51 2026-10-30 B3 智能文件夹（.savedSearch + Spotlight 结果页）

- **范围**：独立计划 `docs/superpowers/plans/2026-10-30-b3-smart-folders.md` Task 1–5。`SmartFolderCriteria`（名称包含/扩展名/大小/日期/标签 AND）与 `SmartFolderQuery`（NSPredicate + Finder RawQuery）；`SavedSearchCodec` 读写**已验证**的 Finder 格式（XML plist、`RawQuery` 字符串、`RawQueryDict`、`SearchCriteria`、`ViewSettings`，额外 `FlowFinderCriteria` sidecar；32 字节 `com.apple.FinderInfo`，byte[9]=0x10），写盘位置 `~/Library/Saved Searches`。`SmartFolderService` 提供列表/创建/重命名/删除/在 Finder 中显示（名称做路径穿越校验、大小写改名原地处理、失败清理半成品）。侧栏「智能文件夹」区块（空态、行、右键菜单、+、通知）；编辑器 sheet（名称/条件/标签多选/300ms 防抖命中数/未索引提示/内联校验/空条件拒绝）与搜索结果「保存为智能文件夹」；`PaneState.smartFolder` 虚拟源以文件标签页打开，Spotlight 实时结果、标题为智能文件夹名、成员只读（禁止拖入/新建/粘贴/重复/跨栏写入，打开/复制/移动/删除/标签仍作用于真实文件）；工具页/折叠面板/关窗时挂起查询，返回时恢复；智能文件夹不触发标签规则自动运行。
- **格式门禁（真机）**：真实 Finder 样本 + 生成探针 `ff-probe3` 在 Finder 中标题无扩展名并命中已知文件 `ffsmartprobe.txt`（1 项）；binary plist 或无 FinderInfo 会被当作普通文件（标题带扩展名、0 项）。证据 `docs/images/audit-2026-10-30-b3-smart-folders/savedsearch-finder.png`。
- **测试（本轮实测）**：全量 **863 条执行 / 861 通过 / 2 条既有失败**（仍为 `FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange` 与 `FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`）；智能文件夹 `SmartFolderTests` 94 条、相关 Pane/Sidebar/Shell/TagRule 回归全绿。按任务书跳过 3 项环境/既有项。
- **部署**：`make build` → **0.8.0-26103101**，桌面副本已覆盖并重启；备份 26103004。
- **未验 / 已知限制**：
  0. **🔴 2026-11-01 补充：本节的「已完成」结论已被推翻。** 打开零条件智能文件夹会让应用直接崩溃
     （`NSMetadataQuery (FALSEPREDICATE)`，2/2 复现）。上面「测试 94 条全绿」之所以没发现，是因为
     `SmartFolderTests.swift:59` 断言的正是那个会崩的谓词。完整根因与修法见 **§1.54**。
     本条优先于下面所有未验项。
  1. 智能文件夹 UI（侧栏区块、编辑器、结果页、只读拖放）未做真机截图走查；编辑器离屏渲染与纯逻辑测试通过，真机链路待补。
  2. 未索引探测只覆盖本地卷；SMB/外接卷未建立索引时无法进入「不可用」态（会显示空结果）；不可用页无重试，索引开启后需重开标签页。
  3. 结果上限 5000 在主线程提取后才截断；超大结果集仍可能卡顿；未做分页。
  4. 智能文件夹内「前往文件夹」被整体禁用（过度拦截）；外部重命名/删除已打开的智能文件夹不会刷新标签页标题/条件；删除/移动结果文件后索引延迟内可能出现幽灵条目。
  5. 深色/AX 未单独走查智能文件夹页面。
- **提交**：智能文件夹链 `a32a2b3..19d5422`（含各轮修复与终审加固）+ 收口提交；未 push。
- **2026-10-31 整分支评审修复（C1 + I1–I7，HEAD `f1177ba` 之上）**：
  1. **C1 非无损改名**：`SmartFolder.isLossless`（sidecar 可读或 RawQuery 全子句识别 = true；部分解析 = false）。非无损文件夹的 `rename` 改为 `moveItem` 字节级搬动（不重写 plist/sidecar），`update`/编辑器保存抛 `notEditable` 明确文案；测试比对改名前后字节一致并断言 update 被拒。
  2. **I1 后退/前进**：`PaneState.smartFolderLocations`（路径 → SmartFolder，随 `captureSession` 复制），`goBack`/`goForward` 目标路径是 `.savedSearch` 时重新进入虚拟源；导航测试覆盖「进入 → 真实目录 → 后退 → 前进」。
  3. **I2 编辑条件入口**：侧栏右键新增「编辑条件…」（无损可用，非无损置灰 + tooltip），发窗口作用域 `.editSmartFolderRequested`；`MainWindowController` 用同一编辑器打开（服务仍走 `update`）。
  4. **I3 外部变化**：`SmartFolderService.unreadableFolders`（解析失败的 `.savedSearch`）→ 侧栏禁用「无法读取」行（仅「在 Finder 中显示」，无删除）；`SmartFolderDirectoryWatcher`（FSEvents）注入式变化源 + `startWatching()`，应用激活时兜底 `reload()`；`reload()` 只在内容变化时广播。
  5. **I4 文件夹排除**：`predicate` 与 `RawQuery` 都无条件带 `kMDItemContentType != "public.folder"`（对齐 `FinderFilesOnly`），解析器把该子句识别为中性；文件夹/文件字典对 + RawQuery 一致性测试。
  6. **I5 标题**：`SmartFolderDisplay.headerTitle` =「名称 · 智能」；面包屑 `setSmartFolder` 单段渲染，不再显示 `*.savedSearch`；标题字符串测试。
  7. **I6 虚拟路径隔离**：`SmartFolderActionPolicy.directoryPath` + `.lastPathPersistence` / `.globalSearchRoot` 决策；上次路径持久化、⌘⇧F 全局搜索根、工具上下文（目录类工具显示「先进入文件夹」）均走真实目录；纯函数/工具可用性测试。
  8. **I7 结果截取**：`NSMetadataQuery` 提取在 `maxResults` 处停止并携带 `truncated` 标志，纯映射 `entries(fromItems:truncated:)` 输出截断说明；纯截断测试。
- **测试（2026-10-31 修复轮实测）**：`SmartFolderTests` **87 条 0 失败**、`FFSidebarB2Tests` **10 条 0 失败**、`PaneStateDeleteFilterTests` **7 条 0 失败**（合计 **104 条 0 失败**，命令见 `.superpowers/sdd/2026-10-30-b3-smart-folders/final-fix-report.md`）。全量未重跑；基线仍为 846/844（2 条既有失败）。
|  |  |  |
| --- | --- | --- |
- **2026-10-31 C1 残留收口（括号内 AND 组，HEAD `159ad0c` 之上）**：`SmartFolderQuery.parse` 把「去掉括号后仍含顶层 `&&`/`||` 且未被扩展名 OR 组整体消费」的子句一律计为未识别；`stringValue` 改为锚定解析（引号字面量后只允许可选 `cd` 与空白，实测拒绝 `"工作" && ...`），`numberValue` 同样只接受完整比较（`dateValue` 当时仍依赖 `ISO8601DateFormatter` 的前缀解析，见紧随其后的日期锚定轮更正），不再把括号内剩余文本吞进名称/标签值。效果：`kMDItemUserTags == "工作" && (kMDItemFSName == "*报表*"cd && kMDItemFSName == "*账单*"cd)` 与 `(kMDItemFSName == "*报表*"cd && (kMDItemUserTags == "工作" && kMDItemUserTags == "账单"))` 均 `isLossless == false`、条件里没有垃圾值、改名前后字节一致。**行为说明**：外部 `.savedSearch` 若只有一个无法整体识别的组（仅非扩展名 OR 组，或仅括号内 AND 组），可识别条件为 0 → `parse` 返回 `nil` → 归入侧栏「无法读取」，不会退化成空条件或列出全量文件。
- **测试（2026-10-31 C1 残留轮实测）**：`SmartFolderTests` **92 条 0 失败**（上一轮 90 + 新增 2 条），连同 `FFSidebarB2Tests` 10、`PaneStateDeleteFilterTests` 7 合计 **109 条 0 失败**（`TEST SUCCEEDED`）；全量未重跑，基线仍为 846/844（2 条既有失败）。xcodebuild 重写的 `Libraries/libflowfinder_core.{a,dylib}` 已还原到 HEAD 内容，不进入提交。
|  |  |
| --- | --- |
- **2026-10-31 C1 残留收口（`$time.iso` 日期锚定，HEAD `ea2d27b` 之上；更正上一轮「`dateValue` 只接受完整比较」的表述）**：`ISO8601DateFormatter.date(from:)` 会解析前缀并忽略尾随垃圾，旧 `dateValue` 只检查前缀/后缀，把 `kMDItemUserTags == "工作" && kMDItemFSContentChangeDate >= $time.iso(2026-10-31T10:00:00Z && kMDItemFSName == "*报表*"cd)` 判为无损，重写时静默丢掉 `iso(...)` 内的名称条件。现 `canonicalDate(fromISO:)` 要求括号内整串与 formatter 规范输出逐字符一致（`iso(_:)` 形式与小数秒形式），任何尾随内容、内部 `&`/`|`/`)` 或前后空白都返回 nil。效果：上述嵌套查询 `isLossless == false`、`modifiedAfter == nil`、标签「工作」保留、改名走字节级 `moveItem`；规范日期查询仍无损且日期精确恢复。**测试**：`SmartFolderTests` **94 条 0 失败**（上一轮 92 + 新增 2：嵌套/尾随垃圾非无损 + 规范日期无损）。xcodebuild 重写的 `Libraries/libflowfinder_core.{a,dylib}` 已还原到 HEAD 内容，不进入提交。
|  |  |  |
| --- | --- | --- |
- **计划勘误（2026-10-30 智能文件夹计划）**：Task 2 的 `init { reload() }` 会重入 `dispatch_once`（实际改为 init 只加载、`reload()` 广播）；`NSButton(image:)`/`representedObject` 不存在（改配置式按钮 + URL 子类）；Task 2 的「4 tests」已过时（实际 30→当前 87）；Task 4 的 `SmartFolderQueryController.entries(from:)` 仅测试用，生产走 `SmartFolderQueryItem`；RawQuery 扩展名必须括号 + `||`；Task 5 的 `make build` 本轮未执行（仅测试）。
- **延后 minor（记录，未实现）**：M1 SMB 未索引卷检测（探针只看本地卷）；M3 应用内改名/删除已打开标签页的协调（标题/条件刷新）；M4 sidecar `name` 与文件名漂移（外部重命名后显示名）；M5 静默失败（删除/重命名错误仅日志/alert 覆盖不全）；M6 空态文案优先级（截断说明 vs 搜索/标签筛选）；M7 编辑器打磨（命中数单行截断、sheet 每次输入重设尺寸）；M8 分层/文件体积/dead `openInFinder`；M9 glob 特殊字符转义（`*?[]`）；M10/M11 筛选与 `allFiles` 边界（stale 路径、搜索重置）；M12 测试卫生（真实目录读取、全局通知观察）；M13 仪表盘漂移；M14 不可用页重试/索引状态缓存失效。

## 1.52 2026-10-31 交接数据与设计仪表盘统一

- **范围**：只改文档与仪表盘数据，不改 Swift/Rust 代码。统一当前版本为 **0.8.0-26103101**，分支 `feat/v0.9-overhaul`，HEAD `f87d244`，桌面副本 26103101，最新 Release 仍为 `v0.8.0-b2`（26102601）。
- **全量复跑**：按既有 skip 列表执行 `xcodebuild test`，**863 执行 / 861 通过 / 2 条既有失败**（日志 `/tmp/ff-final-full-regression.log`，94.5s）；失败仍是详情栏两条自 `3665842` 起的既有项，非 B3 引入。`SmartFolderTests` 94/94。xcodebuild 重写的 `Libraries/libflowfinder_core.{a,dylib}` 已还原到 HEAD，不进入改动。
- **台账/交接修正**：此前顶部曾把 B3 标签 Task 10 的 754/752 当成当前全量；智能文件夹收口后写 863/861 但未附全量日志。本轮补跑并统一为 **863/861**；846/844、763/761、754/752、663、542 等历史数字均标注当轮。
- **仪表盘**：`data.js` 更新 meta（2026-10-31 / `f87d244` / 26103101）、标签管理页验收（863/861、26103101）、智能文件夹证据；`MODULE-INVENTORY.md` 标签管理页改为「已实现待验」；`project-data.js` 更新版本/待办/来源；`ledger-data.js` 与 `sync-data.js` 重新生成；`data.test.mjs` 期望同步并修掉一处把台账正文「待记录」误判为决策 chip 的脆弱断言。**验证：data tests 18/18、smoke ok。**
- **README / CHANGELOG**：README 当前构建改为 26103101、质量基线与 B3 功能同步；CHANGELOG 新增「未发版（0.8.0 Beta 后续）」段记录 B3 标签、智能文件夹与本次文档同步。
- **旧交接文档移除**：删除 `docs/交接文案-2026-10-22.md`、`docs/交接文案-2026-10-23.md`、`docs/archive/2026-10/交接文案-2026-10-20.md`、`docs/design/archive/handover-legacy.html`，并从仪表盘 archive/数据来源中移除「旧 handover HTML」引用；仓库外旧 `flowfinder-handover/` 站点移至 `_archive/2026-10-31/`；`docs/HANDOVER.md` 为唯一交接入口。
- **未验**：B3 真机 UI/深色/AX 走查、SMB 未索引、TCC 可移除宗卷下的 `/Volumes` 逐文件事件、外部改名/删除刷新打开标签页；均按 §1.50/§1.51 保留。
- **提交**：本轮未 commit / 未 push。

---

## 1.53 2026-10-31 技能快照与接手指引

- **范围**：只更新 `resources/ai-tools/`，不改 Swift/Rust/测试/版本。
- **快照**：新增 `resources/ai-tools/skills-2026-10-31/`，**27 个 Skill / 988 KB**，源自 `~/.qoder-cn/skills/`；每个目录与运行时 `diff -rq --exclude='.DS_Store'` 一致（**27/27 通过**）。
- **收录**：FlowFinder 专属 5 个（docs-sync、sdd-build-isolation、ledger-claims-audit、handover-baseline-audit、live-ui-regression）；macOS/AppKit 验证与取证 7 个；设计/视觉/图标 4 个；交付/审计/流程 7 个；Skill 维护/会话取证 3 个；`superpowers` 1 个。逐项说明见 `resources/ai-tools/MCP-AND-SKILLS.md` §一·d。
- **指引**：`MCP-AND-SKILLS.md` 新增 §六「按任务选 Skill」——收口、SDD、接手体检、台账对账、真机 UI、布局回归、崩溃取证、视觉确认、全产品重设计、图标迁移、构建发布、需求/设置审计、计划代码假设、Skill 维护与联网各给首选/配合；并列出最小必装集合、恢复命令与维护规则。
- **历史**：旧 `skills/`（2026-10-22，15 个）与 `skills-2026-10-23/`（2026-10-23，19 个）保留为历史快照，不删除；日常接手优先恢复 `skills-2026-10-31/`。
- **验证**：快照 27/27 `diff -rq` 通过；无代码/测试变更，XCTest 未重跑（基线仍 863/861）。
- **提交**：未 commit / 未 push。

---

## 2. 产品定位

| 项 | 结论 |
|---|---|
| 是什么 | macOS 原生双面板文件管理器（Swift/AppKit UI + Rust core，FFI C ABI） |
| 平台 | **仅 macOS 桌面**，不做移动端、不做 Intel 通用包（当前 arm64-only） |
| 不做什么 | 不做网盘、不做同步、不做插件系统、不做多标签页之外的窗口管理 |
| 目标用户 | 需要双栏对照搬运文件的本地重度用户 |
| 当前状态 | 0.8.0 Beta（0.8.0-26103101，最新 Release v0.8.0-b2 / 26102601），预发布；B3 已收口；正式版（1.0）未排期 |

---

## 3. 代码地图

### 3.1 顶层结构

```
flowfinder-native/
├── FlowFinder/                 # Xcode 工程
│   ├── FlowFinder/             # 应用源码（84 文件 / 39,759 行）
│   │   ├── App/                      # 入口、AppDelegate（2 文件）
│   │   ├── Bridge/                   # Swift↔Rust 桥接（11 文件，CoreBridge 为主）
│   │   ├── Model/                    # FileEntry / PaneState 等（6 文件）
│   │   ├── UI/                       # 全部界面（59 文件 / 32,705 行）
│   │   ├── Libraries/                # build-rust.sh 产物（.a/.dylib，不入库）
│   │   └── Resources/                # Info.plist、图标
│   ├── Tests/FlowFinderTests/  # XCTest（9 文件 / 2,804 行）
│   └── FlowFinder.xcodeproj
├── rust-core/                        # Rust core（24 文件 / 13,529 行）
│   ├── src/ffi/mod.rs                # FFI 入口（3,124 行）
│   ├── src/ffi/tests.rs              # FFI 集成测试（1,768 行）
│   ├── src/core/                     # 18 个功能模块
│   ├── include/ff_ffi.h              # C ABI 头文件
│   └── target/                       # cargo 缓存（1.4G，不入库）
├── docs/                             # 五件套 + 官网（index.html/images）
├── scripts/                          # build-rust.sh / package-beta.sh / 集成测试
├── build/Products/                   # 旧产物目录（已迁到内置卷缓存，见 §6.2）
└── Makefile
```

### 3.2 需要重点认识的巨型文件

| 文件 | 行数 | 实际职责（远超文件名） |
|---|---|---|
| `UI/FileListView.swift` | 2,450 | 列表 + 列头 + 分组 + 行视图 + 缩略图 + 键盘 + 拖拽 + 右键 |
| `UI/MainWindowController.swift` | 2,342 | 窗口骨架 + 双面板装配 + 设备浮层 + 进度栏 + 通知 + 焦点 |
| `UI/SidebarView.swift` | 2,321 | 收藏 outline + 标签 + 设备 + 工具面板 + 右键菜单 |
| `UI/ExpandableDetailsBar.swift` | 2,243 | 详情栏全部形态（收起/展开/多选/空态/标签药丸） |
| `UI/FileGridView.swift` | 1,798 | 网格 + 分组 + 选中 + 拖拽 |
| `UI/SettingsWindowController.swift` | 1,415 | 设置全部页 |
| `rust-core/src/ffi/mod.rs` | 3,124 | 全量 C ABI（函数多而薄，但单文件过大） |

---

## 4. 架构与数据流

```
AppDelegate → MainWindowController
                ├─ SidebarView（收藏/标签/设备）
                ├─ PaneContainer ×2
                │    ├─ PaneToolbar（导航 + 面包屑 + 搜索/排序/分组/视图）
                │    ├─ FileListView / FileGridView
                │    └─ ExpandableDetailsBar（浮层覆盖）
                └─ TaskProgressBar
                        │
                 PaneViewModel（每面板一个，Combine $state）
                        │
                   CoreBridge（Swift）
                        │  C ABI
                 rust-core::ffi/mod.rs
                        │
     bulk_read / fsevents / sqlite_cache / content_index(FTS5) / tags / …
```

关键事实：

- **状态单一来源是 `PaneState`**（`PaneViewModel.$state` 驱动 UI）。但「活动面板」
  另有 `activePane` + 第一响应者两个真值源，历史上多次出现菜单操作打到另一面板的 bug。
- **目录列举**走独立并发队列 + 10s 超时；共享队列曾被慢目录（iCloud）阻塞成死锁。
- **文件变更**走真实 FSEventStream + 300ms 去抖，300ms 后通知刷新。
- **选中态颜色**三处统一读 `FFAccent`（默认 `#0a84ff`，设置可改），失焦统一
  `unemphasizedSelectedContentBackgroundColor`。
- **设置**存 UserDefaults（Rust 侧 `~/Library/Preferences/com.flowfinder.native.json`，
  Swift 侧 `.plist`），两边都有，改动时注意双写。
- **封面式设计令牌**只有 `FFDesign.Text`（9 档字号）与少量背景/圆角常量；
  字号仍有 126 处硬编码（见 §8）。

---

## 5. 设计基线（大改也不能丢的东西）

`DESIGN-SPEC.md` §1 把视觉分成两类，**这是终止「像不像访达」扯皮的根本规则**：

| 类别 | 范围 | 要求 |
|---|---|---|
| 对标访达 | 材质、选中态、字号、行高、侧栏结构、列头、分组、面包屑、详情栏内容项 | 必须一致，可测量 |
| 产品自主 | 双行工具栏 72pt、双操作区、详情栏浮层高度、设备浮层、标签行式 | 按规格执行，**不得以「不像访达」为由返工** |

其他硬约束：

- 侧栏宽度默认 220（可拖 180–280，记忆）；窗口最小 1060×700（侧栏 180 + 两区各 400 + 留白/分隔线）。
- 操作区超椭圆圆角 16pt；详情栏玻璃浮层；设备浮层是唯一实体卡片。
- 活动面板 = 整块 1.5pt 强调色内描边（W-08），点击面板任一控件即切换。
- 列表选中框左右内缩 4pt + 5pt 圆角（C-04）。

---

## 6. 构建 / 测试 / 发布

### 6.1 环境

```bash
export DEVELOPER_DIR=/Applications/Xcode-beta.app/Contents/Developer
# 当前机器：macOS 27.2 beta (26B5112a) + Xcode-beta + Homebrew Rust
```

### 6.2 常用命令

| 命令 | 作用 |
|---|---|
| `make build` | Rust core + Debug app（产物 `~/Library/Caches/FlowFinderBuild/Products/Debug/FlowFinder.app`） |
| `make demo` | build 后复制到 `~/Desktop/FlowFinder.app`（**用户实测必做**） |
| `make rust-test` | cargo test（200 项） |
| `make swift-test` | xcodebuild test（190 个用例，2026-10-20 实测全绿） |
| `make beta` | `scripts/package-beta.sh` 出 DMG/ZIP 到 `build-beta/` |
| `make version` | 打印版本（真源：Xcode 工程） |

### 6.3 六个必须知道的环境事实

1. **工程没有 `FlowFinder` 共享 scheme**，只有 `FlowFinderTests`。
   Debug 构建走 `-target`（不支持 `-derivedDataPath`，用 `SYMROOT`/`OBJROOT` 绝对路径）。
2. **跑 Swift 测试前先 `pkill -f "MacOS/FlowFinder"`**。单实例策略会让测试宿主秒退，
   表现为 `test runner hung before establishing connection` 假故障。
3. **测试宿主连不上已恢复**（2026-10-20 实测）：2026-10-18 曾 100% 报
   `test runner hung before establishing connection`，定位为开发模式被重置
   （`DevToolsSecurity` 当时 disabled，现为 enabled）。`make swift-test` 现已跑通
   190 条；若复现，先查 `DevToolsSecurity -status` 与 `xcode-select -p`，再 clean 重试。
   **双保险验证**：`FF_SKIP_PERMISSION_GATE=1 FF_SELFTEST=1` 直接跑可执行文件，
   启动时穷举 135 项断言（拖拽 10 步 / 决策表 71 / 区域 7 / 行为 4 / 焊接 21 / 外壳 22）；
   配合 `~/Desktop/FlowFinder.app` 实测（`make demo`）。
4. **外置卷会让 xcodebuild 挂死**（2026-10-20 实测）：仓库位于 `/Volumes/...` 时，
   llbuild 的 BuildEngine 卡在 `condition_variable` 永不返回——现象是
   `Building Swift (Debug)...` 后数分钟无输出、无 `swift-frontend` 进程。
   同一仓库换到内置卷立即正常。Makefile 已把产物目录默认放到
   `~/Library/Caches/FlowFinderBuild`；需要改回项目内用
   `make DERIVED=$(pwd)/build build`（已知会触发挂死）。
5. **合成鼠标事件三重干扰**（2026-10-20 实测）：本机 CGEvent 的 y 是**屏幕顶部**
   原点（与 CGWindowList 差一整屏）；TCC 授权弹窗吃点击（换签名后要重新点）；
   桌面常被 Finder/WorkBuddy 窗口遮挡。物理交互验证只能人工做。
6. **测试宿主的侧栏图标会卡布局**（2026-10-20 实测）：scheme 已设
   `CFFIXED_USER_HOME=/tmp/flowfinder-test-home` 与 `FF_SKIP_SIDEBAR_ICONS=1`。
   否则自定义收藏指向慢卷/网络路径时，`NSWorkspace.icon(forFile:)` 在主线程
   `getattrlist` 上阻塞，单个控制器初始化可达 26 秒，表现为 XCTest 整体挂住。

### 6.4 版本号与发布

- 版本唯一真源：`project.pbxproj` 的 `MARKETING_VERSION`（当前 0.7.9）与
  `CURRENT_PROJECT_VERSION`（7901）。发版时四处同步：pbxproj、`rust-core/Cargo.toml`、
  `README.md` 徽标、`CHANGELOG.md`。
- 发布用 `make beta` → `gh release create vX.Y.Z ...`（当前走预发布）。
- **Release 通道在本机不可用**：Homebrew rustc 1.96.1 + macOS 27 生成 mis-aligned
  LINKEDIT dylib，`dlopen` 拒绝；测试版打包走 `package-beta.sh`（Debug 构建 + ad-hoc 签名）。
  `lto = "thin"` 可用，fat LTO 必炸。
- 产物 ad-hoc 签名，首次打开需右键 → 打开；Developer ID 公证未接（缺凭据 Secrets）。
- **官网下载直链写死了 tag**（`docs/index.html`），下次发版必须同步改，否则按钮指向旧包。

---

## 7. 工程约定与平台坑（都是踩过的）

### 7.1 Xcode / 工程

- 新增 Swift 文件必须在 `project.pbxproj` **注册四处**（PBXBuildFile / PBXFileReference /
  Group children / Sources phase），否则静默不参与编译。**注册前先 grep 候选 ID**——
  复用已占用 ID 会让 Xcode 解析到旧 fileRef，新文件静默丢失（表现为「cannot find X in scope」）。
  测试文件漏注册更阴：不报错，直接 `Executed 0 tests … ** TEST SUCCEEDED **` 假绿（2026-10-23 R4 实测）。
- 勿对 `project.pbxproj` 执行 `git checkout`，正确改法是编辑而不是回滚。
- 委托创建的 `NSTableRowView` 其 `selectionHighlightStyle` 默认 `.none`；此时
  NSTableView 用系统强调色自绘，行视图的 `drawSelection` 覆写不会生效。要自绘必须显式设 `.regular`。

### 7.2 AppKit 布局

- 瞬态可变约束（列宽、定高）一律 `defaultHigh`，`required` 会瞬态无解、刷冲突日志。
- 隐藏视图的约束**仍参与求解**；动态行列表用清空/重建，不要靠 `isHidden`。
- `FFModalSheet` 两个坑：关闭必须走 `parent.endSheet`（`close()` 会毒化后续
  `NSOpenPanel` sheet）；高度测量要两段式（先撑到已知尺寸再量 `fittingSize`）。
- **动态语义色不能构建期解析成 CGColor 快照**（2026-10-23 R4-32）：`NSColor.windowBackgroundColor.cgColor`
  在没有 drawing-appearance 上下文时解析出 **Aqua 值**（实测无上下文 255,255,255，darkAqua 才是 30,30,30），
  而 `layer.backgroundColor` 只接受快照，构建时写一次就把背景钉死在旧外观上，主题切换后不跟随。
  唯一正确写法是 `FFDynamicBackgroundView`（`FFModalSheet.swift`）：`wantsUpdateLayer` +
  `effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = … }` +
  `viewDidChangeEffectiveAppearance() { needsDisplay = true }`。仍有残留旧写法：`FileInfoWindowController.swift:507` 的标签 pill（每次刷新重建）。
- **`cacheDisplay(in:to:)` / `bitmapImageRepForCachingDisplay` 不合成容器 `layer.backgroundColor`**：
  它只画子视图绘制，所以用它验背景色必然假绿；但正适合验「子视图到底画没画出来」
  （`FFBatchRenameTests.testBottomBarControlsArePainted`：按钮栏矩形内颜色种类 ≤3 即判没画）。

**2026-10-20 交互大改新增的坑（全部实测踩过，详见台账与日志）：**

- `NSView.mouseDownCanMoveWindow` 默认对**不透明视图返回 true**（`isOpaque` 默认 true）——
  堆栈视图/卡片全是窗口拖动区；别改 `isOpaque`（有主题重绘副作用），要覆写本属性。
- 窗口顶部 28pt 是**系统标题栏拖动区**，先于内容视图吃 mouseDown →
  `window.isMovable = false` + 窗口级 local monitor 在分发前接管。
- **press 类手势绝不能消费 mouseDown**：吞掉后拖出窗口外松手 mouseUp 回不来，
  系统认为鼠标还按着 → 整个 OS 的点击都失灵。
- `NSSplitView` 是**翻转坐标系**（isFlipped = true）：split 内做 Y 判定
  （如标题带排除）必须按 isFlipped 分支，顶部是 y 0..36 而非「高度−36」。
- 增删 `NSTableColumn` 后**必须 `reloadData()`**（否则「列头在、行全空」）；
  表格 0 行时不能走增量 `insertRows`，要加 `!displayRows.isEmpty` 守卫。
- 算列宽要扣 `intercellSpacing`（默认 3pt/列），否则最后一列被裁。
- `CAShapeLayer` 遮罩挂窗口 contentView 会**整窗不渲染**（套容器也一样）→
  窗口圆角用 `layer.cornerRadius` + `cornerCurve = .continuous`。
- 跨视图拖拽别用 `NSDraggingSession`（要求拖拽源就是收到 mouseDown 的视图；
  标题栏带内的 down 根本到不了视图）——用窗口级 monitor 自管。
- 标签重排判定横跨 **screen / window / strip / stack 四套坐标**：命中要把
  window 点转 strip 点，指示线要把 stack 点转 strip 点；混用不会报错，只会
  「重排恒失效」或「指示线飘到别处」（第六轮修过一次）。
- `FFRegionAware` 翻译区域时，`NSControl` / 点击手势只在 `.window` / `.title` 内
  短路（返回 nil，交给控件）；**不要对所有区域短路**——`.panel` / `.tab` 必须保留，
  否则拖标签到文件列表上会找不到落点。
- 新 Swift 文件注册 pbxproj 用独立 ID 段：`FFC2000`/`FFC3000`/`FFC4000`/`FFC5000` 已占用。

### 7.3 Rust / FFI

- `build-rust.sh` 的重链接必须带 `-framework CoreServices`，否则 FSEventStream 符号未定义、
  静默回退到直接拷贝 dylib。
- 目录列举、FSEvents 必须各自独立队列/线程，QoS 用 USER_INITIATED，避免主线程优先级反转。
- FFI 结构体布局有断言测试，改字段顺序会直接编译失败——这是有意的。

### 7.4 其他

- 错误文案一律经 `FFErrorText.humanize` 转中文 + 给下一步；errno 必须精确解析，
  不能用 `contains`（`os error 28` 含子串 `os error 2`）。
- 侧栏通知必须带窗口身份守卫（`isOwnSidebarNotification`），多窗口下否则会误杀/误触。
- 调试日志用 `NSLog`（`print` 在 stdout 重定向时全缓冲）。
- 编译缓存会重放陈旧诊断与旧测试数，采信前先 clean 强制重编译。
- **菜单取证必须在应用激活后读**：`NSMenuItem.enabled` 由 `validateMenuItem` 在菜单打开时决定，
  应用未激活时逐条读**全部返回 false**（2026-10-23 曾据此误判「设置…」被禁用）。
  先 `NSRunningApplication.activate` 再读；条目存在性同理，且要区分「系统注入项」与「工程自建项」，
  别把「没读到」写成「误判」。
- **窗口完全被遮挡时的取证**：`screencapture -x -o -l<windowID>` 拿窗口自身 surface（不受遮挡影响）、
  AX frame、进程内 `cacheDisplay` 位图三者可用；整屏截图与坐标点击不可用（会打到遮挡窗口）。

---

## 8. 已知债务（大改清单的输入）

| 类型 | 项 | 位置 / 说明 |
|---|---|---|
| 结构 | **五个巨型文件** | 见 §3.2；列表 2450 行、主窗口 2342、侧栏 2321、详情栏 2243、网格 1798 |
| 结构 | Controller 同时管布局/数据/通知/焦点 | `MainWindowController` 有 100+ 方法，改动牵一发动全身 |
| 一致性 | 126 处硬编码字号未令牌化 | `FFDesign.Text` 之外散落全文；批量替换会动行高，须单独一轮 |
| 正确性 | 「活动面板」双真值源 | `activePane` + firstResponder，已有多次分派错误历史 |
| 功能 | P-05 卷操作无 UI | `ff_volume_*` 零调用（推出/挂载/健康状态） |
| 功能 | P-08 AI 整理卡未接线 | 设计稿有，UI 是禁用占位 |
| 功能 | X-05 标签缺重命名 | 新建/改色已有 |
| 功能 | X-08 连接服务器两个无效控件 | 记住密码 / 自动连接 |
| 测试 | ~~Swift 测试宿主连不上~~ **已恢复** | 2026-10-20 实测 190 条全绿；根因是开发模式被重置（`DevToolsSecurity`），复现时先查该开关 |
| 测试 | 逻辑单测覆盖集中在少数纯函数 | `FFBreadcrumbSegments` / `FFStartupPath` / `FFErrorText` / `SidebarFavoritesStore` + 本轮 `FFTabReorder` / `PaneTabsStore` / `FFInteractionPolicy` / `FFAreaResolver` 是正例，可作模板 |
| 交互 | **面板切换「真位移」未做** | 用户已裁定放弃 NSSplitView 自管两块面板 frame（拖边调宽与宽度记忆连带重写）；现实现为窗口宽度插值 + opacity 关键帧，面板本体无位移 |
| 交互 | **跨窗口拖拽手感待人工复验** | 模型/代码/断言齐（台账 R-01），物理拖拽受合成事件三重干扰未端到端验证；桌面副本上的控件点击同样待人工过一遍 |
| 交互 | **第七轮拖拽手感/60fps 待复验** | 纯 resolver 190/0、自检 135/0；合成事件无法可靠驱动真实拖拽。人工验收：单栏右半拆双栏、目标单栏保留标签、无效落点回原位、活动标签完整胶囊、连续拖 3 秒 p95 <16.7ms。`FF_NATIVE_WINDOW_DRAG=0` 可回退窗口拖动 |
| 性能 | 侧栏收藏图标同步查 LaunchServices | 自定义收藏指向慢卷/网络路径时，`NSWorkspace.icon(forFile:)` 在主线程 `getattrlist` 阻塞；XCTest 曾因此每个控制器卡 26s。测试 scheme 已用 `FF_SKIP_SIDEBAR_ICONS=1` 规避，应用内仍同步 | 后续把非标准图标改后台加载 + 占位 |
| 构建 | Rust dylib 重链接产物不可用 | `build-rust.sh` 的 ld 重链接会让 FFI 调用在应用内超时；已默认关闭（`FF_RELINK=1` 才启用），直接用 cargo 产物 |
| 发布 | 公证未接、Release 工具链坏 | 只能出 ad-hoc 预发布包 |
| 发布 | 官网下载直链写死 tag | 每次发版手改 `docs/index.html` |
| 验收 | J3 全键盘旅程未验收 | ⌘F → 输入 → ↑↓ → Enter 全链路 |

---

## 9. 大改建议（按投入产出排序）

1. ~~**先恢复测试通道**~~ **已完成（2026-10-20）**：根因是开发模式被重置，
   `DevToolsSecurity` 启用后 `make swift-test` 190 条全绿；`FF_SELFTEST` 135 项
   作为应用内双保险。以后测试宿主再挂，先查该开关与 `xcode-select -p`。
2. **面板切换「真位移」**（用户已裁定）：放弃 NSSplitView 自管两块面板 frame，
   拖边调宽与宽度记忆连带重写——单独一轮做，勿与其它改动混合。
3. **抽纯函数补测试**。已有多个先例；大改前把 `PaneState` 的排序/分组/过滤、
   路径拼接、标签排序等逻辑从 View 里剥出来，先写测试再动 UI。
4. **拆巨型文件**。建议顺序：`MainWindowController`（拆成 Window/PaneAssembly/
   DevicePanel/ProgressBar 四个 extension 文件）→ `FileListView`（列表数据源/行视图/
   键盘拖拽三块）→ `SidebarView` → `ExpandableDetailsBar`。每次只拆一个文件、
   拆完立刻 `make demo` 人工过一遍三条主旅程。
5. **收敛真值源**。把 `activePane` 与 firstResponder 合并成单一「焦点面板」概念，
   菜单/键盘/描边都从它派生。
6. **字号令牌收尾**（126 处）。这一项会动行高与视觉，必须单独一轮、逐屏截图比对。
7. 最后再动 `ffi/mod.rs`（3124 行）——它薄而多，拆分收益低于风险。

大改的验收口径建议直接沿用 `docs/ACCEPTANCE.md` 的三条旅程 + J3 键盘旅程，
不要新造一套。

---

## 10. 本次整理记录（2026-10-18）

### 10.1 删除（101 个已跟踪文件 + 约 530MB 未跟踪产物）

| 类别 | 内容 | 理由 |
|---|---|---|
| 历史规划稿 | `.omo/`（46）、`docs/superpowers/`（43） | v0.7.4/各轮重设计的 agent 产物，已被五件套取代 |
| 迁移文档 | `MIGRATION_LOG.md`、`MIGRATION_PLAN.md` | Tauri→原生迁移已完结 |
| 旧说明 | `VERIFICATION.md`、`DEVELOPMENT.md`、`SUBPROJECT_TEMPLATE.md` | 与 README、本文件重复 |
| 旧发版说明 | `docs/release-notes/`（5 份 0.6.x） | CHANGELOG + GitHub Releases 已覆盖 |
| 旧设计史 | `修改历史-2026-08-30-原生体验重设计.md` | 已被 DESIGN-SPEC 变更记录取代 |
| 调试/备份 | `docs/ff-debug-20260806.log`、`REQUIREMENTS.md.bak_20261017` | 垃圾与备份 |
| 误入库二进制 | `rust-core/libflowfinder_core_relinked.dylib`（2.9M） | 7/29 构建产物，全仓零引用 |
| 构建缓存 | `FlowFinder/.build/`（124M）、`build/Intermediates`（249M）、`build-beta/DerivedData`（142M）、`build-beta/*.dmg/.zip`（7.2M） | 可再生；发布包已在 GitHub Release |
| 其他 | `.superpowers/`（3.2M）、5 个 `.DS_Store`、`CONTINUE_DEV_PROMPT.md` | agent 工作目录与垃圾 |

仓库体积 2.3G → 1.8G（剩余主要是 `rust-core/target` 1.4G，刻意保留以省重编时间）。

### 10.2 保留

五件套 + 本文件、`docs/index.html` + `docs/images/`（官网）、`build/Products`（桌面副本来源）、
`rust-core/target`、`Libraries/`（当前构建产物）、`.trae`/`.vscode`（工具配置）。

### 10.3 找回方式

被删的历史文档都在 Git 历史里，例如：

```bash
git log --oneline -- docs/MIGRATION_LOG.md        # 找删除前的提交
git show <commit>:docs/MIGRATION_LOG.md > /tmp/x.md
```

`.gitignore` 已补：`.omo/`、`rust-core/*relinked*.dylib`、`docs/*.log`。

---

## 11. 接手清单

> 完整、可执行的交接流程见 **§0**；下面是精简清单，便于打印或逐项勾选。

```
1. 读本文件 §0 → PRODUCT.md → DESIGN-SPEC.md §1（两类基准）→ ACCEPTANCE.md 三条旅程
   → **REQUIREMENTS-LEDGER.md（R-01..R-14 交互台账 + §3 最新轮次）→ SPEC-2026-10-20.md（§1.1–§1.14）
   → SPEC-2026-10-20-DRAG-REDO.md（第七轮拖拽重做）→ B3 规格 `docs/superpowers/specs/2026-10-30-b3-tags-design.md`
   → B3 计划 `docs/superpowers/plans/2026-10-30-b3-tags.md` 与 `2026-10-30-b3-smart-folders.md`**
2. 验证构建：先跑 `make version` 与桌面副本版本核对；不要为验证随手 `make build`
   （会递增构建号并覆盖/重启桌面副本）；需要新包时按 §6.4，且 `make build` 后不要再跑 `make demo`
3. 验证 Rust：make rust-test（最近记录 206 passed；本轮未重跑）
4. 验证 Swift：**不要**跑 `make swift-test`——它开头是 `pkill -f "MacOS/FlowFinder"`，会连用户桌面上
   正在跑的实例一起杀掉（用户明令禁止）。改用隔离镜像 + 分批：`rsync` 源码到 `/tmp` 镜像并改独立
   Bundle ID，再按测试类分批 `xcodebuild test … -only-testing:FlowFinderTests/<类>`，
   每类核对 `Executed N tests` 不为 0（见 §7.1 假绿）。总数以本文件顶部「验证基线」为准
   （2026-10-31 全量 863 执行 / 861 通过 / 2 条既有失败，`/tmp/ff-final-full-regression.log`）。
   若报 test runner hung，先查 `DevToolsSecurity -status`，见 §6.3
5. 跑一遍主旅程：双栏导航 / 跨栏复制 / 标签筛选 / 搜索 / Quick Look
   **+ 2026-10-20 新增交互旅程**：拖标签出窗成新窗 → 拖回操作区变双栏 /
   卡片留白调宽（窗口不动）/ 隐藏侧栏看标签避让 / 列头右键开关列
   **+ 第七轮拖拽验收**：单栏拖右半（左面板保留其余标签）/ 目标单栏拆双栏 /
   侧栏上松手回原位（不新建窗）/ 活动标签浮层是完整胶囊 / 连续拖 3 秒看是否跟手
6. 大改前先做 §9 第 3 条：抽纯函数 + 补测试，再动结构
7. 任何 UI 改动先用 make demo 出包，让用户在桌面副本上实测
8. 改完立即更新 `REQUIREMENTS-LEDGER.md` + 本文件（§1.x / 版本 / 验证基线 / 未验项）+ `CHANGELOG.md`「未发版」段；版本变更同步 SPEC/PLAN
9. 发版时四处同步版本号，并改官网下载直链
10. 有疑问一次只问一个问题
```

---

## 1.54 2026-11-01 真机走查（AX 已授权）+ 文档对账 + 27 份原稿逐稿对照

> **本轮性质**：只读走查，**未改任何产品代码**。产出三份文档 + 一份对照报告。
> 接手者请把本节当作「当前构建 26103101 唯一一次被人眼验证过」的记录。

### 能力前提（与以往轮次不同）

本轮 WorkBuddy 已获**辅助功能**授权，因此首次可以：

| 能力 | 状态 | 说明 |
|---|---|---|
| 屏幕截图 | ✅ | `screencapture -l<windowID>` / `-R<x,y,w,h>` |
| AX 读树 + AXPress | ✅ | `AXIsProcessTrusted = true` |
| CGEvent 键鼠 | ✅ | 含 ⌘ 修饰键（已用 ⌘A 全选 13 项验证） |
| AppleScript / System Events | ❌ | 仍 `-10004`，与辅助功能是两项独立权限 |
| 全量 XCTest 复跑 | ❌ | 沙箱内 `test runner hung before establishing connection`，355s / 0 用例 |

工具留在 `/tmp/ff-audit-20261031/`：`axkit`（dump/find/press/click/rclick/key/type/menubar/activate/front）、
`wins`、`setwin`、`clicker`、`compose`、`autocrop`、`contrast`、`trasher`。

### 🔴 P0：打开零条件智能文件夹必定崩溃

**现象**：侧栏点任意零条件智能文件夹 → 应用立即退出，无崩溃弹窗、无 `.ips`。

```
[2026-11-01 中午12:45:52] NSInvalidArgumentException
Unknown kind of NSPredicate given to NSMetadataQuery (FALSEPREDICATE)
```

`crash.log` 共 3 次同一异常：2026-10-31 06:31、2026-11-01 12:45、12:46。**2/2 复现。**

**根因**（`Model/SmartFolder.swift:135`）：

```swift
guard !parts.isEmpty else { return NSPredicate(value: false) }
```

`NSPredicate(value: false)` 是常量谓词，`NSMetadataQuery` 不接受这种 kind，赋值时抛异常。
修法二选一：建 query 前短路成空结果页；或换成 Spotlight 能接受但永不匹配的谓词。

**为什么 94 条 `SmartFolderTests` 没抓到**（`SmartFolderTests.swift:59`）：

```swift
XCTAssertEqual(predicate.predicateFormat, "FALSEPREDICATE")
```

测试**要求**谓词就是 `FALSEPREDICATE`，只验证「是合法 NSPredicate 且求值为 false」，
从未验证「`NSMetadataQuery` 接受它」。**测试把 bug 锁死了——想修必须先改测试。**

**触发面**：不止残留文件。任何导入的、Finder 侧的、历史遗留的零条件 `.savedSearch` 都会命中。
应用自己的编辑器会拒绝保存空条件，所以自建路径安全，外部来源不安全。

**本轮处置**：触发文件 `~/Library/Saved Searches/新建智能文件夹.savedSearch`
（1280 B，2026-10-30 18:33，`RawQuery="false"`，scope 指向已不存在的 `/private/tmp/ff-b3t6/iso3`，
sha256 `6318cd38…59c1`）经用户同意后**移入废纸篓**（`NSFileManager.trashItem`，非硬删）。
核验：原路径已不存在 / 废纸篓内存在 / 哈希一致 / 复读 `cmp` 逐字节一致。
清单在 `/tmp/ff-audit-20261031/trash-manifest.txt`。

> 该文件本身也是一条纪律问题的证据：**B3 测试把产物写进了用户真实的 `~/Library/Saved Searches/`**，
> 与项目自定的「不要读写用户真实 Saved Searches」相悖。后续测试请继续用隔离 HOME。

### D1：详情栏吞行——真机坐实，不是「测试过时」

选中 `测试2.png` 展开详情栏，实测只有 6 个信息块：种类 / 大小 / 分辨率 / 修改 / 标签 / 说明。
`R-35` 要求 9 个字段（名称/种类/大小/**位置**/**创建日期**/修改日期/分辨率/标签/说明）全部可见。
**「位置」和「创建日期」被吞，且无滚动条。**

这与两条既有失败断言完全吻合（`FlowFinderTests.swift:746` 实际 6 行、`FFDetailsBarV2Tests.swift:114` 实际 5 行）。
此前多轮把它定性为「自 `3665842` 起既有、非本轮引入」而跳过——**它是真实用户可见缺陷，不是测试债**。

### 其他真机发现

| 项 | 结论 |
|---|---|
| `F-11` 侧栏版本号 | **已不存在**（`SidebarView.swift` 零处非注释引用；AX 树无版本文本）。关于页仍正确显示 `版本 0.8.0-26103101 Beta` |
| 删除键位 | `FileListView.swift:1072` `onDeleteKey` → `deleteSelected`，注释称「与 Finder 一致」。**Finder 是 ⌘⌫，⌫ 不删文件**。本轮按 ⌫ 想清搜索框，误触发 13 项删除确认（有二次确认拦住，文件完好） |
| 工具圆钮对比度 | 图标区实测 **1.05:1**（最暗 L=0.949 / 最亮 L=0.969），WCAG 要求非文本 UI ≥3:1。白底上画接近白色的扳手 |
| 列表「类型」列 | 显示设置里勾着但**不渲染**；手动取消再勾一次才出现（勾选态与实际状态不同步） |
| 关于页排版 | **整块内容溢出容器右边界**：描述 / 构建时间 / 版权三行右端均被裁。描述完整串为「原生 macOS 文件管理器，双面板、标签、查重、按类型自动分类」（AX 宽 348pt，右端 x=1801；窗口右缘 1660） |
| 查重窗口 | 长路径溢出窗口右边界无省略号；扫描后窗口宽度由 720 自变为 1323 |
| 规则编辑器 | 字段齐全、警告文案正确、取消不留痕；底部约 100pt 空白，预览表格空态占位过大 |
| 标签管理页 | **正常**：8 标签真实计数（工作 19 / 回归红 49 / 后台绿 19…）、Finder 7 色映射、xattr 路径均对 |
| 任务中心 | 菜单项点击两次无可见窗口，**未验**，不下结论 |

### 27 份原稿逐稿对照（`docs/design/compare-2026-11-01/`）

27 份 `docs/design/mocks/ff-*.html` 逐份打开截图，与真机并排。四条贯穿性结论：

1. **原稿是「独立卡片页 + 渐变底」，真机是「面板内标签页 + 白底」** —— 标签管理页、设置页最明显。
   这是页面形态差异，不是细节偏差，最可能是「感觉完全不一致」的主因。
2. **大标题缺总大小**：原稿 `桌面 13 项 · 36.6 MB` vs 真机 `Documents 13 项`。
3. **真机多一条 26pt 工具栏行**（原稿工具入口在右上角一个「工具」字样）。
4. **列数三方冲突**：原稿 3 列、真机 4 列、`V-01` 要求 4 列 —— **原稿与验收标准本身打架**。

判定分布：DIFF 4 / PASS 1 / N/A 8 / 待目视 14。**「待目视」不是通过**，需逐张核对。
真机只有 10 个状态截图，多份原稿复用同一张；原稿 1114×860 级 vs 真机 1400×900，**不能做像素级测量**。

### 需求锚点纠正（重要）

`REQUIREMENTS.md` / `ACCEPTANCE.md` 停在 2026-10-26，**其中多条已被后续轮次推翻**。
拿它们当分母会得出错误结论。当前有效口径是 `REQUIREMENTS-LEDGER.md`。
已被推翻的清单见 `docs/STATUS-2026-10-31.md` §4.1，例如：

- `C-05` / `T-01` / ACCEPTANCE §1.2：工具栏「双行 72pt（冻结）✅」→ 实际 **26pt 单行**（`6e23d52`）
- `D-03`：「两档高度」→ 实际三档 132/240/≤300（`FFDetailsLayout.swift:84-88`）
- `F-11`：侧栏版本号已不存在

### 本轮产出

| 文件 | 内容 |
|---|---|
| `docs/STATUS-2026-10-31.md` | 全项目状态总账；§4.1 推翻清单、§6 D0 专节 |
| `docs/UI-VERIFY-2026-11-01.md` | UI/UX × 台账逐项校验 28 项 + 视觉比对 |
| `docs/design/compare-2026-11-01/index.html` | 27 份原稿 × 真机并排对照（+27 张 JPG） |

### 环境状态（本轮全程核验）

- 桌面副本已退出，无残留进程
- 共享偏好 md5 `593aeccbffbf55df516b7210b06aacb4` **全程未变**
- `~/Documents` 13 项完好，`~/.Trash` 无本轮新增（除用户批准的智能文件夹残留）

### 已撤回的误判（防止后续重复）

- ~~「⌘, 打不开设置」~~ → **实测有效**。初次判定因按键时应用未获焦，且把低分辨率菜单截图误读为无快捷键标注。
  实际菜单显示 `设置... ⌘,`。
- ~~「任务中心不存在」~~ → 存在（`TaskPanelWindowController.swift`）。误因 `grep "TaskCenter\|任务中心"`——
  **本机 grep 不支持 `\|` 交替**，会静默返回 0 命中。一律用 `-E`。
- ~~「详情栏预览图标空白」~~ → 正常。被预览的 `测试2.png` 本身就是白底图。

---

**交接完成。** 接手请从 §0 的完整交接指引开始。

> **2026-11-01 更新（优先级已变）**：当前构建存在 **P0——打开零条件智能文件夹必崩**（§1.54）。
> **在修掉它之前不要把这个构建交给外部使用者。** 修它需要同时改 `SmartFolderTests.swift:59`
> 那条把 bug 锁死的断言。第二优先是 D1 详情栏吞行（真机已坐实，不是测试债）。
> B3 未验项（深色/AX、SMB 未索引、TCC `/Volumes`）与 B4 都排在这两条之后。
>
> **⚠️ 本条已被 §1.55 更新**：D0 与 D1 的**代码都已改**，但**未跑全量、未真机复验**。
> 现在的第一优先不是「修」，而是「验证 §1.55 的两条修复是否真的转绿」。见下一节。

XCTest 全量 **863 条执行 / 861 通过 / 2 条既有失败**（2026-10-31，`/tmp/ff-final-full-regression.log`），
应用内自检 **153 项 + 20 轮布局压力**（2026-10-24，未重跑）。
B3 标签系统见 §1.50，智能文件夹见 §1.51（**其中「已完成」的结论已被 §1.54 的 P0 推翻**）；
本轮仪表盘与交接数据统一见 §1.52。
结构债务仍集中在 MainWindowController 的布局/拖拽/标签装配，大改请继续按 coordinator 接缝搬迁。

---

## 1.55 2026-11-01 D0 + D1 代码修复（**已验证：断言级 + 真机 + 全量 864/864**）

> **2026-11-01 第六次增补（接手轮·收口）——全量全绿 + 清理完成**：
>
> **用户终端复跑（15:34，`/tmp/ff-1101-user-terminal-2.log`）：864 执行 / 0 失败，TEST SUCCEEDED**。D0/D1 完全收口：原 2 条既有失败全部转绿；新增回归测试 + 4 个偏好受控化测试修复全部生效。**全量基线更新为 864/864**（台账 §0 与第三十七轮已升级「已完成」）。
>
> **偏好垃圾清理（用户批准）**：`~/Library/Preferences/` 下 1755 个 `FlowFinderTests.test*.plist`（0.9 MB）+ 旧 bundle id 遗留 `FlowFinderNative.plist`（584B，内容核验为 FlowFinder 窗口分割记忆）→ 已整体移入废纸篓归档 `~/.Trash/FlowFinderTests-plist-cleanup-20261101-*/`（1756 项，可回滚），残留 0。
> **已知再生机制（未修，属测试基建改进）**：`UserDefaults(suiteName:)` 的 persistent domain 在 `removePersistentDomain` 后 macOS 26 下 plist 仍可能残留——每轮全量会再生成数十个，可定期清理或后续轮次改造测试基建。
> 预编译 Rust 库已两次 `git restore --source=HEAD` 还原；共享偏好 `com.flowfinder.native` 域测试期间被受控修复读写，净变化为 0（受控 defer 恢复生效）。

> **2026-11-01 第五次增补（接手轮·全量首跑结果 + 4 条测试修复）**：
>
> **用户终端全量首跑（`/tmp/ff-1101-user-terminal.log`，15:19）：864 执行 / 858 通过 / 6 失败（4 个唯一测试）**。原 2 条既有失败中 `FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange` **转绿**；`FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows` 仍红 + 3 条新红。**逐条根因（全部排除 D0/D1 修复回归）**：
>
> | 失败 | 根因 | 分类 |
> |---|---|---|
> | `FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`（113 行） | 测试宿主与真机副本同 bundle id `com.flowfinder.native`、**共享偏好域**；真机走查把 `FFDetailsBarLastExpandedTier` 写成 **240** → `isExpanded=true` 展开到 .large → standardBody 不激活。10-31 基线跑在走查前所以绿 | 偏好污染 |
> | `FFColumnAdaptivePolicyTests.testColumnMenuHasLockEntryAndTogglesPreference` | 同域 `list_columns_locked` 被走查的显示设置操作写成 true → 测试前提（初始 .off）反转 | 偏好污染 |
> | `FFShellLayoutTests.testNewWindowCanPrepareFirstFrameBeforeShow`（461 行） | 同域 `sidebar_width`=**183.5**（走查拖侧栏）→ 首帧 1400−183.5=**1216.5** ≥ 1200。该测试只 restore 了 `sidebar_hidden` 漏了宽度 | 偏好污染 |
> | `FFDockActionTests.testLargeCardKeepsFourCoreFields` | **断言过时**：D1 修法 3 把 240 档扩到 8 字段（R-35），旧断言仍是确认稿 A 的 5 字段——上轮漏改 | 需求变更未同步 |
>
> **已修复（4 个文件，TEST BUILD SUCCEEDED）**：① `FFDetailsBarV2Tests` 测试内固定 `lastExpandedTierKey=132` + defer 恢复（顺带补上真机没验成的 **132 档 8 格断言**）；② `FFColumnAdaptivePolicyTests` 重置 `isLocked=false` + defer 恢复；③ `FFShellLayoutTests` 补 `sidebar_width` 保存/移除/恢复；④ `FFDockActionTests`：`testLargeCardKeepsFourCoreFields` → `testLargeCardShowsAllFieldsForR35`（断言 8 字段）+ **类级 setUp/tearDown 固定 lastExpanded=240**（makeBar 系列全部依赖共享偏好当前值，属批量隐患）。
>
> **⚠️ 测试基建两个遗留（未动，待裁定）**：a) `~/Library/Preferences/` 有**数千个** `FlowFinderTests.test*.plist`（suiteName persistent domain 未清理，10-17 起积累）；b) `FlowFinderNative.plist`（旧 bundle id 遗留，584B）仍在。清理需用户确认。
> **预期重跑全量：6 失败全清 → 864/864。** 日志 `/tmp/ff-1101-user-terminal.log`。

> **2026-11-01 第四次增补（接手轮·真机复验，构建 26110101）**：
>
> **D0 真机复验通过（【实测】）**：`make build` 部署 `0.8.0-26110101`（旧包备份 `/tmp/ff-desktop-backup/FlowFinder-26103101.app`）。构造零条件 `.savedSearch`（`RawQuery="false"`，XML+FinderInfo，752 字节）→ 侧栏出现条目 → **点击打开：显示空结果页「没有匹配项——该智能文件夹当前没有匹配的文件」，应用未退出**。证据截图 `/tmp/ff-verify-1101/ff-d0-empty.png`（另有侧栏条目 `ff-restarted.png`）。原 P0 必崩路径（2/2 复现 + crash.log 3 次）关闭。临时测试文件已进废纸篓（路径/大小/sha256/时间：`~/Library/Saved Searches/FF-D0-VERIFY-TMP.savedSearch`，752B，`29e517c0…c0388`，15:17:15），`~/Library/Saved Searches/` 已复原。共享偏好 md5 全程 `13ded61c…` 未变。
>
> **D1 真机复验部分通过**：
> - **240 档（largeBody）【实测】通过**：单选 `FlowFinder.app` 展开详情栏，三列六格**全部显示**——种类「文件夹」/大小「21.6…」/项目数「1 项」/修改「20…」/位置「/Users/waltxao/D…」/创建日期「2026 年 10 月 20…」+ 标签行（无标签 + 编辑标签）+ 说明框。截图 `/tmp/ff-verify-1101/ff-d1-card-2x.png`。「位置」「创建日期」恢复显示，第 2 层修复确认生效。
> - **132 档（standardBody 2×4 八格）【未验】**：切档受阻——点底部 ⌄ 从 240 **直接收起**（与 `FFDetailsBarTierState.click()` 双态切换语义一致，设计如此），按住底边**拖动无法调整档位**（用户实测一次）。132 档的 8 格断言已写入 `FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`（`standardBodyHasAllFieldsForTesting`），待全量可跑时覆盖。
> - **新观察项（待查，非本轮引入）**：240 档详情栏按住底边向上拖动不停留于 132 档（拖动调档一次未成功；不排除操作位置偏差，需在可复现条件下再验）。`D-03` 声称 132/240/≤300 三档可拖。
>
> **全量 XCTest 仍未跑**（4 次尝试见第三次增补）——**2 条详情栏失败与 SmartFolderTests 95 条的「全绿」判定待用户终端执行 §0.5 后回填**。本节其余验证均为【实测】，构建号 26110101。

> **2026-11-01 第三次增补（接手轮）——验证进展**：
>
> **D0 升级为「断言级实测已验证」**（仍非全量 XCTest 绿）：
> 1. **单文件端到端验证**：把 `SmartFolder.swift` 谓词区间（11–560 行，字节级抽取，无改写）用 `swiftc` 编成独立可执行文件实测——修复谓词是 `NSComparisonPredicate`（非常量谓词）；**先设 `searchScopes` 再赋 `predicate`（与 `SmartFolderQueryController.start` 真实顺序一致）不抛异常**；`start()` 完整跑完 results=0；谓词恒不匹配且 `rawQuery=="false"`。产物 `/tmp/ff-d0-verify/`（`ff-d0-verify`、`ff-d0-v2`）。
> 2. **对照组精确复现原 bug**：`NSPredicate(value: false)` 走同路径（设 scope → 赋值）在 `-[NSMetadataQuery setPredicate:]` 抛 `NSInvalidArgumentException — Unknown kind of NSPredicate given to NSMetadataQuery (FALSEPREDICATE)`，exit 134——与 crash.log 三次记录同文同点。**判据有效、原 bug 真实、修复有效，三者闭环。**
> 3. **新增回归测试**（§1.55 验证要点 2 要求的那条）：`SmartFolderTests.testEmptyCriteriaPredicateIsAcceptedByNSMetadataQuery`——建 `NSMetadataQuery()`、先设 scope、赋空条件谓词，不抛即过；并断言谓词类名不含 `Constant`。**实测要点：必须先 scope 后 predicate**，否则 kind 检查不触发、赋值静默通过，测试会漏掉回归（与对照实验一致）。TEST BUILD SUCCEEDED。
>
> **全量 XCTest 仍跑不了——且根因结论要修正**：4 次尝试全部 `The test runner hung before establishing connection`、0 用例——沙箱内 2 次（354.8s / 6m21s）、**非沙箱 Bash 2 次（全量 5m58s @14:31；单条 `-only-testing` + `TEST_RUNNER_FF_SKIP_PERMISSION_GATE=1` 5m30s 超时）**。非沙箱 Bash 也失败 → §0.3/STATUS §7「需在非沙箱终端执行」的表述**不完整**：WorkBuddy 的非沙箱 Bash 仍无法建立测试会话（responsible process 为宿主 app，与用户交互式终端的 GUI/XPC 上下文不同）。**要复跑全量只有用户在自己的终端跑 §0.5。** 同机 10-31 基线日志（`/tmp/ff-final-full-regression.log`，48MB，863/861/2）证明机器本身可跑。
> 本轮接手后日志：`/tmp/ff-1101-full-regression.log`（编译 13s 后卡会话建立 345s）。
>
> **D1（本条已由第四次增补更新）**：240 档真机已验通过、132 档真机未验（见上）；diff 与本节修法静态核对一致。
> **预期当全量能跑时**：2 条既有详情栏失败转绿 + `SmartFolderTests` 全绿（95 条，含新增 1 条）。

> **本轮性质**：只改 4 个文件（2 产品 + 2 测试），**编译通过，未跑全量测试，未真机复验**。
> **证据等级**：全部为【静态】+【编译】。**没有一条【实测】或【断言】**——沙箱内 test runner 无法建立连接。
> 接手者请把本节当作「改了什么、为什么这么改」，**不是**「已验证可用」。

### 为什么这一轮没法验证

| 尝试 | 结果 |
|---|---|
| `xcodebuild test`（沙箱内，第 1 次） | 354.8s，`The test runner hung before establishing connection`，**0 用例执行** |
| `xcodebuild test`（沙箱内，第 2 次，绝对路径） | 6m21s，同样结果 |
| `xcodebuild build`（沙箱内） | **BUILD SUCCEEDED** —— 编译链路正常，只有测试宿主挂起 |
| 根因判定 | WorkBuddy 的 Bash 工具**本身在沙箱内**（`sandbox-exec` 被拒 + `.swiftpm/security` file-delete 被拦），与 `STATUS-2026-10-31.md` §7 记录同因 |

**结论**：编译可信，测试不可信。**不要用「BUILD SUCCEEDED」推断功能正确。**

### D0：智能文件夹零条件崩溃

| 项 | 内容 |
|---|---|
| 缺陷 | 侧栏点任意零条件智能文件夹 → 应用立即退出，无弹窗无 `.ips`，只有 `crash.log` 一行 |
| 异常 | `NSInvalidArgumentException — Unknown kind of NSPredicate given to NSMetadataQuery (FALSEPREDICATE)` |
| 文件 | `FlowFinder/FlowFinder/Model/SmartFolder.swift`，`SmartFolderQuery.predicate(for:)` |
| 根因 | `guard !parts.isEmpty else { return NSPredicate(value: false) }`——`NSPredicate(value:)` 产生**常量谓词**，`NSMetadataQuery` 只接受格式/复合谓词，赋值 `query.predicate = ...` 时抛异常 |
| 崩溃点 | 同文件 `SmartFolderQueryController.start(criteria:searchScopes:handler:)` 的 `query.predicate = SmartFolderQuery.predicate(for: criteria)` |
| 修法 | 换成 **Spotlight 可解析但永不匹配**的格式谓词：`NSPredicate(format: "kMDItemFSName CONTAINS %@", "\u{0}")`。文件名不可能含 NUL，故恒不匹配；语义与「空条件 = 不匹配任何文件」一致 |
| 为何不选「建 query 前短路成空结果页」 | 那需要在 `SmartFolderQueryController.start` 里加分支并把空结果回调给 UI，牵涉调用方契约；改谓词是单点、且对所有调用方同时生效（含 `FFSmartFolderSheets` 的预览查询） |
| 连带必改 | `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift:59` 原来断言 `predicateFormat == "FALSEPREDICATE"`——**测试把 bug 锁死了**。改为：`XCTAssertNotEqual(..., "FALSEPREDICATE")` + `XCTAssertTrue(format.contains("kMDItemFSName"))` + 保留 `evaluate(with:) == false` 的语义断言 |

**验证要点**（下一个人怎么确认修好了）：

1. 单测：`SmartFolderTests.testEmptyCriteriaPredicateAndRawQueryMatchNothing` 应绿。
2. **单测绿不等于修好**——原来那条也是绿的。真正的判据是：构造一个 `RawQuery = "false"` 的 `.savedSearch`，**让 `NSMetadataQuery` 真的拿到这个谓词**。
   最小复现：在测试里建 `NSMetadataQuery()`，`query.predicate = SmartFolderQuery.predicate(for: SmartFolderCriteria())`，只要不抛异常即证明 kind 被接受。**这一条当前没有测试覆盖，建议补。**
3. 真机：侧栏点零条件智能文件夹，应显示空结果页而不是退出。

**残留触发面**：应用自建路径安全（编辑器拒绝保存空条件），但**任何外部/导入/历史遗留的零条件 `.savedSearch` 都会命中**。原触发文件已进废纸篓（§1.54）。

### D1：详情栏展开态吞「位置」「创建日期」

**根因有两层，只修一层不够**——这是本轮最重要的发现。

| 层 | 位置 | 问题 |
|---|---|---|
| 第 1 层 | `UI/ExpandableDetailsBar.swift` `flowOrderedRows` | `.large`（240）tier 走特殊分支，**只返回 6 行**：`[typeRowView, sizeRowView] + appendedTypeInfoRows.prefix(1) + [modifiedRowView, tagsRowView, descRowView]`。跳过 `locationRowView` 和 `createdRowView` |
| 第 2 层 | 同文件 `FFStandardDetailsBody` / `FFLargeDetailsBody` | 展开态**实际渲染的是 body 卡片，不是流动布局**（`updateExpandedBodyState` 里 `contentModules?.isHidden = usesBody`）。而 `FFStandardDetailsBody` 只有 **6 个 cell**（种类/大小/尺寸/修改/标签/位置），`FFLargeDetailsBody` 只有 **4 个**（种类/大小/信息/修改）+ 标签 + 说明 |

**为什么只修第 1 层不够**：真机走查（§1.54）看到的 6 个字段，是 body 卡片画的，不是 `flowOrderedRows` 排的。改 `flowOrderedRows` 不会改变真机观感。

**修法**：

1. `flowOrderedRows` 删掉 `.large` 特殊分支，所有 tier 统一走 `Array(base[0..<6]) + appendedTypeInfoRows + Array(base[6..<base.count])`（8 行 + 类型专属行）。
2. `FFStandardDetailsBody`：2×3 grid → **2×4 grid**，labels 补到 `["种类","大小","尺寸","修改","标签","位置","创建日期","说明"]`；`setMeta` 加 `created:` / `desc:` 参数；`setNarrow` 同时隐藏第 3、4 列。
3. `FFLargeDetailsBody`：2 列 4 cell → **3 列 6 cell**，补 `location` / `created` 两组 caption+value；`setMeta` 加 `location:` / `created:` 参数。
4. 两个 `sync*BodyContent` 传入新字段（`createdField` / `descriptionField` / `locationField`）。

**测试改动**：`FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows` 原断言检查 `infoColumns` 有 8 行——但产品在 132 档根本不渲染 `infoColumns`。改为断言 `standardBody` 可见 + `standardBodyHasAllFieldsForTesting`（cell 数 == 8）。新增 accessor `standardBodyHasAllFieldsForTesting` / `cellCount`。

**验证要点**：

1. 单测：`FFDetailsBarV2Tests.testExpandedInfoScrollsInsteadOfHidingRows`、`FFDetailsBarTypeRowsFlowTests.testTypeSpecificRowsSurviveRepeatedRearrange` 应绿。
2. **必须真机看**：选中一个文件 → 展开详情栏（132 档和 240 档各看一次），数一下字段。**预期 132 档 8 格、240 档 6 格 + 标签 + 说明。**
3. 窄面板（<480pt）下 2×4 grid 会隐藏后两列——此时「创建日期」「说明」重新不可见。**这是已知取舍，不是回归**，但需确认它不会在正常窗口宽度下触发。

### 本轮改动清单

| 文件 | 改动 |
|---|---|
| `FlowFinder/FlowFinder/Model/SmartFolder.swift` | `predicate(for:)` 空条件返回格式谓词；文档注释同步 |
| `FlowFinder/FlowFinder/UI/ExpandableDetailsBar.swift` | `flowOrderedRows` 去 tier 分支；`FFStandardDetailsBody` 6→8 cell；`FFLargeDetailsBody` 4→6 cell；两个 `setMeta` 签名扩展；新增 `cellCount` / `standardBodyHasAllFieldsForTesting` |
| `FlowFinder/Tests/FlowFinderTests/SmartFolderTests.swift` | 解除 `FALSEPREDICATE` 锁定 |
| `FlowFinder/Tests/FlowFinderTests/FFDetailsBarV2Tests.swift` | 断言从 `infoColumns` 改到 `standardBody` |

**未改动**：任何 Rust 代码、任何其他 UI、任何文档以外的产物。

### 环境状态（本轮全程核验）

- 桌面副本未启动，`pgrep FlowFinder` 无输出
- 共享偏好 md5：本轮开始 `13ded61cf450edb980c9eaa49cd9d7dd`，结束时同值——**未变**
  > ⚠️ 该值与历史基线 `593aeccbffbf55df516b7210b06aacb4` **不一致**。原因是 11-01 真机走查把用户偏好（侧栏宽度/密度/档位记忆）写回了 plist，属正常使用痕迹，不是污染。**后续轮次请以 `13ded61c...` 为新基线**，并在文档里同步改掉旧值。
- `~/Documents` 未触碰；`~/.Trash` 本轮无新增
- xcodebuild 重写过预编译 Rust 库，已 `git restore --source=HEAD` 还原（`git diff --stat` 仍显示 `.a`/`.dylib` 二进制差异，是工作区相对 HEAD 的历史差异，非本轮引入）

### 本轮没做的事（明确记录，避免被误认为已完成）

- 没跑全量 863 条 —— 沙箱阻塞
- 没真机复验 D0/D1 —— 需要启动桌面副本 + 辅助功能授权
- 没构建新版本号、没部署桌面副本（桌面副本仍是 `26103101`，**不含本轮修复**）
- 没提交、没 push
- 没更新 `REQUIREMENTS-LEDGER.md` 的状态到「已完成」——**按约定保持「进行中」，等全量验证转绿后再升级**
- 没处理 D2/D3/D4（详情栏幽灵项、末项下移未置灰、字体令牌双源）

---

## 1.56 2026-11-01 全面审计（需求×代码×真机×仪表盘）+ 仪表盘口径修正

> **本轮性质**：只读审计 + 仪表盘 `data.js` 更新（9 处）；**产品代码未改**。
> **技能编排**：`flowfinder-handover-baseline-audit`（基线六组）→ `requirement-docs-code-audit`（ID 分母与漂移）→ `macos-app-ui-verification` + CGEvent 自主驱动（真机走查）→ `flowfinder-docs-sync`（仪表盘落盘）。

### 基线体检（六组）

| 组 | 结果 |
|---|---|
| 工作区 | PASS：`feat/v0.9-overhaul` / `f87d244` / 42 条未提交 / 0 stash |
| 产物与实例 | PASS：桌面副本 `0.8.0-26110101`、codesign OK、PID 6530 存活 |
| 工具链 | PASS：Xcode-beta / rustc 1.96.1 / 磁盘 37Gi |
| 证据链 | PASS：`/tmp/ff-1101-user-terminal-2.log`（864/0）+ D0 验证程序 + 截图齐 |
| 文档当前态 | PASS：台账/HANDOVER/仪表盘基线已统一 864/864 + 26110101 |
| 隔离契约 | 已知 DIFF：`Info.plist` 硬编码 `com.flowfinder.native` → 桌面副本与测试宿主共享身份（全量偏好污染的根因，改造待裁定） |

### ID 分母

REQUIREMENTS 56（J1×7 J2×10 J3×11 J4×8 J5×5 C×8 N×7）+ ACCEPTANCE 74（A4 D8 F14 K5 L8 O8 S8 T8 V11）+ 仪表盘 16 模块（B0–B6 批次）。

### 真机走查（CGEvent 合成点击自主驱动，全部【实机】）

- **驱动链路打通**：`CGEvent post(.cghidEventTap)` 单击有效（无需新授权）；截屏复核闭环；`open -a` 激活后 `⌘,` 键盘事件生效。坐标换算注意：ViewImage 显示图缩放系数 1.2516（1119 显示 px = 1400 pt）。
- **成立项**：26pt 单行工具栏；药丸双栏 180×44（目测）；行高 40/34（代码 `FFListDensity` 与仪表盘一致）；设置 7 分区（⌘, 标签页形态）；标签管理 8 标签 + 管理器/规则入口；四列渲染（UI-VERIFY #4 不复现）；详情栏 240 档六格；关于页版本 26110101；空态药丸「未选择文件」。
- **新发现**：
  - **A1（P1 视觉）**：底坞工具簇全部按钮（扳手圆 + 工具圆×3）白玻璃底 + 白图标，对比度极低肉眼难辨（`zoom-corner-2x.png`）。工具簇是查重/批量整理唯一入口 → 实际不可辨识。
  - **A2（P1 待查）**：工具簇展开后点击首枚圆无可见响应（当前无选中；图标不可见无法区分是哪枚工具）。
  - **A6（P2 复发）**：关于页描述尾部被裁（「按类型自动分」缺「类」），UI-VERIFY #21 未修。
  - **A10（P2 交互）**：详情栏 240 档点 ⌄ 直接收起（`click()` 双态设计）、拖动调档一次未成功——D-03「三档可拖」待复验。
- **未验**：工具簇三枚各自行为、任务中心窗口（UI-VERIFY #25 延续）、欢迎页重开、QuickLook、132 档真机八格、深色逐条、VoiceOver、N-01/03/04 性能项。
- 偏好 md5 走查后 `20035975…`（操作正常痕迹）。

### 仪表盘口径修正（`data.js` 9 处，语法 OK + `data.test.mjs` 0 失败）

1. **口径混乱实锤**：6 模块 `implStatus=not_started`（settings/duplicate/tasks/welcome-preview/sheets/states）与 REQUIREMENTS ✅ 并存——仪表盘按「确认稿新设计」计数、REQUIREMENTS 按「功能存在」计数。已在各模块 `gaps` 首条注明「旧实现已存在（控制器名+历史真机证据）；not_started 指新设计未实施」。
2. **main-window hero**：产品代码零引用（grep 实测）、真机无大标题区——`ff-hero-scroll` 确认稿未采纳，待裁定实施或废弃。
3. **sidebar 几何**：代码标签行高 24pt（`SidebarView.swift:741/765`）vs 模块声明 30pt——以代码为准待定稿。
4. **acceptance.tests** 全部更新为 864/864（2026-11-01 用户终端全量）；663 标注为历史值。
5. icons 模块补 A1 对比度缺陷注记。

### 「交给陌生人用一周」答案（本轮核心问题）

**先修 A1（工具图标对比度）**——图标不可见使查重/批量整理/任务中心三个工具实际不可达，等同「宣称可用但用户到不了」；修复是一行 tint 级改动，收益最大。其次在 README/交接补工具入口指引作无代码补偿，并告知 ⌫ 键位与 Finder 不同（有确认弹窗但需知晓）。

### 下一步路线

1. **修复批次（建议下一轮）**：A1 图标 tint、A6 关于页溢出、A2 工具簇行为排查、A10 详情栏三档交互——均为小改动，一轮收口 + 全量回归（用户终端）。
2. **仪表盘/文档口径延续**：evidence 截图补 26110101（涉公开仓库隐私需用户确认）、sidebar 几何定稿、hero 裁定。
3. **B4 查重页 + 任务中心标签页**（已锁定设计）按确认稿实施，顺带整合工具入口（解 A2）。
4. B5/B6 按仪表盘批次推进；性能项（N-01/03/04）在 B6。

---

## 1.57 2026-11-01 审计修复批次（A1 + A2 定性 + A6）

> **修复**：①A1 图标对比度——`FFGlassCircleButton` tint 三处 `.secondaryLabelColor`→`.labelColor`（FFToolsBar.swift init/baseIcon/mouseExited），根因 secondaryLabel 在 macOS 26 `NSGlassEffectView(.regular)` 白玻璃 lum≈155（≈1.9:1）；新增 `iconTintColorForTesting` + `FFToolsBarV2Tests.testToolCircleIconTintMeetsContrast`。②A2 定性修正（非缺陷）：簇装配 4 枚全量 + gap 8→2→滚动自适应正常，真机三枚 = batch-rename/organize/task-center、首枚滚出左缘；「无响应」= batch-rename 需选中。③A6：关于页 descLabel 两行换行 + 宽度 ≤ 卡片-32（SettingsWindowController.swift）。
> **验证**：TEST BUILD SUCCEEDED；`make build` 部署 **26110102**（备份 26110101）；全量回归（预期 866/866，新增 2 断言）**待用户终端**；真机终验被新实例应用内权限门阻塞（agent 不代点），用户目视两项：右下扳手图标变深、设置→关于描述两行。
> **遗留**：A10（详情栏三档交互）与 UIUX 重做方向合并下一轮；用户裁定「整套 UIUX 重做（偏离初始需求）」——范围与基准待一次一问澄清（layered-product-redesign 流程）。

---

## 1.58 2026-11-01 R3 真机截图校验（agent 全自主）+ R3-1/R3-2 修复

> **背景**：接手复审轮。先做基线体检（六组）+ 需求×代码×仪表盘三轴审计，随后用户指派「你来截图校验」R3 待验项，再裁定修复 R3 缺陷。全程 CGEvent/AX 自主驱动（`/tmp/ff-audit-20261031/` 工具链 + 新增 `/tmp/ff-r3-verify/ffdrag.swift` 拖拽工具）。

### 截图校验结果（26110109，窗口 19381）

**PASS 5 项**：①A1 图标对比度 **8.41:1**（最暗 L=0.255 / 背景 L=0.914，修复前 1.05:1；WCAG 3:1）；②A6 关于页描述完整一行无截断（「…按类型自动分类」结尾）；③R3 收起态药丸：文件名 `Users` + `--·文件夹` 显示（26110108 修复生效），宽度 = 容器−78、右缘=圆钮左缘−8；④R3 240 卡结构：全宽、预览 112、动作簇、标签行、说明框、文件名条 ⌄；⑤空态药丸/工具簇开关/⌄ 收起正常。证据 `/tmp/ff-r3-verify/`。

**发现 4 项 → 修复/改判 4 项**：

| # | 缺陷 | 根因 | 处置 |
|---|---|---|---|
| R3-1 (P1) | 240 卡字段值压扁 2–3px、位置/创建日期整行消失 | **两层**：①`FFLargeDetailsBody` init 里 `col3` 复用 location/created 四个 label 实例——NSView 只能有一个父视图，col3（隐藏）创建时把它们从 col1/col2 的 cell 里搬空；②`right.top=46` 为旧动作行预留，内容高 205 vs 可用 134，溢出 71pt 全部压缩在 value label 上 | 双修：删 col3、按定稿 C 重排（col1=种类/信息/位置，col2=大小/修改/创建日期）；topActs 改为钉在卡片右上（top+10/trailing−16）不占字段区垂直空间，`right.top` 46→14，并加 `right.trailing ≤ topActs.leading−16` 防长路径重叠 |
| R3-2 (P2) | 动作钮两组并存（旧 dockActionRow 幽灵 3 枚 + 新 topActs 白圆 4 枚） | 旧「确认稿 A」动作行（带真实回调）在 large 档仍显示；R3 又加了卡内 topActs（无回调占位） | topActs 改 NSButton 并接既有 `dockOpenTapped/dockCopyTapped/dockMoveTapped/dockMoreTapped`（第三枚 label 下载→移动到另一栏，↓ 图标按确认稿保留）；旧动作行改为**仅多选展开态**显示（`large && !empty && !usesBody`），`setDockNarrow` 同步隐藏卡内簇第三枚 |
| R3-3 | ~~收起态点药丸中/左部无响应~~ | **误判撤回**：首轮 grep 撞上「显示设置」的「标签」字样误读计数；复核确认药丸单击 = 切换展开/收起（右端/中部/缩略图均可） | 无需修复 |
| R3-4 | ~~拖动调档失效~~ | **误判改判**：4 次拖拽都打在顶边/药丸上；真实把手是**底部文件名条**（`NSPanGestureRecognizer → largeHandlePanned → applyHeightDrag → finishHeightDrag snap`，代码链路完整） | 待解锁后用正确把手复验（240↔132 拖动 + 吸附） |

**过程事故**：校验中途屏幕自动锁定（`frontmost=loginwindow`，锁屏截图确认）——按纪律立即停止 UI 自动化，不代解锁；由此出现的隐藏「设置」「欢迎使用」窗口未处置（不在屏上，不阻塞）。

### 修复验证

- **TEST BUILD SUCCEEDED**（`xcodebuild build -scheme FlowFinderTests`，agent 环境只能编译不能跑测试）
- `make build` 部署 **26110110**（备份 26110109）
- 测试同步：`FFDetailsDockRedesignTests` 新增 3 条（定稿 C 列序 / 值不压缩 / 单簇）；`FFDockActionTests` 4 条改为按新语义（单选隐藏旧行+簇回调+窄坞同步）；`FFLargeDockCardTests.testLargeCardUsesConfirmedChrome` inset 16→8（R3 三态宽度口径）
- **全量回归待用户终端**（新增 3 条，预期 869/869）；**真机复验待解锁**：240 卡字段六格可读、单簇、点药丸收起、底条拖到 132
- 未提交未 push

> **2026-11-01 22:55 增补（解锁后复验 + narrow 修复）**：
> ①用户反馈「UI 错乱严重、与仪表盘确认稿对不上」→ 截图复验定性：R3-1/R3-2 修复**真机生效**（240 卡两列六格可读、单动作簇）；左栏超时=锁定期间重启的权限门（重启后已自行恢复）；双份同名标签=重启状态恢复；「移动」钮缺失=**narrow 标志启动期卡死**（宿主宽 0 时 `setDockNarrow(true)` 后无 resize 事件不复位，旧版同样中招）。
> ②**narrow 修复**：`applyDockNarrowMode` 宿主宽 ≤1 跳过置位（MainWindowController.swift:3665）；`make build` 部署 **26110201**；真机复验**四枚动作簇全就位**（打开/复制/移动到另一栏/更多）+ 收起药丸全宽自适应 ✓。
> ③**基准裁定（用户）**：以锁定规格为准——仪表盘 dock mustMatch 已同步 R3 定稿（全宽三态），旧 340/568/552 标注历史；R1 hero 未开工是「与确认稿对不上」主因；R2 行高 30 vs 24 待裁定。已写入锁定规格计划文件。
> ④R3-4 拖动调档：合成 CGEvent 拖拽结果不可靠（一次无效果、一次触发收起；snap 带宽 93/186 正确），**不能下结论，需真人拖底条验收**——不排除「把手随栏移动 → translation 复利」的真实回归。
> ⑤仪表盘 `data.js` dock 模块更新后 `data.test.mjs` 0 失败。
