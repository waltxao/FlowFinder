# FlowFinder V1 重设计 · 实施路线图

> **For agentic workers:** 本文件是 B0–B6 的项目级路线图；B0 有独立的逐任务 TDD 计划 `2026-10-27-flowfinder-v1-b0-reliability.md`。执行时必须同时阅读本文件、B0 计划与规格。
>
> **Spec:** `docs/SPEC-2026-10-26-V1-REDESIGN.md`（337 行，全部决策已锁定）
> **Audit:** `docs/AUDIT-2026-10-26-FULL.md`

**Goal:** 在不丢失现有数据与测试的前提下，把 FlowFinder 0.8.0 重做为 C 视觉语言 + 全导航层 Liquid Glass + 原生 AppKit MVC 架构的 V1。

**Architecture:** Strangler——新建 `Core/Model`、`Core/Service`、`Core/Coordinator`，旧 `MainWindowController` 逐批清空；视图 AppKit MVC + Coordinator，Model 用 @Observable，表格用 NSDiffableDataSourceSnapshot；Rust core 只保留哈希与 SMB。

**Tech Stack:** macOS AppKit、Swift Concurrency、Observation、NSGlassEffectView、NSTableView + diffable snapshot、libarchive（BSD）、rust-core（哈希/SMB）、XCTest。

---

## 全局约束（每个任务默认适用）

- **最低系统：macOS 26.0**。Liquid Glass（`NSGlassEffectView` / `glassEffect`）要求 26+；当前 `Makefile` 的 `MACOSX_DEPLOYMENT_TARGET := 12.0` 必须在 B1 改为 `26.0`。
  - **B1 前置门禁：** 若用户不接受放弃 macOS 12–15，则玻璃降级为 `NSVisualEffectView`，并回改规格 §2.1；不得静默降级。
- 构建：迭代用 `xcodebuild -project FlowFinder/FlowFinder.xcodeproj -target FlowFinder ... build`（不触发桌面副本）；批次验收才用 `make build`（会自动覆盖 `~/Desktop/FlowFinder.app` 并重启，需重新授权 TCC）。
- 测试：`make swift-test`；测试 home 为 `/tmp/flowfinder-test-home`，禁止扫真实桌面/文档。
- 仓库在外置卷时 `xcodebuild` 可能挂死（Makefile 注释已记录）；默认产物目录在 `~/Library/Caches/FlowFinderBuild`，不要改回仓库内。
- TDD：每个任务先写失败测试，再实现，再跑通；每个任务一个 commit。
- 不跳过 hooks、不 `--no-verify`、不自行 commit/push，除非用户明确要求。
- 每批结束同一轮更新 `docs/REQUIREMENTS-LEDGER.md` 与 `docs/HANDOVER.md`。
- 规格冲突时：**先停、说明冲突、再改规格**；不得静默偏离。

---

## 批次总览

| 批次 | 范围 | 依赖 | 验收（可测） | 回滚点 | 测试 |
|---|---|---|---|---|---|
| **B0 可靠性** | 目录枚举（Swift + 有界执行器 + 取消）、撤销复制误删、窗口越屏、双栏→单栏合并、activePane 复核 | 无 | 误报超时 0；撤销不误删；双→单不丢标签；窗口不出屏；全量测试绿 | 分支 `feat/v1-b0`，tag `v1-b0-green` | 服务层单测 + PaneState 集成 + 真机 |
| **B1 壳与标签系统** | 最低系统 26、令牌收口、玻璃导航层壳、异构标签（文件/工具）、工具落栏规则、Coordinator 骨架 | B0 | 工具优先同栏；单栏自动分栏；工具标签隐藏坞；玻璃对比度通过 | `feat/v1-b1`，tag `v1-b1-green` | 标签策略单测 + 真机截图 |
| **B2 主窗口** | 侧栏、大标题、列表/网格、底坞三档、等高常量、列自适应、密度三档、焦点描边 | B1 | 单/双栏常量逐项；列 ≥520→3 / <520→2；密度三档；坞动作移入 | `feat/v1-b2`，tag `v1-b2-green` | 布局单测 + AX + 真机截图 |
| **B3 标签与 Finder** | TagService（xattr + 缓存 + FSEvents）、标签管理标签页、规则面板、智能文件夹 | B2 | xattr 读写正确；外部改名同步；SMB 降级；规则可撤销 | `feat/v1-b3`，tag `v1-b3-green` | xattr 集成 + 规则单测 + 真机 |
| **B4 查重与任务** | 查重标签页、保留规则、废纸篓、任务中心 | B2 | 分组/保留/删除正确；三态文案；任务可取消/撤销 | `feat/v1-b4`，tag `v1-b4-green` | 扫描服务单测 + 真机 |
| **B5 页面与 Sheets** | 设置/欢迎/预览、批量/冲突/连接/删除/标签/前往/压缩 sheets、六种状态 | B2–B4 | 无「好」；无英文直出；六种状态齐全；Smart Folder 可存 | `feat/v1-b5`，tag `v1-b5-green` | UI 测试 + 真机截图 |
| **B6 可访问性与性能** | AX label、键盘全流程、10k 文件压测、60fps、深色/减少动态 | B0–B5 | AX/键盘 J1–J5；10k 首屏 <300ms；滚动 60fps | `feat/v1-b6`，tag `v1-b6-green` | 性能测试 + AX + 真机 |

**回滚方式：** 每批一个分支；验收通过后打 `v1-bN-green` 并保留上一批 DMG。回滚 = 重新部署上一批 DMG 或 revert 该批合并；不得用 `git reset --hard` 覆盖未提交工作。

---

## 分批细节

### B0 可靠性（详细计划另见）
- 用 Swift `FileManager.contentsOfDirectory` + 预取键替换 `CoreBridge.listDirectory` 的 FFI 热路径；专用 `OperationQueue`（maxConcurrent=4）+ 取消 + 无 10s 杀线程。
- 撤销复制：记录目标身份（file ID + size + mtime），撤销前校验；改为移到废纸篓，禁止无条件 `deleteFile`。
- 窗口 clamp：模式切换/恢复后用 `NSScreen.visibleFrame` 夹回屏内。
- 双栏→单栏：右栏标签并入左栏，MRU 排序，最近使用为当前；自动默认标签关闭。
- 复核 activePane：已收敛到 `WindowFocusModel`；清除残余 firstResponder 回退。

### B1 壳与标签系统
- 部署目标 26；删除 `FFVisualTokens.Fixed`；统一 SF Symbols。
- 玻璃壳：侧栏/顶栏/标签条/底坞一个 `GlassEffectContainer`。
- 异构标签：文件/设置/标签/查重/任务/预览/欢迎；工具优先同栏、否则非焦点栏、单栏自动分栏；工具标签隐藏坞与文件工具栏。
- Coordinator：App/Window/Feature 三层。

### B2 主窗口
- 侧栏 220、行 30、语义图标、设备推出、标签行可达。
- 大标题 22 → 滚动 32 路径头；列表行高随密度；列自适应 + 列头配置 + 锁定。
- 底坞：单 300/54/552、双 180/44/402；折叠圆钮 54/44；展开动作 36/30；240 预览 110/90；展开只保留一个大预览。
- 焦点栏描边 1.5pt；双栏坞跟焦点。

### B3 标签与 Finder
- xattr `_kMDItemUserTags` 读写；颜色索引 1–7 + 0；可见行优先缓存；FSEvents 失效。
- 标签管理标签页；规则面板默认自动运行 + 变更清单 + 整批撤销；智能文件夹 `.savedSearch`。
- SMB/外置卷降级提示。

### B4 查重与任务
- 查重标签页：宽栏分组 + 对比，窄栏钻取；默认废纸篓；保留最新/最旧/最短路径；三态。
- 任务中心：进度/取消/撤销/结果；查重、算大小、标签规则、复制、解压都入任务中心。

### B5 页面与 Sheets
- 设置标签页（窄钻取/宽双列）；欢迎标签（占单栏不分栏）；文件预览标签。
- Sheets：批量重命名（规则 + 预览 + 冲突）、冲突（替换/保留两者/跳过 + 应用到所有）、连接服务器、删除确认、标签选择、前往、压缩选项。
- 六种状态页；错误统一 FFErrorText；无「好」。

### B6 可访问性与性能
- 所有图标按钮 AX label/help；网格逐项可读；标签不只靠颜色；焦点环。
- 10k 文件首屏 <300ms；滚动 60fps；主线程零同步 IO/xattr/LaunchServices。
- 深色/浅色、减少动态、外置卷、SMB 各跑一遍。

---

## 风险

| 风险 | 处理 |
|---|---|
| 最低系统抬到 26 会丢失旧系统用户 | B1 前置门禁，用户确认；否则玻璃降级并改规格 |
| 玻璃/Observation API 在 26.0 与 26.x 行为差异 | 每批真机截图 + 对比度测量；必要时 availability 分支 |
| 外置卷 xcodebuild 挂死 | 使用 Makefile 默认缓存目录；不要在仓库内构建 |
| 桌面副本 TCC 每次重建失效 | 批次验收后由用户重新授权，不代授权 |
| 测试宿主扫描真实目录 | 固定 `TEST_HOME=/tmp/flowfinder-test-home` |
| 过渡期双栈代码漂移 | 适配层只允许在 `Core/LegacyAdapter`；每批结束删除对应旧路径 |
