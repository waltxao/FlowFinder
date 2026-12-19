<div align="center">

<img src="docs/images/app-icon.png" width="128" height="128" alt="FlowFinder Icon" />

# FlowFinder

**流方达** · macOS 原生文件管理器 — Swift & AppKit · Rust Core · 原生双栏

![Version](https://img.shields.io/badge/version-V0.8.1--Alpha-orange)
![Status](https://img.shields.io/badge/status-Technical%20Preview-red)
![Platform](https://img.shields.io/badge/platform-macOS-green)
![Swift](https://img.shields.io/badge/Swift-5.9+-F05138)
![Rust](https://img.shields.io/badge/Rust-2021+-DEA584)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

🌐 [官方网站](https://waltxao.github.io/FlowFinder/) · 📦 [下载 V0.8.1-Alpha](https://github.com/waltxao/FlowFinder/releases/tag/V0.8.1-Alpha) · 🧩 [插件适配指南](docs/PLUGIN-GUIDE.md) · 📖 [交接文档](docs/HANDOVER.md) · 📝 [变更日志](CHANGELOG.md)

**当前状态：** **`V0.8.1-Alpha` 技术预览** · 开源协议 **`GPL-3.0`** · **插件系统 SDK v1 已公开**

</div>

> ⚠️ **技术预览警告（必读）**
>
> 当前版本为 **`V0.8.1-Alpha` 技术预览测试版**，**使用过程中可能存在大量 bug**，部分功能仍在快速迭代中。请勿将其用于唯一重要的生产文件操作；测试前请务必做好备份。
>
> **macOS 首次打开提示**：本预览版尚未经过苹果官方 Developer ID 公证。下载解压并拖入「应用程序」后，如提示「无法验证开发者」，请右键打开，或在终端执行：
> ```bash
> xattr -cr /Applications/FlowFinder.app
> ```

> 🧩 **插件系统先公开**
>
> FlowFinder 现已公开 Plugin SDK v1 清单规范（`plugin.json`）、四大 UI 挂载点与权限白名单，欢迎提前验证并提交反馈：详见 **[插件适配指南（docs/PLUGIN-GUIDE.md）](docs/PLUGIN-GUIDE.md)**。

---

## 简介

FlowFinder（中文名：**流方达**）是一款专为 macOS 打造的原生文件管理器，采用 **Swift & AppKit** 构建用户界面，**Rust Core** 提供高性能后端引擎，通过 FFI（C ABI）实现跨语言调用。相较于前代 Tauri + React 版本，原生架构带来了 10-30 倍的目录读取性能提升、更低的内存占用，以及与 macOS Finder 一致的视觉和交互体验。

![FlowFinder 主界面](docs/images/app-window-main.jpg)

> 📌 以上为产品示意图（mockup），实际界面以最新版本为准。

### 核心亮点

- **纯原生 UI**：Swift & AppKit 构建，侧边栏与窗口边框使用系统亚克力材质，操作区为实体背景，贴近访达视觉
- **高性能 Rust Core**：getattrlistbulk 批量读取、BLAKE3 哈希、rayon 并行处理，性能远超 WebView 方案
- **Finder 级交互**：原生拖拽（同卷移动 / 跨卷复制 / Cmd 切换）、Quick Look 空格预览、双栏布局
- **跨面板文件操作**：一键复制 / 移动到对侧面板，文件夹可在对侧打开（⌘⇧C / ⌘⇧X）
- **APFS CoW 复制**：clonefile 零拷贝复制，APFS 卷内复制瞬时完成
- **标签与智能文件夹**：Finder 7 色 + 原生 xattr 单源、标签管理页、自动规则与历史撤销、FSEvents 外部改名同步；标准 `.savedSearch` 智能文件夹与 Spotlight 只读结果页
- **双视图**：列表视图（可拖列宽 + 排序）+ 网格视图（缩略图），跟随系统深浅色主题
- **可定制详情栏**：底部液态玻璃详情栏 54 / 132 / 240pt 三档，文件名与路径完整换行，图标 48–200pt 与右键预设
- **底栏工具簇**：查重、批量重命名、批量整理、任务中心按当前选中上下文出现，带任务注水进度与弹性开合
- **侧栏与搜索**：个人收藏、标签筛选、收藏右键操作；搜索范围支持本栏 / 含子目录 / 双栏

---

## 功能特性

### 文件浏览

| 功能 | 描述 |
|------|------|
| 双栏布局 | 左右独立导航，可拖拽分隔条调整比例 |
| 双行工具栏 | 后退 / 前进 / 上一级、面包屑、关键词搜索、排序分组、视图切换 |
| 双视图模式 | 表格视图（可拖列宽 + 点击排序）+ 网格视图（缩略图） |
| 文件详情栏 | 选中文件时底部显示缩略图、类型、大小、日期、标签等信息 |
| 跨面板操作 | 复制到对侧（⌘⇧C）、移动到对侧（⌘⇧X）、在对侧打开文件夹 |
| 原生右键菜单 | 打开、复制、剪切、粘贴、重命名、删除、新建文件夹 |
| 面板激活 | 点击任意空白区域即激活对应面板，无需键盘切换 |

### macOS 原生体验

- **原生材质**：侧边栏与窗口边框为系统亚克力，操作区为实体背景，自动跟随系统深浅色主题
- **Quick Look 预览**：QLPreviewPanel 原生浮动预览，空格键触发
- **混合缩略图引擎**：QLThumbnailGenerator + SQLite 缓存，P0/P1 双队列优先级调度
- **Spotlight 搜索**：NSMetadataQuery 异步搜索，收尾后一次性返回结果
- **FSEvents 实时监控**：文件系统变更自动刷新目录
- **getattrlistbulk 批量读取**：单次系统调用获取目录全部元数据
- **clonefile CoW 复制**：APFS 卷零拷贝文件复制
- **原生拖拽**：NSDraggingSource/Destination，同卷移动、跨卷复制、Cmd 键切换

### 侧边栏

- **个人收藏**：任意文件夹可拖拽添加到收藏夹
- **存储设备**：磁盘分组显示，自动排除系统隐藏卷，支持 SMB/UNC 网络挂载
- **标签管理**：标签颜色圆点标识，写入 macOS 原生标签属性
- **固定区段**：收藏夹和标签区段直接平铺显示（不可折叠）

### 重复文件检测

- **BLAKE3 哈希**：高速加密哈希，比 MD5 快 10 倍
- **三阶段检测**：按大小分组 → 部分哈希（头尾 4KB）→ 完整哈希确认
- **实时进度**：扫描进度实时回调，支持取消
- **安全删除**：移入废纸篓（可恢复），每组强制保留一个文件
- **SQLite 缓存**：基于 mtime 增量扫描，避免重复哈希计算

### 按类型自动打标签

- **规则引擎**：基于文件扩展名、类型、名称模式的自动标签生成（Rust Core 实现，完全离线）
- **macOS 原生标签**：标签写入 `com.apple.metadata:_kMDItemUserTags` binary plist 字符串数组，访达「显示简介」可直接看到
- **LLM 多模型**：OpenAI / Claude / Ollama 支持（规划中，当前未接入）

### 任务调度中心

- **统一汇总**：复制 / 移动 / 删除 / 查重 / 批量重命名的进度汇总
- **生命周期控制**：支持取消、重试、清除已结束任务
- **进度可视化**：实时进度条 + 当前文件显示
- 说明：Rust 任务调度器（暂停/恢复/优先级）尚未接入，当前不宣称这些能力

### SMB 网络共享

- **渐进式加载**：先加载文件骨架，异步获取元数据，批量推送
- **目录缓存**：LRU + TTL，前进 / 后退即时切换
- **批量文件操作**：rayon 并行池，进度实时回调
- **网络韧性**：30 秒健康检查 + 断连自动重连（指数退避 2s/5s/10s，最多 3 次）

---

## 性能对比

FlowFinder Native 相较于原 Tauri + React 版本有显著性能提升：

| 指标 | 原版（Tauri） | 新版（Native） | 提升 |
|------|--------------|----------------|------|
| 目录列表（冷） | ~15-30 ms | ~0.5-1.0 ms | **10-30x** |
| 目录列表（热） | ~5-10 ms | ~0.2-0.5 ms | **10-20x** |
| 内存占用 | ~50-100 MB | ~20-30 MB | **2-3x** |
| 启动时间 | ~2-3s | ~0.5s | **4-6x** |
| 二进制大小 | ~80-100 MB | ~15-20 MB | **5-6x** |

---

## 更新日志

### v0.8.0 Beta（2026-10-26 发布 b2；当前开发构建 2026-10-31）

> 完整逐轮记录见 [CHANGELOG.md](CHANGELOG.md)。最新 Release 为 [`v0.8.0-b2`](https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b2)（2026-10-26，构建 `26102601`）；当前开发构建 `0.8.0-26103101`，尚未发布；上一版 [`v0.8.0-b1`](https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b1)（2026-10-22，构建 `26102209`）。

**侧栏与搜索**
- 侧栏保留 个人收藏 / 位置 / 标签 三段；收藏右键支持 显示简介 / 在新标签页中打开 / 在新窗口中打开 / 上移 / 下移 / 从边栏中移除
- 修复：当前目录位于某收藏的子目录时，再单击该收藏无响应
- 修复：清空搜索后按 Return 误打开列表首项
- 搜索范围 本栏 / 含子目录 / 双栏；双栏时两侧输入同步、各自过滤

**详情栏与工具**
- 液态玻璃详情栏 54 / 132 / 240pt 三档，拉手或空白切换，图标 48–200pt
- 底栏工具簇按上下文显示 3/4/1 个文件工具；任务按钮带注水进度与弹性开合动画

**界面与本地化**
- 第四轮 UI/UX 审计修复：菜单契约、设置接线、对话框、主题与对比度、zh-Hans 本地化
- 标签新建 / 改色 / 删除；侧栏宽度拖动；列表 / 网格与显示设置

**B3 标签与智能文件夹（2026-10-30–31）**
- Finder 7 色 + 无色；标签库与标签管理页；自动规则、历史运行撤销；FSEvents 外部改名提示（含 `/Volumes`）；SMB/只读卷会话内可见
- 标准 `.savedSearch`（XML plist + FinderInfo）智能文件夹；侧栏区块、编辑器与搜索保存；Spotlight 只读结果页

**质量基线**
- XCTest 全量 **863 执行 / 861 通过 / 2 条既有失败**（2026-10-31，`/tmp/ff-final-full-regression.log`；失败为详情栏两条自 `3665842` 起的既有项）
- `SmartFolderTests` **94/94**；B3 新增 200 条（663→863）
- 自检 **153 + 20 轮布局压力 0 失败**（2026-10-24，未重跑）；Rust **206**（未重跑）
- 真机补验：六个收藏、侧栏拖宽、标签新建/改色/删除、收藏右键 6 项、双栏/本栏搜索（2026-10-25；本地取证，未随公开仓库上传）；B3 智能文件夹 UI/深色/AX 仍待补

### v0.7.6（2026-08-28）

> 发布后修复：AppKit 布局冲突清零 + 删除确认弹窗按钮可见性 + 查重删除后「浏览...」失效修复。完整清单见 [CHANGELOG.md](CHANGELOG.md)。

**界面稳定**
- AppKit 布局冲突日志清零：工具面板列宽、设备栏折叠、面包屑双高度、状态浮层按钮、标签区定高
- 删除确认弹窗按钮可见性修复（此前可能被裁出窗外）
- 查重删除完成后「浏览...」失效修复（sheet 会话正规化）

### v0.7.5（2026-08-14）

> 安全加固 + 独立 FTS5 内容索引 + 测试与发布基建。完整清单见 [CHANGELOG.md](CHANGELOG.md)。

**安全与数据保护**
- 批量重命名路径穿越修复：专用文件名校验（拒绝 `/`、`..`、绝对路径、控制字符、空名）
- 批量/整理操作冲突策略：目标已存在默认拒绝，不再静默覆盖
- FSEvents 生命周期状态化（starting/active/failed/stopped），启动失败可观察
- 去重扫描/搜索按实例独立取消

**性能与可靠**
- 独立 SQLite FTS5 内容索引：「内容包含」搜索改为后台可取消索引查询（断点续建、增量失效、损坏自愈）
- 删除/撤销/重做后台化，不再阻塞主线程
- 缓存并发修复（WAL + busy_timeout + 连接池）；空目录可缓存；缩略图清理节流
- 标签 + 搜索组合过滤取交集

**工程与测试**
- 可执行 Swift XCTest target（`make swift-test` 走 xcodebuild）
- FFI ABI/所有权锁定 + 符号三方对比
- 任务生命周期、fsevents 并发隔离等测试补齐

**界面**
- 主流程状态视图（加载/空/错误+重试/删除进度）
- 删除确认全入口统一；搜索面板结果详情与窗口位置记忆
- 主流程无障碍（VoiceOver/键盘/动态字体/reduced-motion）
- Pages 站响应式与可访问性修复

### v0.7.4（2026-08-09）

**核心引擎（Rust Core）**
- 文件监听重写：占位轮询 → 真实 FSEventStream（事件驱动 + 300ms 去抖，替换 1s 轮询）
- 路径安全防护接入：全部 12 个写操作入口（复制/移动/删除/重命名/批量/并行操作）通过 `path_guard` 校验，拒绝空路径、相对路径、`..` 逃逸与根目录操作
- 任务历史清理：新增 `ff_task_clear_history` FFI，「清除已完成」按钮真正生效
- 设置键名对齐：Rust `appearance.theme` 与 Swift `appearance_mode` 互通，主题双轨脱节修复

**文件浏览**
- 重命名拦截含 `/` 的文件名（防止跨目录移动导致文件"消失"）
- 标签筛选改为后台批量读取 xattr（大目录不再主线程卡顿）
- 搜索输入 300ms 防抖；快速输入不再触发并发搜索
- 删除失败项保留在选中集并展示失败文件名；多目录删除逐目录失效缓存

**搜索面板**
- 搜索竞态修复：旧查询迟到结果不再混入新查询（代次校验）
- 主题跟随修复：切换深色模式后搜索面板背景正确变色
- 「文件名包含 / 内容包含」筛选生效（内容搜索限文本类 ≤4MB 文件）
- 结果批量刷新（每 32 条），消除 O(n²) 逐条重载

**详情栏**
- 缩略图/工作区图标竞态守卫（`didReceiveThumbnail`）
- 多选汇总（目录大小 + 标签）后台计算，代次校验防过期覆盖
- 删除死代码（tagsField）；辅助类拆分为独立文件

**对话框**
- FFModalSheet 统一键盘交互：Enter 触发主按钮、Esc 取消、输入框自动聚焦
- 新建标签弹窗：观察者泄漏修复、颜色面板悬空 target 清理、展开第二行布局修正
- 标签选择器：药丸流式换行（标签多不再溢出截断）
- 连接服务器：不支持协议禁用「连接」按钮；用户名/密码 URL 编码

**设置**
- 设置页快捷键真实生效（shortcut_* → 主菜单 keyEquivalent，实时刷新）
- SettingsActionTarget 分区切换清理（字典无界增长泄漏修复）
- 设置键名集中到 FFUserDefaultsKeys

**其他**
- TaskPanel「清除已完成」真正清除任务历史（仅完成/失败，保留运行中）
- 重复扫描删除流程统一读取「不再询问」标志
- FFDebug 日志仅 DEBUG 编译生效 + 常驻句柄（release 零开销）
- 删除死代码 ProgressDialog
- 网格视图空格 QuickLook 增加 firstResponder 守卫（双面板不再误触发）
- 排序不再双重 reload；面板激活不再双重触发；选择器观察者 deinit 清理

---

## 下载与安装

### 系统要求

- **macOS** 12.0+（Apple Silicon / Intel）
- 无需额外运行时依赖

### 下载方式

前往 [`v0.8.0-b2` Release](https://github.com/waltxao/FlowFinder/releases/tag/v0.8.0-b2) 页面下载：

| 文件 | 说明 | 适用架构 |
|------|------|---------|
| `FlowFinder-0.8.0-b2.dmg` | DMG 安装镜像 | Apple Silicon |
| `FlowFinder-0.8.0-b2.zip` | ZIP 压缩包（含 .app） | Apple Silicon |
| `FlowFinder-0.8.0-b2.sha256` | 发布产物校验和 | — |

### 安装步骤

1. 下载 `.dmg` 或 `.zip` 文件
2. 若为 DMG：双击挂载，将 FlowFinder 拖入「应用程序」文件夹
3. 若为 ZIP：解压后直接双击运行，或拖入「应用程序」文件夹
4. 首次启动若提示「无法验证开发者」，前往「系统设置 → 隐私与安全性」点击「仍要打开」

> ⚠️ 当前为 0.8.0 Beta，建议先备份重要数据再试用。

---

## 架构设计

```
+--------------------------------------------------+
|  Swift & AppKit UI Layer                         |
|  - NSTableView / NSCollectionView                |
|  - NSSplitView 双栏布局                          |
|  - NSVisualEffectView 毛玻璃                     |
|  - QLPreviewPanel Quick Look                     |
|  - Spotlight NSMetadataQuery                     |
|  - NSDraggingSource/Destination 原生拖拽         |
+--------------------------------------------------+
                        |
                        | FFI (C ABI)
                        v
+--------------------------------------------------+
|  Rust Core Engine (cdylib)                       |
|  - bulk_read: getattrlistbulk(2) 批量读取        |
|  - scanner: FileEntrySkeleton + 元数据            |
|  - dedup_engine: 三阶段 BLAKE3 去重              |
|  - cow_copy: APFS copy-on-write 克隆             |
|  - dir_cache: LRU + TTL 目录缓存                 |
|  - task_scheduler: 统一任务调度                  |
|  - search_engine: 模糊匹配搜索                |
|  - sqlite_cache: 标签 / 缩略图持久化             |
|  - path_guard: 路径穿越防护                      |
|  - volumes: 卷管理                               |
+--------------------------------------------------+
```

### 技术栈

| 层 | 技术 | 版本 |
|----|------|------|
| UI 框架 | Swift & AppKit | 5.9+ |
| 后端引擎 | Rust（cdylib） | 2021 edition |
| 数据库 | rusqlite (bundled SQLite) | 0.32 |
| 哈希 | BLAKE3 + xxHash64 | - |
| 并行 | rayon | 1.10 |
| macOS 原生 | NSVisualEffectView / QLThumbnailGenerator / FSEvents / Spotlight | - |
| macOS 标签 | xattr + plist | - |

---

## 开发指南

### 环境要求

- **macOS** 12.0+（Apple Silicon 或 Intel）
- **Xcode** 15+（含 Swift 5.9+）
- **Rust** 1.75+（通过 `rustup` 安装）
- **Xcode Command Line Tools**（`xcode-select --install`）

### 快速开始

```bash
# 克隆仓库
git clone https://github.com/waltxao/FlowFinder.git
cd FlowFinder

# 一键环境配置（安装依赖、配置工具链）
make setup

# 构建全部（Rust Core + Swift 项目）
make build

# 开发模式运行
make run
```

### 手动构建

```bash
# 推荐：一条命令完成 Rust + Xcode Release 构建与 DMG 打包
bash scripts/package.sh

# 或分步手动构建（无 shared app scheme 时使用 -target）：
# 1. 构建 Rust Core 库
cd rust-core
cargo build --release

# 2. 构建 Swift 应用（-target 无需 shared scheme；若本地已有 shared scheme 也可用 -scheme）
cd ../FlowFinder
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project FlowFinder.xcodeproj \
             -target FlowFinder \
             -configuration Release

# 3. 产物位于 build/DerivedData/Build/Products/Release/FlowFinder.app
```

> `scripts/package.sh` 会同时生成 `build/FlowFinder-<版本>.dmg`；签名与公证参数见
> `scripts/package.sh` 顶部说明（无 Developer ID 时产 ad-hoc 本地签名）。

### 测试

```bash
# 运行全部测试
make test

# 仅 Rust 单元测试
make rust-test

# 仅 Swift 单元测试（XCTest，经 xcodebuild 运行）
make swift-test

# 集成测试
make integration-test

# 性能基准测试
bash scripts/benchmark.sh
```

> ⚠️ Swift 单元测试是 **XCTest**，必须通过 `xcodebuild test` 运行（`swift test`
> 无法运行 XCTest）。`make swift-test` 会自动定位 `/Applications/Xcode*.app`
> 并调用 `xcodebuild test -scheme FlowFinderTests`。手动等价命令：

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild test \
    -project FlowFinder/FlowFinder.xcodeproj \
    -scheme FlowFinderTests \
    -destination 'platform=macOS' \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
```

测试宿主 App 的 HOME 被 scheme 重定向到 `/tmp/flowfinder-test-home`（隔离测试，
避免扫描开发者真实的 iCloud 同步 `~/Desktop` / `~/Documents`，其 `getattrlistbulk`
元数据读取在 XCTest harness 下可能阻塞）。若未安装完整 Xcode（仅 Command Line
Tools），`xcodebuild` 不可用，Swift XCTest 无法运行 —— 这是环境限制，Rust 测试不受影响。

> ⚠️ `make swift-test` 会先结束正在运行的 FlowFinder 进程；运行前请保存工作。

**当前质量基线（2026-10-31）**

| 项 | 当次实测值 |
|---|---|
| XCTest 全量 | 863 执行 / 861 通过 / 2 条既有失败（2026-10-31，`/tmp/ff-final-full-regression.log`） |
| B3 智能文件夹 | `SmartFolderTests` 94/94 |
| 应用内自检 | 153 项 + 20 轮布局压力 0 失败（2026-10-24，未重跑） |
| Rust | 206 通过（未重跑） |
| Release 产物 | `0.8.0-26102601`：CFBundleShortVersionString 0.8.0 / CFBundleVersion 26102601；codesign 校验通过；DMG/ZIP sha256 校验 OK（2026-10-26） |

### 项目结构

```
FlowFinder/
├── rust-core/                    # Rust 核心引擎（cdylib）
│   ├── src/
│   │   ├── lib.rs                # 库入口
│   │   ├── ffi/                  # FFI 导出层
│   │   └── core/                 # 核心模块
│   │       ├── bulk_read.rs      # getattrlistbulk 批量读取
│   │       ├── scanner.rs        # 文件扫描 + 元数据
│   │       ├── dedup_engine.rs   # 三阶段重复检测
│   │       ├── cow_copy.rs       # APFS CoW 复制
│   │       ├── dir_cache.rs      # LRU 目录缓存
│   │       ├── task_scheduler.rs # 任务调度器
│   │       ├── search_engine.rs # 搜索引擎
│   │       ├── sqlite_cache.rs   # SQLite 持久化
│   │       ├── path_guard.rs     # 路径安全
│   │       └── volumes.rs        # 卷管理
│   ├── include/
│   │   └── ff_ffi.h              # C 头文件（FFI 接口）
│   └── Cargo.toml
├── FlowFinder/             # Swift Xcode 项目
│   ├── FlowFinder/
│   │   ├── App/                  # 应用入口
│   │   ├── Bridge/               # Swift ↔ Rust 桥接层
│   │   ├── Model/                # 数据模型
│   │   ├── UI/                   # UI 组件
│   │   │   ├── MainWindowController.swift
│   │   │   ├── FileListView.swift
│   │   │   ├── FileGridView.swift
│   │   │   ├── SidebarView.swift
│   │   │   ├── MainMenu.swift
│   │   │   └── ...
│   │   ├── Libraries/            # 编译后的 Rust 库
│   │   └── Resources/            # Info.plist
│   └── FlowFinder.xcodeproj
├── docs/                         # 文档
│   ├── images/                   # 官网截图与真机取证
│   ├── PRODUCT.md                # 产品定义与取舍顺序
│   ├── DESIGN-SPEC.md            # 视觉唯一规格
│   ├── ACCEPTANCE.md             # 验收口径
│   ├── REQUIREMENTS.md           # 按旅程组织的功能清单
│   └── HANDOVER.md               # 交接文档（先读这篇）
├── resources/ai-tools/           # AI Skill / MCP 快照（当前 skills-2026-10-31；指引见 MCP-AND-SKILLS.md）
├── scripts/                      # 构建、打包、桌面副本部署与集成测试
├── Makefile                      # 构建自动化
└── README.md
```

---

## 贡献指南

欢迎提交 Issue 和 Pull Request！请遵循以下规范：

1. **Issue**：提交 Bug 报告或功能请求时，请使用 Issue 模板并描述复现步骤
2. **Pull Request**：PR 标题遵循 Conventional Commits 规范（`feat:` / `fix:` / `docs:` / `refactor:`）
3. **代码风格**：Rust 使用 `cargo fmt` + `cargo clippy`，Swift 使用 SwiftFormat
4. **测试**：新增功能需附带单元测试，确保 `make test` 通过
5. **提交前**：运行 `make build && make test` 确保构建和测试通过

### 开发流程

```bash
# 1. Fork 并克隆仓库
git clone https://github.com/<your-username>/FlowFinder.git
cd FlowFinder

# 2. 创建功能分支
git checkout -b feat/your-feature

# 3. 开发并提交
git add . && git commit -m "feat: 添加新功能"

# 4. 推送并创建 PR
git push origin feat/your-feature
```

---

## 常见问题（FAQ）

### 安装与运行

**Q: 启动时提示「无法验证开发者」？**
A: 这是 macOS Gatekeeper 安全策略。前往「系统设置 → 隐私与安全性」，点击「仍要打开」即可。或使用 `xattr -cr /path/to/FlowFinder.app` 移除隔离属性。

**Q: 支持 Intel Mac 吗？**
A: 当前版本主要针对 Apple Silicon 优化。Intel Mac 理论可用，但未充分测试。后续版本将提供通用二进制。

**Q: 为什么最低系统要求是 macOS 13.0？**
A: 使用了 macOS 13+ 引入的 NSVisualEffectView 新材质和 QLThumbnailGenerator API。

### 功能与使用

**Q: 如何在双面板之间复制文件？**
A: 选中文件后，右键菜单选择「复制到另一面板」，或使用快捷键 ⌘⇧C。移动使用 ⌘⇧X。

**Q: 按类型自动打标签如何工作？会上传文件内容吗？**
A: 当前版本使用基于扩展名和文件类型的本地规则引擎生成标签，完全离线运行，不上传任何数据。LLM 多模型支持（OpenAI/Claude/Ollama）规划中，届时将仅发送文件名和扩展名，绝不发送文件内容。

**Q: 标签能与 macOS Finder 同步吗？**
A: 可以。标签写入 macOS `com.apple.metadata:_kMDItemUserTags` 扩展属性，在 Finder 中可见。

**Q: 重复文件检测支持网络驱动器（SMB）吗？**
A: 支持，但建议先启用目录缓存以提升性能。大目录扫描会触发哈希缓存机制。

### 开发相关

**Q: 为什么选择 Swift + Rust 而不是纯 Swift？**
A: Rust 提供更高效的系统级编程能力（BLAKE3、rayon 并行、零成本抽象），同时 Rust Core 可跨项目复用。Swift & AppKit 负责 UI 层以获得最佳原生体验。

**Q: Rust Core 如何被 Swift 调用？**
A: Rust 编译为 cdylib 动态库，通过 C ABI（FFI）暴露函数接口。Swift 侧通过 Bridging Header 调用。详见 `rust-core/include/ff_ffi.h`。

**Q: 如何参与开发？**
A: 先读 [交接文档](docs/HANDOVER.md)，里面写了架构地图、构建流程与已知债务。

---

## 路线图

| 阶段 | 状态 | 内容 |
|------|------|------|
| Phase 1: MVP | ✅ 完成 | 基础框架、文件操作、搜索、Quick Look |
| Phase 2: 增强 | ✅ 完成 | 重复检测、目录缓存、批量重命名 |
| Phase 3: 完善 | ✅ 完成 | 缩略图、设置面板、任务调度 |
| Phase 4: 收尾 | ✅ 完成 | 卷管理、双栏界面重构 |
| Phase 5: 稳定 | 🔄 进行中 | 跨面板操作、性能优化、0.6.0-alpha 发布 |
| Phase 6: 正式版 | ⏳ 待开始 | 全面测试、文档完善、1.0 发布 |

---

## 变更日志

详见 [CHANGELOG.md](CHANGELOG.md)。

## 重构历史

从 Tauri + React 到 Swift & AppKit 的重构过程记录在 Git 历史与 [CHANGELOG.md](CHANGELOG.md) 中。

## 从原版迁移

原版 FlowFinder（Tauri + React）已搁置，迁移说明请参阅 [FlowFinder-T 迁移文档](https://github.com/waltxao/FlowFinder-T/blob/main/MIGRATION.md)。

---

## License

GNU General Public License v3.0 (GPL-3.0) — 详见 [LICENSE](LICENSE) 文件。本项目包含 `STTextView`（GPL-3.0）等第三方开源组件。

---

<div align="center">

**[🌐 官方网站](https://waltxao.github.io/FlowFinder/)** · **[📦 下载](https://github.com/waltxao/FlowFinder/releases)** · **[📖 文档](docs/HANDOVER.md)** · **[🐛 报告问题](https://github.com/waltxao/FlowFinder/issues)**

Made with ❤️ for macOS

</div>
