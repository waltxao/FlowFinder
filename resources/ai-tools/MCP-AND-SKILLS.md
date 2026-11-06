# FlowFinder AI 资源清单（MCP / Skill / 插件）

> 整理日期：2026-10-22（第二十二轮 R-29 收尾时按用户要求入库）；**2026-10-23 增补**（R4 全量修复收尾时新增 `skills-2026-10-23/` 快照，见 §一·b 与 §三·b）；**2026-10-25 更新**（`flowfinder-docs-sync` 增加提交/推送/README 收口与真机 AX 坑；`flowfinder-xctest-batch-verification` 增加单测/修饰符/双栏搜索补充；证据目录 `docs/images/audit-2026-10-25-sidebar-search/` 含个人文件名，仅本地留存、未随仓库上传）；**2026-10-31 更新**（本轮使用/直接相关的 27 个 FlowFinder、macOS、设计、交付与 Skill 维护类 Skill 已整目录同步为 `skills-2026-10-31/`；新增 §一·d 当前快照与 §六「按任务选 Skill」接手指引；旧 `skills/` 与 `skills-2026-10-23/` 保留为历史快照）。
> 本目录 `resources/ai-tools/` 是本项目开发协作所用 AI 资源的**项目内快照**，便于交接与追溯。
> 运行时的权威来源仍是本机目录（见下表），此处为副本；更新副本时请整目录重新拷贝。

## 一、目录结构

```
resources/ai-tools/
├── MCP-AND-SKILLS.md        # 本清单 + 按任务选 Skill 指引
├── skills-2026-10-31/       # 2026-10-31 当前快照（27 个，源自 ~/.qoder-cn/skills/，本轮使用/直接相关）
├── skills/                  # 2026-10-22 历史快照（15 个，源自 ~/.qoder-cn/skills/）
├── skills-2026-10-23/       # 2026-10-23 历史快照（19 个，源自 ~/.qoder/skills/）
└── plugins/
    └── grillme-matt/0.1.0   # 拷问式开发工作流插件（源自 Qoder 插件缓存）
```

> 交接时优先使用 `skills-2026-10-31/`；`skills/` 与 `skills-2026-10-23/` 只用于追溯旧工作流。

### 一·b、`skills-2026-10-23/`（19 个，484 KB）

来源：`~/.qoder/skills/`（2026-10-22 前后为 FlowFinder 新写的运行时 Skill）。分三组：

**FlowFinder 专属（2 个）**

| Skill | 用途 / 本项目实测 |
|---|---|
| flowfinder-xctest-batch-verification | 全量 XCTest 分批串跑的隔离方案（/tmp 内置盘镜像 + 独立 Bundle ID + 按类分批 + 假绿识别）；R4 收口的 17 批 516 条即用它跑出 |
| flowfinder-desktop-copy-deploy | 桌面副本安全部署门禁（新鲜度/签名/备份/--apply + 实机取证脚本）；2026-10-23 部署 0.8.0-26102301 即用它完成 |

**macOS AppKit / CUA 审计与验证链（14 个）**

| Skill | 用途 |
|---|---|
| cua-macos-ui-audit | Computer Use 隔离副本全量 UI 审计（R4 审计的方法骨架） |
| macos-cua-isolated-ui-audit | 同上的轻量入口：锁屏/恢复/权限门/PID 归因 |
| appkit-stale-frame-layout-debug | 陈旧 frame 布局 bug 的系统化调试法（R-35 根因所属类别） |
| appkit-interaction-regression-testing | 交互回归（拖拽/手势/命中）实机取证 |
| appkit-drag-performance | 拖拽性能剖析 |
| appkit-ui-polish-implementation | UI 打磨改动的实现纪律 |
| appkit-visual-effect-verification | 玻璃/材质效果的视觉验证 |
| macos-appkit-ui-verification / macos-native-ui-verification | AppKit 真机验证的两级流程 |
| macos-cua-session-recovery / macos-cua-lock-and-launch-recovery / macos-computer-use-lock-recovery | CUA 会话卡死/锁屏/启动失败的恢复 |
| xctest-host-isolation / macos-xctest-isolation | 测试宿主隔离（Bundle ID 冲突、单实例提示） |
| xcode-swift-delivery-loop | Swift 交付闭环（构建→测试→落包） |

**流程类（3 个）**

| Skill | 用途 |
|---|---|
| visual-requirement-confirmation | 可视化逐项确认（一次一问）——UI 方案对比稿的既定协议 |
| third-party-audit-triage | 外部审计/他人报告的三方校验（Confirmed/环境产物分类口径） |
| （其余同组 superpowers 见 `skills/superpowers`） | 本轮 R4 修复全程走 TDD（先红后绿），R4-32 回归测试即按此写出 |


### 一·c、2026-10-25 更新（2 个 FlowFinder 专属 Skill）

| Skill | 本次更新 |
|---|---|
| flowfinder-docs-sync | 增加「提交、推送与 README」段：fetch/差异审阅/显式路径 add/分组提交/大文件与密钥检查/推送后回写哈希/README 徽章与 Release 资产核对/技能副本同步；增加「真机验证补充」：CGEvent 修饰符复位、双栏搜索语义、临时收藏右键清理、详情栏残留已知问题 |
| flowfinder-xctest-batch-verification | 增加 2026-10-25 补充：单测不等于全量基线、Command 修饰符残留复位、真机会话禁用 `make swift-test`、双栏搜索先设范围再输入 |

### 一·d、`skills-2026-10-31/`（当前快照，27 个，988 KB）

来源：`~/.qoder-cn/skills/`（2026-10-31 运行时）。每个目录均与运行时副本 `diff -rq --exclude='.DS_Store'` 一致（27/27 通过）。

**FlowFinder 专属（5 个）**

| Skill | 用途 / 何时用 |
|---|---|
| flowfinder-docs-sync | 每次代码/测试/版本/设计决策变更后，同轮更新台账与交接；收尾、发版、交接触发 |
| flowfinder-sdd-build-isolation | SDD/子代理多任务实施：只用 xcodebuild（-target + SYMROOT/OBJROOT），禁用 `make build` 与 `make swift-test`；新源/测试目标注册 |
| flowfinder-ledger-claims-audit | 台账/R4 声称与当轮实测逐条对账，输出「冲突 / 成立 / 未验」三段 |
| flowfinder-handover-baseline-audit | 接手/交接前只读体检：分支、桌面副本、证据、文档旧数字、镜像隔离 |
| flowfinder-live-ui-regression | 收藏复点、清空搜索 Return 两条导航缺陷的真机复跑闭环 |

**macOS / AppKit 验证与取证（7 个）**

| Skill | 用途 / 何时用 |
|---|---|
| macos-app-ui-verification | 已运行 App 截图、像素测量、坐标点击、窗口遮挡/TCC 阻塞取证 |
| macos-isolated-app-ui-verification | 独立 Bundle ID 临时副本、canonical PID、AX 几何 + 窗口截图、偏好恢复 |
| macos-appkit-ui-testing | AppKit 布局回归 XCTest 编排 + 20 轮压力 + 实机验收 |
| appkit-layout-tdd | AppKit 布局改动的红绿 TDD、只读帧快照与纯几何断言 |
| macos-bundle-id-isolation-verification | 核对产物 Info.plist / codesign / lsappinfo，验证 Bundle ID 隔离是否真实 |
| macos-app-crash-hang-forensics | `.ips` 抢救、UUID 对齐、`atos` 符号化、`sample` 区分卡死与阻塞 |
| macos-app-crash-ips-triage | `.ips` faultingThread / usedImages 对齐与 2/2 复现 |

**设计 / 视觉 / 图标（4 个）**

| Skill | 用途 / 何时用 |
|---|---|
| visual-confirmation-loop | 真实比例、可切换状态的 HTML 对比稿；每轮只问一个问题 |
| visual-confirmation-tdd-loop | 视觉/行为取舍 → 对比稿 → 冻结 → 失败测试 → 真机取证 → 文档同步 |
| layered-product-redesign | 全产品重设计：L0 UI → L1 架构 → L2 功能 → L3 图标 → L4 页面逐层锁定 |
| native-icon-library-migration | SF Symbols + Phosphor 图标迁移、名称校验、缓存/fallback、联系表回归 |

**交付 / 审计 / 流程（7 个）**

| Skill | 用途 / 何时用 |
|---|---|
| xcode-dated-build-number | `A.B.C-yymmddxx` 构建号：同日递增、跨日重置、make 接线与 UI 显示 |
| iteration-build-version-stamp | 每轮迭代构建戳：fixture、Make 恰好递增一次、最终 `.app` 核验 |
| feature-branch-github-release | 功能分支发 GitHub Release：`--target`、tag、资产、sha256、公开隐私 |
| requirement-docs-code-audit | 需求/台账/代码漂移审计，按旅程输出覆盖矩阵与 P0/P1/P2 |
| settings-wiring-audit | 只读审计设置项是否真正接线并改变行为（裸键/调用方/FFI/测试） |
| plan-code-hypothesis-validation | 计划内嵌代码按「待验证假设」执行：RED/反事实探针、裁定与 errata |
| web-access | 所有联网搜索、抓取、登录后操作的统一入口 |

**Skill 维护 / 会话取证（3 个）**

| Skill | 用途 / 何时用 |
|---|---|
| session-skill-update | 从来源会话创建/更新 Skill：有界读取、备份、diff/PyYAML/资源引用验证 |
| skill-update-evidence-loop | 从会话取证更新 Skill，并对 references 中的 HTML/JS 做静态检查与浏览器几何断言 |
| chat-session-evidence-verification | 只读核实会话证据，输出「已核实 / 与声称冲突 / 未读」三段式台账 |

**方法论（1 个）**

| Skill | 用途 / 何时用 |
|---|---|
| superpowers | brainstorming → writing-plans → TDD → subagent-driven-development → code review |

> **最近使用**：本轮（2026-10-31 交接数据/仪表盘同步）直接使用 `flowfinder-docs-sync`；B3 收口与验收链路涉及 `flowfinder-sdd-build-isolation`、`flowfinder-ledger-claims-audit`、`flowfinder-live-ui-regression`、`macos-app-ui-verification`、`macos-isolated-app-ui-verification`、`visual-confirmation-*`、`iteration-build-version-stamp`、`feature-branch-github-release` 与 `superpowers`。

## 二、MCP 服务（Qoder 会话内使用，无法以文件形式入库，仅登记）

| MCP | 在本项目中的用途 |
|---|---|
| node-repl（Computer Use） | 真机 UI 验证主力：AX 状态 diff、元素点击、按键（⌘Z 等）、截图；J3-10 双入口/执行/撤销走查即用它完成。**R4 轮实测补充**：本机被用户自有窗口完全遮挡时，CUA 置顶不可行，可靠取证只剩 `screencapture -x -o -l<windowID>`（窗口自身 surface）+ AX frame + 进程内 `cacheDisplay` 位图 |
| record-and-replay | 录制复现流程（侧栏/单双栏空白问题取证），事件流转 Skill |
| browser-use / chrome-devtools | 官网页面与外部调研的浏览器操作 |
| context7 | 第三方库文档查询（Swift/AppKit/Rust 相关） |
| builtin（会话管理） | 跨会话交接与子任务 |

## 三、历史快照（`skills/`，15 个，2026-10-22；仅供追溯）

| Skill | 用途 / 触发场景 |
|---|---|
| superpowers | 方法论框架：brainstorming → writing-plans → TDD → 子代理开发 → code review；每轮整改的流程骨架 |
| grillme-matt（见 plugins/） | 拷问式需求对齐、领域建模、to-spec/to-tickets/implement/TDD/code-review；一次一问协议来源 |
| macos-isolated-app-ui-verification | 独立 Bundle ID 临时副本真机验证（PID 定位、AX 几何 + screencapture -R、偏好恢复）；每轮真机验收的标准流程 |
| macos-app-ui-verification | 通用窗口截图与坐标纪律（与上一 skill 分工） |
| macos-appkit-ui-testing | AppKit 布局回归 XCTest 编排 + 实机验收（20 轮压测等） |
| appkit-layout-tdd | AppKit 布局 TDD 的本地约定 |
| visual-confirmation-tdd-loop | 可视化对比稿 → 一次一问 → SPEC/PLAN → 失败测试先行 → 真机取证 → 文档同轮同步的闭环（顶栏整改等轮次的实际流程） |
| visual-confirmation-loop | 上一 skill 的前身，仅存档对照 |
| flowfinder-docs-sync | 本项目专属：改代码必须同轮更新 REQUIREMENTS-LEDGER.md 与 HANDOVER.md |
| requirement-docs-code-audit | 需求文档与代码一致性审计（R-23 文档原位重写用过） |
| settings-wiring-audit | 设置接线审计（别只 grep 常量名，裸键/调用方/FFI/测试一起核） |
| xcode-dated-build-number | 版本号 `A.B.C-yymmddxx` 自动递增规则 |
| feature-branch-github-release | 功能分支 + GitHub Release（v0.8.0-b1 发布流程） |
| iteration-build-version-stamp | 迭代构建号烙印 |
| native-icon-library-migration | SF Symbols + Phosphor 图标库迁移（R19 Phase 1 用过） |
| web-access | 联网调研（图标库选型、外部资料） |

## 四、插件（`plugins/`）

| 插件 | 版本 | 说明 |
|---|---|---|
| grillme-matt | 0.1.0 | 完整拷贝（grill-with-docs / domain-modeling / to-spec / to-tickets / implement / tdd / code-review / dev-router）。`tdd` 与 `implement` 在 J3-10 等轮次实际驱动红绿循环 |
| superpowers | 6.3.0 | 当前快照见 `skills-2026-10-31/superpowers/`；历史快照 `skills/superpowers/` 仍保留。插件缓存未整拷，SKILL.md 与 references 均在 |

## 五、快照与运行时来源对照

| 资源 | 项目内路径 | 运行时来源 |
|---|---|---|
| **27 个 Skill（2026-10-31，当前）** | `resources/ai-tools/skills-2026-10-31/<name>/` | `~/.qoder-cn/skills/<name>/` |
| 15 个 Skill（2026-10-22，历史） | `resources/ai-tools/skills/<name>/` | `~/.qoder-cn/skills/<name>/` |
| 19 个 Skill（2026-10-23，历史） | `resources/ai-tools/skills-2026-10-23/<name>/` | `~/.qoder/skills/<name>/` |
| grillme-matt | `resources/ai-tools/plugins/grillme-matt/0.1.0/` | `~/.qoder-cn/plugins/cache/qoder-marketplace/grillme-matt/0.1.0/` |
| superpowers 插件完整缓存 | 未整拷（当前快照已含核心） | `~/.qoder/plugins/cache/qoder-marketplace/superpowers/6.3.0/` |

> 副本日期：**2026-10-31（当前）** / 2026-10-22 / 2026-10-23（历史）。Skill 会随插件更新演进，以运行时版本为准。
> 交接提示：优先把 `skills-2026-10-31/` 对应目录恢复为 `~/.qoder-cn/skills/<name>/`；历史快照只用于理解旧轮次工作流。

## 六、按任务选 Skill（接手指引）

| 你要做的事 | 首选 Skill | 配合 / 备注 |
|---|---|---|
| 改完代码/测试/版本/文档后收口 | `flowfinder-docs-sync` | 同轮更新台账与交接；只写当次实测数字 |
| 多任务 SDD / 子代理实施 | `flowfinder-sdd-build-isolation` | `superpowers`（writing-plans / subagent-driven-development / TDD） |
| 接手或交接前体检 | `flowfinder-handover-baseline-audit` | `flowfinder-ledger-claims-audit` |
| 台账/R4 声称逐条对账 | `flowfinder-ledger-claims-audit` | 先跑 /tmp 镜像基线，再真机取证 |
| 两条导航缺陷真机复跑 | `flowfinder-live-ui-regression` | `macos-app-ui-verification` |
| 真机 UI、像素、窗口遮挡、TCC | `macos-app-ui-verification` | `macos-isolated-app-ui-verification` |
| 隔离副本验收 / Bundle ID 隔离 | `macos-isolated-app-ui-verification` | `macos-bundle-id-isolation-verification` |
| AppKit 布局回归 | `macos-appkit-ui-testing` | `appkit-layout-tdd` |
| 崩溃 / 卡死取证 | `macos-app-crash-hang-forensics` | `macos-app-crash-ips-triage` |
| UI 方案取舍 / 视觉确认 | `visual-confirmation-loop` | `visual-confirmation-tdd-loop` |
| 全产品重设计 | `layered-product-redesign` | 逐层冻结，L0–L4 未过完不进入实现 |
| 图标体系迁移 | `native-icon-library-migration` | SF Symbols + Phosphor + 联系表回归 |
| 构建号 / 发布 | `xcode-dated-build-number` | `iteration-build-version-stamp`、`feature-branch-github-release` |
| 需求 / 设置审计 | `requirement-docs-code-audit` | `settings-wiring-audit` |
| 计划里含完整代码 | `plan-code-hypothesis-validation` | 先跑 RED/反事实探针，再按裁定实施 |
| 会话沉淀 / 更新 Skill | `session-skill-update` | `skill-update-evidence-loop`、`chat-session-evidence-verification` |
| 联网搜索 / 抓取 | `web-access` | 所有网络操作统一入口 |
| 任何开发流程 | `superpowers` | 头脑风暴 → 计划 → TDD → 子代理 → 评审 |

**最小必装集合（本机接手）**：`flowfinder-docs-sync`、`flowfinder-sdd-build-isolation`、`flowfinder-handover-baseline-audit`、`flowfinder-ledger-claims-audit`、`macos-app-ui-verification`、`macos-isolated-app-ui-verification`、`superpowers`。

**恢复方法**：

```bash
rsync -a resources/ai-tools/skills-2026-10-31/<name>/ ~/.qoder-cn/skills/<name>/
diff -rq --exclude='.DS_Store' ~/.qoder-cn/skills/<name> resources/ai-tools/skills-2026-10-31/<name>
```

**维护规则**：运行时 Skill 更新后，整目录重新拷贝到 `skills-2026-10-31/` 并跑上面的 `diff -rq`；不要只改副本。旧快照不删除，只标注历史。
