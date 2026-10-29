# ADR 0003：生成数据使用 JS 包装而非 JSON fetch

- 状态：已接受（2026-10-29）
- 背景：仪表盘要求双击 `index.html` 在 file:// 下可用；浏览器会拦截本地 JSON fetch。
- 决策：台账、项目页与同步戳生成 `window.DASHBOARD_LEDGER` / `DASHBOARD_PROJECT` / `DASHBOARD_SYNC` 的 JS 文件，由 `<script>` 加载；`sync-data.js` 为本地生成物，加入 .gitignore。
- 备选：本地 Node 服务（否决，失去双击即用）；内联进 data.js（否决，历史抽取会污染人工数据）。
- 代价：生成脚本需同时产出 JS；历史原文仍在 Markdown，避免二次编辑。
