// 项目页数据：以 docs/HANDOVER.md 为唯一当前真相。
window.DASHBOARD_PROJECT = {
  generatedAt: '2026-10-31',
  source: 'docs/STATUS-2026-10-31.md（功能口径）+ docs/HANDOVER.md（架构与版本）',
  note: '旧 handover HTML 与历史交接文案已移除。功能是否存在、验证到哪一步以 STATUS 总账为准；本页保留架构、技术栈、版本与待办。',
  architecture: [
    { title: '客户端', body: 'Swift / AppKit，MVC + Coordinator；MainWindowController 负责窗口、侧栏、双栏与底坞装配。' },
    { title: '核心', body: 'Rust core 通过 C ABI FFI 提供目录枚举、搜索、去重、任务、设置与 SMB 能力。' },
    { title: '迁移策略', body: 'Strangler：B0–B6 分批移植，每批可回滚；过渡期 AppKit 与旧桥接层并存。' }
  ],
  stack: ['Swift / AppKit（部署目标 macOS 26.0）', 'Rust core + C ABI FFI', 'XCTest（Swift）+ cargo test（Rust）', 'Makefile + xcodebuild + 桌面副本自动部署'],
  versions: [
    { version: '0.8.0-b2 · 26102601', note: '最近 GitHub Release' },
    { version: '0.8.0 · 26103101', note: '当前桌面副本（B3 收口）' },
    { version: 'feat/v0.9-overhaul · f87d244', note: '当前分支（本地 ahead，未 push）' }
  ],
  features: [
    'B0 可靠性：撤销凭证、目录误删防护、双→单标签合并',
    'B1 壳与标签：macOS 26 玻璃壳、SF 导航图标、异构标签、设置工具标签',
    'B2 主窗口：密度、侧栏、标题区、列与网格、焦点底坞；B2-fix 展开卡片',
    'B3 标签系统：Finder 7 色 + xattr 单源、标签管理页、规则与撤销、外部改名同步（含 /Volumes）、SMB 会话降级',
    'B3 智能文件夹：标准 .savedSearch（XML + FinderInfo）、Spotlight 只读结果页、编辑器与搜索保存',
    '保真轮：240 卡 A、主窗口三件套（密度/玻璃/侧栏）'
  ],
  todos: [
    '【先做】在非沙箱终端复跑全量 XCTest 恢复可信基线（命令见 docs/STATUS-2026-10-31.md §8）；沙箱内 test runner 无法建立连接',
    '【先做】修 D1 详情栏展开态吞行：FlowFinderTests.swift:746 实际 6 行（应 >8）、FFDetailsBarV2Tests.swift:114 实际 5 行（应 8）；修完两条永久红灯消失，回归信号才可信',
    '【先做】真机走查 B3 四个从未被人眼看过的界面：标签管理页、规则编辑/预览、智能文件夹侧栏与编辑器、只读结果页；另需针对当前构建 26103101 本身补一次冒烟',
    '把 B1/B2/B3 补进 REQUIREMENTS.md 与 ACCEPTANCE.md（目前两份停在 2026-10-26，缺 129 个提交、29 个新源文件、22 个新测试文件）',
    'B3 标签管理页/规则页/智能文件夹深色与逐控件 AX 复核；/Volumes 外部改名端到端需 TCC 可移除宗卷授权',
    'B4 查重页 + 任务中心标签页（前置：以上基线、D1、B3 走查与文档补齐完成）',
    'B5 设置/欢迎/预览/Sheets/五状态/批量压缩',
    'B6 可访问性、10k 性能与回归',
    '设计仪表盘 v1：总览 + 16 模块 + 3 页 live 样板（已交付）；决策已对账清零'
  ]
};
