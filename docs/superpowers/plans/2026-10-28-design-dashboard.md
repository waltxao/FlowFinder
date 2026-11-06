# FlowFinder 设计仪表盘 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 把已确认的设计稿、开发进度、台账、项目交接与待确认决策合并为一个本地双击可打开、可操作、可校验的 SPA 设计仪表盘，并让它成为后续 UI/UX 实现的单一事实源。

**Architecture:** `docs/design/dashboard/` 下的纯静态 SPA（`index.html` + `assets/data.js` + hash 路由渲染器）。模块演示直接从 `ff-*` 原稿拆出独立 demo 页（iframe 隔离，保留原 DOM/CSS），仪表盘只负责导航、状态、差距、证据与决策；Node 脚本负责从 Markdown 抽取台账/项目页数据并做同步/过期检查。无服务、无网络、无外部 CDN。

**Tech Stack:** 原生 HTML/CSS/JS（ES2022，无框架）、Node.js 内置 `node:test` + `node:fs`（仅开发期脚本）、Chrome headless `--dump-dom` 作为烟测、`git` 做同步戳。

**Spec:** `docs/design/FLOWFINDER-DESIGN-SPEC-v1.html`（设计聚合稿）+ `docs/design/FLOWFINDER-PROTOTYPE-v3.html`（交互演示参考）+ `docs/superpowers/plans/2026-10-28-flowfinder-v1-b2-main-window.md`（已实现部分）。原始确认稿位于 `/Users/waltxao/.qoder-cn/app/chat-session-visualizations/0f8980f7-74b8-43b3-969e-8c06b2d8dc7c/visualizations/ff-*.html`，实施第一步必须复制进仓库。

## Global Constraints

- 设计为源：模块页的设计规格优先于当前实现；实现状态只描述事实，不反向修改设计。
- 规格级保真：尺寸/间距/字号/颜色/圆角/文案/交互/动效参数为硬约束；系统玻璃折射与字体渲染允许原生差异。
- 演示必须拆自 `ff-*` 原稿的 DOM/CSS，不得重画近似版。
- 双击 `index.html` 即可使用（file://），不得依赖 fetch 读取本地 JSON、不得依赖网络/服务器。
- 台账历史仍以 `docs/REQUIREMENTS-LEDGER.md` 为原文；仪表盘只读抽取，不二次编辑历史。
- 未确认决策必须显示为「阻塞」；确认前不恢复实现代码。
- 每次代码提交/设计决策必须同轮更新 `assets/data.js` 并跑 `node docs/design/dashboard/scripts/check-sync.mjs`。
- 全中文界面；无英文直出；无「好」等弱文案；文案纳入每页「必须一致」清单。
- 证据只存本地 `assets/evidence/<module>/`，不上传网络。
- 不 push；按任务本地提交。

---

## 文件结构

```
docs/design/
├── mocks/                          # 从 chat-session 复制进来的 ff-* 原稿（只读基准）
│   ├── ff-hero-scroll.html / ff-pill-card-refine.html / ff-240-content.html / ff-icons.html（共 21 份，完整清单见 MODULE-INVENTORY.md）
├── dashboard/
│   ├── index.html                  # SPA 壳 + 导航 + 页面挂载点
│   ├── assets/
│   │   ├── dashboard.css           # 仪表盘布局/主题（非设计演示）
│   │   ├── data.js                 # 唯一结构化数据源（window.DASHBOARD_DATA）
│   │   ├── app.js                  # hash 路由 + 渲染器
│   │   ├── demos/
│   │   │   ├── demo.css            # 共享演示样式（从原稿抽取，变量化）
│   │   │   ├── main-window.html    # 单/双栏 + hero + 底坞（live）
│   │   │   ├── sidebar.html        # 侧栏（live）
│   │   │   └── dock.html           # 54/132/240（live）
│   │   ├── frames/                 # 静态 1:1 帧（其余模块）
│   │   └── evidence/<module>/      # 真机截图、日志摘要
│   ├── data/
│   │   ├── ledger.json             # 由 Markdown 抽取生成
│   │   ├── project.json            # 由 HANDOVER.md 抽取生成
│   │   └── sync.json               # HEAD/桌面版本/生成时间
│   ├── scripts/
│   │   ├── extract-ledger.mjs
│   │   ├── extract-project.mjs
│   │   └── check-sync.mjs
│   └── tests/
│       ├── data.test.mjs
│       └── smoke.mjs
└── archive/                        # 旧 spec v1 / proto v1–v3（旧 handover HTML 已于 2026-10-31 移除）
```

---

## 模块清单（16 页，实施时逐项填入 data.js）

| # | id | 标题 | 设计来源稿 | 演示类型 | 当前设计状态 | 当前实现状态 | 批次 |
|---|---|---|---|---|---|---|---|
| 1 | `main-window` | 主窗口骨架 | ff-hero-scroll + ff-tabs-dualpane + ff-glass-scope | live | 待确认（chrome 差异） | 已实现待验 | B1/B2 |
| 2 | `sidebar` | 侧栏 | ff-glass-scope + ff-skeleton-direction | live | 待确认（胶囊/容量条） | 已实现待验 | B2 |
| 3 | `tabs` | 标签条与合并 | ff-tabs-dualpane + ff-merge-rule | live | 已冻结 | 已实现待验 | B1/B2 |
| 4 | `top-bar` | 顶部（工具栏/面包屑/大标题） | ff-hero-scroll + ff-skeleton-direction | live | 待确认（工具栏 26 vs 30） | 进行中 | B2 |
| 5 | `list` | 列表 | ff-columns + ff-rowheight | live | 待确认（元信息列宽） | 已实现待验 | B2 |
| 6 | `grid` | 网格 | 缺确认稿（B2 实现 112×124/16/13） | static | 待确认（缺稿） | 已实现待验 | B2 |
| 7 | `dock` | 底坞 | ff-dock-tiers + ff-glass-dock + ff-pill-card-refine + ff-240-content + ff-geometry-fix | live | 待确认（340/568/552 vs 300/552） | 进行中（132 未提交） | B2 |
| 8 | `settings` | 设置页 | ff-settings-tab | static | 已冻结 | 未开始 | B5 |
| 9 | `tag-manager` | 标签管理页 | ff-tag-manager-tab | static | 已冻结 | 未开始 | B3 |
| 10 | `duplicate` | 查重页 | ff-duplicate-tab | static | 已冻结 | 未开始 | B4 |
| 11 | `tasks` | 任务中心 | ff-pages-rest（task） | static | 已冻结 | 未开始 | B4 |
| 12 | `welcome-preview` | 欢迎 + 预览 | ff-pages-rest（welcome/preview） | static | 已冻结 | 未开始 | B5 |
| 13 | `sheets` | Sheets | ff-pages-rest（batch/conflict） | static | 已冻结 | 未开始 | B5 |
| 14 | `states` | 五种状态 | ff-pages-rest（states） | live | 已冻结 | 未开始 | B5 |
| 15 | `icons` | 图标体系 | ff-icons | static | 已冻结 | 部分 | B2/B5 |
| 16 | `motion-tokens` | 动效与令牌 | ff-motion + 各稿数值 | live（令牌面板） | 待确认（令牌值） | 部分 | B2/B5 |

---

## 数据结构（`assets/data.js`）

```js
window.DASHBOARD_DATA = {
  meta: {
    version: "1.0",
    updatedAt: "2026-10-28",
    lastSyncedCommit: "5199c29",
    desktopVersion: "26102804",
    sourceDocs: ["docs/HANDOVER.md", "docs/REQUIREMENTS-LEDGER.md"]
  },
  tokens: {
    rowHeight: { compact: [36, 30], standard: [40, 34], relaxed: [44, 38] }, // [single, dual]
    dock: { pillSingle: 340, pillDual: 180, card132Single: 568, card132Dual: 402,
            card240Single: 552, card240Dual: 402, preview132: 60, preview240: 110 },
    radius: { panel: 12, pill: 27, tag: 9 },
    motion: { standard: 0.36, reduce: 0.12, hero: 0.2 },
    glass: { card: "rgba(255,255,255,.72)→.48", sidebar: "rgba(255,255,255,.55)→.32" }
  },
  modules: [ /* 16 项，字段见下 */ ],
  batches: [
    { id: "B0", title: "可靠性", status: "accepted", acceptance: "误报超时为 0；撤销不误删；双→单不丢标签", moduleIds: ["main-window","tabs"] },
    { id: "B1", title: "壳与标签", status: "accepted", acceptance: "侧栏/顶栏/标签条玻璃；工具标签落栏规则正确", moduleIds: ["main-window","tabs","settings"] },
    { id: "B2", title: "主窗口", status: "in_progress", acceptance: "单/双栏、药丸三档、等高常量、动作移入", moduleIds: ["main-window","sidebar","top-bar","list","grid","dock","icons","motion-tokens"] },
    { id: "B3", title: "标签系统", status: "not_started", acceptance: "xattr 读写、外部改名、SMB 降级、规则可撤销", moduleIds: ["tag-manager"] },
    { id: "B4", title: "查重与任务", status: "not_started", acceptance: "分组/保留规则/废纸篓/摘要/三态", moduleIds: ["duplicate","tasks"] },
    { id: "B5", title: "设置/欢迎/预览/Sheets/状态", status: "not_started", acceptance: "无「好」；无英文直出；六种状态齐全", moduleIds: ["settings","welcome-preview","sheets","states"] },
    { id: "B6", title: "可访问性/性能/回归", status: "not_started", acceptance: "AX/键盘/10k/60fps", moduleIds: [] }
  ],
  decisions: [
    { id: "D-dock-geometry", moduleId: "dock", title: "底坞几何", status: "pending",
      question: "药丸/卡片/预览常量按哪套？", source: "2026-10-28 设计总稿",
      options: [
        { id: "confirmed", label: "确认稿", values: "340 / 568 / 552 / 60 / 110" },
        { id: "current", label: "当前实现", values: "300 / 552 / 552 / 66 / 110" }
      ] }
  ],
  archive: [ { title: "右侧检查器", date: "2026-10-26", replacedBy: "底坞", source: "ff-details-home" } ],
  terms: [
    { term: "模块页", definition: "仪表盘中一个功能模块的独立页面，含设计、实现、差距与台账。" },
    { term: "决策卡", definition: "对未定设计冲突做 A/B 1:1 对比并记录选择的卡片。" }
  ]
};
```

模块对象字段（全部必填）：

```js
{
  id: "dock",
  order: 7,
  title: "底坞",
  nav: "底坞",
  group: "window",              // window | tools | system
  designStatus: "pending",      // locked | pending | archived
  implStatus: "in_progress",    // not_started | in_progress | implemented | accepted
  batches: ["B2"],
  sourceMocks: ["ff-dock-tiers", "ff-pill-card-refine", "ff-240-content", "ff-geometry-fix"],
  demo: { type: "live", src: "assets/demos/dock.html", frame: [900, 720] },
  responsibility: "底部单坞：折叠药丸与 132/240 展开卡片，承载详情与选中动作。",
  mustMatch: ["药丸 340×54", "132 卡 568×132", "240 卡 552×240", "预览 60/110"],
  interactions: ["点击药丸/拉手循环 54→132→240", "仅焦点栏显示", "动作打开/复制/移动/更多"],
  states: ["未选择", "单选", "多选", "双栏焦点切换"],
  gaps: ["132 未提交", "动作行已回退"],
  codeMap: [{ path: "FlowFinder/FlowFinder/UI/ExpandableDetailsBar.swift", symbol: "applyTier/applyPreviewIconSize" }],
  ledgerTags: ["底坞", "药丸", "卡片", "dock"],
  evidence: [{ label: "26102804 展开卡片", path: "assets/evidence/dock/26102804-expanded.png", version: "26102804", date: "2026-10-28" }],
  acceptance: { tests: "663/663", screenshots: 1, docs: true, desktopVersion: "26102804" }
}
```

---

## 任务

### Task 1: 固化原稿与模块清单

**Files:**
- Create: `docs/design/mocks/*.html`（21 份）
- Create: `docs/design/dashboard/MODULE-INVENTORY.md`
- Test: `docs/design/dashboard/tests/data.test.mjs`（先建目录与占位测试文件）

**Interfaces:**
- Produces: `docs/design/mocks/` 下每份原稿；`MODULE-INVENTORY.md` 的 16 行模块清单（id/title/来源稿/演示类型）。

- [ ] **Step 1:** 复制原稿：
```bash
mkdir -p docs/design/mocks
cp /Users/waltxao/.qoder-cn/app/chat-session-visualizations/0f8980f7-74b8-43b3-969e-8c06b2d8dc7c/visualizations/ff-*.html docs/design/mocks/
```
- [ ] **Step 2:** 校验数量与关键文件存在：
```bash
ls docs/design/mocks/ff-hero-scroll.html docs/design/mocks/ff-pill-card-refine.html docs/design/mocks/ff-240-content.html
ls docs/design/mocks | wc -l   # 期望 21
```
- [ ] **Step 3:** 按上表写 `MODULE-INVENTORY.md`（16 行，字段完整）。
- [ ] **Step 4:** Commit：`docs(design): vendor confirmed mocks and module inventory`

### Task 2: 数据 schema 与校验器（TDD）

**Files:**
- Create: `docs/design/dashboard/assets/data.js`（初始：meta/tokens/16 模块骨架/7 批次/1 个决策/archive/terms）
- Create: `docs/design/dashboard/tests/data.test.mjs`
- Create: `docs/design/dashboard/scripts/validate-data.mjs`

**Interfaces:**
- Produces: `window.DASHBOARD_DATA`（浏览器）与 `validateData(data)`（Node 可复用）。
- 校验：16 个模块 id 唯一；status 枚举合法；batch id 合法；decision.moduleId 存在；demo.type 与 src 匹配；evidence 路径存在。

- [ ] **Step 1: 写失败测试**
```js
// tests/data.test.mjs
import test from 'node:test';
import assert from 'node:assert/strict';
import { loadData, validateData } from '../scripts/validate-data.mjs';

test('data.js passes schema validation', () => {
  const data = loadData();
  assert.equal(validateData(data).length, 0);
});
test('has exactly 16 modules with unique ids', () => {
  const data = loadData();
  assert.equal(data.modules.length, 16);
  assert.equal(new Set(data.modules.map(m => m.id)).size, 16);
});
test('every decision points at an existing module', () => {
  const data = loadData();
  for (const d of data.decisions) assert.ok(data.modules.some(m => m.id === d.moduleId), d.id);
});
```
- [ ] **Step 2:** `node --test docs/design/dashboard/tests/data.test.mjs` → FAIL（模块不存在）。
- [ ] **Step 3:** 实现 `data.js`（16 项，字段完整；文案可直接使用本计划模块表）与 `validate-data.mjs`：
```js
export function validateData(data) {
  const errors = [];
  const ids = new Set();
  for (const m of data.modules) {
    if (ids.has(m.id)) errors.push(`duplicate module ${m.id}`);
    ids.add(m.id);
    if (!['locked','pending','archived'].includes(m.designStatus)) errors.push(`${m.id} designStatus`);
    if (!['not_started','in_progress','implemented','accepted'].includes(m.implStatus)) errors.push(`${m.id} implStatus`);
    for (const b of m.batches) if (!data.batches.some(x => x.id === b)) errors.push(`${m.id} batch ${b}`);
    if (m.demo.type === 'live' && !m.demo.src.endsWith('.html')) errors.push(`${m.id} demo src`);
  }
  if (data.modules.length !== 16) errors.push('module count');
  return errors;
}
```
- [ ] **Step 4:** 测试通过。
- [ ] **Step 5:** Commit：`feat(dashboard): add structured data and schema validation`

### Task 3: SPA 壳与 hash 路由

**Files:**
- Create: `docs/design/dashboard/index.html`
- Create: `docs/design/dashboard/assets/dashboard.css`
- Create: `docs/design/dashboard/assets/app.js`
- Test: `docs/design/dashboard/tests/smoke.mjs`（Chrome headless dump-dom）

**Interfaces:**
- Routes: `#/overview`（默认）、`#/module/<id>`、`#/batches`、`#/ledger`、`#/project`、`#/archive`、`#/terms`。
- `app.js` 导出 `renderRoute()`（内部）、`window.__dashboardSelfTest()` 返回 JSON 字符串。

- [ ] **Step 1: 写失败烟测**
```js
// tests/smoke.mjs
import { execFileSync } from 'node:child_process';
const url = 'file://' + process.cwd() + '/docs/design/dashboard/index.html?selftest=1';
const dom = execFileSync('/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  ['--headless=new','--disable-gpu','--dump-dom',url], {encoding:'utf8'});
if (!dom.includes('data-selftest="ok"')) throw new Error('selftest failed');
if (!dom.includes('总览')) throw new Error('nav missing');
console.log('smoke ok');
```
- [ ] **Step 2:** 运行 → FAIL。
- [ ] **Step 3:** 实现壳：左侧固定导航（总览/模块分组/批次/台账/项目/归档/术语）+ 主内容区；`index.html` 引入 `data.js` → `app.js`；`?selftest=1` 时把 `__dashboardSelfTest()` 结果写入 `<pre data-selftest>`。
- [ ] **Step 4:** 运行烟测 → PASS。
- [ ] **Step 5:** Commit：`feat(dashboard): add SPA shell and hash router`

### Task 4: 总览页

**Files:** Modify `assets/app.js`, `dashboard.css`, tests/smoke.mjs

**Interfaces:**
- `renderOverview()` 产出：完成度环/条（按 16 模块 implStatus 加权）、批次状态条、待确认决策数、最近 5 条台账、数据过期 banner（`meta.lastSyncedCommit !== sync.json.head` 或 evidence.version ≠ desktopVersion）。

- [ ] **Step 1:** 烟测增加断言：DOM 含 `data-page="overview"`、`data-stat="modules-accepted"`、`data-banner="stale"` 仅在过期时出现。
- [ ] **Step 2:** 运行 → FAIL。
- [ ] **Step 3:** 实现 `renderOverview()`；权重：not_started=0、in_progress=.4、implemented=.75、accepted=1；分母 16。
- [ ] **Step 4:** 通过。
- [ ] **Step 5:** Commit：`feat(dashboard): add overview page`

### Task 5: 模块页 7 段模板 + 三段式

**Files:** Modify `assets/app.js`, `dashboard.css`；Create `assets/data.js` 中模块文案（逐项）。

**Interfaces:**
- `renderModule(id)` 依次渲染：职责与范围 / 设计目标（demo + 常量）/ 交互与状态 / 当前实现与证据 / 差距与待办 / 代码映射 / 相关台账。
- 设计/实现/差距使用 `data-slot="design|implementation|gaps"` 便于测试。

- [ ] **Step 1:** 烟测访问 `#/module/dock`，断言 7 个 `<section data-section="...">` 全部存在、`mustMatch` 条目数量 >0、相关台账非空。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现模板与 `ledgerForModule(id)` 过滤（先读空数组，Task 8 接入）。
- [ ] **Step 4:** PASS。
- [ ] **Step 5:** Commit：`feat(dashboard): render module pages with seven sections`

### Task 6: 决策卡（A/B + localStorage + 阻塞）

**Files:** Modify `assets/app.js`, `dashboard.css`, `assets/data.js`；Test `tests/data.test.mjs`、`tests/smoke.mjs`

**Interfaces:**
- `renderDecisionCard(d)` 输出两个 option 预览（live iframe 的 `?override=` 或静态帧），按钮 `data-decision="<id>" data-option="<id>"`。
- 选择写 `localStorage["ffdash:decision:<id>"] = optionId`；卡片显示「待记录」；模块页在 `designStatus === "pending"` 时实现状态显示「阻塞（待确认）」。
- `window.__exportDecisions()` 返回 JSON 数组 `{id,option,at}`（供我落 data.js）。

- [ ] **Step 1:** 烟测：点击 `data-decision="D-dock-geometry" data-option="confirmed"` 后，`localStorage` 有值，`data-card-state="pending-record"` 出现；`__exportDecisions()` 含该选择。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现点击委托与状态渲染。
- [ ] **Step 4:** PASS。
- [ ] **Step 5:** Commit：`feat(dashboard): add decision cards with local recording`

### Task 7: 令牌面板（实时调参）

**Files:** Modify `assets/app.js`, `dashboard.css`, `assets/data.js`; Create `assets/demos/token-preview.html`.

**Interfaces:**
- 滑块：行高（单/双）、药丸宽、132/240 卡宽、预览 60/110、圆角、动效时长。
- 改动写入 `#token-preview` 的 CSS 变量；显示「待记录」+ `__exportTokens()`。
- 不写回 data.js（由我落库）。

- [ ] **Step 1:** 烟测：把 `input[data-token="rowHeightSingle"]` 设为 42 并 dispatch `input`，iframe 内 `.row` 计算高度为 42px。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现 `bindTokenPanel()` 与 iframe `postMessage`（`{type:'tokens', values}`）。
- [ ] **Step 4:** PASS。
- [ ] **Step 5:** Commit：`feat(dashboard): add live token panel`

### Task 8: 台账抽取与模块映射

**Files:** Create `scripts/extract-ledger.mjs`, `data/ledger.json`, `assets/ledger-map.js`; Modify `assets/app.js`, tests/data.test.mjs.

**Interfaces:**
- `extract-ledger.mjs` 解析 `docs/REQUIREMENTS-LEDGER.md` 的 `| 日期 | 内容 |` 表格行 → `[{date, text, moduleIds[], batch?}]`，写入 `data/ledger.json`。
- 关键词映射表 `assets/ledger-map.js`：
```js
window.LEDGER_MAP = [
  { modules: ["dock"], keywords: ["底坞", "药丸", "卡片", "Dock"] },
  { modules: ["sidebar"], keywords: ["侧栏", "标签", "设备", "容量条"] },
  { modules: ["list"], keywords: ["列表", "行高", "列", "密度"] },
  { modules: ["tabs"], keywords: ["标签条", "合并", "MRU"] },
  { modules: ["settings"], keywords: ["设置"] },
  { modules: ["duplicate"], keywords: ["查重"] },
  { modules: ["tasks"], keywords: ["任务"] }
];
```
- 未命中 → `moduleIds: []`，时间线归「未分类」。
- 时间线默认 `date >= "2026-10-26"`；开关「显示全部历史」切换。

- [ ] **Step 1:** 测试：抽取结果至少 100 条；每条有 date/text；`2026-10-28` 的 B2 行包含 `dock` 或 `main-window` 映射。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现抽取与映射；`node scripts/extract-ledger.mjs --write`。
- [ ] **Step 4:** PASS；模块页显示相关台账。
- [ ] **Step 5:** Commit：`feat(dashboard): extract ledger and map entries to modules`

### Task 9: 项目页 + 批次页

**Files:** Create `scripts/extract-project.mjs`, `data/project.json`; Modify `assets/app.js`.

**Interfaces:**
- `extract-project.mjs` 从 `docs/HANDOVER.md` 抽取：架构/技术栈/版本历史/已实现/待办（按 `##` 标题分节）。**2026-10-31 更新：旧 `flowfinder-handover/flowfinder-handover.html` 已移除，不再作为补遗来源。**
- 项目页渲染这些节；版本区显示 `meta.desktopVersion`、当前 HEAD、最近 release。
- 批次页：手动 `batches` + 只读模块汇总（`moduleIds` 的 implStatus 计数），不计算批次状态。

- [ ] **Step 1:** 测试：`project.json` 包含 `architecture/stack/versions/features/todos` 五个非空数组；批次页每个 B 有状态与模块汇总。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现抽取与页面。
- [ ] **Step 4:** PASS。
- [ ] **Step 5:** Commit：`feat(dashboard): add project and batch pages`

### Task 10: 归档页 + 术语页

**Files:** Modify `assets/app.js`, `assets/data.js`; Move old drafts to `docs/design/archive/`.

**Interfaces:**
- 归档页列出：右侧检查器、132 同宽 340、旧 v3 原型；每条含日期/来源/替代项/链接。**2026-10-31 更新：旧 handover HTML 已移除，不再进入归档页。**
- 术语页渲染 `data.terms`（≥12 条：模块页、设计状态、实现状态、决策卡、冻结、证据、数据过期、规格级一致、五件套验收、待记录、批次、台账条目）。

- [ ] **Step 1:** 测试：归档 ≥4 条、术语 ≥12 条且无空定义。
- [ ] **Step 2:** FAIL。
- [ ] **Step 3:** 实现页面；移动旧文件：
```bash
mkdir -p docs/design/archive
git mv docs/design/FLOWFINDER-DESIGN-SPEC-v1.html docs/design/archive/ 2>/dev/null || mv docs/design/FLOWFINDER-DESIGN-SPEC-v1.html docs/design/archive/
mv docs/design/FLOWFINDER-PROTOTYPE-v1.html docs/design/archive/
mv docs/design/FLOWFINDER-PROTOTYPE-v2.html docs/design/archive/
mv docs/design/FLOWFINDER-PROTOTYPE-v3.html docs/design/archive/
# 2026-10-31：旧 handover HTML 已移除，原仓库外 flowfinder-handover/ 已移至 _archive/2026-10-31/
```
- [ ] **Step 4:** 验证归档页链接全部可打开（file 存在）。
- [ ] **Step 5:** Commit：`docs(design): archive superseded drafts and add glossary`

### Task 11: 主窗口 demo（原稿拆解）

**Files:** Create `assets/demos/main-window.html`, `demo.css`, `demo.js`; Test `tests/smoke.mjs`.

**Interfaces:**
- 从 `docs/design/mocks/ff-hero-scroll.html` 复制 `.stage` 的 DOM/CSS（保留原类名前缀 `#vct2` → 改为 `#demo-main`，只替换根 id 与状态选择器），叠加 `ff-pill-card-refine`/`ff-240-content` 的底坞 DOM/CSS。
- 支持状态：单选/未选、单/双栏、54/132/240、滚动 0/200、浅/深色、五种状态；`window.__demoSelfTest()` 返回几何 JSON。
- 模块页 iframe 加载：`<iframe src="demos/main-window.html" width="900" height="720">`（双栏 1280）。

- [ ] **Step 1:** 烟测：加载 demo，断言 `.dock` 在 132 时为 568×132、240 为 552×240、单栏行高 40、双栏 34、hero 滚动后 32。
- [ ] **Step 2:** FAIL（文件不存在）。
- [ ] **Step 3:** 复制原稿并加状态控制；禁止重写样式值。
- [ ] **Step 4:** PASS。
- [ ] **Step 5:** Commit：`feat(demo): decompose main window mock`

### Task 12: 侧栏 demo

**Files:** Create `assets/demos/sidebar.html`; Modify demo.css.

**Interfaces:**
- 从 `ff-glass-scope.html` 的 `.side` 拆出 220pt 玻璃侧栏（品牌/收藏/位置/标签）；标签用 18pt 胶囊、设备行 44pt + 2pt 容量条；支持标签筛选、设备悬停高亮。
- `__demoSelfTest()` 断言侧栏 220、标签胶囊 18、设备行 44、容量条 2。

- [ ] **Step 1:** 烟测写断言 → FAIL。
- [ ] **Step 2:** 拆稿实现。
- [ ] **Step 3:** PASS。
- [ ] **Step 4:** Commit：`feat(demo): decompose sidebar mock`

### Task 13: 底坞 demo

**Files:** Create `assets/demos/dock.html`; Modify demo.css.

**Interfaces:**
- 从 `ff-pill-card-refine`（B）、`ff-240-content`（A）、`ff-geometry-fix` 拆出：54 药丸（340 单/180 双）、132 卡（568 单/402 双，预览 60/50，3 列 meta，顶行 4 动作，54 底栏）、240 卡（552/402，预览 110/90，2×2 字段 + 标签 + 说明，顶行动作，54 底栏无缩略图）。
- 点击药丸/拉手循环档位；`?override=current` 用 300/552/66 对比。
- `__demoSelfTest()` 断言三档尺寸/预览/动作数量。

- [ ] **Step 1:** 烟测断言 → FAIL。
- [ ] **Step 2:** 拆稿实现。
- [ ] **Step 3:** PASS。
- [ ] **Step 4:** Commit：`feat(demo): decompose dock mocks`

### Task 14: 其余 13 模块页骨架

**Files:** Modify `assets/data.js`, `assets/app.js`; Create `assets/frames/*.jpg`（从原稿 stage 截取，900 宽）.

**Interfaces:**
- 设置/标签管理/查重/任务/欢迎+预览/Sheets/状态/图标/动效等使用静态帧 + 常量 + 交互说明；缺少确认稿的模块（网格/工具栏）在 `designStatus: "pending"` 并生成决策卡。
- 每个模块页必须通过 Task 5 的 7 段断言。

- [ ] **Step 1:** 批量截图原稿 stage（Chrome headless，900 宽），存入 `assets/frames/`。
- [ ] **Step 2:** 填写 data.js 的 13 个模块对象（字段完整）。
- [ ] **Step 3:** 烟测遍历 16 个 hash 路由，断言每页 7 段与状态徽标。
- [ ] **Step 4:** Commit：`feat(dashboard): fill remaining module pages`

### Task 15: 证据、过期检查与同步流程

**Files:** Create `scripts/check-sync.mjs`, `data/sync.json`; Modify `assets/app.js`, `META` docs.

**Interfaces:**
- `check-sync.mjs`：
```js
import { execSync } from 'node:child_process';
import fs from 'node:fs';
const head = execSync('git rev-parse --short HEAD', {encoding:'utf8'}).trim();
const data = fs.readFileSync('docs/design/dashboard/assets/data.js','utf8');
const synced = data.match(/lastSyncedCommit:\s*"([0-9a-f]+)"/)[1];
const desktop = execSync('plutil -extract CFBundleVersion raw ~/Desktop/FlowFinder.app/Contents/Info.plist',{encoding:'utf8'}).trim();
const ok = head === synced;
fs.writeFileSync('docs/design/dashboard/data/sync.json', JSON.stringify({head, synced, desktop, checkedAt: new Date().toISOString()}, null, 2));
if (!ok) { console.error(`dashboard stale: synced ${synced} vs HEAD ${head}`); process.exit(1); }
```
- 首页/每页顶部显示「数据过期」条：`meta.lastSyncedCommit !== sync.head` 或任一证据 `version !== meta.desktopVersion` 时显示。
- 更新流程写入 `AGENTS.md`（或项目根 `CONTEXT.md`）与 `docs/HANDOVER.md`：每次提交后更新 data.js 的 meta/lastSyncedCommit、证据与差距，再跑 check-sync。

- [ ] **Step 1:** 测试：改动 data.js 的 lastSyncedCommit 为旧值，运行 check-sync 退出码 1；恢复后 0。
- [ ] **Step 2:** 实现脚本与 banner。
- [ ] **Step 3:** 在文档中写入流程。
- [ ] **Step 4:** Commit：`feat(dashboard): add sync and staleness checks`

### Task 16: 烟测扩展、验收与首版收口

**Files:** Modify `tests/smoke.mjs`, `docs/HANDOVER.md`, `docs/REQUIREMENTS-LEDGER.md`, `docs/design/dashboard/MODULE-INVENTORY.md`.

**Interfaces:**
- 烟测覆盖：总览、16 模块路由、批次、台账、项目、归档、术语；决策卡、令牌面板、demo 三页的 `__demoSelfTest`。
- 首版验收：3 页样板（主窗口/侧栏/底坞）完整；其余 13 页有设计帧、状态、差距、代码映射；过期检查通过；文档同步。

- [ ] **Step 1:** 运行 `node --test tests/` 与 `node tests/smoke.mjs` → 失败项列出。
- [ ] **Step 2:** 修复至全绿。
- [ ] **Step 3:** 用 Chrome 打开首版，截图总览/主窗口/侧栏/底坞，存入 `assets/evidence/dashboard/`。
- [ ] **Step 4:** 更新 HANDOVER/台账（新增「设计仪表盘 v1」行）与 `CONTEXT.md`/ADR。
- [ ] **Step 5:** Commit：`feat(dashboard): ship v1 skeleton with three sample modules`

---

## 未确认决策（首版必须以决策卡呈现，阻塞实现）

1. 底坞几何：340/568/552/60/110（确认稿）vs 300/552/66（当前）。
2. 工具栏密度：26pt 单行 vs 30pt 两行 + 本栏范围选择器。
3. 标签颜色：固定 7 色 vs 7 色 + 自定义映射。
4. 元信息列宽：定宽 168/138 vs 自适应均分。
5. 网格：112×124/16/13 是否最终（缺独立确认稿）。
6. 深色：是否逐屏与浅色同等确认。
7. 单栏 chrome：hero-scroll 全局标签条 vs 当前每栏标签条 + 两行工具栏（最大偏差）。
8. 欢迎页在单栏时是否特殊处理（占当前栏、不自动分栏）。

## 验收（仪表盘自身）

- `node --test docs/design/dashboard/tests/` 全绿。
- `node docs/design/dashboard/tests/smoke.mjs` 输出 `smoke ok`。
- `node docs/design/dashboard/scripts/check-sync.mjs` 退出码 0。
- 双击 `index.html` 可打开；16 模块路由均可达；3 页 live demo 可操作。
- 首版截图存入 `assets/evidence/dashboard/`，并同步 HANDOVER、台账、CONTEXT/ADR。
