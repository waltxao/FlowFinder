# FlowFinder 设计仪表盘 · 模块清单

本清单是设计仪表盘 16 个模块页的权威索引，字段与 `assets/data.js` 的模块对象一一对应（Task 2 起接入）。
所有设计演示必须拆自 `docs/design/mocks/` 下的 `ff-*` 原稿，不得重画近似版；原稿为只读基准，内容不得修改。

## 字段口径

- **id**：模块页 hash 路由 `#/module/<id>`，必须与 `data.js` 的 `modules[].id` 完全一致。
- **演示类型**：`live` = 可操作 demo（拆自原稿 DOM/CSS）；`static` = 1:1 静态帧 + 常量 + 交互说明。
- **设计状态**：`已冻结` / `已冻结（…）` / `缺稿`；任一处「已冻结」在确认前阻塞对应实现。
- **新设计实现状态**：`未开始` / `进行中` / `已实现待验` / `部分`（`部分` 指仅部分子项落地）。
- **缺稿说明**：该模块没有独立确认稿时，写明依据来源与已冻结点；`无` 表示有独立确认稿。

> **⚠️ 读这张表前必看（2026-10-31 修订）**
>
> 本表的「新设计实现状态」**只描述 V1 重设计页面的落地进度**，不描述功能是否存在。
> 例：`settings` 显示「未开始」，指的是**新版设置页**没做；旧设置页（`SettingsWindowController`，9 项接线）
> 早已实现并被 `REQUIREMENTS.md` J4-05 标为 ✅。`duplicate`、`tasks` 同理。
>
> 功能是否存在、验证到什么程度，一律以 **`docs/STATUS-2026-10-31.md`** 为准。
> 这张表回答「设计稿做到哪」，那张总账回答「东西能不能用」，两者不可互相替代。

## 模块清单（16 行）

| # | id | 标题 | 来源确认稿 | 演示类型 | 设计状态 | 新设计实现状态 | 批次 | 缺稿说明 |
|---|---|---|---|---|---|---|---|---|
| 1 | main-window | 主窗口骨架 | ff-hero-scroll + ff-tabs-dualpane + ff-glass-scope | live | 已冻结（chrome 差异） | 已实现待验 | B1/B2 | 无 |
| 2 | sidebar | 侧栏 | ff-glass-scope + ff-skeleton-direction | live | 已冻结（胶囊/容量条） | 已实现待验 | B2/B3 | 无 |
| 3 | tabs | 标签条与合并 | ff-tabs-dualpane + ff-merge-rule | live | 已冻结 | 已实现待验 | B1/B2 | 无 |
| 4 | top-bar | 顶部（工具栏/面包屑/大标题） | ff-hero-scroll + ff-skeleton-direction | live | 已冻结（工具栏 26 vs 30） | 进行中 | B2 | 无独立确认稿：工具栏密度只能由 ff-hero-scroll / ff-skeleton-direction 间接推导 |
| 5 | list | 列表 | ff-columns + ff-rowheight | live | 已冻结（元信息列宽） | 已实现待验 | B2 | 无 |
| 6 | grid | 网格 | 缺确认稿（B2 实现 112×124/16/13） | static | 已冻结（沿用 B2） | 已实现待验 | B2 | 缺独立确认稿：112×124/16/13 是否最终未定，须以决策卡呈现 |
| 7 | dock | 底坞 | ff-dock-tiers + ff-glass-dock + ff-pill-card-refine + ff-240-content + ff-geometry-fix | live | 已冻结（340/568/552 vs 300/552） | 进行中（132 未提交） | B2 | 无 |
| 8 | settings | 设置页 | ff-settings-tab | static | 已冻结 | 未开始 | B5 | 无 |
| 9 | tag-manager | 标签管理页 | ff-tag-manager-tab | static | 已冻结 | 已实现待验 | B3 | 无 |
| 10 | duplicate | 查重页 | ff-duplicate-tab | static | 已冻结 | 未开始 | B4 | 无 |
| 11 | tasks | 任务中心 | ff-pages-rest（task） | static | 已冻结 | 未开始 | B4 | 无 |
| 12 | welcome-preview | 欢迎 + 预览 | ff-pages-rest（welcome/preview） | static | 已冻结 | 未开始 | B5 | 无 |
| 13 | sheets | Sheets | ff-pages-rest（batch/conflict） | static | 已冻结 | 未开始 | B5 | 无 |
| 14 | states | 五种状态 | ff-pages-rest（states） | live | 已冻结 | 未开始 | B5 | 无 |
| 15 | icons | 图标体系 | ff-icons | static | 已冻结 | 部分 | B2/B5 | 无 |
| 16 | motion-tokens | 动效与令牌 | ff-motion + 各稿数值 | live（令牌面板） | 已冻结（令牌值） | 部分 | B2/B5 | 无 |

## 已固化原稿（27 份）

`docs/design/mocks/` 内共 27 份 `ff-*.html`，逐字节复制自确认稿目录，未做任何修改：

- `ff-240-content.html`
- `ff-architecture.html`
- `ff-columns.html`
- `ff-design-spec-summary.html`
- `ff-details-home.html`
- `ff-dock-tiers.html`
- `ff-duplicate-tab.html`
- `ff-geometry-fix.html`
- `ff-glass-dock.html`
- `ff-glass-scope.html`
- `ff-hero-scroll.html`
- `ff-icons.html`
- `ff-merge-rule.html`
- `ff-motion.html`
- `ff-pages-rest.html`
- `ff-pill-card-refine.html`
- `ff-proto-v1.html`
- `ff-proto-v2.html`
- `ff-proto-v3.html`
- `ff-rowheight.html`
- `ff-settings-tab.html`
- `ff-skeleton-direction.html`
- `ff-tabs-dualpane.html`
- `ff-tag-colors.html`
- `ff-tag-manager-tab.html`
- `ff-tag-sync.html`
- `ff-tool-tabs.html`

## 缺稿与已冻结摘要

- `grid`：无独立确认稿，网格尺寸 112×124 / 间距 16 / 圆角 13 仅存在于 B2 实现，须已冻结。
- `top-bar`：无独立确认稿，工具栏 26pt 单行 vs 30pt 两行 + 本栏范围选择器已冻结。
- `main-window`：单栏 chrome（hero-scroll 全局标签条 vs 每栏标签条 + 两行工具栏）为最大偏差，已冻结。
- `dock`：底坞几何 340/568/552/60/110（确认稿）vs 300/552/66（当前实现）已冻结；132 档实现未提交。
- `sidebar`：标签胶囊 / 容量条规格已冻结。
- `list`：元信息列宽（定宽 168/138 vs 自适应均分）已冻结。
- `motion-tokens`：动效与令牌值已冻结。
