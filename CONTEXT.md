# FlowFinder 领域术语

- **设计仪表盘**：`docs/design/dashboard/index.html`，本地双击打开的设计与开发单一事实源。
- **模块页**：16 个功能模块各自一页，固定 7 段：职责/设计/交互/实现/差距/代码映射/相关台账。
- **设计状态**：`locked`（已冻结）/ `pending`（待确认）/ `archived`（已归档）。
- **实现状态**：`not_started` / `in_progress` / `implemented`（已实现待验）/ `accepted`（五件套验收通过）。
- **阻塞**：模块 `designStatus=pending` 或存在任一 `pending` 决策；阻塞期间不恢复实现。
- **决策卡**：未定冲突的 A/B 1:1 规格对比；点选只写 localStorage，标「待记录」，由维护者落 data.js/CONTEXT/ADR。
- **证据**：真机截图/测试摘要，存 `assets/evidence/<module>/`，版本与桌面副本不一致时显示过期。
- **数据过期**：`sync-data.js` 的 HEAD 与 data.js 最后提交不一致，或证据版本与桌面版本不一致。
- **规格级一致**：尺寸/间距/字号/颜色/圆角/文案/交互/动效参数为硬约束；系统玻璃折射与字体渲染允许原生差异。
- **五件套验收**：全量测试 + 真机截图 + 差距清零 + 台账/HANDOVER 同轮更新 + 记录桌面版本。
- **台账条目**：`REQUIREMENTS-LEDGER.md` 的表格行，按关键词映射到模块；未命中归「未分类」。
