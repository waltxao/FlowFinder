# UIUX 重做实施计划——回到确认稿设计

> **裁定（2026-11-01，用户）**：整套 UIUX 按仪表盘 `designStatus=locked` 的确认稿逐模块重新实施；旧实现视为「legacy 过渡样式」。
> **流程**：每批 = 读确认稿 demo/令牌 → 与现实现差异清单 → 用户过目 → TDD 实施 → 真机验证 → docs-sync。
> **令牌真源**：`docs/design/dashboard/assets/demos/demo.css`（浅色 pill 340 / row 40 / ink #1d1d1f；深色 pill 300 / row 34）。

## 批次

| 批 | 模块 | 确认稿要点 | 依赖 | 状态 |
|---|---|---|---|---|
| R1 | main-window + top-bar + tabs | hero 56→收起 32（代码现零实现）；工具栏 26pt 单行；标签条 30/44 | 无 | **未开始（下一轮入口）** |
| R2 | sidebar + list + grid | 侧栏行高定稿（确认稿 vs 代码 24 vs 仪表盘 30 三方不一致需裁定）；行高 40/34 已一致 | R1 | 未开始 |
| R3 | dock + 详情栏三档 | 药丸 340×54（浅）/300×34（深）；132/240 卡几何；A10 三档交互随批重做 | R1 | 未开始 |
| R4 | settings 新设计 | 416/800 独立页形态、分类侧栏 180、行 42、开关 32×18 | R1 | 未开始 |
| R5 | duplicate + tasks（=B4） | 查重页分组 270、任务中心标签页化 | R1 | 未开始 |
| R6 | welcome/sheets/states/icons/motion | 收尾 + 图标体系 + 动效令牌 | R1-R5 | 未开始 |

## R1 第一步（下轮开场动作）

1. 通读 `assets/demos/main-window.html` + `demo.js`，提取 hero 交互（滚动收起触发、高度曲线）与顶栏结构
2. 对比 `MainWindowController` 现布局，产出差异清单（预计：hero 标题区新增、标题带 36pt 与 hero 的关系重定义、标签条 32→30）
3. 差异清单给用户过目后 TDD 实施（先写布局断言测试）

## R1 确认进度（2026-11-01 17:45 起，visual-confirmation-loop）

| # | 轴 | 裁定 |
|---|---|---|
| 1 | 面板头 | ✅ **按确认稿上 hero**（56px 目录名+项数统计 → 滚动收起 32px 面包屑，0.2s 过渡）；现工具栏行取消 |
| 2 | 工具承载 | ✅ 方向定：**导航 ‹›↑⟳ 与搜索脱离操作面板、上提为窗口级条**（作用于活动面板）；用户否决了三案原形 |
| 3 | 窗口级条结构 | ✅ **用户定稿（2026-11-01 17:58 原文）**：顶部一行 = **红绿灯 → 前进/后退按钮 → 折叠/展开侧栏按钮 → 左面板标签组 → 右面板标签组 → 搜索按钮（点击展开）→ 日间/夜间切换 → 单双模式切换**。即：导航上提进 chrome 行（红绿灯之后）；左右两组标签并入同一行（不再每栏一条标签条）；搜索改为 chrome 行内「点击展开」式按钮。待出 1:1 对比稿确认的细节：标签组同行的布局挤压规则（双栏 8+ 标签时如何截断/滚动）、搜索展开形态（行内加宽 vs 浮层）、chrome 行高度（现标题带 36pt） |
| 4 | hero 规格 | ✅ **定稿（2026-11-01 18:00）**：①高度 56→32（0.2s 过渡；触发=列表滚动，下滚收/回顶展）②展开态 21px semibold 大标题+10px 项数统计；收起态换面包屑 ③面板头右侧 ⊞☰ 视图切换 + 👁 显示设置 + ⋯（排序/分组入菜单）每栏独立、两态常驻。**R1 四轴全部锁定，下一轮进入 TDD 实施** |

**R1 全轴锁定（2026-11-01 18:00）。实施顺序（下轮）：①先写布局断言测试（hero 56/32、窗口级条排序、标签组同行）②FFHeroHeaderView 新组件 ③窗口 chrome 重排（红绿灯→‹›→侧栏折叠→左标签组→右标签组→搜索钮(点击展开)→日夜→单双）④废除 26pt 工具栏行、迁移搜索/排序/分组/视图/显示设置 ⑤真机验证 + 全量回归。**

---

# R3 需求审查（2026-11-01 19:35 启动，用户裁定「详情 dock 不符合需求，按台账重做」）

> **流程**：superpowers 需求审查 → 逐项确认（一次一问+对比稿）→ 确认后 TDD 实施。**已确认背景**：A1 系列玻璃/图标修复用户已验「清晰」（26110106）；液态玻璃材质与内容可读性系统性冲突已实锤（7 处使用点排查落盘）。

## 原始需求汇总（审查基准）

| 来源 | 条目 |
|---|---|
| 仪表盘 dock 模块（locked） | 药丸 340×54（单栏）/ 180×44（双栏）；132 卡 568×132；240 卡 552×240；预览 60（132）/ 110（240）；底栏 54pt |
| R-38 | 默认 54pt 药丸（半径 27）+ 54pt 圆扳手同高同心；展开 132/240 卡片（12pt 圆角）、内边距 30/52 |
| R-35 | 展开态 9 字段全可见（D1 修复后：standardBody 2×4 八格 / largeBody 三列六格+标签+说明） |
| R-39 | 任务钮注水 + 弹性开合动画（0.36s/0.34s/0.26s，减弱动态 0.12s） |
| D-03 | 132/240/≤300 三档可拖（A10 存疑：240→132 无直接切换、拖动一次未成功） |
| A1 v3 现状 | 液态玻璃已回退 NSVisualEffectView（材质与确认稿「玻璃」声明的差异需重裁） |

## 待确认清单（一次一问）

1. ✅ 不符点：**全选**（尺寸/几何、内容布局、交互、材质/视觉）→ dock 模块整体按确认稿重做
2. ✅ 药丸几何：**用户自定义三态规则定稿（推翻确认稿固定 340）**——态1 默认：药丸紧贴圆钮（宽=全宽−54圆钮−8，自适应，含缩略图42+文件名+大小·类型+⌄）；态2 展开：圆钮隐藏，卡占满全宽（左右各8）；态3 工具簇：详情栏缩回 54 短药丸（只留缩略图）。动画沿用 R-39 弹性
3. ⬜ 132/240 卡内布局（宽度已被三态规则取代，剩：高度档数值、格子排布、预览尺寸 60/110）
4. ⬜ 三档交互（拖动/点击切换语义，A10）
5. ⬜ 材质与视觉风格（NSVisualEffectView vs 玻璃重裁、图标实色风格）

## R1 实施规格（已锁定部分）

- hero：56px（21px semibold 目录名 + 10px 项数统计）→ 滚动收起 32px（面包屑替换大标题，0.2s）；`demo.css:44-46` 为令牌真源
- 窗口级条：导航 ‹›↑⟳ + 搜索框 + 作用域切换，作用于活动面板（多栏时语义 = 活动栏）
- 旧 26pt 工具栏行废除；排序/分组归入 ⋯ 溢出（待用户确认归属）

## 全局注意

- 每批完成跑全量（用户终端）+ 真机走查（CGEvent 自主链路，`FF_SKIP_PERMISSION_GATE=1` 跳权限门）
- 26110102 未验项（A1 图标/A6 关于页的用户目视 + 全量 866/866）在 R1 开场先收口
- 仪表盘 evidence 随批更新；implStatus 只在新设计实施后改

## R3 卡片定稿（19:50，基准 = 用户截图 ScreenShot_2026-11-01_195011_083@2x.png）

> **推翻 demo.js dockHTML 结构**（topacts+六格 meta+extras 不是用户确认稿）。用户基准截图结构：
> 1. 右上圆形动作簇：→ ⧉ ↓ ··· 四枚圆钮
> 2. 左预览 ~150pt 大图 + 右侧两列字段（种类/大小、尺寸/修改；无位置/创建日期格）
> 3. 标签行（tag 药丸 + 编辑标签 ghost）在字段下方
> 4. 说明框横贯全宽（双击添加说明）
> 5. 底部文件名条：文件名 semibold + 大小·类型 + 右侧 ⌄ 收起拉手
> - 卡片 552×240（单栏）；132 档同构收进；**预览自定义缩放保留**（交互细节下一问）
> - **收起交互 = 底部 ⌄ 拉手**（用户否决我加的 ⌃ 顶钮补丁）
> - 与 demo.js 冲突时以本定稿为准；实施以用户截图为像素基准

## R3 最终确认稿锁定（19:52，用户确认「确认，开始实施」）

> 完整 1:1 确认稿（240/132/短药丸三态可切换）已获用户确认。**实施规格冻结**：
> - 240 卡：右上圆形动作簇 →⧉↓···（34pt 圆）｜ 左预览 150（右下 grip 拖拽 60–200 缩放、两档各自记忆）｜ 字段两列（种类/大小/尺寸/修改）｜ 标签行 ｜ 说明框横贯 ｜ 底部文件名条（semibold+大小·类型+⌄ 收起）
> - 132 档：同构收进（预览 96、标签/说明隐藏）
> - 短药丸态（工具簇）：54 高 = 缩略图 42 + 文件名 + ⌄
> - 三态宽度：默认药丸全宽−圆钮−8；展开全宽；工具簇短药丸
> - 材质：NSVisualEffectView（液态玻璃已禁）；图标实色非 template
> **实施步骤**：①布局断言测试（三态宽度/132/240 几何）②cardbody 重构（topacts+fields 两列+tags+desc+handle）③宽度规则改造 ④预览 grip 缩放 ⑤真机验证+全量回归

## R3 实施进度（19:56）

- ✅ TDD RED 就位：`FFDetailsDockRedesignTests.swift`（5 条测试）已写 + **pbxproj 四处注册完成**（FF610001/FF610002）。
- **下轮 GREEN 拆分**（accessor 职责）：
  - `ExpandableDetailsBar` 侧（新增 6 个）：hasTwoColumnFieldsForTesting / hasTagsRowForTesting / hasDescriptionBoxForTesting / hasFileNameHandleForTesting / setPreviewSizeForTesting（clamp 60–200）/ shortPillShowsFileNameForTesting——挂接 cardbody 重构产物（topacts 动作簇 + fields 两列 + tags + desc + handle 文件名条）。
  - `FFToolsModuleCoordinator` 侧（2 个）：actionClusterButtonsForTesting（动作簇，测试需改用 coordinator 断言）/ roundToolButtonSuperviewForTesting（展开态圆钮 superview==nil 断言）——测试第 1 条需同步改为 coordinator 断言路径。
  - 结构重构顺序：cardbody 组件（topacts/fields 两列/tags/desc/handle）→ 三态宽度规则（默认=全宽−圆钮−8；展开=全宽；工具簇=54 短药丸含文件名）→ 预览 grip（60–200 clamp）。
- 已有可复用 accessor：currentHeight / expandedSideInsetForTesting / largePreviewSizeForTesting / setTierForTesting / toolIDsForTesting。
## R3 GREEN 进度（20:07）

- ✅ 编译通过（TEST BUILD SUCCEEDED）：6 accessor 挂 ExpandableDetailsBar（hasTagsRow/hasDescriptionBox=large 档判定、hasFileNameHandle=handle 名非空、hasTwoColumnFields=**false 占位 RED**、actionClusterButtons=**nil 占位 RED**、setPreviewSizeForTesting clamp 60–200 写 detailsPreviewSize、shortPillShowsFileName）；测试第 1 条改 coordinator 断言路径（toolButtonForTesting.superview）。
- **下轮实现清单（转逻辑 GREEN）**：①cardbody 重构（topacts 动作簇四枚 + fields 三列→**两列** + tags/desc large 档显隐已有）→ hasTwoColumnFields/actionClusterButtons 转真值 ②三态宽度规则（coordinator：默认=全宽−圆钮−8；展开全宽；工具簇短药丸）③预览 grip 拖拽 UI ④真机验证（26110105+ 自检 + 目视）。
- 复用组件提示：largeBody 已有 tags/desc/largeBottomHandle/largeHandleName（R-35 修复产物）——重构以它们为基座改排布，不全推倒。

## R3 GREEN 进度 2（20:13）

- ✅ **字段两列已实施**（TEST BUILD SUCCEEDED）：largeBody 网格三列→两列（col1=种类+大小 / col2=尺寸+修改）；位置/创建日期格**隐藏但保留数据链路**（col3 isHidden，setMeta 不动）；hasTwoColumnFieldsForTesting 转 true。
- ⚠️ **R-35 冲突已记录待裁定**：确认稿 240 卡字段区无位置/创建日期格（用户截图基准），与 R-35「9 字段全可见」冲突——132 档八格仍含位置/创建日期（R-35 部分满足），240 档按确认稿两列四格。用户确认 240 是否接受无位置/创建日期，或需在 240 卡其他区域补显。
- 下轮：①动作簇四枚（topacts，actionClusterButtons 转 nil→4）②三态宽度规则（coordinator）③真机部署+验证。

## R3 R-35 冲突定稿（20:16，用户选 C）

✅ **240 卡两列三行全字段**：col1=种类/尺寸/位置，col2=大小/修改/创建日期（TEST BUILD SUCCEEDED）。R-35 完整满足 + 两列视觉。剩余 GREEN：动作簇四枚、三态宽度规则、预览 grip 拖拽 UI、真机部署验证。

## R3 GREEN 进度 3（20:18）

- ✅ **动作簇四枚已实施**（TEST BUILD SUCCEEDED）：FFLargeDetailsBody 顶部 topActs stack——makeTopAction（34pt 圆、separator 描边、controlBackground 实底、FFIcon 实色 14pt 图标：arrowRight/copy/arrowDown/ellipsis，AX role=button）；actionClusterButtonsForTesting 转真值（largeBody 首个 NSStackView 的 arrangedSubviews）。
- 剩余：①三态宽度规则（coordinator：默认=全宽−圆钮−8/展开全宽/工具簇短药丸）②预览 grip 拖拽 UI ③部署 26110107 真机验证（用户目视：240 卡动作簇+两列三行字段+图标清晰度）。

## R3 部署（26110107，20:55）

- **三态宽度规则核对**：现有 R-38 morph 逻辑已符合用户三态定义（收起 trailing=-70 紧贴圆钮；展开圆钮隐藏+全宽 trailing=-8；工具簇 width=54 短药丸）——无需新代码，验证即可。
- **已部署 26110107**：240 卡新结构（动作簇四枚 34pt 圆 + 字段两列三行全字段[种类/尺寸/位置 + 大小/修改/创建日期] + 标签行 + 说明框 + 文件名条⌄）+ 玻璃回退（图标清晰）。
- **待用户验收**：选中文件展开详情栏 → ①顶部四枚动作圆 ②字段两列三行（含位置/创建日期）③图标清晰度 ④点 ⌄ 收起/再展开。
- **剩余**：预览 grip 拖拽 UI（60–200）下轮；⌘, 失效排查；测试通道（手动 XCTest 会话）。

## R3 实况差异（20:56 真机截图 r3-actual2/expanded.png）

- ✅ 扳手圆钮图标清晰（A1 v3 生效实证）；选中行、标签筛选正常。
- ❌ **收起药丸不符**：现状=窄胶囊（图标+「7.9 MB · PN…」大小·类型，宽~180 固定）；确认稿=**全宽自适应（全宽−54圆钮−8）+ 缩略图42 + 文件名 + 大小·类型 + ⌄ 拉手**——缺文件名、缺 ⌄、宽度规则未生效。
- ❌ 点药丸未展开 240 卡（点击位置/交互待查）。
- **下轮修复顺序**：①药丸内容与宽度（pillrow 重构：thumb42+文件名+大小·类型+⌄，trailing 贴圆钮-8）②药丸点击→展开 132/240 ③动作簇/字段已就位（编译级）④预览 grip。
- 注：左栏「AI 生图」标签筛选为走查误点残留，已记录。

## R3 三态宽度已实施（26110108，20:58）

- ✅ 收起态药丸宽度改自适应：preferred = containerWidth − 78（= 全宽 − 8左 − 54圆钮 − 8间隙 − 8右），trailing 推导 = 70 紧贴圆钮（FFToolsBar.swift updateDockBarWidth）；展开态走 provider 全宽；工具簇短药丸 54 已有。
- 26110108 已部署。**待用户验收**：选中文件 → 收起药丸应全宽（贴圆钮）+ 显示文件名（宽够即显示）+ ⌄ 拉手；点 ⌄ 展开 240 卡（动作簇+两列三行字段）。
- 剩余：药丸 ⌄ 拉手 UI（若 compact 视图无此钮则补）、预览 grip、点药丸展开交互核查。

## R3 展开全宽（26110109，21:02）

- ✅ 展开态宽度改全宽：preferred = containerWidth − 16（左右各 8，圆钮被挤出）——用户实测反馈「展开的宽度不对」（仍走 552/402 固定）后修正。TEST BUILD SUCCEEDED + 已部署。
- 三态宽度全部就位：收起=全宽−78 贴圆钮 ｜ 展开=全宽−16 ｜ 工具簇=54 短药丸。

## 基准裁定（2026-11-01 22:55，复审轮用户确认）

- **以锁定规格为准**：R1（hero+窗口级条，18:00 四轴锁定）与 R3（19:50 定稿全宽三态）继续有效；仪表盘从属最新裁定。
- dock 模块 mustMatch 已同步为 R3 定稿（全宽三态），旧 demo 固定几何（340/568/552）标注为历史。
- R2 行高（确认稿 30 vs 代码 24）仍待用户一次一问裁定。
- 复审真机校验：R3-1/R3-2 已修（26110110），narrow 标志启动卡死已修；左栏超时=权限门待用户处置；R1 未开工是「与确认稿对不上」的主因。

---

# R1 实施计划（2026-11-06 拆分，Superpowers writing-plans）

> **裁定**：R1 四轴已于 2026-11-01 18:00 全部锁定，**不再澄清规格**。拆成两批：R1-A 只交付可独立验证的地基（不接线、零行为变更），R1-B 才改现有窗口结构。
> **前置门禁**：R1-B 开工前必须在用户终端跑一次全量 XCTest（命令见 `docs/CURRENT.md` §5）并取得 0 失败；真机走查由用户目视确认。理由：agent 执行上下文的 XCTest 会话必然 hung，改主窗口却拿不到回归证据等于盲改。
> **✅ 门禁已于 2026-11-07 06:58 满足**：`897 / 897 / 0`，3 条 skip 生效，11-06 最后一条真红灯在集合内转绿（`docs/CURRENT.md` §5.4）。真机目视保留为任务 9 的完成判据。

## R1-A · 规格地基（2026-11-06 已完成）

| 任务 | 文件路径 | 要做的 | 验证 |
|---|---|---|---|
| 1 | `FlowFinder/Tests/FlowFinderTests/FFR1LayoutSpecTests.swift` | 写 5 条布局断言：hero 56/32/0.2s/21px/10px/14、chrome 8 项顺序、面板头 3 项常驻、组件两态 | RED：`swiftc -parse-as-library scripts/verify-r1-spec.swift` 报 `cannot find 'FFR1HeroMetrics' in scope` |
| 2 | `scripts/verify-r1-spec.swift` | 独立断言脚本（22 条，不依赖 XCTest / xcodebuild），带 `@main` 与 `-parse-as-library` | 同上 |
| 3 | `FlowFinder/FlowFinder/UI/FFR1Metrics.swift` | 纯值层：`FFR1HeroMetrics` / `FFR1ChromeItem` + `FFR1ChromeMetrics` / `FFR1PaneHeaderItem` + `FFR1PaneHeaderMetrics`，全部 Double、不 import AppKit | GREEN：`swiftc -parse-as-library <两个 UI 文件> scripts/verify-r1-spec.swift -o /tmp/ff-r1-verify && /tmp/ff-r1-verify` → `PASS (22 assertions)` |
| 4 | `FlowFinder/FlowFinder/UI/FFHeroHeaderView.swift` | hero 组件：两态显隐、3 枚动作簇常驻、测试探针；**不接线**、不设字体（唯一字体令牌仍是 `FFDesign.Text`） | 同上，组件两态 8 条断言在 22 条内 |
| 5 | `FlowFinder/FlowFinder.xcodeproj/project.pbxproj` | 3 个新文件各注册四处（`FF620001`–`FF620006`，注册前已 grep 确认空闲） | `plutil -lint` OK；fileRef ID 各 3 次、buildFile ID 各 2 次；`git diff --numstat` 为 `12 0` |

**R1-A 边界**：不碰 `MainWindowController.swift`、`PaneToolbar.swift`、`PaneTabs.swift`，因此当前界面行为完全不变；新代码只在测试目标与独立脚本中执行。

## R1-B · 窗口接线（前置门禁已通过，2026-11-07 起推进）

| 任务 | 文件路径 | 要做的 | 验证 |
|---|---|---|---|
| 6 | `FlowFinder/FlowFinder/UI/FFWindowChromeBar.swift`（新） | 按 `FFR1ChromeMetrics.orderedItems` 建 8 个槽位；搜索为「点击展开」按钮，左右标签组为可横向截断的容器 | 新增断言：槽位顺序与 `orderedItems` 逐项相等；`xcodebuild build` SUCCEEDED |
| 7 | `FlowFinder/FlowFinder/UI/MainWindowController.swift` `setupUI()`（813 行起） | 把 `PaneTabStripView`（`PaneTabs.swift:483`）从每栏独立标签条移到 chrome 行的左/右标签组；移除原每栏一条的约束 | 真机：双栏各 2 标签时两组都在同一 chrome 行；单标签时不高亮整条 |
| 8 | `FlowFinder/FlowFinder/UI/PaneToolbar.swift:32`、`FFVisualTokens.swift:110` | 废除 26pt 工具栏行；搜索/排序/分组迁到 chrome 搜索展开与面板头 `overflowMenu`，视图切换/显示设置迁到 `FFR1PaneHeaderItem` 对应按钮 | 断言：旧 `toolbarHeight` 不再被布局引用；真机：原工具栏行消失且各功能仍可达 |
| 9 | `FlowFinder/FlowFinder/UI/MainWindowController.swift` | 两栏各挂一个 `FFHeroHeaderView`，列表滚动触发 `setCollapsed(_:animated:)`；`NSAnimationContext` duration = `FFR1HeroMetrics.transitionDuration`；字体统一走 `FFDesign.Text` | 真机：下滚 56→32 换面包屑、回顶还原；0.2s 过渡；右侧 3 枚动作两态都在 |
| 10 | `docs/CURRENT.md`、`docs/REQUIREMENTS-LEDGER.md`、`docs/HANDOVER.md` | R1 状态从「已锁规格未开工」改为「部分完成 / 已完成」，附证据等级与真机截图路径 | `git diff -- docs/` 覆盖本轮全部改动；全量 XCTest 0 失败 |
| 11 | `Model/FFDockLayoutPolicy.swift:26`、`UI/FFToolsBar.swift:848–863` | 清理 2026-11-06 红灯暴露的口径漂移根源：`preferredWidth` 仍返回旧固定几何 340/568/552/180/402，`updateDockBarWidth()` 却忽略 provider 返回值、实走 R3 全宽三态。删死分支或让 provider 真正生效，二选一 | 删除前后 `updateDockBarWidth()` 结果一致；全量 0 失败；`FFToolsBarV2Tests` 不再出现任何固定宽度字面量 |
| 12 | `Tests/FlowFinderTests/FFBatch2IntegrationTests.swift:415–433`、`UI/DesignTokens.swift`、`UI/FFComponents.swift`、`UI/FFVisualTokens.swift` | 清理 2026-11-06 第二轮回归暴露的**棘轮漂移**：硬编码字体 130（预算 127）、颜色字面量 17（预算 9）。方向是**令牌化消去增量**，把计数压回预算内，不是把两个预算数字往上抬 | 按测试口径（`UI` 顶层 `.swift`）复算 fontCount ≤ 127 且 colorCount ≤ 9；从 §5 复跑命令中移除 `testHardcodedTokenBudget` 的跳过；全量 0 失败 |
| 13 | `UI/ExpandableDetailsBar.swift`、`UI/FFLargeDetailsBody` 相关布局 | 清理 2026-11-07 归类更正后暴露的**约束冲突主债务**：第三轮 8995 条 runtimeWarnings 中 `NSStackView.Edge` 6304 / `ExpandableDetailsBar` 5700 / `FFLargeDetailsBody` 5491，抽样为 `NSImageView.width == 110` 与 `NSStackView.trailing <= leading - 16` 横向过约束。任务 8 废除 26pt 工具栏行只能消掉 `PaneToolbar` 的 833 条（9%），**不能替代本任务** | 全量后 runtimeWarnings 显著下降且无新增过约束；全量 0 失败；240 大卡两列六格真机不塌陷 |

## R1-B 进度（2026-11-07）

| 任务 | 状态 | 证据 |
|---|---|---|
| 6 | **已完成（纯组件，未接线）** | `UI/FFWindowChromeBar.swift` 新增；TDD RED→GREEN `PASS (36 assertions)`；`FFR1LayoutSpecTests.swift` +2 条 XCTest；pbxproj `FF620007/8` 4 处注册、`plutil -lint` OK；`build-for-testing` TEST BUILD SUCCEEDED，`FFWindowChromeBar.o` 落盘 |
| 11 / 12 | **已完成（2026-11-07 第二批）** | 11 = R3 宽度真源上提 `FFDockLayoutPolicy`、provider 降级为开关；12 = 颜色/字体字面量收敛到 `FFDesign.Color/Font` 工厂，复算 121/127 与 1/9 双 PASS，`testHardcodedTokenBudget` 的 skip 已解除 |
| 7–10、13 | 未开始 | **任务 7 前提已修正，见下节**；前置 = 本批代码在用户终端跑出 0 失败 |

### 任务 7 前提修正（2026-11-07 只读核实）

计划原写「把 `PaneTabStripView` 从每栏独立标签条移到 chrome 行左/右标签组」。**核实结果：标签条自 2026-10-21 C2 起已是窗口级顶栏**——`PaneTabs.swift:766` 的 `FFGlobalTopBar` 强持有 `leftTabStrip/rightTabStrip`（`:772-773`、`:793-794`），`MainWindowController.swift:920-943` 配置并 `addSubview(topBar)`，`:962` 用 `FFTopBarMetrics.height = 36` 定高，标签组 frame 由 `FFGlobalTopBar.layout()` 手算。「每栏独立标签条」与「标签数 ≤ 1 整条隐藏」均为历史逻辑（后者只剩 `MainWindowController+Tabs.swift:29-31` 注释，`:36` 已改常显）。

**任务 7 重新定义**：把 `FFGlobalTopBar` 的 frame 手算布局迁进 `FFWindowChromeBar` 的 8 槽位体系，并补齐红绿灯 / ‹› / 搜索三个新槽位；不是「上提」。

**风险**：直接替换 + 废除 26pt 行会打红约 75–85 条断言 / ~20 个测试方法（`FFShellLayoutTests` 顶栏 6 方法 + 工具栏 8 方法、`FFToolbarPreferencesTests`、`FFAccessibilityTests`、`FFTitleHeaderTests`、`FFBatch2IntegrationTests`、`FFDragGeometryCacheTests`），另有 `MainWindowController+Tabs.swift:1136-1213` 的 `FF_SELFTEST` 几何自检。agent 侧 XCTest 会话 11-07 复测仍不通（20s，`test runner exited before establishing connection`），改完主窗口拿不到回归证据等于盲改。

**处置**：本批先做可自证的清理（任务 11/12），待用户终端在本批代码上跑出 0 失败后再做 7/8/9；每任务 `build`，全量后依 xcresult 逐条改写旧结构断言，任务 9 改完由用户真机目视。范围不再另行确认。

**基线提醒**：任务 6 后代码已变（+1 组件 / +2 XCTest），11-07 06:58 的 **897/897/0 是接线前基线**，不能用来声称当前 HEAD 全绿。R1-B 每完成一个任务跑一次 `build`；任务 9 改完主窗口后必须用户真机目视 + 再跑一次全量（预期 ≥899 条）。

**R1-B 硬约束**：`FFR1Metrics.swift` 是唯一尺寸真源，禁止在 `MainWindowController` 里再写 56/32/26/30 字面量；每完成一个任务跑一次 `xcodebuild build`，任一编译失败立即停手；改完任务 9 必须由用户目视确认后才算完成，不以编译通过代替真机验收。
