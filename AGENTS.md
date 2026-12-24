# FlowFinder 原生工程

完整工作区中先读 ../AGENTS.md 并遵守 ../docs/交接/项目规则.md。每次决策及修改即时追加 ../docs/交接/决策与改动.md，每轮同步 ../docs 下的 PROJECT-LEDGER.md 和 FULL-PROJECT-LEDGER.md。仅有仓库副本时说明缺失的交接资料，在本地单独保留流水待合并。

开工核对 git status -sb、git log -1、工程版本和 CHANGELOG.md，保留既有差异。涉及 UI 先核对 Apple HIG 和官方 API、已确认设计及验收计划。使用 Makefile 的外置缓存与隔离测试环境。每次构建更新 CHANGELOG.md，写明日期、构建号、改动和实际验证结果。区分本地构建、桌面安装、提交、推送与发布。
