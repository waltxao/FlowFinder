# FlowFinder V1 · B1 壳与标签系统 · 实施计划

> 日期：2026-10-28 · 分支：`feat/v1-b1`（基线 `feat/v0.9-overhaul` @ `f2872ed`，B0 已合入）
> 规格：`docs/SPEC-2026-10-26-V1-REDESIGN.md` §2.1/§2.2/§3/§15.4/§15.5/§14
> 路线图：`docs/superpowers/plans/2026-10-27-flowfinder-v1-roadmap.md` §B1
> 前置门禁：**macOS 26.0 已由用户确认（2026-10-28）**；工具页范围 = 框架 + 设置样板；图标只换导航层。均为用户本轮裁定。

## 0. 规格勘误（显式记录，不静默偏离）

1. 规格 §2.2 写「删除 `FFVisualTokens.Fixed`」，但当前代码不存在该类型（`git log -S "FFVisualTokens.Fixed"` 0 命中）。B1 不执行该条；`FFDesign`（玻璃/颜色）与 `FFVisualTokens`（几何/字号）双源**不合并**，单一令牌源留到 B2 主窗口重做时处理。
2. 规格 §15.5 写「统一 SF Symbols，禁止 Lucide/Phosphor/SF 混排」。本轮用户裁定：B1 只换**导航层 chrome**（侧栏/顶栏/标签条/底坞/工具入口）；文件类型图标保留 Phosphor，随 B2/B5 页面重做再统一。L3 锁定的 58 个 SF 名称仍为导航层唯一来源。
3. 规格 §15.4 列出的六类工具标签中，B1 只交付「设置」端到端样板；标签管理/查重/任务/预览/欢迎的页面内容在 B5 重做后接入，避免搬两次。B1 的标签模型与落栏策略必须覆盖全部六类，保证 B5 只补内容、不改壳。

## 1. 全局约束

- 部署目标：macOS 26.0（Makefile + pbxproj 全部 configuration）。
- 迭代构建：`xcodebuild -project FlowFinder/FlowFinder.xcodeproj -target FlowFinder SYMROOT=~/Library/Caches/FlowFinderBuild/Products OBJROOT=~/Library/Caches/FlowFinderBuild/Intermediates ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO -configuration Debug build`；**不跑 `make build`**（除 B1 验收轮，需用户重新授权 TCC）。
- 测试：`xcodebuild test -project FlowFinder/FlowFinder.xcodeproj -scheme FlowFinderTests -destination 'platform=macOS' -derivedDataPath /tmp/flowfinder-xctest-derived-inrepo CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO`；单任务先跑聚焦类，批次末跑全量。
- TDD：每个任务先写失败测试（RED），再实现（GREEN），再跑相邻回归；每任务一个本地 commit，不 push。
- 工具标签的所有状态变更走纯策略/纯函数，UI 只做装配；禁止在视图里散落落栏判断。
- 每批结束同轮更新 `docs/REQUIREMENTS-LEDGER.md` 与 `docs/HANDOVER.md`。

## 2. 任务

### T1 部署目标 26（门禁落地）

**文件**：`Makefile:12`；`FlowFinder/FlowFinder.xcodeproj/project.pbxproj`（6 处 `MACOSX_DEPLOYMENT_TARGET = 12.0`）；新增 `FlowFinder/Tests/FlowFinderTests/FFDeploymentTargetTests.swift`。

**步骤**
1. RED：新增测试：
   - `testMinimumSystemVersionIsAtLeast26`：读 `Bundle.main.object(forInfoDictionaryKey: "LSMinimumSystemVersion")`，解析为 `OperatingSystemVersion`，断言 `major >= 26`。
   - `testGlassContainerIsAvailable`：`if #available(macOS 26.0, *) { XCTAssertNotNil(NSGlassEffectContainerView()) }`。
   在 12.0 目标下运行 → 第一条失败（或 Info.plist 为 12.0）。
2. 把 Makefile 与 pbxproj 全部改为 `26.0`；不改 `CURRENT_PROJECT_VERSION`。
3. 构建 app + 跑测试；修复因目标提升暴露的 availability 警告（保留 `#available(macOS 26.0, *)` 保护不强制删除）。
4. 跑全量套件（基线 592）。
5. Commit：`build(b1): raise deployment target to macOS 26`.

**验收**：`otool -l`/Info.plist 的 `LSMinimumSystemVersion` 为 26.0；全量 592 绿；`NSGlassEffectContainerView` 可在 target 内直接使用。

### T2 导航层图标换 SF Symbols

**文件**：新增 `FlowFinder/FlowFinder/UI/FFNavigationSymbols.swift`；改 `SidebarView.swift`、`PaneTabs.swift`（`FFGlobalTopBar`/标签条按钮）、`FFToolsBar.swift`、`PaneToolbar.swift`（导航按钮）、`ExpandableDetailsBar.swift` 的**导航 chrome** 图标调用点；新增 `FFNavigationSymbolsTests.swift`。

**步骤**
1. 先盘点导航层实际图标语义（返回/前进/上级/刷新/侧栏/主题/单双栏/列表/网格/搜索/范围/排序/分组/更多/工具/设置/标签/查重/任务/预览/欢迎/关闭/添加/chevron）。
2. 新增 `FFNavigationSymbols`：每个语义一个 SF 名称（L3 锁定表：如 `chevron.left`、`chevron.right`、`arrow.up`、`arrow.clockwise`、`sidebar.left`、`sun.max`/`moon`、`rectangle.split.2x1`、`list.bullet`、`square.grid.2x2`、`magnifyingglass`、`line.3.horizontal.decrease`、`arrow.up.arrow.down`、`rectangle.3.group`、`ellipsis`、`wrench.and.screwdriver`、`gearshape`、`tag`、`doc.text.magnifyingglass`、`list.checks`、`eye`、`hand.wave`、`xmark`、`plus`），并提供 `image(_:size:)` 统一生成 template NSImage。
3. 测试：每个名称 `NSImage(systemSymbolName:accessibilityDescription:)` 非 nil；同语义不重复；尺寸渲染不崩。RED：先断言一个尚未映射的语义失败。
4. 替换导航 chrome 的 `FFIcon.template(...)` 调用；**不动**文件类型/文件夹/标签颜色图标（Phosphor）。
5. 构建 + 聚焦 UI 测试 + 真机截图（侧栏/顶栏/标签条/底坞）。
6. Commit：`feat(b1): use SF Symbols for navigation chrome`.

**验收**：导航层无 Lucide 调用（grep 限定文件）；截图与 L3 联系表一致；文件类型图标未变。

### T3 标签内容模型 + 落栏策略（纯逻辑）

**文件**：新增 `FlowFinder/FlowFinder/Model/FFTabContent.swift`、`FlowFinder/FlowFinder/Model/FFToolTabPlacementPolicy.swift`；改 `FlowFinder/FlowFinder/UI/PaneTabs.swift`（`PaneTabSession` 增加 `content` 与派生标题/图标）；新增 `FFToolTabPlacementPolicyTests.swift`。

**模型**
```swift
enum FFToolTabID: String, CaseIterable, Hashable {
    case settings, tagManager, duplicateScan, taskCenter, preview, welcome
}
enum FFTabContent: Equatable { case files; case tool(FFToolTabID) }
```
- `PaneTabSession.content: FFTabContent = .files`；`title` 对工具返回本地化名称（设置/标签管理/重复文件扫描/任务中心/预览/欢迎）；`isFileTab`/`toolID` 派生。
- 现有所有创建点默认 `.files`，行为不变。

**策略**
```swift
enum FFToolTabPlacement: Equatable {
    case existing(PaneSide)          // 该工具已有标签：直接聚焦
    case otherPane(PaneSide)         // 双栏、两侧都无该工具：非焦点栏新建
    case splitFromSingle(PaneSide)   // 单栏：切成双栏，在另一侧新建
}
enum FFToolTabPlacementPolicy {
    static func placement(tool: FFToolTabID,
                          activePane: PaneSide,
                          tabs: [PaneSide: [FFTabContent]],
                          isSinglePane: Bool) -> FFToolTabPlacement
}
```
规则优先级：当前活动栏已有该工具 → `.existing(active)`；另一栏已有 → `.existing(other)`；双栏无 → `.otherPane(other)`；单栏 → `.splitFromSingle(active)`（新栏在另一侧）；`welcome` 例外：永不 split，单栏直接当前栏（返回 `.existing(active)` 语义由上层处理，策略提供 `welcomePlacement` 或在函数内特判）。

**测试**（每条都要能因规则回退而失败）：活动栏已有、仅另一栏已有、双栏两侧均无、单栏、welcome 单栏不 split、welcome 已有标签。

**验收**：纯函数测试全绿；不改变任何现有 UI 行为。

### T4a 面板内容宿主（文件视图 ↔ 工具视图）

**文件**：新增 `FlowFinder/FlowFinder/UI/FFPaneContentHostView.swift`；改 `MainWindowController.swift`（每侧加内容宿主）、`MainWindowController+Tabs.swift`（`loadActiveTab` 按 `store.active.content` 切换）。

**步骤**
1. 每侧操作区现有文件 UI（工具栏 + 列表/网格 + 详情坞）放进 `FFPaneContentHostView.fileContainer`；新增 `toolContainer`（空）。
2. `loadActiveTab`：`.files` 显示 fileContainer、隐藏 toolContainer；`.tool` 反之并调用 `activateToolPage`。
3. `PaneTabSession` 的工具页实例由 `FFToolTabPageRegistry` 按 `FFToolTabID` 惰性创建/缓存；关闭标签时 `deactivate` 但不销毁（设置单例）。
4. 测试：纯逻辑 + 集成（构造 controller，替换 store 为工具标签，断言 fileContainer 隐藏、toolContainer 显示；切回文件标签恢复；关闭工具标签回退到文件标签）。
5. Commit：`feat(b1): add per-pane content host for file and tool tabs`.

**风险**：文件 UI 目前直接用 `paneSplitView` 装配；宿主只包一层不改变内部约束。禁止在宿主里重排文件视图。

### T4b 设置工具标签端到端

**文件**：新增 `FlowFinder/FlowFinder/UI/FFSettingsToolPage.swift`、`FlowFinder/FlowFinder/UI/MainWindowController+ToolTabs.swift`；改 `MainWindowController+MenuActions.swift`（⌘, 与设置入口）、`PaneTabs.swift`（标题）。

**适配器**
- `FFSettingsToolPage`：取 `SettingsWindowController.shared` 的 `window.contentView`，把设置窗口的 contentView 换成空 `NSView`，把原视图装进工具页容器；`activate` 确保布局，`deactivate` 不销毁；设置内的 `runModal` 为 app-modal，不依赖父窗口（已核实无 `beginSheet`）。
- `openToolTab(_ id:)`：调用 T3 策略；`.existing` → 选中该标签；`.otherPane` → 目标 store 新建 `.tool(id)` 标签；`.splitFromSingle` → `isSinglePaneMode = false`、`applyPaneMode()`、目标 store 新建；最后 `loadActiveTab`。
- 设置入口改为 `openToolTab(.settings)`；保留 `SettingsWindowController` 供关于/标签管理分区复用（B5 再拆）。

**测试**（MainWindowController 集成）：
- 双栏、活动左、无工具 → 设置出现在右栏、右栏显示工具页、底坞与文件工具栏隐藏（T5 前先断言宿主可见性）。
- 再次打开设置 → 标签数不增、聚焦已有。
- 单栏打开设置 → 自动变双栏，设置在另一侧。
- 切回文件标签 → 文件 UI 与底坞恢复。
- 真机截图：双栏设置标签、单栏自动分栏。

**验收**：设置完整可用（改主题/尺寸/开关仍生效）；关闭标签不崩溃；无重复窗口。

### T5 玻璃导航壳 + 工具标签 chrome

**文件**：新增 `FlowFinder/FlowFinder/UI/FFGlassShell.swift`、`FFChromeVisibility.swift`；改 `MainWindowController.swift`（窗口背景/壳装配）、`SidebarView.swift`、`PaneTabs.swift`、`ExpandableDetailsBar.swift`/`FFToolsBar.swift`。

**步骤**
1. `FFGlassShell` 持有 `NSGlassEffectContainerView`（macOS 26），`contentView` 内放侧栏/顶栏标签条/底坞的 `NSGlassEffectView` 子层；`spacing` 用一个统一常量；避免重复玻璃背景（窗口全屏玻璃保留一层，导航层玻璃进容器）。
2. `FFChromeVisibility` 纯函数：输入 `(content: FFTabContent, isSinglePane)`，输出 `{sidebar, topBar, tabStrip, dock, fileToolbar, detailsBar}` 可见性；工具标签 = 保留侧栏/顶栏/标签条，隐藏坞 + 文件工具栏 + 详情栏；欢迎标签按工具处理（B5 内容）。
3. 测试：`FFChromeVisibilityTests` 穷举 `.files/.tool` × 单双栏；集成断言设置标签时坞/工具栏 hidden、侧栏可见。
4. 真机截图，测玻璃对比度（文字 ≥3:1，spec §2.3）；深浅色各一张。
5. Commit：`feat(b1): unify navigation glass shell and tool-tab chrome`.

**风险**：`NSGlassEffectContainerView` 只合并邻近玻璃；容器内不要放列表/正文。若视觉不达 3:1，先调 tint/材质，不改规格。

### T6 Coordinator 骨架（Strangler 接缝）

**文件**：新增 `FlowFinder/FlowFinder/Core/Coordinator/AppCoordinator.swift`、`WindowCoordinator.swift`、`FeatureCoordinator.swift`；改 `AppDelegate`/`MainWindowController` 注册点。

**步骤**
1. 定义三层协议：
   - `AppCoordinating`：窗口注册/激活窗口/菜单路由；
   - `WindowCoordinating`：标签打开/落栏/关闭（委托现有 MainWindowController 扩展）；
   - `FeatureCoordinating`：工具页打开（先只接设置）。
2. 实现薄适配器，把现有 `MainWindowController` 注册进 AppCoordinator；不迁移菜单/标签真实逻辑（B2 再搬）。
3. 测试：注册/查找活动窗口、路由设置工具页到正确窗口、未注册窗口返回 nil。
4. Commit：`refactor(b1): add App/Window/Feature coordinator seams`.

**非目标**：不拆 MainWindowController；不做依赖注入容器；不改行为。

### T7 B1 验收与文档

- 全量 Swift（基线 592 + B1 新增）+ Rust 206。
- 真机（`make build` 一轮，用户重新授权 TCC）：导航层 SF 图标；设置工具标签双栏/单栏；工具标签隐藏坞与文件工具栏；侧栏保留；玻璃深浅色对比度；窗口 clamp 仍生效。
- 更新 `docs/REQUIREMENTS-LEDGER.md`（B1 行 + 规格勘误）与 `docs/HANDOVER.md`（§1.37），记录构建号、测试数、截图路径、未验项。
- Commit：`docs(b1): record shell and tab acceptance`.

## 3. 不在 B1

- 其余五个工具页的真实内容（B5）；文件类型图标 SF 化（B2/B5）；令牌双源合并（B2）；侧栏/主窗口几何与底坞常量（B2）；标签服务/Finder（B3）。

## 4. 风险

| 风险 | 处理 |
|---|---|
| 部署目标 26 后旧系统不可用 | 用户已确认；Release 说明标注 |
| 设置内容视图被 reparent 后 sheets 异常 | 已核实设置只用 app-modal alert；真机走查文件选择/主题/尺寸；异常则改 view factory（B5 反正要重做） |
| 工具标签与现有拖拽/标签合并冲突 | 工具标签参与 `PaneTabSession`，拖拽按现有 `.files` 行为限制；T4 测试拖拽/双→单合并不崩，工具标签随合并保留 |
| 玻璃容器 API 行为差异 | 26/27 真机截图；不达标先调 tint/材质，不改规格 |
| Coordinator 骨架变成空壳 | 只加接缝 + 测试，不搬逻辑；B2 迁移时再扩展 |
