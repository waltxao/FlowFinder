// 自动生成：node docs/design/dashboard/scripts/extract-ledger.mjs --write
window.DASHBOARD_LEDGER = {
  "generatedAt": "2026-10-30T23:37:33.737Z",
  "source": "docs/REQUIREMENTS-LEDGER.md",
  "since": "2026-10-26",
  "entries": [
    {
      "date": "2026-10-31",
      "text": "**完整交接指引补全（用户指令）** —— `docs/HANDOVER.md` 新增 **§0 交接指引**：适用对象/快照、先读顺序、当前状态、第一天接手清单、验证命令卡、工作方式、代码与文档地图、交接物清单、风险与坑、交接验收、每轮收尾；§11 精简清单改为指向 §0，并修正 `make build && make demo` 双递增风险与 Rust 200→206 表述；README 交接入口标注「先读 §0」。未改 Swift/Rust/测试/版本，XCTest 未重跑（基线 863/861）。未 commit/push。",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-31",
      "text": "**技能快照与接手指引更新（用户指令）** —— 新增 `resources/ai-tools/skills-2026-10-31/`（**27 个，988 KB**，源自 `~/.qoder-cn/skills/`），逐目录 `diff -rq --exclude='.DS_Store'` **27/27 一致**；`MCP-AND-SKILLS.md` 增加 §一·d 当前快照、§六「按任务选 Skill」、最小必装集合、恢复命令与维护规则；旧 `skills/`（15 个）、`skills-2026-10-23/`（19 个）标为历史，不删除。未改 Swift/Rust/测试，XCTest 未重跑（基线 863/861）。未 commit/push。",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-31",
      "text": "**交接数据与设计仪表盘统一 / 旧交接文档移除** —— 按既有 skip 列表复跑全量 **863 执行 / 861 通过 / 2 条既有失败**（`/tmp/ff-final-full-regression.log`），`SmartFolderTests` 94；统一 HANDOVER/台账/仪表盘版本 **26103101**、HEAD `f87d244`；仪表盘 `data.js` meta/标签管理验收/智能文件夹证据、`MODULE-INVENTORY.md`、`project-data.js`、`ledger-data.js`、`sync-data.js`、`data.test.mjs` 同步；删除 `docs/交接文案-2026-10-22.md`、`docs/交接文案-2026-10-23.md`、`docs/archive/2026-10/交接文案-2026-10-20.md`、`docs/design/archive/handover-legacy.html` 及仪表盘旧 handover 引用；仓库外旧 `flowfinder-handover/` 移至 `_archive/2026-10-31/`；`docs/HANDOVER.md` 为唯一交接入口；README/CHANGELOG 同步当前构建与 B3。**仪表盘 data tests 18/18、smoke ok**。未改 Swift/Rust；未 commit/push。",
      "moduleIds": [
        "list",
        "tag-manager"
      ],
      "batch": "B3"
    },
    {
      "date": "2026-10-31",
      "text": "**B3 智能文件夹终审加固 + 部署** —— 终审修复 C1/I1–I7：外部 `.savedSearch` 非无损时改名改为字节级移动（`isLossless`，括号 AND/重复键/日期残余均判非无损）、返回/前进按路径重回虚拟源、「编辑条件…」入口、不可读文件行与外部变更重载、谓词与 Finder 文件语义一致、标题「名称 · 智能」、虚拟路径隔离（持久化/全局搜索/工具可用性）、上限提前截断；`$time.iso` 全串锚定。全量 **863/861（2 条既有失败）**，`SmartFolderTests` 94；`make build` → **0.8.0-26103101**。未验：真机 UI/深色/AX、SMB 未索引、超大结果分页、外部改名/删除刷新打开标签页。未 push。",
      "moduleIds": [
        "tabs"
      ],
      "batch": "B3"
    },
    {
      "date": "2026-10-31",
      "text": "**B3 智能文件夹 C1 残留收口（`$time.iso` 日期锚定）** —— 旧 `dateValue` 只检查前缀/后缀，`ISO8601DateFormatter` 会解析前缀并忽略尾随垃圾，`kMDItemUserTags == \"工作\" && kMDItemFSContentChangeDate >= $time.iso(2026-10-31T10:00:00Z && kMDItemFSName == \"*报表*\"cd)` 被判为无损，重写时丢掉 `iso(...)` 内的名称条件。现 `canonicalDate(fromISO:)` 要求括号内整串与 formatter 规范输出逐字符相等（`iso(_:)` 形式与小数秒形式），任何尾随内容、内部 `&`/`／`/`)` 或前后空白都返回 nil。效果：上述嵌套查询 `isLossless == false`、`modifiedAfter == nil`、标签「工作」保留、改名走字节级 `moveItem`；规范日期查询仍无损且日期精确恢复。**测试**：`SmartFolderTests` **94 条 0 失败**（上一轮 92 + 新增 2）。本行同时更正上一轮「`dateValue` 只接受完整比较」的表述。未 push。",
      "moduleIds": [],
      "batch": "B3"
    },
    {
      "date": "2026-10-31",
      "text": "**B3 智能文件夹 C1 残留收口（括号内 AND 组）** —— `SmartFolderQuery.parse` 对「去括号后仍含顶层 `&&`/`／／`、且未被扩展名 OR 组整体消费」的子句一律计为未识别；`stringValue` 改为锚定解析（引号字面量后只允许可选 `cd` 与空白），`numberValue` 只接受完整比较（`dateValue` 的前缀解析缺陷见上一行更正），括号内剩余文本不再被吞进名称/标签值（旧实现产出 `工作\" && kMDItemUserTags == \"账单` 这类垃圾值且判无损）。两条外部 RawQuery（名称 AND 组、标签 AND 组）均 `isLossless == false`、重命名前后字节一致。**行为说明**：外部 `.savedSearch` 若只有一个整体不可识别的组（仅非扩展名 OR 组，或仅括号内 AND 组），可识别条件为 0 → `parse` 返回 `nil` → 归入「无法读取」，不会退化成空条件或列出全量文件。**测试**：`SmartFolderTests` **92 条 0 失败**（上一轮 90 + 新增 2），连同 `FFSidebarB2Tests` 10、`PaneStateDeleteFilterTests` 7 合计 **109 条 0 失败**；全量未重跑（基线 846/844，2 条既有失败）。未 push。",
      "moduleIds": [],
      "batch": "B3"
    },
    {
      "date": "2026-10-31",
      "text": "**B3 智能文件夹整分支评审修复（C1 + I1–I7）** —— ① **C1 非无损**：`SmartFolder.isLossless`（sidecar 或 RawQuery 全子句识别）；非无损改名 `moveItem` 字节级搬动（不重写），`update`/编辑器拒绝（`notEditable`）；字节一致测试。② **I1**：`PaneState.smartFolderLocations` 路径→文件夹，`goBack`/`goForward` 重新进入虚拟源；导航测试。③ **I2**：侧栏「编辑条件…」（无损可用/非无损置灰 + tooltip）→ 窗口作用域 `.editSmartFolderRequested` → 同一编辑器；通知 payload 测试。④ **I3**：`unreadableFolders` → 侧栏禁用「无法读取」行（仅 Finder 显示）；`SmartFolderDirectoryWatcher`（FSEvents，注入式）+ 应用激活兜底 reload，内容不变不广播；服务级测试。⑤ **I4**：predicate/RawQuery 无条件 `kMDItemContentType != \"public.folder\"`；文件夹/文件对 + RawQuery 一致性测试。⑥ **I5**：`SmartFolderDisplay.headerTitle`「名称 · 智能」+ 面包屑 `setSmartFolder`；标题测试。⑦ **I6**：`SmartFolderActionPolicy.directoryPath` 守卫上次路径持久化、⌘⇧F 搜索根、工具上下文/目录工具；纯决策测试。⑧ **I7**：提取到 `maxResults` 停止并携带 `truncated`；纯截断测试。**测试**：聚焦 **104 条 0 失败**（SmartFolder 87 / Sidebar 10 / PaneStateDeleteFilter 7）；全量未重跑（基线 846/844，2 条既有失败）。**计划勘误 + 延后 minor M1/M3–M14** 见 `HANDOVER.md` §1.51 与 `.superpowers/sdd/2026-10-30-b3-smart-folders/final-fix-report.md`。未 push。",
      "moduleIds": [
        "sidebar",
        "top-bar"
      ],
      "batch": "B3"
    },
    {
      "date": "2026-10-30",
      "text": "**B3 智能文件夹（.savedSearch + Spotlight 结果页）** —— Finder 格式真机验证（XML plist + FinderInfo + Saved Searches；探针命中已知文件）；新增 `SmartFolder` 条件/编解码、`SmartFolderService`（穿越校验/大小写改名/失败清理）、侧栏区块、编辑器 + 搜索保存、`PaneState.smartFolder` 虚拟源与只读守卫、未索引/部分索引提示、查询挂起/恢复、规则抑制。全量 **846/844（2 条既有失败）**，`SmartFolderTests` 80 条；`make build` → **0.8.0-26103004**。未验：真机 UI 走查、SMB 未索引、超大结果分页、外部改名/删除刷新、深色/AX。未 push。",
      "moduleIds": [
        "sidebar"
      ],
      "batch": "B3"
    },
    {
      "date": "2026-10-30",
      "text": "**B3 标签系统收口（Task 1–10，`9aba2e8..fb4faa6` + 本轮）** —— ① **xattr 单源**：文件侧只读写 `com.apple.metadata:_kMDItemUserTags`（`TagService`/`NativeTagIO`），旧 `com.flowfinder.tags` 仅作迁移来源并可写时删除；② **7 色 + 无色**：`TagColor` 修正 Finder 索引映射（1 灰…7 橙），全部 UI 只提供 7 色 + 无色；③ **标签库**：`TagLibrary.json`（新建/重命名/合并/删除/改色/排序，旧 `sidebarTags` 迁移）；④ **标签管理页**：窄 416 / 宽 800×560，列表 46pt + 详情 + 新建/合并/删除 sheet（影响文件数异步）；⑤ **规则**：模型/引擎/JSON/运行记录（保留 20 次）/历史撤销（逐项校验，冲突 sheet）/单次 ≤5000 上限（超限跳过并提示，可手动运行）；目录加载自动运行；⑥ **Finder 同步**：FSEvents 外部改名按路径配对检测 +「改名为/合并到/忽略」；**裁定 R9 新增 `/Volumes` 自包含 watcher**（`FFVolumesFSEventsWatcher`，FileEvents + 0.3s，不改 Rust，与主目录共用 `.fileSystemDidChange` 并按路径 0.5s 去重）；⑦ **SMB/只读**：会话覆盖层 + 每卷每会话提示一次（unsupported/readOnly 两套文案）；⑧ 设置「标签」组与侧栏/文件右键「管理标签…」直达。**测试**：全量 **754 条执行 / 752 通过 / 2 条既有失败**（详情栏 `testTypeSpecificRowsSurviveRepeatedRearrange`、`testExpandedInfoScrollsInsteadOfHidingRows`，`3665842` 起既有）；B3 新增 91 条，其中 `/Volumes` 纯函数/去重/启动前置 **13 条**（`FFVolumesWatcherTests`，聚焦 13/13）。**真机**：隔离 `com.flowfinder.b3`（CFFIXED_USER_HOME）与桌面副本启动日志均出现 `/Volumes` watcher running；深色证据主窗口/设置标签区/新建标签 sheet/文件简介；浅色标签管理宽窄/编辑/合并/删除沿用 Task 6–7。**未验**：可移除宗卷 TCC 未代授权，`/Volumes` 外部改名端到端未验；多文件 Finder 改名保守漏报（holder check）；SMB/只读真机未验；标签管理页/规则页深色与逐控件 AX 未重跑；智能文件夹转独立计划。`make build` → **0.8.0-26103003**，桌面副本已覆盖并重启，备份 `26103002` 在 `/tmp/ff-desktop-backup/`。未 push。",
      "moduleIds": [
        "sidebar",
        "list",
        "settings",
        "tag-manager",
        "sheets",
        "states"
      ],
      "batch": "B3"
    },
    {
      "date": "2026-10-30",
      "text": "**网格 + 设置页深色走查（无代码改动）** —— 隔离 `com.flowfinder.darkcard` 26103002：网格视图深色通过（格子/白文件名/蓝色选中描边与名称胶囊/底坞同步）；设置页 7 子页稳态均深底白字，开关/分段/搜索框可读。观察到系统深切浅瞬间设置页一次浅色过渡帧后自愈；旧设置页 3 处控件压说明的布局问题与深浅无关，随 B5 修复。证据 `docs/images/audit-2026-10-30-dark-window/settings-grid-dark.png`；仪表盘 grid/settings 追加 26103002 深色证据。**B2 深色验收收口**；任务中心/查重/欢迎/Sheets/五状态等旧页随重设计做深色。未 push。",
      "moduleIds": [
        "dock",
        "grid",
        "settings",
        "duplicate",
        "tasks",
        "welcome-preview",
        "sheets",
        "states"
      ],
      "batch": "B5"
    },
    {
      "date": "2026-10-30",
      "text": "**B2 主窗口深色渲染走查（无代码改动）** —— 隔离 `com.flowfinder.darkcard` 26103002 双栏深色：侧栏/标签条/顶部/列表/底坞均使用动态色，深色无破版；面包屑焦点环、侧栏非激活灰底、首次点击只切焦点均属系统行为，非稳定缺陷。证据 `docs/images/audit-2026-10-30-dark-window/main-window-dark.png`；仪表盘五个模块追加 26103002 深色证据并把 gaps 改为「深色隔离走查通过；逐条深色定稿待确认」。**剩余**：其余 11 模块深色逐屏验收与逐条深色定稿。未 push。",
      "moduleIds": [
        "dock",
        "sidebar",
        "tabs",
        "top-bar",
        "list"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-30",
      "text": "**底坞深色 A 深玻璃（用户三选一定稿）** —— 新增 `FFDetailsCardPalette`（dark/light）：深底 tint、`#f2f5fa` 白字 / `#a8b2c2` 灰标签、0.16 边框、0.08 动作底、0.05 输入底、**0.14 输入框边框 / 0.12 发丝线**；`ExpandableDetailsBar` 玻璃上加 `cardTintView`，`refreshThemeColors` 同步 tint/边框/握把/图标手柄/说明框/底部发丝线，并在 `setupUI` 末尾补刷新。**验证**：`FFAccessibilityTests` 8/8（新增深色输入边框/发丝线断言）；全量 **650 条 648 通过 / 2 条既有失败**（两条详情栏旧行流断言在 HEAD `3665842` 同样失败，非本轮引入）。隔离真机 `com.flowfinder.darkcard` 源码重建：132 与 240 深色卡通过，像素量测发丝线 `white 0.12`、输入边框 `≈0.14`；卡片上方 18×3 白条经排除为列表行图标露边，非缺陷。证据 `docs/images/audit-2026-10-30-dark-dock/`。`make build` → **0.8.0-26103002**，桌面副本已部署；TCC 可移除宗卷仍未授权。**剩余 B2**：其余 15 模块深色逐屏。未 push。",
      "moduleIds": [
        "dock",
        "list",
        "states",
        "icons"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-30",
      "text": "**240 固定宽度桌面真机复验（无代码改动）** —— 桌面 26103001 单栏 900，左栏 Iris-Data 可读；选中文件夹→132→上拖 240，卡片按策略 **552pt**，六字段与卡内四动作正常。右侧 Desktop 仍因 TCC 未授权超时；双栏 240/深色未验。证据 `docs/images/audit-2026-10-30-b2-240/`。**剩余 B2 仅深色逐屏**。未 push。",
      "moduleIds": [
        "dock",
        "states"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-30",
      "text": "**大标题 56→32 收起 + 滚动偏移修复（`8e39841` / `8cc4209`）** —— `FFTitleHeaderPolicy.height(for:.collapsed)` 0→**32**；单栏滚动 >24pt 后标题区 56→32 并保留紧凑标题+计数，工具栏上移 24pt；修复 `reportVerticalScrollOffset` 读 overlay `verticalScroller.doubleValue` 恒 0 的问题，改读 clip 原点并抽 `FileListView.verticalOffset` 纯函数。**验证**：TitleHeader 7/7、滚动偏移 1、工具栏单行 2；全量 **647/647**（排除 19 项环境阻塞/既有失败）；隔离真机滚动日志 `mode=collapsed target=32`。`make build` → **0.8.0-26103001**，桌面副本已部署；**TCC 可移除宗卷仍未授权**。证据 `docs/images/audit-2026-10-30-title-32/`。**剩余 B2**：240 真机、深色逐屏。未 push。",
      "moduleIds": [
        "top-bar",
        "states"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-29",
      "text": "**工具栏 26pt 单行 + 标题区去重（`6e23d52`）** —— `PaneToolbar` 72pt 两行 → **26pt 单行**：16pt 图标/22pt 按钮、左右 16、搜索 22（最小 70）、排序/分组同排、面包屑 ≤180；**移除「本栏」范围选择器**，范围移入「显示设置 → 搜索范围」，窄栏按 分组→排序 收进「更多」，修复「更多」按钮残留；`FFPaneTitleHeaderView` 移除 56pt 搜索胶囊（标题区只留 22pt 标题+计数），`titleHeroHeight` 104→**56**，搜索统一在工具栏（⌘F 仍聚焦工具栏）。**验证**：新增 `FFToolbarSingleRowTests`，更新 Shell/TitleHeader/ToolbarPreferences；**646/646 通过**（排除 19 项：`FFBatch2IntegrationTests` 与 `FFChromeIconTests.testNavigationCallSitesUseResolver` 外部卷 TCC 挂起、既有 paint 失败）。隔离真机 26102903：单栏 810 无重复搜索、双栏 1400 全控件同排、350 窄栏自动溢出。`make build` → **0.8.0-26102903**，桌面副本已部署并重启；**首启 TCC「可移除宗卷」弹窗未代点**，两栏暂超时，待用户允许后复验。证据 `docs/images/audit-2026-10-29-b2-toolbar/`。**未做**：标题收起 32pt、240 真机、深色逐屏。未 push。",
      "moduleIds": [
        "top-bar",
        "settings",
        "states",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-29",
      "text": "**元信息列定宽 + 桌面副本部署（`2340ae4`）** —— 两列自适应模式的「大小 · 日期」合并列由历史/默认 150 改为确认稿定宽：单栏 **168**、双栏 **138**（`FFColumnAdaptivePolicy.combinedMetaWidth`）；`FileListView.applyColumnFit` / `rebuildColumns` 初值接入，`setSinglePaneMode` 异步重算；锁定列仍按用户列宽。**验证**：`FFColumnAdaptivePolicyTests + FFShellLayoutTests` **45/45**；部署后真机双栏 1060（pane 426）合并列出现。`make build` → **0.8.0-26102902**，桌面副本已覆盖并重启（26102804→26102901→26102902）。证据 `docs/images/audit-2026-10-29-b2-meta/`。**未做**：工具栏 26pt 单行、240 固定宽度真机复验、深色逐屏。未 push。",
      "moduleIds": [
        "top-bar",
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-29",
      "text": "**B2 132 底坞校准（`79886b8`）** —— `FFMainWindowMetrics.Dock`：单栏药丸 300→340、132 卡 552→568、新增 240 卡 552（双栏 180/402 不变）；`FFDockLayoutPolicy.preferredWidth(isSinglePane:tier:)` + provider 按档取宽；132 卡片体 60 预览 + 3×2 六字段 + 卡内四动作 + 54 底拉手，双栏紧凑 44/50/30 且隐藏第三列；修复两处布局引擎重入崩溃（frame 变化同步改约束 → 延后一拍；`layout()` 内同步切 NSGridView 列 → 改状态变更/宽度落定后异步切）。**验证**：聚焦 27/27；全量 **664/665**（唯一失败为既有 `FFBatchRenameTests.testBottomBarControlsArePainted`，clean HEAD 同样失败）；隔离真机 `com.flowfinder.b2width`：药丸像素 338.5pt、132 卡 131.5pt 高/860 宽下 566.5pt（首选 568 被栏宽夹紧）、六字段与 4 动作、双栏 402×132/四字段；选中与单双栏切换无崩溃。证据 `docs/images/audit-2026-10-29-b2-132/`。**未做**：桌面副本未重部署（仍 26102804）、240 固定宽度未再真机复验、深色下卡片仍浅色玻璃（逐屏深色稿待做）。",
      "moduleIds": [
        "dock",
        "list"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-29",
      "text": "**设计文案同步** —— 16 模块页的 mustMatch/gaps/交互与项目待办改为冻结口径（底坞 340/568/552/60/110、工具栏 26 单行、标签固定 7 色、列宽 168/138、网格沿用 B2、深色逐屏、单栏 hero-scroll、欢迎占栏）；归档 spec/proto/handover 加「已归档，以仪表盘为准」横幅。验证：data tests 18/18，smoke ok。",
      "moduleIds": [
        "dock",
        "top-bar",
        "list",
        "grid",
        "welcome-preview"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-29",
      "text": "**设计决策对账（停止重复确认）** —— 将此前错标为待确认的 7 项按既有确认稿回填：工具栏 26 单行、标签固定 7 色、元信息定宽 168/138、深色逐屏、单栏 hero-scroll 全局标签条、欢迎页占当前栏；底坞 340/568/552/60/110；网格沿用 B2 112×124/16/13（无独立稿，标注可再开）。16 模块设计全部 locked，待确认决策 0；决策卡改只读，不再逐项重问。验证：data tests 18/18，smoke ok。",
      "moduleIds": [
        "dock",
        "tabs",
        "top-bar",
        "grid",
        "welcome-preview"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-29",
      "text": "**设计决策 2/8 · 工具栏密度** —— 选定 A 26pt 单行（无「本栏」范围选择器）；`D-topbar-density` 转 confirmed，top-bar 设计状态转 locked。实现侧当前两行 30pt 待按稿收敛。验证：data tests 18/18，smoke ok。",
      "moduleIds": [
        "top-bar",
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-29",
      "text": "**设计决策 1/8 · 底坞几何** —— 选定 A 确认稿：药丸 340、132 卡 568×132（预览 60）、240 卡 552×240（预览 110）、双栏 180/402；`D-dock-geometry` 转 confirmed，dock 设计状态转 locked。实现侧 300/552/66 待按稿校准（132 未提交实现仍暂停）。验证：data tests 18/18，smoke ok。",
      "moduleIds": [
        "dock"
      ],
      "batch": null
    },
    {
      "date": "2026-10-29",
      "text": "**决策卡可视预览** —— 8 张决策卡 16 个选项全部加 1:1 预览（dock 340/568/552 vs 300/552/66、toolbar 26 单行 vs 30 两行、7 色 vs 7+自定义、定宽 vs 自适应、网格 112 vs 缺稿、深色逐屏 vs 仅浅色、hero-scroll vs 当前 chrome、欢迎占栏 vs 自动分栏）；预览由 `assets/demos/preview-lab.html` 渲染，决策卡纵向堆叠，避免纯文字选型。验证：data tests 18/18，smoke ok。",
      "moduleIds": [
        "dock",
        "top-bar",
        "grid",
        "welcome-preview"
      ],
      "batch": null
    },
    {
      "date": "2026-10-29",
      "text": "**设计仪表盘 v1（`docs/design-dashboard`）** —— 总览 + 16 模块 + 批次 + 台账 + 项目 + 归档 + 术语；`data.js` 16 模块/7 批次/8 决策/12 术语；台账从 Markdown 抽取 72 条（55 映射/17 未分类）；项目页由 HANDOVER 整理；决策卡 + localStorage 待记录 + 双口径阻塞；三页 live demo（主窗口/侧栏/底坞，340/568/552、预览 60/110、单 40/双 34）；其余静态帧；`check-sync` 与数据过期横幅。**验证**：data tests 17/17；smoke ok；check-sync OK。未改 App 代码、未 push；132 实现继续暂停。",
      "moduleIds": [
        "dock",
        "sidebar"
      ],
      "batch": null
    },
    {
      "date": "2026-10-28",
      "text": "**主窗口三件套保真（密度 / 全玻璃 / 侧栏）** —— ① `FFListDensity` 从 base/tagged 语义修正为按栏模式：紧凑 36/30、标准 40/34、宽松 44/38，`FileListView.setSinglePaneMode` 在 `applyPaneMode` 接线；② 新增 `FFWindowCanvasGradientView`（浅/深两套渐变）作为玻璃底，侧栏/顶栏透明、列表保持不透明白底；③ 侧栏标签改 18pt 彩色胶囊（标签色 14%/22%/30% 底，计数后缀，左对齐）；④ 设备行 44pt，名称 + 可用/总量 + 2pt 使用率条（≥85% 橙）。**验证**：全量 Swift 663/663 0 失败（`/tmp/ff-b3-full.log`，TCC 重授权 830s）；隔离真机 810×900 截图确认。证据 `docs/images/b2fix-2026-10-28/main-window-glass-sidebar.png`。**未覆盖**：132 底坞、30pt 工具栏、设置/工具页群、搜索/Sheets/状态条、深色逐屏。未 push。",
      "moduleIds": [
        "dock",
        "sidebar",
        "top-bar",
        "list",
        "settings",
        "sheets",
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-28",
      "text": "**240 展开卡片按确认稿 A 重构（2026-10-26 稿，非旧 v3）** —— 240 档：大预览强制 110；顶部 4 个动作圆钮（打开/复制/移动/更多）进入卡片；只保留 4 个核心字段（种类/大小/尺寸或项目数/修改）+ 标签/说明；强制双列；底部新增 54pt 药丸拉手（名称+大小·类型+chevron，点击折叠、拖动调高），顶部小白条隐藏；内容顶部让位 44 防重叠；离开大档恢复用户预览尺寸。**验证**：全量 Swift 662/662 0 失败（45.5s，`/tmp/ff-a-card-full.log`）；隔离真机 810×900 单栏 240 截图确认全部元素可见且无重叠。**精修**：新增 `FFLargeDetailsBody` 2×2「标签在上、值在下」字段 + 胶囊标签 + 「+ 编辑标签」+ 圆角说明输入框 + 底部药丸名称可点改名 + 240 AX 语义。证据 `docs/images/b2fix-2026-10-28/dock-240-confirmed-a.png`。**待覆盖**：132 档仍为旧行样式；其他页面保真度另开一轮。未 push。",
      "moduleIds": [
        "dock",
        "top-bar",
        "motion-tokens"
      ],
      "batch": null
    },
    {
      "date": "2026-10-28",
      "text": "**B2 主窗口 + B2-fix 底坞卡片（`feat/v1-b2`，T1–T6 + fix，已 ff 合入 `feat/v0.9-overhaul`）** —— 度量/密度（30/36、34/40、38/44；侧栏 30）；侧栏胶囊选中+半粗体、版本移出、位置推出、标签行键盘与拖放；每栏标题区（单栏 22pt+计数+56pt 搜索，滚动 >24 收起/回顶恢复 0.2s；双栏隐藏）；列表 ≥520 三列/＜520 两列合并大小·日期 + 列锁定 + 共享标签 chip；网格 112×124/16/13；焦点环 1.5pt；底坞仅焦点栏、双栏 44/单栏 54、`FFDockLayoutPolicy`、选中动作条（打开/复制/移动/更多，B2-fix 中回退未接回）。**B2-fix**：展开卡片空白的两个根因——① `NSGlassEffectContainerView` 把玻璃面合成到内容之上；② 详情宿主位于 `contentClip` 之下被文件列表整层遮住。修复为详情栏移出玻璃容器、放进 `FFDockDetailsHostView` 穿透宿主并在 `contentClip` 之后置顶；工具圆钮仍在容器内合并；新增层序回归 1 条、改写旧契约测试 1 条。**验证**：全量 Swift **659/659 0 失败（43.7s，`/tmp/ff-b2fix-tests2.log`）**（已知 order-dependent dedup-browse 用例跳过）；隔离真机副本 `com.flowfinder.b2fix`（26102803）选中后药丸显示、展开 240 卡片完整渲染预览/名称/种类/大小/位置/创建/修改/项目数/标签/说明；真机 26102802/03 验证标题区、3/2 列、焦点栏底坞、44 高、侧栏与焦点描边。桌面副本 **26102804**（合并后）双击展开复验：双栏 132 卡片完整显示真实缩略图与全部字段。**剩余设计差距**：动作条与固定宽度 provider 待接回、预览尺寸未强制 60/110、窄栏动作未真机确认。已本地 ff 合并并删除 `feat/v1-b2`（HEAD `07ffe0f`），未 push。",
      "moduleIds": [
        "dock",
        "sidebar",
        "top-bar",
        "list",
        "grid"
      ],
      "batch": "B2"
    },
    {
      "date": "2026-10-28",
      "text": "**B1 壳与标签系统（`feat/v1-b1`，T1–T7）** —— ① 部署目标 12.0→**26.0**（Makefile + 6 个 configuration；`FFDeploymentTargetTests` 验 `LSMinimumSystemVersion` 与 `NSGlassEffectContainerView`）；② 导航层动作图标换 SF Symbols（`FFChromeIcon`，15 个调用点；彩色收藏/文件类型保留，规格勘误：`FFVisualTokens.Fixed` 不存在、令牌双源合并留 B2）；③ 异构标签模型 `FFTabContent` + 六类工具标签 + 落栏策略（已有标签 > 非焦点栏 > 单栏自动分栏；欢迎页不 split）；④ 每侧内容宿主 `FFPaneContentHostView`（文件 UI ↔ 工具页，记忆原 hidden 状态）；⑤ **设置**成为首个工具标签（⌘, 打开/复用/单栏分栏/关闭归还设置窗口；旧入口激活已有标签）；⑥ 玻璃壳 `FFGlassShell` 把底坞/详情栏装入 `NSGlassEffectContainerView`（26+，旧系统回退；壳 hitTest 放行），`FFChromeVisibility` 定义工具标签保留侧栏/顶栏/标签条、隐藏文件 chrome；⑦ `Core/Coordinator` 三层接缝（App 弱窗口注册/活动窗口/路由、Window 包装、Feature 协议+设置实现；未迁逻辑）；⑧ 测试宿主固定 `/tmp` 启动并跳过权限门，修复重签后 TCC 阻塞枚举楔死 4 槽队列的间歇失败。**验证**：全量 Swift **625 条 0 失败（69.1s，EXIT 0）**；Rust 206/206；`make build` **0.8.0-26102801**；真机：SF 图标、设置标签双栏/单栏分栏、工具标签隐藏文件 chrome、侧栏保留、玻璃壳点击穿透、x=945 双栏钳制到 x=520/右缘 1920。**已知限制**：设置页借用旧窗口内容（B5 重做）；侧栏/顶栏独立玻璃随 B2；工具标签拖拽/双→单合并未单独真机用例。本地 ff 合入 `feat/v0.9-overhaul`（HEAD `e876e10`）并删除 `feat/v1-b1`；合并后复跑 625/625（59.8s）；未 push。",
      "moduleIds": [
        "dock",
        "sidebar",
        "tabs",
        "settings",
        "welcome-preview",
        "states",
        "icons",
        "motion-tokens"
      ],
      "batch": "B1"
    },
    {
      "date": "2026-10-28",
      "text": "**B0 收尾评审 + 两处修复（`feat/v1-b0`）** —— ① **目录撤销凭证漏洞**：目录自身的 size/mtime/identifier 在子文件被编辑时不变（实测 `size=-1`、mtime/id 全不变，`match=true`），原实现会把含编辑内容的整个文件夹移入废纸篓；`FFCopyReceipt` 增加 `isDirectory` + `capturedAt`，目录撤销递归核对后代 mtime（1ms 容差），读取/枚举失败 fail closed；新增 4 条目录用例（未改目录可撤销、子文件修改/新增、嵌套子文件修改均跳过）。② **首次双→单重复标签**：`installTabStrips` 的初始标签未标记 `isAutoCreatedDefault`，首次收拢会保留两个同路径默认标签；现两侧初始标签均标记自动，导航后由 `updateActiveState` 清除；新增 1 条首次收起回归。**验证**：全量 Swift **592 条 0 失败（51.4s，EXIT 0，`/tmp/ff-b0-full-review-fix4.log`）**；期间 `testTextEditingCopyDoesNotTouchFileClipboard` 一次失败已取证为 UURemote 外部剪贴板文件 URL 污染（`~/Library/Application Support/com.netease.uuremote.server/Clipboard/...`），清理后单跑与全量均通过。本地 ff 合入 `feat/v0.9-overhaul`（HEAD `a3986e6`）并删除 `feat/v1-b0`；未 push。",
      "moduleIds": [
        "tabs"
      ],
      "batch": "B0"
    },
    {
      "date": "2026-10-27",
      "text": "**B0 可靠性批次 + 真机验收（`feat/v1-b0`，7 任务）** —— ① 窗口几何钳制 `FFWindowGeometry` 接入单/双栏与加宽路径（单测 5/5；真机把窗口设到 x=945 后切双栏，实测 x=520 / 1400×900 / 右缘 1920，未跑出屏幕）；② 双→单标签合并 `FFTabMergePolicy`（按 MRU 保留两栏标签、活动=最近使用、自动默认标签双端统一丢弃；真机合并前左 1+右 3=4，合并后 3，Applications 保持激活）；③ 复制撤销收据 `FFCopyUndo`（整批成功才捕获；撤销前校验 size/mtime/身份，目标被改则跳过；真机改过目标的 ⌘Z 保留 29 字节文件，日志「目标已变化，跳过移入废纸篓」；未改副本 ⌘Z 后从目标目录消失）；④ `PaneState` 目录枚举改 Swift `FFDirectoryService`（4 槽 OperationQueue + 取消 + 30s 超时 + errno 中文文案 + MainActor 排序；冷启动两栏各 57 项无超时）；⑤ `PaneStoreTests` 新增 1 条焦点单源测试；⑥ 真机 30 轮单双栏切换线程 6→7→6、RSS 243→299MB、窗口 894×900 稳定在屏内；⑦ Rust `copy_single` 原子替换（临时文件+备份+回滚，`cargo test` 206/206）。**验证**：分支内全量 Swift **587 条 0 失败（59.1s，EXIT 0，`/tmp/ff-b0-full-inrepo.log`）**；`make build` 出 **0.8.0-26102701** 并自动部署桌面副本。**首轮例外（转 B1）**：重建后首次访问外部卷时系统权限弹窗阻塞 syscall，两次 30s 误报超时（9:33:33/9:33:50，期间无 `loadDirectory 完成` 日志），授权后同目录秒开且冷启动 57 项正常。未 push。",
      "moduleIds": [
        "tabs",
        "states"
      ],
      "batch": "B0"
    },
    {
      "date": "2026-10-26",
      "text": "**v0.8.0-b2 发布（26102601）** —— `BETA_LABEL=b2 make beta` 重新打包 Release；产物版本 `0.8.0` / `26102601`，ad-hoc 签名与 DMG/ZIP sha256 校验通过；打包改写的 `.a/.dylib` 已按路径还原，只提交版本号（pbxproj）与文档。发布提交推送到 `feat/v0.9-overhaul` 并快进 `main`；GitHub prerelease `v0.8.0-b2` 用 `--target <40位SHA>` 固定发布提交，资产 DMG/ZIP/sha256。桌面副本仍为 26102501（`make beta` 不部署）。无新增未发版内容：R-25…R-39 与 2026-10-25 修复均已包含。",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-25",
      "text": "**侧栏/搜索剩余测试项真机收口（0.8.0-26102501）** —— ① 六个收藏（桌面/文档/下载/应用程序/AI 生图/Cline）逐个单击均正确跳转；② 侧栏从边缘条起拖可调宽、从列表内容区起拖无效；恢复后 outline 186 / 滚动区 208，跨重启持久化未验；③ 标签新建（AX「创建」）、改色、删除均生效，无重命名菜单项；④ 收藏右键 6 项在临时收藏 `~/Downloads/ff-fav-test` 上全部实际执行：显示简介（独立窗口；位置 `/Users/waltxao/Downloads`、0 字节 1 项）、在新标签页/新窗口打开（面包屑与 `probe.txt` 行正确）、上移/下移（AX 顺序往返复原）、从边栏移除（余 6 项；`SidebarFavorites` 解码为 桌面/文档/下载/应用程序/AI 生图/Cline）；临时目录已删、Downloads 刷新后不再出现；⑤ 双栏搜索：首次进入右栏 Desktop 报「目录读取超时」，点「重试」载入，再次进入 3s 内正常（偶发，与 C1 同型，未取样）；范围「双栏」时两侧输入框互相同步，输入 `2026` 后左栏 9 行 / 右栏 6 行各自过滤；切「本栏」后两栏解耦（左清空恢复 12 行、右保留 `2026`）；切回单栏 804×900，保留当前活动栏的标签。证据为本地 `docs/images/audit-2026-10-25-sidebar-search/`（含个人文件名，未随公开仓库上传）。**补验发现（未修）**：a) 末项「下移」在菜单里仍为 ON，点击为 no-op；b) 外部删除已选目录并刷新后，详情栏仍残留 `ff-fav-test -- · 文件夹`，清空 `AXSelectedRows` 也不消失（与「误入后详情栏残留 sub」同型，已第二次复现）。**未验**：侧栏宽度跨重启、首项「上移」边界、动画手感/减弱动态/240 弹性。已推送 `origin/feat/v0.9-overhaul`（功能提交 `1ccba73`，2026-10-25）",
      "moduleIds": [
        "sidebar",
        "tabs",
        "top-bar",
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-25",
      "text": "**侧栏与搜索真机审计 + 两个导航缺陷修复（0.8.0-26102501）** —— ① **收藏复点无效**：当前目录位于某收藏的子目录时，该收藏行保持选中，复点不触发 selection change → 不导航；修复在 `SidebarView.swift` 的 `FFFNoDisclosureOutlineView` 增加 `onReselectRow`：mouseDown 记录“已选中行”，super 后若单击且位移 ≤3pt（排除拖拽重排）则调用 `navigateToSelectedFavorite()`。② **清空搜索后 Return 误入首项**：搜索框 Enter 走 `paneToolbarDidRequestOpenResult`，空词时仍会“落首项 + 打开”；修复在 `MainWindowController` 先判 `searchQuery.trimmingCharacters`，空/纯空白直接 return（只激活面板，不选/不开）。新增回归 `FFBatch2IntegrationTests.testSearchEnterWithEmptyQueryDoesNotOpenFirstItem`（0.914s 通过；`xcodebuild build-for-testing` 通过）。真机复核：子目录内单击 AI 生图收藏一次即回根（`fix1-inside.png` → `fix1-after-reselect.png`）；搜索 Gemini → 清空 → Return 后仍在 AI 生图（`fix2-search.png` → `fix2-after-empty-return.png`）。同轮审计：侧栏实际仅 个人收藏/位置/标签 三段，截图中的「工作区/最近任务/站点/自动化/扩展/更多/waltxx」是 Qoder 窗口透过液态玻璃的透字（窗口移到壁纸区即消失，`moved-right.png`），不是缺失 UI；含子目录递归用临时目录验到深层命中；收藏右键 6 项、标签筛选、位置悬停容量均正常。未验：双栏搜索、标签新建/删除/改色、收藏右键动作实际执行、侧栏拖宽、其余 4 个收藏逐个点。重启后弹出自身文件权限门与「访问桌面」TCC，未点允许，需用户处理。`make build` 已备份 26102409 并覆盖/重启桌面副本；当轮未提交、未推送，后由同日第三十三轮收口一并推送",
      "moduleIds": [
        "sidebar",
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**构建后自动更新桌面副本（用户规则）**：新增 `scripts/deploy-desktop-copy.sh` 并接入 `make build` 末尾——签名门禁 → 备份旧版到 `/tmp/ff-desktop-backup/FlowFinder-<旧版本>.app` → `ditto` 覆盖 `~/Desktop/FlowFinder.app` → 覆盖后签名/版本校验 → 终止旧桌面实例并重启。新增 `make desktop-copy`（只覆盖不构建）、`FF_DESKTOP_RELAUNCH=0`（只覆盖不重启）。首次执行将桌面从 26102404 更新到 **26102405**，旧版已备份；重签导致 TCC 权限重置，需用户重新授权。未提交/未推送",
      "moduleIds": [
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**R-37 工具模块合并到底栏** —— 7 项决策：圆钮浮详情栏外侧（36pt，栏 trailing 让出 52pt）；点击向左长成工具栏、详情栏缩成 54pt 图标圆（无文字不可点）；几何 A（圆左 8、工具栏 left 70→右缘、双列）；高度继承详情档位（54/132/240，无拉手，54 档滚动）；执行工具立即回详情、切换选中/目录/活动面板也回详情；不自动缩回圆钮；右端圆钮保留为蓝色状态指示不可点。实现：新增 `FFToolsBar.swift`（圆钮/详情圆/行/工具栏/协调器）；`MainWindowController` 每面板接线、`toolContext(for:)`、`updatePaneUI`/`activatePane` 自动回；`SidebarView` 工具胶囊入口退役；删除 12 条侧栏工具页测试、新增 `FFToolsBarV2Tests` 7 条。验证：工具 7/7、catalog 3/3、全量 467 条断言 0 失败（`DuplicateScanBrowseRegressionTests` 串跑超时但单跑 16.8s 通过；`testHardcodedTokenBudget` 外部卷 EINTR）；真机隔离副本 26102405：54/132 工具栏、任务中心/设置自动回、选中变化自动回、右圆钮状态指示。未覆盖桌面副本（26102404）；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "top-bar",
        "settings",
        "tasks",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**R-38 药丸详情栏 + 独立圆形工具簇（推翻 R-37；26102407/26102408 回归修复）** —— 默认 54pt 药丸（半径 27）+ 54pt 圆扳手同高同心；展开 132/240 卡片（12pt 圆角，不沿用药丸半径）且按钮自动隐藏、卡片铺到 trailing −8；点击拉手或药丸/卡片空白切换；工具态仅折叠可开，详情缩 left 8 的 54pt 图标圆，原按钮变 54pt ×，N 个独立 54pt 玻璃圆右对齐紧贴 ×（间隙 8）；仅列当前可用的文件工具 3/4/1（设置/关于不进入工具簇）；执行回默认；选中/目录/活动面板变化只刷新不关闭；窄面板 8→2→横向滚动。实现：`ExpandableDetailsBar` 折叠 27/展开 12、穿透命中、onExpansionChanged、收起隐藏状态栏；重写 `FFToolsBar.swift`（玻璃圆基类含隐藏 hitTest 与 acceptsFirstMouse、工具/关闭/详情圆、滚动簇、协调器）；`MainWindowController` trailing 交由协调器。**26102406 真机缺陷**：① 关闭钮与工具钮同 frame，隐藏的关闭钮仍从 hitTest 返回自身，吞掉物理点击（AXPress 绕过 hitTest 所以前一轮误判通过）；② updatePillShape 一律用 height/2，132 展开被 66pt 半圆端裁切。修复：隐藏/淡出 hitTest 返回 nil + acceptsFirstMouse；展开改 12pt 卡片；新增窗口级 mouseDown 测试。**26102408**：按用户要求将「设置」「关于」移出工具簇（`includedToolIDs` 仅留 duplicate-scan/batch-rename/batch-organize/task-center），catalog 与工具计数同步为 3/4/1。测试：`FFDetailsPillTests` 4 + `FFToolsBarV2Tests` 12；定向 48/0；全量 Swift **538 条 0 失败**（跳过 2 条既有环境测试；重复扫描单跑 16.656s 通过；token budget 外部卷 0 条执行/150s 超时，shell 读同目录 0.04s）；Rust 200/0；自检 153/0 + 20 轮 0 失败（26102406 复跑，26102407/26102408 未重跑）。真机桌面副本 0.8.0-26102408（窗口 26221）：物理点击工具钮→3 圆（无选中）/4 圆（选中2）、×→回默认；132 卡片内容完整；截图 `docs/images/audit-2026-10-24-pilltools/`（01–09）。未验：240 真机/深色玻璃/减弱动态/捏合/窄面板滚动/全部工具执行/Tab 环。未提交/未推送",
      "moduleIds": [
        "dock",
        "settings",
        "icons",
        "motion-tokens"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**R-39 任务按钮注水 + 弹性开合动画** —— 任务记录 = `FFTaskService` ∪ `TaskSchedulerManager`（含终态直到清除）；`FFTaskSummary` 聚合：活动任务平均，无活动但有记录=1，无记录=0。有任务时右侧 54pt 工具钮换 `.listChecks` 图标并图标注水（0.3s 水位，100% 注满），点击仍开工具簇；簇内任务中心圆仅在有任务时渲染并共用进度；无任务 2/3/0、有任务 3/4/1；设置/关于仍不在工具簇。动画：圆钮按下 0.94/松开弹簧（动作移到 mouseUp，AXPress 不变）；详情栏内容淡出后用 width 约束 0.34s 弹性缩到 54 圆（圆角 27），完成后隐藏；工具圆 `CASpringAnimation` 从 × 侧 stagger 0.025s 滑出、关闭反向；详情栏高度 0.36s `(0.22,1.18,0.36,1.0)` 过冲，关闭 0.26s；内容 0.12s 淡入；减弱动态跳变。测试：`FFTaskButtonTests` 3（聚合/条件显隐/按钮切换），`FFToolsBarV2Tests` 13（+真实窗口形变收敛），定向 23/0；全量 Swift **542 条 0 失败**（跳过 2 条既有环境测试）；Rust 200/0。真机 26102409：物理点击打开工具簇、无任务仅 2 圆、详情栏形变完成后隐藏已由 AX 确认；**动画手感与有任务注水因系统「访问文稿」TCC 弹窗未代点，未完成录屏/目视，标未验**。未提交/未推送",
      "moduleIds": [
        "settings",
        "tasks",
        "states",
        "icons",
        "motion-tokens"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**桌面副本同步 26102403（用户授权）**：`make build` 产物 0.8.0-26102403；新鲜度（无源码晚于二进制）与 `codesign --verify --deep --strict` 通过；旧 26102308 备份到 `/tmp/ff-desktop-backup/FlowFinder-26102308.app` 后覆盖 `~/Desktop/FlowFinder.app`；启动 PID 49203、窗口 25479 @ (260,30) 1400×900，侧栏版本标签实测 `0.8.0-26102403 Beta`，详情栏收起态与白色拉手正常。重签名后 macOS TCC 权限被重置，Desktop/Documents 读取超时，需用户在系统设置重新授权（未代点）。未提交/未推送",
      "moduleIds": [
        "sidebar",
        "settings",
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-24",
      "text": "**R-36 详情栏重做（液态玻璃 + 三档拉手 + 完整内容滚动）** —— 10 项用户决策（D-01 C 浮层+滚动条内缩 / D-02 C 三档 / D-02a A 点击回上次档 / D-03 A 栏内滚动 / D-04 A+B+C 图标三入口 / D-04a C 上限 200+图标区 232 / D-05 B 不限行换行 / D-06 A .regular 玻璃 / D-07 A ⌘I 与点击一致 / D-08 A 93/186 吸附）。实现：`FFDetailsTier` + `FFDetailsBarTierState`；`FFDetailsGripHandle`（38×4 白色胶囊、120×16 命中、点击/拖动 4pt 分界、AX Increment/Decrement）；移除 chevron 与 6pt 隐形热区；`FFIconResizeHandle` + 右键预设（64/48/96/200）+ 捏合；`NSGlassEffectView(.regular)` 底层兄弟视图（旧系统回退）；`hasVerticalScroller` + `scrollLayout` 全部行保留；名称/路径不限行并按列宽回填；列表/网格 `contentInsets` + `scrollerInsets` 同步；设置滑杆 48–200。测试：新增 `FFDetailsBarV2Tests` 14 条；详情三组 33 条 0 失败；Rust 200/0；全量 472 条 470 通过 / 2 条环境失败（外部卷 EINTR + 既有删除通知 flaky）。真机独立副本 `com.flowfinder.native.detailsbarverify` 0.8.0-26102402：三态截图（54/132/240+图标200）、AX 值 54→132→240→132、点击展开/收起、右键菜单选大、大档滚到底末行与滚动条均在栏上方。最终源码构建 26102403。未验：连续拖拽手感/捏合/深色玻璃/信息区溢出实际滚动截图；未提交/未推送",
      "moduleIds": [
        "list",
        "grid",
        "settings",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**C13 验证：文件夹大小递归汇总已由 R4-21 修复** —— 真机实测 `calculateFolderSizeAsync` 递归汇总正常：① \"照片 2026\" 算出 32 KB（2 文件 31875 字节，`du -sh` 36K）；② \"子目录\"（含嵌套子目录 `更深的目录/`）算出 307 KB（2 文件 307200 字节，`du -sh` 300K）。`[DETAILS-DIAG]` 日志确认异步块被调用、`self.entry?.path == path` 守卫通过、sizeField 被正确回填。台账原 C13「4 KB vs 实际 1.3 MB」为 R4-21 修复前的状态，本轮验证后标记为已修。未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**Issue 3 修复（真机测试反馈）：列表模式选中框之间无间隙** —— 根因：`FFTableRowView.selectionHighlightStyle = .regular` 让系统先画满宽无间隙选中高亮，覆盖自定义 `drawSelection(in:)` 的 `insetBy(dy: 1)` 间隙。修复：① `selectionHighlightStyle` 改为 `.none`（系统不画选中高亮）；② `draw(_:)` 在 `super.draw(dirtyRect)` 之前手动调用 `drawSelection(in:)` 绘制 inset 高亮（insetBy(dx:4, dy:1) + 5pt 圆角），确保选中底色在 cell 内容之下；③ `dy` 从 `0` 改为 `1`，相邻选中行之间留出 2pt 间隙。Swift 编译零错误。Debug `0.8.0-26102308`。未提交/未推送",
      "moduleIds": [
        "list",
        "motion-tokens"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**Bug 1+2 修复（真机测试反馈）**：① 列表/网格模式单击变选择——根因是 `MainWindowController.setupUI` 将 `NSGlassEffectView` 直接设为 `window.contentView`，macOS 26 上玻璃视图拦截鼠标事件导致子视图单击回调受阻。修复：改用普通 `NSView` 容器作为 `contentView`，`NSGlassEffectView`/`NSVisualEffectView` 与 `mainContainer` 作为并列子视图（玻璃底层、内容在上层），`ThemeManager.findMainContainer()` 已有此架构支持无需改动。② 网格模式文件夹图标尺寸不正确——两个根因：`layout.itemSize` 初始高度 `+12`（line 997）与缩放方法 `+20`（line 1354）不一致，统一为 `+20`；图标源尺寸硬编码 48pt 但 `setThumbnail` 约束到 `thumbnailMaxEdge`（默认 88pt），48pt 被拉伸 1.83x 模糊，改为按 `thumbnailMaxEdge` 生成（文件夹/文件占位/缩略图三处）。Swift 编译零错误。未提交/未推送",
      "moduleIds": [
        "list",
        "grid",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**按钮液态玻璃适配（macOS 26+）**：三个在玻璃表面上的自定义按钮添加 `NSGlassEffectView(.clear)` 液态玻璃背景——① `FFPillButton`（发现功能药丸）：胶囊形玻璃背景替代自绘 `labelColor` 半透明底色，选中态叠 accent tint 层，焦点环保留；② `FFHoverIconButton`（侧栏顶部图标按钮）：圆形玻璃 hover 背景替代自绘底色，仅 hover/press 时显示；③ `FFSidebarRevealHost.button`（显示侧栏按钮）：28pt 圆形玻璃底座包裹 24pt 按钮。标准 `.rounded`/`.accessoryBarAction` 按钮由系统自动处理液态玻璃。面包屑/标签栏按钮在实体工具栏上（`FFDesign.operationAreaElevated`），不改。Swift 编译零错误。未提交/未推送",
      "moduleIds": [
        "dock",
        "sidebar",
        "top-bar",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**C5 修复 + 右键菜单补全 + macOS 26 液态玻璃适配**：① C5 任务中心双「暂无任务」——`TaskPanelWindowController.swift:211` 空态时 `statusLabel.stringValue = \"\"`（中央 `emptyLabel` 已传达空态，右上角不再重复）；② 右键菜单补「批量重命名…」——`FFPaneMenuBuilder.buildMenu` 在「重命名」后新增 `batchRenameSelected` 菜单项（`FFIconName.penLine` 图标），`FFPaneActionsController.batchRenameSelected` 转发至 `MainWindowController.menuBatchRename`，`updateMainMenu` 按所选文件数（非目录）控制可见/禁用 + tooltip（`FFNaming.batchRenameRequires`）；③ 「用所选项目新建文件夹」阈值从 `>= 2` 改为 `>= 1`（选中 1 个也可建新文件夹，标题按数量动态变化）；④ macOS 26 液态玻璃——`MainWindowController.setupUI` 窗口级背景改为 `#available(macOS 26.0, *)` 分支：macOS 26+ 用 `NSGlassEffectView(.regular, cornerRadius: 0)`，旧版保留 `NSVisualEffectView(.underWindowBackground)`；`ThemeManager.findMainContainer()` 已支持 NSGlassEffectView 作为 contentView（无需改动）；`SidebarView` 注释同步更新。Swift 编译零错误（链接失败仅因 Rust FFI 库未针对当前架构编译，环境问题）。未提交/未推送",
      "moduleIds": [
        "tasks",
        "sheets",
        "states",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**C3 修复：⇧⌘N 新建文件夹不进内联重命名** —— 根因：`.ffTagCacheWarmed` 通知在内联重命名开始后 33-43ms 触发，`tagCacheWarmed()` → `reloadData()` 重建所有 cell，编辑中的 textField 丢失 firstResponder，`controlTextDidEndEditing` 触发 `endInlineRename`，文件夹名保持不变。修复：① `FileListView.tagCacheWarmed()` 加 `guard !self.actionsController.isRenaming`；② `listColumnsDidChange()` 同理；③ Combine sink `$state` 订阅内加同一 guard；④ `FFPaneActionsController.isRenaming` 从 `private` 改为 `internal` 供视图层读取。**测试**：`FFNewFolderRenameTests` 新增 `testIsRenamingPropertyIsAccessible` 1 条，3/3 绿。**真机**：独立副本 0.8.0-26102305（PID 68105）⇧⌘N 后文本框持续可编辑、输入「C3-fix-test」+ Return 成功重命名，列表显示新名称；AX 树确认 element 320 `文本栏 (settable) Value: 未命名文件夹 4` 在 2 秒后仍存在（此前 33-43ms 即被销毁）。未提交/未推送",
      "moduleIds": [
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**查重窗口簇 C7–C10**：C7 组名由「重复组（hash 前 8 位）」改为「N 个相同文件 · 首个文件名」（新增纯函数 `DuplicateGroupTitle`）；C8 新增 `FFByteText.format`——<1000 一律「N 字节」（修掉 `0 KB` / `可释放 6` / `0字节` 三处丢单位或缺空格），≥1000 走 ByteCountFormatter file 档（1000 进制、与访达一致），替换查重窗口 4 处 formatter；C9 复核发现「确认删除」原本就是 `isEnabled = !allPaths.isEmpty`（0 选择时点击无反馈＝已禁用），本轮只补 tooltip 说明如何标记删除（视觉误导，不是逻辑缺陷）；C10 组头 NSButton 不再暴露默认标题「按钮」，补 `setAccessibilityLabel` 为组名。**测试**：`FFDuplicateLayoutTests` 新增 2 条（字节单位、组标题），5/5 绿；全量 17 批 **521 条**，`FFDetailsBarTypeRowsFlowTests.testRowsStayAttachedWhenBarShrinks`（8≠9）失败——今日 4 次全量中 2 败 2 过、单跑 1 过 1 败，判 `ENV/FLAKY`（查重改动不涉及详情栏布局）。**真机**：查重窗口本轮未能驱动打开（工具菜单与 ⌘D 均无响应），C7/C8/C10 的真机复核**未做**。未提交/未推送",
      "moduleIds": [
        "duplicate"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**C1 部分修复（首启目录卡死的「误导文案 + 授权误报」）** —— 未改动 Rust 侧 `open(2)` 阻塞本身（阻塞 syscall 无法在用户态中断，要做可中断得换非阻塞 open 或进程隔离，属独立改动）。本轮修三点：① `CoreBridge` 超时文案由「目录响应超时（磁盘或网络无响应），可重试」改为「目录读取超时」，新增 `FFErrorText` 规则按「权限未授予 / iCloud 同步 / 网络卷无响应」三种可能给出下一步；② `FFPermissionGate` 去掉 `report.timedOut = false` 硬编码，改为「等待超时且无明确拒绝 → 待确认」；③ 引导页权限行新增「待确认」（橙色），不再把未应答显示成「已授权」。**测试**：新增 `testDirectoryTimeoutExplainsLikelyCauses`（先红：detail 为空）后绿，`OnboardingPolicy` 补 2 条断言；全量 **17 批 519 条 0 失败**。**真机**：本轮新身份副本首启两栏直接载入 13/12 项、无超时浮层 → 卡死**未复现**（环境相关），故「卡死时新文案的实际显示」**未取得真机证据**；根因仍在，卡死时阻塞线程仍会泄漏。未提交/未推送",
      "moduleIds": [
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**C15 修复：AX 选中必崩（P1）** —— 根因：`accessibilityRows/VisibleRows/SelectedRows` 用 `unsafeBitCast` 把 `[FFAXRowElement]` 当 `[NSAccessibilityRow]` 交出，AX 客户端回填 `AXSelectedRows` 时 AppKit 把运行时并不符合协议的对象桥接成协议存在数组，`compactMap` 首次取元素即 `_ArrayBuffer._getElementSlowPath → _assertionFailure`（SIGTRAP）。修法：setter 改为 `selectedRows as NSArray` 后按 `FFAXRowElement` + `table === self` + 索引边界过滤；显式空数组仍清空选中、只含外来对象则保持不动；getter/children 维持既有 bitcast（本轮实测 getter 路径无崩溃）。**试过并放弃**：① 让 `FFAXRowElement` 直接声明 `NSAccessibilityRow` —— 本 SDK 下 `accessibilityIdentifier()` 与 `NSAccessibilityElement` 可选性冲突，编译不过；② `NSObject` 句柄方案 —— 写路径不崩，但 AX 树里行全丢（VoiceOver 看不到行），属更严重退步。**测试**：`FFAXVirtualizationTests` 新增 2 条（外来行不改选中、本表行生效），先红（外来行把选中从 {2} 改成 {0}）后绿 6/6 全过；全量 **17 批 518 条**（较接手基线 +2，均为本轮新增），唯一失败 `FFDetailsBarTypeRowsFlowTests.testRowsStayAttachedWhenBarShrinks` 单跑 5/5 通过 → 判 `ENV/ORDER-DEPENDENT`，**净失败 0**。**真机**：独立副本连续 3 次 `AXSelectedRows` 写入全部 OK、进程存活、行索引映射正确（丙/甲/乙 排序下 row1=甲，与详情栏一致）。未提交/未推送",
      "moduleIds": [
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**接手复跑 + 四轮真机实测（未改产品代码、未 commit、未覆盖桌面副本）**：基线原样复跑 **Rust 200/0 · XCTest 17 批 516 条 0 失败（BATCH1 一次通过）· 自检 7 类 153 + 落点 ①–⑩ + 20 轮 0 失败**；**153 vs 163 口径差已解释**（落点 10 条为独立 PASS 行，163 = 153 + 10）。五份独立 Bundle ID 副本实测复核 R4 全 32 条与台账实机声称：**通过** R4-01/02/04/05（内联提示，非 tooltip）/06/07/08/09/10/11/12/13/14/15/16/19/21①②/22/23/24/26/28/29/30/32 + R-08（受控留白拖拽：位置与尺寸不变，仅左栏 457→446）+ R-30（独立确认弹窗、无法撤销、无「不再询问」）+ J1-07 + J2-03（跨栏拖拽同盘移动、两栏即时刷新）+ J4-06（Space/→/Esc）+ L-02（红绿灯关窗）+ R-01/R-14（拖标签出窗成新窗、源折单栏）+ 主题重启持久化。**冲突/新缺陷**：C1 首启受保护目录 `open(2)` 卡死（`bulk_read.rs:114`，`sample` 1648/1648 命中）+「磁盘或网络无响应」误导文案；C3 ⇧⌘N 不进内联重命名；C4 外部终端变更不刷新（应用内操作会刷新）；C5 任务中心空态两处「暂无任务」；C7 查重组名仍 hash；C8 可释放量单位丢失/不一致；C9 确认删除常亮且 0 选择点击无反馈；C10 查重列头字面「按钮」；C11 6 标签即裁切无溢出；C13 文件夹大小不递归汇总（4 KB vs 实际 1.3 MB）；C14 深色小字对比度实测 1.88/1.84（声称 5.89，待同口径复算）；**C15 P1：AX `setAccessibilitySelectedRows` 必崩（`FileListView.swift:153`，2/2 复现，SIGTRAP）**。文档口径：C2 全屏项存在、C6 Skill 镜像假隔离（`Resources/Info.plist` 硬编码 bundle id）、C16 R4-05 机制写错、C18 J4-08 已降级。未验：VoiceOver（用户不测）/高对比度/60fps/SMB/查重执行删除/R4-31 色点/长路径截断/拖拽手感。证据 `docs/images/audit-2026-10-23-takeover/`（26 个文件）",
      "moduleIds": [
        "duplicate",
        "tasks",
        "sheets",
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**桌面副本同步 + AI 资源入库 + 工作区归档（用户指令）**：① `make build` 出 **0.8.0-26102301**（R4 全量修复，构建号较 26102235 递增一次）；走 `flowfinder-desktop-copy-deploy` 门禁——新鲜度（二进制 10:23 晚于全部源码）与 `codesign --verify --deep` 均通过后备份旧包到 `/tmp/ff-desktop-backup/FlowFinder-26102235.app` 再覆盖，实机取证 **PID 16478、窗口 260,30 1400×900、侧栏版本标签实测 `0.8.0-26102301 Beta`**；未重跑 `make demo`（避免多递增构建号）。② AI 资源入库：`resources/ai-tools/skills-2026-10-23/` 新增 19 个 FlowFinder/macOS 工具链 Skill 快照（484K，源自 `~/.qoder/skills/`：xctest 分批验证、桌面部署门禁、CUA 审计链、AppKit 调试法等），`MCP-AND-SKILLS.md` 增补 §一·b/§三·b 与 R4 轮 MCP 使用实测（遮挡下置顶不可行、取证三手段）。③ 工作区归档：顶层 8 个 7–8 月遗留文件（icon.icns、容器*.png、ChatGPT Image、omo_vision_test.png、bug详细信息md.md、代码审查报告.md）经引用核对后**移动**（未删除）到 `../_archive/2026-10-23/` 并附逐文件判定 README；`SMBFileManager/`（3.8G 前身项目）与各设计目录有意不动。未提交/未推送",
      "moduleIds": [
        "sidebar"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第四轮 UI/UX 审计（R4）全量修复收口**（用户指令「开始全量修复」）：`docs/AUDIT-2026-10-23-UIUX-R4.md` 全部 32 条按 §9 五批处理完毕——第 1 批 R4-01、第 2 批 R4-03/R4-02、第 3 批 R4-06/07/08/09/10/11/20、第 4 批 R4-04/05/13–17/18、第 5 批 R4-21–31 + R4-12/19/32。全量 XCTest **17 批 516 条 0 失败**（较 435 基线 +81：本轮新建 `FFMenuContractTests` 17、`FFSettingsPolishTests` 15、`FFBatchRenameTests` 10、`FFLocalizationTests` 6、`FFTaskPanelTests` 6、`FFTagSelectorDialogTests` 3、`FFNewFolderRenameTests` 2 等类；字体棘轮收敛后再跑受影响的第 3 批 5 类 **48 条 0 失败**，其余批次无字体断言）、应用内自检 **153 通过 + 20 轮布局压力 0 失败**、Rust core **200 通过 0 失败**（同轮实测）；验证副本 = 隔离 fulltest Debug `0.8.0-26102235`（`/tmp/ff-r4b4-verify`，本轮未跑 `make build`，构建号未递增）；**未覆盖桌面副本、未提交、未推送**。真机走查限制：本机被用户自有窗口完全遮挡，`NSRunningApplication.activate`/AXRaise 均无法置顶，故视觉取证只用窗口 ID 截图 + AX frame + 视图内 `cacheDisplay` 自绘位图，**整屏目视与鼠标坐标点击未做**（坐标点击会落到遮挡窗口）",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**R4 测试基础设施缺陷（假绿）**：Xcode 工程无 filesystem-synchronized groups，`Tests/FlowFinderTests/` 下新建的 `.swift` 不会自动编译，直接产出「Executed 0 tests … ** TEST SUCCEEDED **」的假绿；新增测试类必须手补 4 处 pbxproj 条目（PBXBuildFile / PBXFileReference / group children / Sources phase）。第 3 批的 `FFMenuContractTests` 首跑即中招，补条目后 17 条全部真跑；后续任何新测试类先核对 `xcodebuild` 输出里的 `Executed N tests` 是否为 0",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 5 批 P3 打磨（R4-21…R4-31）**：R4-21 详情栏 `位置` 写完整路径 tooltip（`ExpandableDetailsBar.swift:1443`）、`文件说明` 空值写占位而非空标签悬挂（:642/:1782）、文件夹 `大小` 异步递归汇总后回填（:1435/:2156）；R4-22 任务面板关掉交替色空行条纹（`TaskPanelWindowController.swift:123`）；R4-23「取消任务」按选中行可用性禁用并把原因写进 tooltip（:237-261）；R4-24 新增「定位」按钮（:94）+ `navigate(to:selecting:)` 顺带修「跳转后列表仍是陈旧内容」；R4-25 侧栏「位置」分区收录规则统一（`SidebarView.swift:1560-1710`），主目录不再作为设备入口重复出现在「个人收藏」旁；R4-26 设置主题卡不再固定 100×100 左对齐（随栏宽铺开、消除右侧死白）、去掉 `主题` 分区下多余的 `外观` 标题、月亮图标不再同时充当分区图标与「深色」选项图标；R4-27 小字统一走 `FFVisualTokens.hint`（secondaryLabel），实测对比度 **2.26→5.89**；R4-28 `显示隐藏文件` 补 ⌘⇧.（`MainMenu.swift:139-141`，原注释误标 R4-11，本轮已改标）；R4-29 详情栏显隐从「文件」菜单的「显示简介」归位到「显示」菜单并带快捷键（`MainMenu.swift:151`）；R4-30 查重窗口路径框改只读外观、最小尺寸 **600×400→720×480**（`DuplicateScanWindowController.swift:71`）；R4-31 标签选择弹窗色点改为可点选项、压缩下方空白。附带把两处写死的 10pt 小字收敛为 `FFVisualTokens.Font.hint`，使硬编码字体棘轮从越界的 128 回到预算 127（未放宽预算）；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "list",
        "settings",
        "duplicate",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**R4-32（修复 R4-12 过程中新发现）深色模式下窗口背景钉死为纯白**：根因是 `NSColor.windowBackgroundColor.cgColor` 在没有 drawing-appearance 上下文时解析出 **Aqua 值**（实测无上下文 255,255,255 / darkAqua 30,30,30 / aqua 255,255,255），而 layer 只吃 CGColor 快照，构建期写一次就把背景钉在旧外观上——批量重命名窗口底部 56pt 留白带实测纯白、字段与图例按深色解析后在白底上隐形。把 `FFModalSheet` 里已有的正确写法提为 `FFDynamicBackgroundView`（`wantsUpdateLayer` + `performAsCurrentDrawingAppearance` + `viewDidChangeEffectiveAppearance`），接入 4 处构建期冻结点：`BatchRenameWindowController.swift:166`、`FileInfoWindowController.swift:76`、`FFTagRemovalSheet.swift:77`、`MainWindowController.swift:1549`（长期复用的 SMB toast 容器）；`FileInfoWindowController.swift:507` 的标签 pill 仍是旧写法（每次刷新重建，暂未改）；回归 `testWindowBackgroundFollowsLiveThemeSwitch` 先红（浅/深实测同为 255,255,255）后绿，实机深色窗口截图 `docs/images/audit-2026-10-23-r4fix/ff-r432-fixed.png`；未提交/未推送",
      "moduleIds": [
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 5 批 R4-12 批量重命名窗口 + R4-19/R4-20 复核**：R4-12 五项——① 跨目录同名冲突判定改为按各自目标目录（`existingNamesByDir`），不再把不同目录的同名误报为冲突、也不再漏报；② 空扩展名不再产生结尾 `.`，尾点统一清理；③ 冲突/改扩展名以颜色标注并在行内 tooltip 写明原因，图例常驻底部；④ 新增「只看冲突」开关（`onlyConflictsSwitch` + `visibleIndices`）；⑤ 计划清单改实线网格（`.solidHorizontalGridLineMask`）、默认前缀改为空。`FFBatchRenameTests` 10 条，其中 `testBottomBarControlsArePainted` 用 `cacheDisplay` 位图判定按钮栏是否画得出内容（整条纯色即失败），绕开窗口遮挡；另注意 `cacheDisplay` **不合成**容器 `layer.backgroundColor`，用它验背景会得到假绿。R4-19「单面板死标签」复核**不成立**：`PaneTabs.swift:852-855` 按 `showLeft/showRight` 隐藏非活动栏标签条，实测无点不到的条目；1400→810 自动收窄是 `FFPaneModeAnimator` 的设计行为，审计 §2 已标注。R4-20「编辑菜单校验」**成立并已修**：真实根因是列表视图自己的 `validateUserInterfaceItem` 抢先返回 true（`MainWindowController+MenuActions.swift:16`），无选中时剪切/复制现置灰、粘贴按剪贴板内容判定；未提交/未推送",
      "moduleIds": [
        "tabs",
        "list",
        "grid",
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 4 批 设置与对话框打磨（R4-04/05/13–18）**：R4-04 主题三卡与设置侧栏补选中态（描边 + 勾选，不再只靠色差）；R4-05「连接到服务器」四个协议里只有 SMB 可用，其余三项置灰并在 tooltip 写明「尚未实现」；R4-13 文件管理分区名与内容对齐、修病句、删除不生效的伪设置行；R4-14 网络存储页统一容器写法（消除两套行高）、三重空态收敛为一、服务器图标换成语义正确的 `externaldrive`；R4-15 快捷键页搜索框/录制入口可用性与文案；R4-16 「关于」去掉 AI 味文案、版本号与构建号分行；R4-17 全局搜索筛选语义去重叠、复选框改非禁用外观（原 `.small` + 置灰像不可用）；R4-18 ⇧⌘N 新建文件夹后进入内联重命名并选中新项（`PaneState`/`FileListView`/`FFPaneActionsController`，`FFNewFolderRenameTests` 2 条）；新增 `FFSettingsPolishTests` 15 条；`make build` 未跑，构建号仍为 26102235；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "list",
        "settings",
        "states",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 3 批 菜单契约与命名统一（R4-06/07/08/09/10/11）**：新增 `FFNaming` 作为除侧栏/工具注册表外所有入口的唯一叫法来源（任务中心/重复文件扫描/批量重命名/批量整理/移动到废纸篓/连接服务器/编辑标签/未命名文件夹/详情栏），消除「任务面板 vs 任务中心」「查重扫描 vs 重复文件扫描」等漂移；R4-07 侧栏开关改名避开 AppKit 保留的 `toggleSidebar:`（`NSWindow` 同名方法优先命中且验证为 false，菜单项恒灰），⌥⌘S 与菜单同时生效；R4-08 注册窗口菜单后**窗口清单已恢复**（2026-10-23 副本实测「窗口」菜单末尾出现 `FlowFinder` 条目，`MainMenu.swift:24`）；同一实测里**「进入全屏幕」仍不存在**，只有系统注入的「填充/居中/全屏幕平铺」，工程内没有任何 `collectionBehavior`/`toggleFullScreen` 声明（全库 grep 0 命中）——该半条**未修，转入下一轮**；R4-09 菜单省略号统一为 `…`；R4-10 撤销/重做从右键菜单首项挪回「编辑」菜单并补状态校验；R4-11 批量重命名入口在选中项不满足条件时禁用并写明阈值（`MainWindowController+MenuActions.swift:809`）；新增 `FFMenuContractTests` 17 条（枚举菜单项标题/键位/校验契约）；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "duplicate",
        "tasks",
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 2 批 主流程破坏（R4-03/R4-02）**：R4-03 面板工具栏改「溢出分级」——窄面板下分组/范围/排序三个文字下拉按分级收纳进「更多」，宽度由策略写死覆盖最长标题（`PaneToolbar.swift:65/134/345/374/445`，有测试守宽度），被宽度挤掉的列在「显示列」菜单里标明原因而非无声消失（`FileListView.swift:1294`），1060×700 声明最小尺寸下顶栏与列表不再重叠/丢列（既有 F-11 的同一根因）；R4-02 任务中心终态成为事实终点，迟到的进度回调不能把已完成任务改回「进行中」（`TaskService.swift:65`），新增 `FFTaskPanelTests` 6 条与 `FFDedupTaskLifecycleTests` 3 条；未提交/未推送",
      "moduleIds": [
        "top-bar",
        "list",
        "tasks"
      ],
      "batch": null
    },
    {
      "date": "2026-10-23",
      "text": "**第 1 批 R4-01 本地化根因**：工程此前**没有任何 lproj 资源**，中文界面里 `Cancel`/`OK`/`Sort By`/`bytes`/24 小时制等一整套英文串来自系统默认本地化与未指定 locale 的 formatter。补 `FlowFinder/FlowFinder/Resources/zh-Hans.lproj/InfoPlist.strings`（四类文件夹权限用途声明 + 应用名）、Info.plist 加 `CFBundleDevelopmentRegion = zh_CN` 并把 lproj 纳入 `CFBundleLocalizations`，字节单位与时间/数字 formatter 统一走中文 locale；新增 `FFLocalizationTests` 6 条（bundle 本地化命中、中文字节单位、24 小时制）；未提交/未推送",
      "moduleIds": [
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**桌面副本同步**：用户授权后覆盖 `~/Desktop/FlowFinder.app` 为 **0.8.0-26102235**（含 R-25…R-35）。直接复用 `make build` 已产出的 Debug 包（二进制 22:23 晚于全部源码，避免多递增一次构建号），`codesign --verify --deep` 通过（adhoc），旧 26102221 备份 `/tmp/ff-desktop-backup/`；启动验证 PID 13208、窗口 1400×900、侧栏版本标签实测 `0.8.0-26102235 Beta`；未提交/未推送",
      "moduleIds": [
        "sidebar"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十八轮 R-35（F-02 详情栏流动布局）**：根因是 `rearrangeFlow` 在同一轮布局遍历内读取尚未重排的 `infoScrollView`/`columnsStack` frame（实测栏体 132pt、子视图仍 30pt），每列只排 1 行且不再自愈；改为由栏自身 `bounds` 推导可用宽高（`infoAreaSizeForFlow`），行高改在脱离层级的测量台内测量，移除布局内递归 `layoutSubtreeIfNeeded`，缩进/分界线宽度提为常量与约束同源；新增 1 条回归（先红 `0≠8` 后绿）、1 条旧断言按「无内部滚动条」契约改写并更名；全量 16 批 435 条 0 失败、自检 153 通过 + 20 轮 0 失败；独立副本 DEBUG `0.8.0-26102235` 实机 3 种宽度 9 个字段全部可见、无滚动条；长名截断归 F-07、磁盘可用空间仍待补；构建当时未覆盖桌面副本，桌面副本已在同日收口时同步为 26102235（见「桌面副本同步」行）；未提交/未推送",
      "moduleIds": [
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十三轮 R-30（P0 数据安全）**：内联重命名同名目标存在性检查（fileResourceIdentifier 允许大小写改名）；查重每组至少保留一个；永久删除独立确认（不复用「不再询问」、隐藏复选框、固定「无法撤销」文案）；查重删除失败 sheet；新增 4 条测试；全量 426 条 424 通过（1 条既有测试宿主废纸篓超时），自检 163 + 20 轮；Debug `0.8.0-26102222`；未提交/未推送",
      "moduleIds": [
        "duplicate"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十七轮 R-34（F-08 批量重命名）**：只处理文件、文件夹忽略并在标题提示；空扩展名不再追加点；尾点清理；新增 4 条纯函数测试；全量 428 分批 + 4 定向通过；Debug `0.8.0-26102227`；未提交/未推送",
      "moduleIds": [
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十四轮 R-31（P1 UI 状态与入口）**：工具栏 search/scope/sort/group 同步；工具页上下文增量刷新、返回收藏入 Tab 环、焦点环脱离 hover；单标签 × 关窗；侧栏新标签入口恢复；右键先选中 clickedEntry；整理按发起面板路由；整理 Sheet 日期标题同步隐藏；显示设置固定名词 + 隐藏控件出 Tab 环；右键/关于去掉 AI 文案；新增 4 条测试 + 更新 3 条断言；实机通过工具页上下文/焦点、显示设置、侧栏新标签、单标签关闭、右键 clickedEntry、整理路由、Sheet 按类型、重命名冲突；全量 430（分批 428 通过 + 2 条既有环境测试），自检 163 + 20 轮；Debug `0.8.0-26102224`；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "top-bar",
        "settings",
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "建台账；A/B/C/D 四批逐条回填实现位置与验证手段",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "B 批：四列 + 可选列 + 三个入口 + 垂直中线；C/D 批：窗口连续曲率圆角、图标尺寸、切换动画",
      "moduleIds": [
        "icons",
        "motion-tokens"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "第四轮：R-11 点击失效修复（press 不吞事件 + 事件按窗口路由 + 不消费 mouseDown）、R-01 改标签级跨窗口模型、R-12 渲染不等标签、R-07 三图标拆成两组",
      "moduleIds": [
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "交接文档 `HANDOVER.md` 更新至第五轮状态（新模块表 / 交互模型速记 / 新增 AppKit 坑 / 债务与建议同步）；生成交接文案 `docs/交接文案-2026-10-20.md`",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**第五轮 C：拖动落点语义校准**（用户实测不符）——① 新面板按落点侧；② 同窗口搬空源面板折叠变单栏；③ 加宽几何重写（修 2015×622）；④ 卡片留白非把手部分不再拖窗口。SPEC §1.14",
      "moduleIds": [
        "dock"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**第五轮 B：边缘调宽手感修复**——手势仲裁（卡片留白只做调宽，用户裁定 A）、决策表加 onResizeHandle 维度（穷举 38→71）、修 NSSplitView 翻转坐标系 Y 守卫、修把手命中只看 X、拖动期间停写 UserDefaults。SPEC §1.13",
      "moduleIds": [
        "dock"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**台账审计（第五轮）**：① 修掉 `isOutsideStripBuffer` 坐标系混用（重排手势实际失效）；② 自检数 98→94 纠正；③ A 批标「已被取代」；④ R-01 从「已完成」降级「部分完成」并写明未验项；⑤ R-12 补实测证据（4 秒）；⑥ 排除 1920×30 窗口误判（全系 App 都有的系统保留窗口，非本应用 bug）；⑦ 新增「验证手段分级」与加宽几何待查项",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**第六轮：回归修复 + 测试护栏（R-13）**——占位标签清理、拖出新窗强制单栏、标签重排纯函数与坐标统一、控件命中短路（含发现药丸）、按压反馈侧、窗口拖动阈值。XCTest 144→162（修前 19 处失败），自检 129 项 0 失败",
      "moduleIds": [
        "dock"
      ],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**台账纠数**：自检总数 135→129（焊接 21→19、落点 5+5→6），并纠正「XCTest 通道不可用」的陈旧结论（实测 162 条全绿）",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**第七轮：标签拖拽重做（路线 B，R-14）**——纯 resolver / 几何缓存 / 60Hz 帧调度 / 轻量浮层；修单栏落点、兄弟标签、无效落点、目标单栏拆分、最后标签；窗口拖动改 `performDrag`；`FileListView` 列重算宽度守卫；`updatePaneUI` 重载策略。XCTest 190 / 自检 135",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-20",
      "text": "**第七轮数字按实测重写**：XCTest 190、自检 135（落点 10 + 焊接 21）；真实 60fps 采样与浮层/窗口拖动手感明确标为未验",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**第十一轮 R-18**：0.8.0 Beta 顶栏重做（A1 焊接、30pt 带、28/24 标签、16pt 中心线、隐藏侧栏 112、图标 hover）；红绿灯关闭放行；同目录拖放无操作；版本/单实例/旧副本治理。XCTest 301、自检 153（WELD 35 + AVOID 4 + 其余 114）",
      "moduleIds": [
        "sidebar",
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**第十二轮 R-19（设计已确认）**：用户提出 12 项 UI 重做；确认全局顶栏 C2（44/38/6pt 空条/22 中线）、详情浮层 v2、面板宽度模型、工具入口、尺寸三档、SF+Phosphor、设置 A、文件标签；实机确认隐藏侧栏工具栏右移。**Phase 0**：新增 `FFLayoutDiagnostics` 只读快照、3 条布局回归、20 轮压力自检；XCTest 302→305，自检 153 + 20 轮/80 快照 0 失败；图二未复现，抓到新窗口首帧 50/50 瞬态；**无生产行为改动**",
      "moduleIds": [
        "sidebar",
        "top-bar",
        "settings"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 1 完成**：尺寸三档与持久化、`FFTopBarMetrics`、外观“界面尺寸”控件、104 图标 SF/Phosphor 双后端、Phosphor regular+duotone 资源、图标自检与联系表核对；焊接自检改用 alignment rect 适配 SF Symbol 内边距。XCTest 305→312；自检 153 + 20 轮 0 失败",
      "moduleIds": [
        "icons"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 2 完成**：`FFGlobalTopBar` 44pt 全局顶栏、标签组跨分栏对齐、22pt 共用中线、工具入口迁移、侧栏控制行移除、隐藏侧栏工具栏固定 8pt、新窗口首帧定位。XCTest 312→316；自检 153→155 + 20 轮 0 失败；实机 1400 双栏/隐藏侧栏截图通过",
      "moduleIds": [
        "sidebar",
        "top-bar"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 3 完成**：400/360 软硬下限、25/50/75 吸附、双击 50/50、12pt 热区、拖动 pt 浮标、比例缩放、侧栏偏好宽度、宽度记忆只在拖拽松手写、启动/新窗首帧同步分隔线。XCTest 316→322；自检 155→164 + 20 轮 0 失败；查重浏览 NSOpenPanel 抖动修复",
      "moduleIds": [
        "sidebar",
        "duplicate"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 4 完成**：详情浮层 132–300/预览列 96–200、实体表面、名称/位置换行、点击复制、技术字段清理、类型专属字段、ZIP 计数、列表让位。XCTest 322→329；自检 164 + 20 轮 0 失败",
      "moduleIds": [
        "list"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 5 完成**：`TagCatalog` 统一标签定义；跨文件改名/改色/删除同步；同名合并；侧栏 ⌘ 多选 AND；`TagSelectorDialog` 多路径批量差异；右键批量/清除/管理；⌥⌘T 与详情栏共用；设置管理器 CRUD/排序。XCTest 329→334；自检 164 + 20 轮 0 失败；Finder 互通/管理器视觉待补",
      "moduleIds": [
        "sidebar",
        "settings"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 6 完成**：`FFSettingsMetrics` 12/40/26/13/11；分区卡片/行/控件统一；7 分区与功能保留；标签管理接入 TagCatalog。XCTest 334→335；自检 164 + 20 轮 0 失败",
      "moduleIds": [
        "dock",
        "tag-manager"
      ],
      "batch": null
    },
    {
      "date": "2026-10-21",
      "text": "**Phase 7 收口**：`make build` 成功；XCTest 335 / 自检 164 + 20 轮全绿；产物 `/tmp/FlowFinder-0.8.0-Beta-r19.app`；按用户确认执行 `make demo` 覆盖桌面副本（0.8.0 / 8001）并启动成功；文档同步；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**发布 v0.8.0-b1**：GitHub Release（Prerelease），构建 0.8.0-26102209；资产 DMG / ZIP / SHA256；Release 链接已写入 HANDOVER 与 CHANGELOG",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十二轮 R-29**：J3-10 批量整理——`FFOrganizePlanner` 纯函数 + `FFOrganizeSheet` 预览（统计/计划清单/重名标橙）+ `PaneState.performOrganize` 整批 ⌘Z + 双入口（工具页 6 工具第 3 行 / 右键「整理当前目录…」）；真机发现并修复 Sheet body 塌陷（缺 translatesAutoresizingMaskIntoConstraints）与工具行缺 `accessibilityPerformPress` 两处缺陷；XCTest 409→422；自检 163 + 20 轮；Debug `0.8.0-26102220`；真机双入口/按类型切换/执行/⌘Z 撤销走查通过（独立副本与桌面副本共享 Application Support 为既有行为，仅对 /tmp 执行）；未提交/未推送",
      "moduleIds": [
        "sheets"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**收尾**：用户确认 `make demo` 覆盖桌面副本为 `0.8.0-26102221` 并启动；项目文件夹整理——21 份历史 PLAN/SPEC/AUDIT/交接文案 `git mv` 入 `docs/archive/2026-10/`，删除不再被引用的 `build/`（127M）与 `build_stale_0021/`（135M）；AI 资源入库 `resources/ai-tools/`（15 Skill 快照 + grillme-matt 0.1.0 插件 + `MCP-AND-SKILLS.md` 清单，详见该文件）；新增跨 Agent 交接文案 `docs/交接文案-2026-10-22.md`（工作流铁律/已知坑/下一步 J2-08、J2-09）；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十一轮 R-28**：J2-07 搜索范围——`FFSearchScope` + 搜索框右侧紧凑菜单、双栏镜像、含子目录递归守卫；7 条新增测试；全量 409 条 407 通过（2 条测试宿主环境失败）；自检 163 + 20 轮；Debug `0.8.0-26102218`；真机三范围走查通过；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第二十轮 R-27**：J3-11 文件说明迁移 Finder 注释——`FFFinderCommentStore` xattr 读写、首次启动后台迁移、详情栏/说明列统一读取、失败中文提示；XCTest 397→402；自检 163 + 20 轮；Debug `0.8.0-26102216`；真机迁移 xattr 56 字节解码「旧说明迁移测试」、详情栏 AX 读到；未提交/未推送",
      "moduleIds": [
        "tag-manager"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十九轮 R-26**：AX 行虚拟化——`FFAXRowElement` 轻量行代理、完整 AXRowCount/AXRows/AXChildren/导航顺序、选中通知、刷新失效；5000 行默认表格深枚举 165 万次 `viewFor` 的根因消除；XCTest 393→397；自检 163 + 20 轮；Debug `0.8.0-26102214`、Release `0.8.0-26102215`；Release 1 万行正常 174.9MB、AX 全量枚举后 185.2MB；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十八轮 R-25**：修复名称列过窄、启动 30s 空目录、详情栏残留、工具页焦点、补前往文件夹；XCTest 389→393；`make demo` 出 `0.8.0-26102212`；AX 5000 行枚举内存问题开放；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十七轮 R-24**：首次引导窗口、崩溃日志落盘、Tab 环接入侧栏收藏、AI 工具改名；XCTest 383→389；自检 163 + 20 轮；`make build` 出 `0.8.0-26102209`；首启/二启实机通过；未提交/未推送",
      "moduleIds": [
        "sidebar"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十六轮 R-23**：批次 3 文档原位重写——REQUIREMENTS 2.1 / ACCEPTANCE 1.1 / README 5 处 / R-19 PLAN 编号 / HANDOVER 代码规模；无代码与测试变更；未提交/未推送",
      "moduleIds": [],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十五轮 R-22**：批次 2 功能回归 6 组 15 条（跨栏/搜索/键盘/标签互通/设置生效/静态 lint+权限）；XCTest 368→383；自检 163 + 20 轮；`make build` 出 `0.8.0-26102204`；未提交/未推送",
      "moduleIds": [
        "settings",
        "states"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十四轮 R-21**：7 个设置接线（移动前确认/默认操作行为三选/文件夹优先/刷新保持选中/启动检查更新/SMB 默认域/SMB 自动重连）、完整会话活动面板、终端改 NSWorkspace、工具胶囊与工具行无障碍。XCTest 349→368；自检 163 + 20 轮；`make build` 出 `0.8.0-26102203`；设置页真机 AX+截图；SMB 断线/更新提示未触发；未提交/未推送",
      "moduleIds": [
        "settings"
      ],
      "batch": null
    },
    {
      "date": "2026-10-22",
      "text": "**第十三轮 R-20**：顶栏 36/30/26/6 + 18pt 共用中线、红绿灯中心对齐 18pt、工具入口回品牌胶囊 + 侧栏工具页（5 工具 / 三组纵向列表）、第二行删新建文件夹与齿轮并合并进「显示设置」、版本规则改 `A.B.C-yymmddxx` 自动递增。XCTest 335→349；自检 164→163（顶栏工具键断言随功能删除）+ 20 轮 0 失败；`make build` 出 `0.8.0-26102201`；用户授权桌面访问后完成真机走查（红绿灯/标签中线 17.5pt=17.5pt、版本行、工具胶囊、第二行显示设置、合并菜单结构、工具页 5 行三组、180pt 窄侧栏胶囊换行），截图 `/tmp/ff-toolpage-26102202.png` 与 `/tmp/ff-narrow-180.png`；按用户指令 `make demo` 覆盖桌面副本为 `0.8.0-26102202` 并重跑自检 163/0；未提交/未推送",
      "moduleIds": [
        "sidebar",
        "list",
        "settings"
      ],
      "batch": null
    }
  ]
};
