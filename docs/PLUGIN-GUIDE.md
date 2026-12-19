# FlowFinder 插件适配指南（Plugin SDK v1 · 技术预览）

> ⚠️ **技术预览声明**：当前版本为 **`V0.8.1-Alpha`**，插件系统处于早期公开验证阶段，接口与沙盒边界仍可能调整，使用过程中可能存在大量 bug。欢迎提前尝试并提交反馈或 Issue。

本文档基于仓库当前真实源码整理：
- SDK 协议与清单校验：`FlowFinder/FlowFinder/Plugins/FFPluginSDK.swift`
- 插件发现与沙盒管理：`FlowFinder/FlowFinder/Plugins/FFPluginHostManager.swift`
- 官方内置插件注册中心：`FlowFinder/FlowFinder/Plugins/FFPluginRegistry.swift`
- 官方内置插件声明：`FlowFinder/FlowFinder/Plugins/FFBuiltinPlugins.swift`

---

## 1. 核心设计原则

1. **`plugin.json` 是唯一入口**：任何一个字段不合法，整份清单直接拒收，不做“尽力而为”的部分加载。
2. **严格路径沙盒**：`entry` 必须是插件目录根部的**单个文件名**，禁止绝对路径（`/`）、父目录跳转（`..`）与子目录分隔符。
3. **默认无网络**：当前只开放 `network.none`，平台尚未实现网络代理与配额，任何其他 `network.*` 权限一律拒绝。
4. **宿主统一渲染**：插件只返回结构化数据描述（标题、SF Symbol 图标名、键值对等），由 FlowFinder 主程序按统一液态玻璃与深浅色规范渲染，插件不得自带 CSS 或色值污染主界面。
5. **坏插件隔离**：目录扫描时单个坏插件只记录中文拒绝原因，不会拖垮其他插件或主窗口。

---

## 2. 插件安装目录

FlowFinder 默认扫描以下目录的一级子目录（忽略以 `.` 开头的隐藏目录）：

```text
~/Library/Application Support/FlowFinder/Plugins/
└── com.example.plugin.demo/
    ├── plugin.json
    └── plugin.wasm   (或对应的 XPC 入口文件)
```

---

## 3. 清单规范（`plugin.json`）

### 最小可用示例

```json
{
  "id": "com.example.plugin.image-info",
  "name": "图片元信息",
  "version": "1.0.0",
  "runtime": "wasm",
  "entry": "plugin.wasm",
  "slots": [
    "DockActionProvider",
    "DockInspectorWidget"
  ],
  "triggers": {
    "uti": ["public.png", "public.jpeg"],
    "minSelection": 1
  },
  "permissions": [
    "fs.read.selected",
    "network.none"
  ]
}
```

### 字段校验规则（逐项对应 `FFPluginValidator`）

| 字段 | 类型 | 必填 | 校验规则 |
|---|---|---|---|
| `id` | `String` | 是 | 反向域名格式，至少两段（如 `com.example.demo`），仅允许小写字母、数字、`.` 与 `-`，不可有空格或空段 |
| `name` | `String` | 是 | 非空显示名 |
| `version` | `String` | 是 | 严格三段数字版本号（如 `1.0.0`） |
| `runtime` | `String` | 是 | `"wasm"`（Rust 侧 Wasmtime 沙盒）或 `"xpc"`（独立 XPC 进程） |
| `entry` | `String` | 是 | 仅限插件目录根部单个文件名，禁止 `/` 与 `..` |
| `slots` | `[String]` | 是 | 至少声明 1 个合法挂载点（见 §4） |
| `triggers` | `Object` | 是 | 包含 `uti: [String]`（留空表示匹配所有类型）与 `minSelection: Int`（`>= 0`；`0` 表示不选中也可运行） |
| `permissions` | `[String]` | 是 | 仅允许白名单项（见 §5） |

---

## 4. 四大 UI 挂载点（`slots`）

| 挂载点标识 | 显示名称 | 协议 / 返回结构 | 约束 |
|---|---|---|---|
| `DockActionProvider` | 底坞动作 | `FFDockActionProviding` → `[FFDockActionDescriptor]` | 最多返回 **2 个**按钮（多余部分会被主程序截断） |
| `DockInspectorWidget` | 详情检查器 | `FFDockInspectorProviding` → `[FFInspectorRow]` | **仅单选生效**；多选时返回空数组，不支持 HTML |
| `WorkspaceToolCard` | 工作区工具卡 | `FFWorkspaceToolCardProviding` → `FFToolCardDescriptor?` | 融入卡片流作为标准异构卡片，最小宽 `300pt` |
| `RuleAndAISkillProvider` | 规则与 AI 技能 | `FFRuleAISkillProviding` → `[FFRuleNodeDescriptor]` | 声明节点所需权限，需与 `permissions` 对齐 |

### 上下文输入（`FFSelectionContext`）

主程序向插件传递最小必要上下文：
- `utiList: [String]` — 当前选中项的 UTI 类型列表
- `count: Int` — 当前选中数量
- `directoryPath: String` — 当前卡片所在目录
- `singleFileName: String?` — 单选时的文件名（**不含完整路径**，多选为 `nil`）

---

## 5. 权限白名单（`permissions`）

| 权限标识 | 说明 |
|---|---|
| `fs.read.selected` | 读取当前选中文件 |
| `fs.write.confirmed` | 写入文件（须经主程序确认，不可静默写盘） |
| `network.none` | 禁止联网（目前唯一允许的 `network.*` 值） |

---

## 6. 官方内置插件参考

FlowFinder 当前内置了 5 个可通过插件中心随时启停的官方插件（零重启生效，状态持久化）：

| ID | 名称 | 挂载位置 | 说明 |
|---|---|---|---|
| `builtin.terminal` | 内置终端 | 卡片头 · 底部抽屉 | 目录跟随当前卡片 |
| `builtin.dropStack` | 中转暂存篮 | 侧栏底部 | 多批文件先暂存再统一移动 |
| `builtin.dedup` | 重复文件查重 | 工具卡 · 搜索筛选 | BLAKE3 内容指纹查重 |
| `builtin.folderSync` | 双向目录同步 | 工具卡 · 顶栏入口 | 对比双目录差异并同步 |
| `builtin.tagRules` | 标签规则自动化 | 工具卡 · 搜索筛选 | 按规则自动写入原生标签 |

---

## 7. 当前已知限制（V0.8.1-Alpha）

- 目前已公开 **清单规范、校验器、目录扫描宿主、沙盒判定与四大槽位 Swift 协议**；
- 第三方 `.wasm` 与外部 `.xpc` 的动态运行时执行桥接仍在持续完善中；
- 所有涉及写盘的动作都必须走主程序确认流程（禁止绕过沙盒静默写入）；
- 欢迎在 [GitHub Issues](https://github.com/waltxao/FlowFinder/issues) 提交你的插件场景需求与兼容性反馈。
