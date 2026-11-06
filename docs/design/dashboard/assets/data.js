window.DASHBOARD_DATA = {
  meta: {
    version: "1.0",
    updatedAt: "2026-10-31",
    lastSyncedCommit: "f87d244",
    desktopVersion: "26103101",
    sourceDocs: ["docs/HANDOVER.md", "docs/REQUIREMENTS-LEDGER.md"]
  },

  tokens: {
    rowHeight: {
      compact: [36, 30],
      standard: [40, 34],
      relaxed: [44, 38]
    },
    dock: {
      pillSingle: 340,
      pillDual: 180,
      card132Single: 568,
      card132Dual: 402,
      card240Single: 552,
      card240Dual: 402,
      preview132: 60,
      preview240: 110
    },
    radius: { panel: 12, pill: 27, tag: 9 },
    motion: { standard: 0.36, reduce: 0.12, hero: 0.2 },
    glass: {
      card: "rgba(255,255,255,.72)→.48",
      sidebar: "rgba(255,255,255,.55)→.32"
    }
  },

  modules: [
    {
      id: "main-window",
      order: 1,
      title: "主窗口骨架",
      nav: "主窗口",
      group: "window",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B1", "B2"],
      sourceMocks: ["ff-hero-scroll", "ff-tabs-dualpane", "ff-glass-scope"],
      sourceNote: "无（ff-hero-scroll + ff-tabs-dualpane + ff-glass-scope 均为独立确认稿）。",
      demo: { type: "live", src: "assets/demos/main-window.html", frame: [900, 720] },
      responsibility: "承载侧栏、单/双栏、顶部大标题、工具栏与底坞的主窗口骨架。",
      mustMatch: [
        "侧栏 220pt",
        "单栏行高 40 / 双栏 34",
        "hero 56 → 收起 32",
        "焦点描边 1.5pt",
        "玻璃卡片 rgba(255,255,255,.72→.48)"
      ],
      interactions: [
        "⌘⌥S 或标题栏按钮切换单/双栏",
        "滚动时大标题收起，回到顶部恢复",
        "⌘, 在当前栏打开设置标签",
        "焦点栏切换时工具栏与底坞同步"
      ],
      states: ["单栏", "双栏", "焦点栏左/右", "浅色", "深色"],
      gaps: [
        "2026-11-01 审计：hero 收起动画在产品代码零引用（grep 实测），真机无大标题区——ff-hero-scroll 确认稿未采纳，待裁定实施或废弃。","单栏 chrome 已按 hero-scroll 落地：标题 56→32 收起 + 单行工具栏", "深色隔离走查通过（26103002，动态色）；逐条深色定稿待确认"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/MainWindowController.swift", symbol: "MainWindowController.togglePaneMode" },
        { path: "FlowFinder/FlowFinder/UI/WindowShellCoordinator.swift", symbol: "WindowShellCoordinator" },
        { path: "FlowFinder/FlowFinder/UI/FFMainWindowMetrics.swift", symbol: "FFMainWindowMetrics" }
      ],
      ledgerTags: ["主窗口", "单栏", "双栏", "chrome", "玻璃"],
      evidence: [{ label: "26102804 真机 · 渐变玻璃 + 侧栏", path: "assets/evidence/main-window/26102804.png", version: "26102804", date: "2026-10-28" }, { label: "2026-10-30 隔离真机 · 深色主窗口", path: "assets/evidence/main-window/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }],
      acceptance: { tests: "864/864（2026-11-01 全量；663 为 B3 当轮历史值）", screenshots: 1, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "sidebar",
      order: 2,
      title: "侧栏",
      nav: "侧栏",
      group: "window",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B2", "B3"],
      sourceMocks: ["ff-glass-scope", "ff-skeleton-direction"],
      sourceNote: "无（ff-glass-scope + ff-skeleton-direction 覆盖侧栏）。",
      demo: { type: "live", src: "assets/demos/sidebar.html", frame: [900, 720] },
      responsibility: "左侧导航：品牌、收藏、位置、标签与设备容量。",
      mustMatch: [
        "侧栏 220pt",
        "标签胶囊 18pt",
        "位置行 44pt + 2pt 容量条",
        "行高 30pt",
        "玻璃 rgba(255,255,255,.55→.32)"
      ],
      interactions: [
        "点击收藏/位置/标签筛选列表",
        "设备行悬停显示容量",
        "标签点击切换筛选",
        "容量告警显示橙色状态"
      ],
      states: ["默认", "标签筛选", "设备悬停", "容量告警", "空收藏"],
      gaps: [
        "2026-11-01 审计：标签行高代码为 24pt（SidebarView.swift:741/765）与本模块行高 30pt 声明不一致，以代码为准待定稿；侧栏默认 220、可拖 160–280，记忆值随使用变化。","深色隔离走查通过（26103002，动态色）；逐条深色定稿待确认", "智能文件夹区块已落地：.savedSearch 互操作 + Spotlight 只读结果页；真机 UI/深色/AX 走查待补"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/SidebarView.swift", symbol: "SidebarView" },
        { path: "FlowFinder/FlowFinder/UI/SidebarFavoritesStore.swift", symbol: "SidebarFavoritesStore" },
        { path: "FlowFinder/FlowFinder/Model/SmartFolder.swift", symbol: "SmartFolderService / SavedSearchCodec" },
        { path: "FlowFinder/FlowFinder/UI/FFGlassView.swift", symbol: "FFGlassView" }
      ],
      ledgerTags: ["侧栏", "标签", "设备", "容量条", "智能文件夹"],
      evidence: [
        { label: "26102804 真机 · 侧栏胶囊与容量条", path: "assets/evidence/sidebar/26102804.png", version: "26102804", date: "2026-10-28" },
        { label: "2026-10-30 隔离真机 · 深色侧栏", path: "assets/evidence/sidebar/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" },
        { label: "2026-10-30 Finder 格式门禁 · .savedSearch 命中", path: "assets/evidence/sidebar/2026-10-30-smartfolder-savedsearch.png", version: "26103004", date: "2026-10-30" }
      ],
      acceptance: { tests: "864 执行 / 864 通过（2026-11-01 用户终端全量）", screenshots: 3, docs: true, desktopVersion: "26103101" }
    },
    {
      id: "tabs",
      order: 3,
      title: "标签条与合并",
      nav: "标签条",
      group: "window",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B1", "B2"],
      sourceMocks: ["ff-tabs-dualpane", "ff-merge-rule"],
      sourceNote: "无（ff-tabs-dualpane + ff-merge-rule 均为独立确认稿）。",
      demo: { type: "live", src: "assets/demos/main-window.html", frame: [900, 720] },
      responsibility: "每个栏位的标签条、标签合并与工具标签落栏规则。",
      mustMatch: [
        "单栏标签条 30pt / 双栏 44pt",
        "标签胶囊 24 / 28pt",
        "工具标签只落焦点栏",
        "双→单按 MRU 合并、不丢标签"
      ],
      interactions: [
        "点击标签切换",
        "拖动重排标签",
        "关闭标签",
        "工具标签按落栏规则打开"
      ],
      states: ["单栏", "双栏", "拖动中", "关闭确认", "工具标签落栏"],
      gaps: ["深色隔离走查通过（26103002）；逐条深色定稿待确认"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/PaneTabs.swift", symbol: "PaneTabsStore" },
        { path: "FlowFinder/FlowFinder/Model/FFTabMergePolicy.swift", symbol: "FFTabMergePolicy.merge" },
        { path: "FlowFinder/FlowFinder/Model/FFToolTabPlacementPolicy.swift", symbol: "FFToolTabPlacementPolicy.placement" }
      ],
      ledgerTags: ["标签条", "合并", "MRU", "工具标签"],
      evidence: [{ label: "2026-10-30 隔离真机 · 深色标签条", path: "assets/evidence/tabs/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }],
      acceptance: { tests: "864/864（2026-11-01 全量；663 为 B3 当轮历史值）", screenshots: 1, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "top-bar",
      order: 4,
      title: "顶部（工具栏/面包屑/大标题）",
      nav: "顶部",
      group: "window",
      designStatus: "locked",
      implStatus: "in_progress",
      batches: ["B2"],
      sourceMocks: ["ff-hero-scroll", "ff-skeleton-direction"],
      sourceNote: "确认依据：ff-hero-scroll + ff-skeleton-direction；26pt 单行，已确认。",
      demo: { type: "live", src: "assets/demos/main-window.html", frame: [900, 720] },
      responsibility: "顶部工具栏、面包屑与大标题的密度和滚动收起。",
      mustMatch: [
        "工具栏 26pt 单行",
        "标题收起后 32pt",
        "图标 16pt",
        "工具栏左右边距 16pt"
      ],
      interactions: [
        "滚动时大标题收起",
        "面包屑逐级返回",
        "搜索框聚焦 ⌘F",
        "搜索 / 排序 / 分组 / 视图同排"
      ],
      states: ["工具栏单行", "窄栏溢出", "滚动收起", "本栏范围（菜单）"],
      gaps: [
        "工具栏 26pt 单行已落地；范围选择器移入显示设置",
        "大标题 56 → 32 收起已落地；滚动偏移改读 clip 原点",
        "仪表盘 main-window demo 尚未画工具栏；深色隔离走查通过（26103002）"
      ],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/PaneToolbar.swift", symbol: "PaneToolbar" },
        { path: "FlowFinder/FlowFinder/UI/BreadcrumbBar.swift", symbol: "BreadcrumbBar" },
        { path: "FlowFinder/FlowFinder/UI/FFPaneTitleHeaderView.swift", symbol: "FFPaneTitleHeaderView" }
      ],
      ledgerTags: ["顶部", "工具栏", "面包屑", "大标题", "本栏"],
      evidence: [
        { label: "2026-10-29 隔离真机 · 单栏 26pt 单行", path: "assets/evidence/topbar/2026-10-29-toolbar-single.png", version: "26102903", date: "2026-10-29" },
        { label: "2026-10-29 隔离真机 · 双栏单行与窄栏溢出", path: "assets/evidence/topbar/2026-10-29-toolbar-dual.png", version: "26102903", date: "2026-10-29" },
        { label: "2026-10-30 隔离真机 · 大标题 56pt", path: "assets/evidence/topbar/2026-10-30-hero-56.png", version: "26103001", date: "2026-10-30" },
        { label: "2026-10-30 隔离真机 · 收起后 32pt", path: "assets/evidence/topbar/2026-10-30-hero-32.png", version: "26103001", date: "2026-10-30" },
        { label: "2026-10-30 隔离真机 · 深色工具栏", path: "assets/evidence/topbar/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }
      ],
      acceptance: { tests: "647/647（另 19 项环境阻塞/既有失败）", screenshots: 5, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "list",
      order: 5,
      title: "列表",
      nav: "列表",
      group: "window",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B2"],
      sourceMocks: ["ff-columns", "ff-rowheight"],
      sourceNote: "无（ff-columns + ff-rowheight 均为独立确认稿）。",
      demo: { type: "live", src: "assets/demos/main-window.html", frame: [900, 720] },
      responsibility: "文件列表视图、列布局、行高与元信息列。",
      mustMatch: [
        "单栏行高 40 / 双栏 34",
        "列头 22pt",
        "名称列 1.6fr",
        "元信息列定宽 168 / 双栏 138",
        "行内图标 18pt"
      ],
      interactions: [
        "点击列头排序",
        "右键列头显示/隐藏列",
        "选择多行",
        "双击打开文件"
      ],
      states: ["单选", "多选", "列菜单展开", "只读", "空文件夹"],
      gaps: ["锁定列后沿用用户列宽，不再套用 168/138", "深色隔离走查通过（26103002）"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/FileListView.swift", symbol: "FileListView" },
        { path: "FlowFinder/FlowFinder/UI/FFListColumns.swift", symbol: "FFColumnLayout" },
        { path: "FlowFinder/FlowFinder/UI/FFListColumns.swift", symbol: "FFListColumnsState" }
      ],
      ledgerTags: ["列表", "行高", "列", "密度", "元信息"],
      evidence: [{ label: "26102902 真机 · 双栏合并列 138", path: "assets/evidence/list/2026-10-29-combined-meta-dual.png", version: "26102902", date: "2026-10-29" }, { label: "2026-10-30 隔离真机 · 深色列表", path: "assets/evidence/list/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }],
      acceptance: { tests: "664/665（既有 paint 测试失败）", screenshots: 2, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "grid",
      order: 6,
      title: "网格",
      nav: "网格",
      group: "window",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B2"],
      sourceMocks: [],
      sourceNote: "无独立确认稿；沿用 B2 112×124/16/13，后续如需改再开决策。",
      demo: { type: "static", src: "assets/frames/grid.jpg", frame: [900, 720] },
      responsibility: "文件网格视图、格子尺寸、间距与缩略图。",
      mustMatch: [
        "格子 112×124（沿用 B2）",
        "间距 16",
        "名称字号 13pt",
        "缩略图 88pt",
        "选中描边 1.5pt"
      ],
      interactions: [
        "单击选中，双击打开",
        "⌘ 点击多选",
        "空格预览",
        "拖入文件到文件夹"
      ],
      states: ["默认", "选中", "多选", "空文件夹"],
      gaps: ["无独立确认稿；沿用 B2 112×124/16/13，后续如需改再开决策", "深色隔离走查通过（26103002，选中描边/标签胶囊正常）"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/FileGridView.swift", symbol: "FileGridView" },
        { path: "FlowFinder/FlowFinder/UI/FFMainWindowMetrics.swift", symbol: "FFMainWindowMetrics.Grid" }
      ],
      ledgerTags: ["网格", "112", "124", "间距", "缩略图"],
      evidence: [{ label: "2026-10-30 隔离真机 · 深色网格", path: "assets/evidence/grid/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }],
      acceptance: { tests: "864/864（2026-11-01 全量；663 为 B3 当轮历史值）", screenshots: 1, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "dock",
      order: 7,
      title: "底坞",
      nav: "底坞",
      group: "window",
      designStatus: "locked",
      implStatus: "in_progress",
      batches: ["B2"],
      sourceMocks: ["ff-dock-tiers", "ff-glass-dock", "ff-pill-card-refine", "ff-240-content", "ff-geometry-fix"],
      sourceNote: "无（五份底坞确认稿齐全）。",
      demo: { type: "live", src: "assets/demos/dock.html", frame: [900, 720] },
      responsibility: "底部单坞：折叠药丸与 132/240 展开卡片，承载详情与选中动作。",
      mustMatch: [
        "（2026-11-01 19:50 用户定稿推翻 demo 固定几何，以此为准）三态宽度：收起药丸=全宽−78（贴圆钮）、展开卡=全宽−16（圆钮隐藏）、工具簇=54 短药丸",
        "240 卡：右上动作簇 →⧉↓···（34pt 圆）+ 左预览（60–200 grip）+ 字段两列三行（种类/尺寸/位置 + 大小/修改/创建日期）+ 标签行 + 说明框 + 底部文件名条 ⌄",
        "132 档同构收进（预览 96、标签/说明隐藏）",
        "底栏 54pt；高度 240 可拖（吸附 132/240/≤300）"
      ],
      interactions: [
        "点击药丸任意处 = 切换展开/收起；底部文件名条 ⌄ 收起、拖动调高（吸附）",
        "仅焦点栏显示",
        "动作：打开/复制/移动/更多（单选=卡内簇；多选展开态=旧动作行）",
        "空格/⌘O 从卡片打开"
      ],
      states: ["未选择", "单选", "多选", "双栏焦点切换", "54 / 132 / 240"],
      gaps: [
        "2026-11-01 裁定：demo 固定几何（340/568/552）被用户 19:50 截图定稿推翻——本模块 mustMatch 已同步为全宽三态，旧 demo 仅作历史",
        "R3-1/R3-2 已修（26110110）：字段两列三行可读、单动作簇；全量回归与真机终验待用户",
        "遗留：预览 grip 拖拽 UI（60–200）、132 档真机八格、深色逐屏复验",
        "窄面板 narrow 标志启动期卡死已修（MainWindowController.applyDockNarrowMode 跳过未落定宽度）"
      ],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/ExpandableDetailsBar.swift", symbol: "ExpandableDetailsBar.applyTier" },
        { path: "FlowFinder/FlowFinder/UI/ExpandableDetailsBar.swift", symbol: "ExpandableDetailsBar.applyPreviewIconSize" },
        { path: "FlowFinder/FlowFinder/Model/FFDockLayoutPolicy.swift", symbol: "FFDockLayoutPolicy.preferredWidth" }
      ],
      ledgerTags: ["底坞", "药丸", "卡片", "dock"],
      evidence: [
        { label: "2026-10-29 隔离真机 · 单栏药丸 340", path: "assets/evidence/dock/2026-10-29-pill-340.png", version: "26102804", date: "2026-10-29" },
        { label: "2026-10-29 隔离真机 · 单栏 132 卡片", path: "assets/evidence/dock/2026-10-29-card132-single.png", version: "26102804", date: "2026-10-29" },
        { label: "2026-10-29 隔离真机 · 双栏 132 卡片 402", path: "assets/evidence/dock/2026-10-29-card132-dual.png", version: "26102804", date: "2026-10-29" },
        { label: "2026-10-29 双栏深色 · 改造前卡片仍浅色玻璃", path: "assets/evidence/dock/2026-10-29-dark-dual.png", version: "26102804", date: "2026-10-29" },
        { label: "2026-10-30 隔离真机 · 深色 132（A 深玻璃）", path: "assets/evidence/dock/2026-10-30-dark-132.png", version: "26103002", date: "2026-10-30" },
        { label: "2026-10-30 隔离真机 · 深色 240（A 深玻璃）", path: "assets/evidence/dock/2026-10-30-dark-240.png", version: "26103002", date: "2026-10-30" },
        { label: "26102804 真机 · 240 展开卡片", path: "assets/evidence/dock/26102804.png", version: "26102804", date: "2026-10-28" },
        { label: "2026-10-30 桌面 26103001 · 240 固定宽度", path: "assets/evidence/dock/2026-10-30-card240-desktop.png", version: "26103001", date: "2026-10-30" }
      ],
      acceptance: { tests: "全量待复跑（R3 后预期 869/869；R3-1/R3-2 新增 3 断言）", screenshots: 8, docs: true, desktopVersion: "26110110" }
    },
    {
      id: "settings",
      order: 8,
      title: "设置页",
      nav: "设置",
      group: "system",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B5"],
      sourceMocks: ["ff-settings-tab"],
      sourceNote: "无（ff-settings-tab 为独立确认稿）。",
      demo: { type: "static", src: "assets/frames/settings.jpg", frame: [900, 720] },
      responsibility: "设置页：外观、通用、快捷键与高级分类。",
      mustMatch: [
        "设置页 416（窄）/ 800（宽）",
        "设置分类侧栏 180pt",
        "设置行最小 42pt",
        "开关 32×18pt",
        "标签条 36pt"
      ],
      interactions: [
        "⌘, 在当前栏打开设置标签",
        "切换外观/通用/快捷键/高级分类",
        "修改外观与工具栏即时生效"
      ],
      states: ["外观", "通用", "快捷键", "高级"],
      gaps: [
        "2026-11-01 审计：旧设置页已实现且真机 7 分区可用（⌘, 标签页形态，SettingsWindowController）；not_started 指确认稿新设计（416/800 独立页、分类侧栏 180pt）未实施。","未开始（B5 重设计）", "旧设置页深色稳态通过（26103002）：7 个子页均深底白字；系统外观切换瞬间有短暂浅色过渡", "旧设置页存在控件压住说明的布局问题（默认操作/默认域/恢复默认快捷键），随 B5 重设计修复"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/SettingsWindowController.swift", symbol: "SettingsWindowController" },
        { path: "FlowFinder/FlowFinder/UI/FFSettingsToolPage.swift", symbol: "FFSettingsToolPage" },
        { path: "FlowFinder/FlowFinder/UI/AppearanceSettingsView.swift", symbol: "AppearanceSettingsView" }
      ],
      ledgerTags: ["设置"],
      evidence: [{ label: "2026-10-30 隔离真机 · 深色通用设置", path: "assets/evidence/settings/2026-10-30-dark.png", version: "26103002", date: "2026-10-30" }],
      acceptance: { tests: "—", screenshots: 1, docs: true, desktopVersion: "26103002" }
    },
    {
      id: "tag-manager",
      order: 9,
      title: "标签管理页",
      nav: "标签管理",
      group: "tools",
      designStatus: "locked",
      implStatus: "implemented",
      batches: ["B3"],
      sourceMocks: ["ff-tag-manager-tab"],
      sourceNote: "无（ff-tag-manager-tab 为独立确认稿）。",
      demo: { type: "static", src: "assets/frames/tag-manager.jpg", frame: [900, 720] },
      responsibility: "标签管理页：标签列表、详情、新建、合并与删除。",
      mustMatch: [
        "标签行 46pt",
        "标签胶囊 18–20pt",
        "详情行最小 38pt",
        "标签名必须显示",
        "Finder 标签存储"
      ],
      interactions: ["新建标签", "重命名标签", "合并到…", "删除标签"],
      states: ["标签列表", "标签详情", "新建标签", "合并标签", "删除确认"],
      gaps: ["深色已验：主窗口/设置标签区/新建标签 sheet；标签管理页本体与规则页深色待补", "规则/同步/计数按 B3 落地：外部改名提示、SMB 会话降级、5000 上限"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/Model/TagIndexStore.swift", symbol: "TagIndexStore" },
        { path: "FlowFinder/FlowFinder/Model/TagSystem.swift", symbol: "TagService / TagLibraryStore" },
        { path: "FlowFinder/FlowFinder/Model/TagRules.swift", symbol: "TagRuleEngine / TagRuleService" },
        { path: "FlowFinder/FlowFinder/UI/FFTagManagerPage.swift", symbol: "FFTagManagerPage" },
        { path: "FlowFinder/FlowFinder/UI/FFTagManagerSheets.swift", symbol: "TagRuleDraft / FFTagRuleEditorSheetController" }
      ],
      ledgerTags: ["标签管理", "标签", "颜色", "合并", "Finder", "规则", "撤销", "SMB"],
      evidence: [
        { label: "Task 6 真机 · 标签管理宽版（浅色）", path: "assets/evidence/tag-manager/2026-10-30-wide-light.png", version: "26103002", date: "2026-10-30" },
        { label: "Task 6 真机 · 标签管理窄版（浅色）", path: "assets/evidence/tag-manager/2026-10-30-narrow-light.png", version: "26103002", date: "2026-10-30" },
        { label: "隔离真机 · 深色设置标签区（入口 + 标签列表）", path: "assets/evidence/tag-manager/2026-10-30-settings-dark.png", version: "26103002", date: "2026-10-30" },
        { label: "隔离真机 · 深色新建标签 sheet（7 色 + 无色）", path: "assets/evidence/tag-manager/2026-10-30-new-sheet-dark.png", version: "26103002", date: "2026-10-30" }
      ],
      acceptance: { tests: "864 执行 / 864 通过（2026-11-01 用户终端全量）", screenshots: 4, docs: true, desktopVersion: "26103101" }
    },
    {
      id: "duplicate",
      order: 10,
      title: "查重页",
      nav: "查重",
      group: "tools",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B4"],
      sourceMocks: ["ff-duplicate-tab"],
      sourceNote: "无（ff-duplicate-tab 为独立确认稿）。",
      demo: { type: "static", src: "assets/frames/duplicate.jpg", frame: [900, 720] },
      responsibility: "查重页：重复文件分组、保留规则与废纸篓删除。",
      mustMatch: [
        "分组列表 270pt",
        "分组行 64pt",
        "窄栏 416 / 宽栏 800",
        "默认移到废纸篓",
        "初始 / 扫描中 / 空结果三态"
      ],
      interactions: ["开始扫描", "按分组选择保留项", "单栏时切换到对比视图", "移到废纸篓"],
      states: ["初始", "扫描中", "结果分组", "空结果", "窄栏"],
      gaps: [
        "2026-11-01 审计：旧查重窗口已实现（DuplicateScanWindowController，历史真机扫描 14 组 32 文件）；not_started 指确认稿新查重页（分组列表 270pt）未实施。","未开始"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/DuplicateScanWindowController.swift", symbol: "DuplicateScanWindowController" },
        { path: "FlowFinder/FlowFinder/UI/DuplicateGroupView.swift", symbol: "DuplicateGroupView" },
        { path: "FlowFinder/FlowFinder/UI/DuplicatePreviewPanel.swift", symbol: "DuplicatePreviewPanel" }
      ],
      ledgerTags: ["查重", "重复文件", "废纸篓", "保留规则"],
      evidence: [],
      acceptance: { tests: "—", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "tasks",
      order: 11,
      title: "任务中心",
      nav: "任务中心",
      group: "tools",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B4"],
      sourceMocks: ["ff-pages-rest"],
      sourceNote: "来源 ff-pages-rest 内 task 面板。",
      demo: { type: "static", src: "assets/frames/tasks.jpg", frame: [900, 720] },
      responsibility: "任务中心：后台任务的进度、完成状态与撤销。",
      mustMatch: [
        "任务行 62pt",
        "任务中心是标签页",
        "进行中 / 全部两段",
        "每个任务有停止/撤销/查看动作"
      ],
      interactions: ["查看进行中任务", "停止任务", "撤销已完成任务", "查看失败项"],
      states: ["进行中", "全部", "任务完成", "任务失败"],
      gaps: [
        "2026-11-01 审计：任务中心控制器存在（TaskPanelWindowController），窗口可达性待复验；not_started 指标签页形态新设计未实施。","未开始"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/TaskPanelWindowController.swift", symbol: "TaskPanelWindowController" },
        { path: "FlowFinder/FlowFinder/UI/TaskCoordinator.swift", symbol: "TaskCoordinator" },
        { path: "FlowFinder/FlowFinder/UI/TaskProgressBar.swift", symbol: "TaskProgressBar" }
      ],
      ledgerTags: ["任务", "任务中心", "进度"],
      evidence: [],
      acceptance: { tests: "—", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "welcome-preview",
      order: 12,
      title: "欢迎 + 预览",
      nav: "欢迎+预览",
      group: "tools",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B5"],
      sourceMocks: ["ff-pages-rest"],
      sourceNote: "来源 ff-pages-rest 内 welcome / preview 面板。",
      demo: { type: "static", src: "assets/frames/welcome-preview.jpg", frame: [900, 720] },
      responsibility: "首次运行欢迎页与文件预览。",
      mustMatch: [
        "欢迎 pane 584pt",
        "欢迎三步进度点",
        "授权行显示已授权/授权",
        "预览图区 300pt",
        "空格关闭 / ⌘O 打开 / ⌥⌘I 简介"
      ],
      interactions: [
        "首次运行显示欢迎标签",
        "逐项授权文件夹",
        "空格关闭预览",
        "⌘O 打开、⌥⌘I 简介"
      ],
      states: ["欢迎-授权", "欢迎-完成", "预览-图片", "预览-空"],
      gaps: [
        "2026-11-01 审计：旧欢迎页已实现（OnboardingWindowController，帮助菜单可重开，J1-04）；not_started 指确认稿新设计（pane 584pt）未实施。","未开始", "欢迎页按占当前栏实现（不自动分栏）"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/OnboardingWindowController.swift", symbol: "OnboardingWindowController" },
        { path: "FlowFinder/FlowFinder/UI/QuickLookPreviewView.swift", symbol: "QuickLookPreviewView" },
        { path: "FlowFinder/FlowFinder/Model/FFToolTabPlacementPolicy.swift", symbol: "FFToolTabPlacementPolicy.placement" }
      ],
      ledgerTags: ["欢迎", "预览", "授权", "单栏", "分栏"],
      evidence: [],
      acceptance: { tests: "—", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "sheets",
      order: 13,
      title: "Sheets",
      nav: "Sheets",
      group: "tools",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B5"],
      sourceMocks: ["ff-pages-rest"],
      sourceNote: "来源 ff-pages-rest 内 batch / conflict sheet。",
      demo: { type: "static", src: "assets/frames/sheets.jpg", frame: [900, 720] },
      responsibility: "批量重命名与冲突处理的 sheet。",
      mustMatch: [
        "批量重命名 sheet 560×480",
        "冲突 sheet 420×280",
        "sheet 行高 38pt",
        "冲突三选：跳过/替换/保留两者"
      ],
      interactions: ["批量重命名预览", "选择冲突处理方式", "应用到所有冲突", "取消/确认 sheet"],
      states: ["批量重命名", "冲突", "应用到所有冲突"],
      gaps: [
        "2026-11-01 审计：旧冲突三选与批量重命名已实现（J2-04/J3-04）；not_started 指确认稿新 sheet 样式未实施。","未开始"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/BatchRenameWindowController.swift", symbol: "BatchRenameWindowController" },
        { path: "FlowFinder/FlowFinder/UI/ConflictResolver.swift", symbol: "ConflictResolver" },
        { path: "FlowFinder/FlowFinder/UI/FFModalSheet.swift", symbol: "FFModalSheet" }
      ],
      ledgerTags: ["Sheets", "批量重命名", "冲突", "sheet"],
      evidence: [],
      acceptance: { tests: "—", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "states",
      order: 14,
      title: "五种状态",
      nav: "五种状态",
      group: "tools",
      designStatus: "locked",
      implStatus: "not_started",
      batches: ["B5"],
      sourceMocks: ["ff-pages-rest"],
      sourceNote: "来源 ff-pages-rest 内 states 面板，覆盖空/无匹配/权限/只读/断线/部分失败。",
      demo: { type: "static", src: "assets/frames/states.jpg", frame: [900, 720] },
      responsibility: "空、无匹配、无权限、只读、断线与部分失败的统一状态页。",
      mustMatch: [
        "每种状态 = 图标 + 一句事实 + 一个下一步",
        "状态卡最小高 150pt",
        "状态图标 34pt",
        "空/无匹配/权限/只读/断线/部分失败均有独立文案"
      ],
      interactions: [
        "空文件夹提供新建入口",
        "无匹配提供清除筛选",
        "无权限打开系统设置",
        "断线提供重试连接"
      ],
      states: ["空文件夹", "无搜索结果", "无权限", "只读卷", "网络卷断开", "部分失败"],
      gaps: [
        "2026-11-01 审计：旧空态描述符已实现（FFPaneStateDescriptor，J5-05）；not_started 指状态卡新设计未实施。","未开始"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/FFErrorText.swift", symbol: "FFErrorText" },
        { path: "FlowFinder/FlowFinder/UI/FFPermissionGate.swift", symbol: "FFPermissionGate" },
        { path: "FlowFinder/FlowFinder/UI/FileListView.swift", symbol: "FileListView" }
      ],
      ledgerTags: ["状态", "空", "错误", "权限", "只读", "断线"],
      evidence: [],
      acceptance: { tests: "—", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "icons",
      order: 15,
      title: "图标体系",
      nav: "图标",
      group: "system",
      designStatus: "locked",
      implStatus: "in_progress",
      batches: ["B2", "B5"],
      sourceMocks: ["ff-icons"],
      sourceNote: "无（ff-icons 为独立确认稿）。",
      demo: { type: "static", src: "assets/frames/icons.jpg", frame: [900, 720] },
      responsibility: "SF Symbols 单一图标体系与动作到符号的映射。",
      mustMatch: [
        "58 个动作符号实机存在",
        "0 个自绘图标",
        "同一动作只用一个符号",
        "SF Symbols 单一来源"
      ],
      interactions: [
        "工具栏/侧栏/文件类型统一使用 SF Symbols",
        "同一动作只映射一个符号",
        "空态图标与动作图标同源"
      ],
      states: ["工具栏", "侧栏", "文件类型", "空态"],
      gaps: [
        "2026-11-01 审计：底坞工具簇按钮图标白底白图对比度极低（zoom-corner 实测），用户无法辨认工具——修复批次 P1。","图标替换进行中"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/FFIcon.swift", symbol: "FFIcon" },
        { path: "FlowFinder/FlowFinder/UI/FFChromeIcon.swift", symbol: "FFChromeIcon" },
        { path: "FlowFinder/FlowFinder/UI/FFStandardLocationIcon.swift", symbol: "FFStandardLocationIcon" }
      ],
      ledgerTags: ["图标", "SF Symbols", "Lucide", "Phosphor", "统一"],
      evidence: [],
      acceptance: { tests: "864/864（2026-11-01 全量；663 为 B3 当轮历史值）", screenshots: 0, docs: true, desktopVersion: "26102804" }
    },
    {
      id: "motion-tokens",
      order: 16,
      title: "动效与令牌",
      nav: "动效令牌",
      group: "system",
      designStatus: "locked",
      implStatus: "in_progress",
      batches: ["B2", "B5"],
      sourceMocks: ["ff-motion"],
      sourceNote: "确认依据：ff-motion + 各确认稿令牌值（已确认）。",
      demo: { type: "live", src: "assets/demos/token-preview.html", frame: [900, 720] },
      responsibility: "动效时长、曲线与设计令牌面板。",
      mustMatch: [
        "形变标准 0.36s",
        "减少动态 0.12s ease",
        "弹性曲线 cubic-bezier(.34,1.56,.64,1)",
        "行高 36/40/44 与 30/34/38",
        "圆角 12 / 27 / 9"
      ],
      interactions: [
        "切换 0.2s/0.36s 候选",
        "勾选减少动态效果",
        "拖动令牌滑块实时预览",
        "导出令牌 JSON（待记录）"
      ],
      states: ["标准 0.36s", "快速 0.2s", "减少动态 0.12s", "令牌面板"],
      gaps: ["令牌面板未开始", "深色逐屏未验"],
      codeMap: [
        { path: "FlowFinder/FlowFinder/UI/FFVisualTokens.swift", symbol: "FFVisualTokens" },
        { path: "FlowFinder/FlowFinder/UI/FFVisualTokens.swift", symbol: "FFSizePreference" },
        { path: "FlowFinder/FlowFinder/UI/DesignTokens.swift", symbol: "DesignTokens" }
      ],
      ledgerTags: ["动效", "令牌", "时长", "曲线", "行高"],
      evidence: [],
      acceptance: { tests: "864/864（2026-11-01 全量；663 为 B3 当轮历史值）", screenshots: 0, docs: true, desktopVersion: "26102804" }
    }
  ],

  batches: [
    {
      id: "B0",
      title: "可靠性",
      status: "accepted",
      acceptance: "误报超时为 0；撤销不误删；双→单不丢标签",
      moduleIds: []
    },
    {
      id: "B1",
      title: "壳与标签",
      status: "accepted",
      acceptance: "侧栏/顶栏/标签条玻璃；工具标签落栏规则正确",
      moduleIds: ["main-window", "tabs"]
    },
    {
      id: "B2",
      title: "主窗口",
      status: "in_progress",
      acceptance: "单/双栏、药丸三档、等高常量、动作移入",
      moduleIds: ["main-window", "tabs", "sidebar", "top-bar", "list", "grid", "dock", "icons", "motion-tokens"]
    },
    {
      id: "B3",
      title: "标签系统与智能文件夹",
      status: "accepted",
      acceptance: "xattr 读写、外部改名、SMB 降级、规则可撤销、智能文件夹 .savedSearch/Spotlight 结果页（2026-10-31 全量 863/861，2 条既有失败；/Volumes watcher 已接入）",
      moduleIds: ["tag-manager", "sidebar"]
    },
    {
      id: "B4",
      title: "查重与任务",
      status: "not_started",
      acceptance: "分组/保留规则/废纸篓/摘要/三态",
      moduleIds: ["duplicate", "tasks"]
    },
    {
      id: "B5",
      title: "设置/欢迎/预览/Sheets/状态",
      status: "not_started",
      acceptance: "无「好」；无英文直出；六种状态齐全",
      moduleIds: ["settings", "welcome-preview", "sheets", "states", "icons", "motion-tokens"]
    },
    {
      id: "B6",
      title: "可访问性/性能/回归",
      status: "not_started",
      acceptance: "AX/键盘/10k/60fps",
      moduleIds: []
    }
  ],

  decisions: [
    {
      id: "D-dock-geometry",
      moduleId: "dock",
      title: "底坞几何",
      status: "confirmed",
      confirmedOption: "confirmed",
      question: "药丸/卡片/预览常量按确认稿还是当前实现？",
      source: "2026-10-28 设计总稿 / MODULE-INVENTORY",
      options: [
        { id: "confirmed", label: "确认稿", values: "340 / 568 / 552 / 60 / 110", description: "保留两份确认稿原值，132 更宽、信息更松", preview: {kind:"dock",variant:"confirmed",frame:[600,230]} },
        { id: "current", label: "当前实现", values: "300 / 552 / 552 / 66 / 110", description: "与现有代码一致，但偏离确认稿 340/568", preview: {kind:"dock",variant:"current",frame:[600,230]} }
      ]
    },
    {
      id: "D-topbar-density",
      moduleId: "top-bar",
      title: "工具栏密度",
      status: "confirmed",
      confirmedOption: "single-row",
      question: "工具栏按 26pt 单行还是 30pt 两行 + 本栏范围选择器？",
      source: "ff-hero-scroll / ff-skeleton-direction",
      options: [
        { id: "single-row", label: "26pt 单行", values: "26pt · 单行 · 无本栏选择器", description: "更紧凑、贴近 hero-scroll", preview: {kind:"toolbar",variant:"compact",frame:[560,120]} },
        { id: "two-rows", label: "30pt 两行 + 本栏", values: "30pt · 两行 · 含本栏范围选择器", description: "信息更全但更重", preview: {kind:"toolbar",variant:"full",frame:[560,120]} }
      ]
    },
    {
      id: "D-tag-colors",
      moduleId: "tag-manager",
      title: "标签颜色",
      status: "confirmed",
      confirmedOption: "fixed-seven",
      question: "标签颜色用系统固定 7 色，还是 7 色 + 自定义映射？",
      source: "ff-tag-colors",
      options: [
        { id: "fixed-seven", label: "固定 7 色", values: "红橙黄绿蓝紫灰 + 名称，不允许自定义", description: "完全跟随 Finder", preview: {kind:"tags",variant:"fixed",frame:[560,140]} },
        { id: "seven-custom", label: "7 色 + 自定义", values: "系统 7 色 + 自定义取色映射", description: "表达更丰富，Finder 只能映射基础色", preview: {kind:"tags",variant:"custom",frame:[560,140]} }
      ]
    },
    {
      id: "D-meta-columns",
      moduleId: "list",
      title: "元信息列宽",
      status: "confirmed",
      confirmedOption: "fixed",

      question: "元信息列用定宽 168/138，还是随窗口自适应均分？",
      source: "ff-columns",
      options: [
        { id: "fixed", label: "定宽", values: "宽栏 168 / 窄栏 138", description: "列宽稳定", preview: {kind:"columns",variant:"fixed",frame:[560,200]} },
        { id: "adaptive", label: "自适应均分", values: "剩余宽度按列均分", description: "随窗口伸缩，可能漂", preview: {kind:"columns",variant:"adaptive",frame:[560,200]} }
      ]
    },
    {
      id: "D-grid-geometry",
      moduleId: "grid",
      title: "网格几何",
      status: "confirmed",
      confirmedOption: "b2-values",

      question: "112×124 / 间距 16 / 13 是否作为最终网格规格？",
      source: "B2 实现（缺独立确认稿）",
      options: [
        { id: "b2-values", label: "沿用 B2 实现", values: "112×124 / 间距 16 / 名称 13pt", description: "沿用 B2 实现", preview: {kind:"grid",variant:"112",frame:[560,200]} },
        { id: "pending-design", label: "等待设计确认", values: "不使用 B2 实现值，补独立确认稿后再定", description: "需先出确认稿", preview: {kind:"grid",variant:"pending",frame:[560,200]} }
      ]
    },
    {
      id: "D-dark-mode",
      moduleId: "main-window",
      title: "深色模式",
      status: "confirmed",
      confirmedOption: "per-page",

      question: "深色是否逐屏与浅色同等确认，还是首版只承诺浅色？",
      source: "2026-10-28 设计总稿",
      options: [
        { id: "per-page", label: "逐屏确认", values: "16 个模块逐屏确认深色，与浅色同等验收", description: "一致性好，工作量大", preview: {kind:"dark",variant:"dark",frame:[560,230]} },
        { id: "light-only", label: "仅浅色", values: "首版只承诺浅色，深色不纳入验收", description: "先收敛范围", preview: {kind:"dark",variant:"light",frame:[560,230]} }
      ]
    },
    {
      id: "D-single-pane-chrome",
      moduleId: "main-window",
      title: "单栏 chrome",
      status: "confirmed",
      confirmedOption: "hero-global",

      question: "单栏采用 hero-scroll 全局标签条，还是当前每栏标签条 + 两行工具栏？",
      source: "ff-hero-scroll / 当前实现",
      options: [
        { id: "hero-global", label: "全局标签条", values: "hero-scroll 方案：单栏全局标签条 + 单行工具栏", description: "贴合确认稿，需重构现有 chrome", preview: {kind:"chrome",variant:"hero",frame:[560,230]} },
        { id: "per-pane", label: "每栏标签条", values: "当前方案：每栏标签条 + 两行工具栏", description: "改动小，但与稿不一致", preview: {kind:"chrome",variant:"current",frame:[560,230]} }
      ]
    },
    {
      id: "D-welcome-placement",
      moduleId: "welcome-preview",
      title: "欢迎页单栏放置",
      status: "confirmed",
      confirmedOption: "occupy-current",

      question: "单栏打开欢迎页时占当前栏，还是自动分栏到另一栏？",
      source: "ff-pages-rest / FFToolTabPlacementPolicy",
      options: [
        { id: "occupy-current", label: "占当前栏", values: "在当前单栏打开，不自动分栏", description: "按 pages-rest 稿", preview: {kind:"welcome",variant:"occupy",frame:[560,200]} },
        { id: "auto-split", label: "自动分栏", values: "无欢迎标签时自动切成双栏放到另一栏", description: "与工具页规则一致但违背欢迎页例外", preview: {kind:"welcome",variant:"split",frame:[560,200]} }
      ]
    }
  ],

  archive: [
    {
      title: "右侧检查器",
      date: "2026-10-26",
      source: "ff-details-home",
      replacedBy: "底坞（dock）",
      link: "../mocks/ff-details-home.html"
    },
    {
      title: "132 卡同宽 340",
      date: "2026-10-28",
      source: "ff-pill-card-refine 方案 A",
      replacedBy: "132 卡 568 宽（方案 B）",
      link: "../mocks/ff-pill-card-refine.html"
    },
    {
      title: "旧设计总稿 v1",
      date: "2026-10-27",
      source: "FLOWFINDER-DESIGN-SPEC-v1.html",
      replacedBy: "设计仪表盘模块页",
      link: "../archive/FLOWFINDER-DESIGN-SPEC-v1.html"
    },
    {
      title: "旧交互原型 v3",
      date: "2026-10-27",
      source: "FLOWFINDER-PROTOTYPE-v3.html",
      replacedBy: "仪表盘 live demo",
      link: "../archive/FLOWFINDER-PROTOTYPE-v3.html"
    },
    {
      title: "旧交互原型 v1",
      date: "2026-10-28",
      source: "FLOWFINDER-PROTOTYPE-v1.html",
      replacedBy: "仪表盘模块页 + live demo",
      link: "../archive/FLOWFINDER-PROTOTYPE-v1.html"
    },
    {
      title: "旧交互原型 v2",
      date: "2026-10-28",
      source: "FLOWFINDER-PROTOTYPE-v2.html",
      replacedBy: "仪表盘模块页 + live demo",
      link: "../archive/FLOWFINDER-PROTOTYPE-v2.html"
    },
  ],

  terms: [
    {
      term: "模块页",
      definition: "仪表盘中一个功能模块的独立页面，含设计、实现、差距与台账。"
    },
    {
      term: "设计状态",
      definition: "模块设计稿的冻结程度：已冻结、待确认或已归档。"
    },
    {
      term: "实现状态",
      definition: "模块 V1 重设计页面的落地进度：未开始、进行中、已实现待验或验收通过。注意：这里的「未开始」只表示新设计页尚未实现，不代表该功能不存在——功能是否存在以 docs/STATUS-2026-10-31.md 为准。"
    },
    {
      term: "决策卡",
      definition: "对未定设计冲突做 A/B 1:1 对比并记录选择的卡片，确认前阻塞对应实现。"
    },
    {
      term: "冻结",
      definition: "设计稿经确认后不再改动的状态；冻结后才允许按规格恢复实现。"
    },
    {
      term: "证据",
      definition: "真机截图、测试日志或演示产物，存放在 assets/evidence/<module>/，用于证明实现状态。"
    },
    {
      term: "数据过期",
      definition: "data.js 的 lastSyncedCommit 或证据版本与当前 HEAD/桌面版本不一致时显示的状态。"
    },
    {
      term: "规格级一致",
      definition: "尺寸、间距、字号、颜色、圆角、文案、交互与动效参数与确认稿一致；仅允许系统玻璃折射与字体渲染差异。"
    },
    {
      term: "五件套验收",
      definition: "模块验收需同时具备设计演示、实现状态、差距清单、代码映射与证据五类信息。"
    },
    {
      term: "待记录",
      definition: "决策卡或令牌面板中已选择但尚未写回 data.js 的临时状态。"
    },
    {
      term: "批次",
      definition: "实现计划的分批单位 B0–B6，每条含验收口径与关联模块。"
    },
    {
      term: "台账条目",
      definition: "docs/REQUIREMENTS-LEDGER.md 中的一行历史记录，含日期、内容与关联模块。"
    }
  ]
};
