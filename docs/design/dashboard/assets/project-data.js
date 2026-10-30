// 项目页数据：以 docs/HANDOVER.md 为当前真相，旧 handover HTML 仅补遗。
window.DASHBOARD_PROJECT = {
  generatedAt: '2026-10-30',
  source: 'docs/HANDOVER.md + flowfinder-handover/flowfinder-handover.html（补遗）',
  note: '旧 handover HTML 已于 2026-10-28 归档；本页只保留仍有效的架构、技术栈与版本信息。',
  architecture: [
    { title: '客户端', body: 'Swift / AppKit，MVC + Coordinator；MainWindowController 负责窗口、侧栏、双栏与底坞装配。' },
    { title: '核心', body: 'Rust core 通过 C ABI FFI 提供目录枚举、搜索、去重、任务、设置与 SMB 能力。' },
    { title: '迁移策略', body: 'Strangler：B0–B6 分批移植，每批可回滚；过渡期 AppKit 与旧桥接层并存。' }
  ],
  stack: ['Swift / AppKit（部署目标 macOS 26.0）', 'Rust core + C ABI FFI', 'XCTest（Swift）+ cargo test（Rust）', 'Makefile + xcodebuild + 桌面副本自动部署'],
  versions: [
    { version: '0.8.0-b2 · 26102601', note: '最近 GitHub Release' },
    { version: '0.8.0 · 26103003', note: '当前桌面副本（设计仪表盘工作区）' },
    { version: 'docs/design-dashboard', note: '设计仪表盘分支（本地，未 push）' }
  ],
  features: [
    'B0 可靠性：撤销凭证、目录误删防护、双→单标签合并',
    'B1 壳与标签：macOS 26 玻璃壳、SF 导航图标、异构标签、设置工具标签',
    'B2 主窗口：密度、侧栏、标题区、列与网格、焦点底坞；B2-fix 展开卡片',
    'B3 标签系统：Finder 7 色 + xattr 单源、标签管理页、规则与撤销、外部改名同步（含 /Volumes）、SMB 会话降级',
    '保真轮：240 卡 A、主窗口三件套（密度/玻璃/侧栏）'
  ],
  todos: [
    'B2 主窗口五块 + 网格 + 旧设置页深色走查已过；B3 标签与智能文件夹已落地（真机 UI 走查待补）；其余旧页随重设计做深色',
    'B3 标签管理页/规则页深色与逐控件 AX 复核；/Volumes 外部改名端到端需 TCC 可移除宗卷授权',
    'B3 智能文件夹（独立计划 docs/superpowers/plans/2026-10-30-b3-smart-folders.md）',
    'B4 查重页 + 任务中心标签页',
    'B5 设置/欢迎/预览/Sheets/五状态/批量压缩',
    'B6 可访问性、10k 性能与回归',
    '设计仪表盘 v1：总览 + 16 模块 + 3 页 live 样板（已交付）；决策已对账清零'
  ]
};
