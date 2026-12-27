<div align="center">

<img src="docs/images/app-icon.png" width="128" height="128" alt="FlowFinder Icon" />

# FlowFinder

**流方达** · 原生 macOS 卡片式文件工作台 — Swift / AppKit · Rust Core · Liquid Glass

![Status](https://img.shields.io/badge/status-Technical%20Preview-red)
![Platform](https://img.shields.io/badge/platform-macOS-green)
![Swift](https://img.shields.io/badge/Swift-5.9+-F05138)
![Rust](https://img.shields.io/badge/Rust-2021+-DEA584)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

🌐 [官方网站](https://waltxao.github.io/FlowFinder/) · 📦 [下载 V0.8.1-Alpha6](https://github.com/waltxao/FlowFinder/releases/tag/V0.8.1-Alpha6) · 🧩 [插件适配指南](docs/PLUGIN-GUIDE.md) · 📝 [变更日志](CHANGELOG.md)

**当前状态：** **`V0.8.1-Alpha6` 技术预览** · 开源协议 **`GPL-3.0`** · **插件系统 SDK v1 已公开**

</div>

> ⚠️ **技术预览警告（必读）**
>
> 当前版本为 **`V0.8.1-Alpha6` 技术预览测试版**，**使用过程中可能存在大量 bug**，部分功能仍在快速迭代中。请勿将其用于唯一重要的生产文件操作；测试前请务必做好备份。
>
> **首次打开**　本版未公证。请从本仓库 Releases 下载，校验安装包并阅读 [Apple 的安全打开说明](https://support.apple.com/zh-cn/102445)。

> 🧩 **插件系统先公开**
>
> FlowFinder 现已公开 Plugin SDK v1 清单规范（`plugin.json`）、四大 UI 挂载点与权限白名单，欢迎提前验证并提交反馈：详见 **[插件适配指南（docs/PLUGIN-GUIDE.md）](docs/PLUGIN-GUIDE.md)**。

---

## V0.8.1-Alpha6 · 目录深层体验、统一磨砂文件夹与社区安全修复

列表新增原位多级展开与单栏分栏视图，全场景统一为 FF 磨砂夹层文件夹外观，合入 `@WikG1018` 提交的 10 项安全与稳定性 PR（#100–#109），并完成一轮深浅色视觉打磨。

- **目录深度浏览与简介窗**：列表支持原位展开子目录、三档行距、列冻结与窄卡防裁切；单栏新增分栏视图与末栏预览；简介窗重构为可折叠分区并支持所有者 POSIX 权限编辑。
- **统一磨砂夹层文件夹与原位暂存篮**：列表、网格、分栏、空格预览、简介与暂存篮共用 FF 磨砂夹层图标，支持访达颜色/符号/Emoji 写回；侧栏暂存篮改为原位向上展开并支持拖动调高。
- **安全修复与视觉打磨**：侧栏拖放防覆盖与废纸篓保护、退出前跨窗口未保存草稿检查、暂存篮拖出原件身份校验、查重默认跳过 `.app`/`.framework` 包内资源，以及深色模式顶栏标签可读性、强调色环与空格预览 `Esc` 关闭等打磨。

完整改动与修复见 [变更日志（CHANGELOG.md）](CHANGELOG.md)。

---

## V0.8.1-Alpha5 · 菜单栏快捷浮窗、暂存篮与单行卡头

菜单栏新增常驻快捷浮窗，关掉主窗口后也能随手存取文件。打开时不抢前台焦点，把文件拖到菜单栏图标上会自动弹出暂存篮投放区。

- 浮窗内置「暂存篮」和「快捷目录」两个标签，暂存篮与主窗口实时同步，快捷目录可直接筛选并拖进微信、邮件等外部应用。
- 侧边栏暂存篮改为口袋样式和无箭角玻璃浮层，支持悬停预览、打包 ZIP 和分组移动；拖出时按操作自动判断，移动/删除后移出（`⌘Z` 可撤销），按住 `⌘` 或跨盘复制时保留。
- 目录卡头收成单行，按住 `⌥` 或开始拖拽时会展开上级路径供点击跳转和投放；同步加入三层视图偏好、七项分组和按文件逐项判断的混卷拖拽。

完整改动与修复见 [变更日志（CHANGELOG.md）](CHANGELOG.md)。

---

## V0.8.1-Alpha4 · 卡片总览与常用卡组

**⌘ ⇧ E** 打开总览。将参考目录、交付目录和工具一起存成卡组，下次可以整组在新窗口打开，也可以向上拖出其中一张，加入当前工作区。

![常用卡组预览 · SwiftUI 组件使用示例数据渲染](docs/images/alpha4-overview.png)

### 拖动方向速查

| 从哪里拖 | 向上 | 向下 |
| --- | --- | --- |
| 总览中的工作区卡片 | 多栏时拖至上沿，松手锁定到最左 | 拖至下沿，松手关闭可关闭的卡片 |
| 展开的常用卡组 | 拖出托盘，添加到工作区并保留收藏 | 拖出托盘，仅移除收藏，移除最后一张需确认 |

- 方向明确时提前显示边缘光晕。工作区卡片须到达对应边缘并松手才执行，横向排序时减少误提示。拖到卡组或加号上优先处理收藏。
- 单击收藏成员不再直接添加。关闭卡片和移除收藏均不会删除磁盘文件。

窗口足够宽时可开四栏。单栏不支持锁定。多栏中点击锁扣解锁，或同时按住至少 0.85 秒并拖动至少 96 点。更多窗口、侧栏与搜索修复见 [完整更新日志](CHANGELOG.md)。

## 操作示意（Alpha4 示例数据）

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/alpha4-group-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/images/alpha4-group-light.png" />
    <img src="docs/images/alpha4-group-light.png" alt="FlowFinder 常用卡组" width="100%" />
  </picture>
</p>

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/alpha4-add-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/alpha4-add-light.png" />
        <img src="docs/images/alpha4-add-light.png" alt="取出单张卡片" width="100%" />
      </picture>
      <sub><b>取出单张卡片</b>：上拖加入工作区，保留收藏</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/alpha4-lock-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/alpha4-lock-light.png" />
        <img src="docs/images/alpha4-lock-light.png" alt="锁定参考卡" width="100%" />
      </picture>
      <sub><b>锁定参考卡</b>：多栏时上拖至边缘锁定</sub>
    </td>
  </tr>
</table>

---

## 核心设计

FlowFinder（中文名：**流方达**）是一款原生 macOS 文件管理器，界面使用 **Swift / AppKit + SwiftUI**，底层文件操作与并发由 **Rust Core** 通过 C ABI（FFI）提供。不依赖 WebView，目标是尽量少干扰、操作可预期、响应够快。

- **侧边薄纸叠边卡片轨道**：按窗口宽度自动显示 1 至 4 张完整前景卡，其余卡片收至左右两侧作为磨砂叠边，避免残卡干扰；顶部药丸栏支持联动切换和拖拽排序。
- **Swift/AppKit + Rust Core 双核引擎**：原生液态玻璃（Liquid Glass）视觉与深浅色自适应；`getattrlistbulk` 批量读取、APFS `clonefile` 零拷贝克隆、BLAKE3 查重与 FSEvents 实时监听由 Rust 承担。
- **双模式预览与就地编辑**：空格键弹出居中 QuickLook 浮窗不打乱轨道；双击可在来源卡右侧展开独立预览/编辑卡，关闭后平滑回到来源位置。
- **5 个零重启官方内置插件**：内置终端抽屉、中转暂存篮、重复文件查重（BLAKE3）、双向目录同步、标签规则自动化，均可在插件中心一键启停、立即生效。
- **原生标签与智能文件夹**：直接读写 macOS 原生 `com.apple.metadata:_kMDItemUserTags` 扩展属性与标准 `.savedSearch` 智能文件夹，与系统访达双向互通。
- **本地优先 · GPL-3.0 开源**：全量路径穿越防护（`path_guard`）、离线规则引擎、0 遥测，完整源码以 GPL-3.0 协议公开。

---

## 插件系统先公开（Plugin SDK v1）

FlowFinder 已公开 **`plugin.json` 清单规范**、严格路径沙盒、权限白名单与四大标准 UI 挂载点。插件仅提交结构化数据，由宿主统一按原生液态玻璃与深浅色规范渲染，保证主界面体验一致。

| 挂载点标识 | 作用 | 约束 |
|---|---|---|
| `DockActionProvider` | 底部悬浮坞动作按钮 | 最多返回 2 个按钮 |
| `DockInspectorWidget` | 详情检查器键值行 | 仅单选生效，禁止自定义 HTML/CSS |
| `WorkspaceToolCard` | 工作区独立工具卡 | 融入主卡片轨道，最小宽 `300pt` |
| `RuleAndAISkillProvider` | 自动化规则与技能节点 | 权限需在清单中明确声明 |

- **当前开放权限白名单**：`fs.read.selected`、`fs.write.confirmed`、`network.none`（默认禁止联网，写盘必须经主程序确认）。
- **扩展扫描目录**：`~/Library/Application Support/FlowFinder/Plugins/`
- **完整开发文档**：详见 **[插件适配指南（docs/PLUGIN-GUIDE.md）](docs/PLUGIN-GUIDE.md)**。

---

## 下载与安装（V0.8.1-Alpha6）

系统要求为 macOS 26.0 或更高版本，使用 Apple Silicon 芯片。

前往顶部 **下载 V0.8.1-Alpha6** 链接（GitHub Releases `V0.8.1-Alpha6`）获取以下安装包：

| 文件 | 说明 | 适用架构 |
|---|---|---|
| `FlowFinder-0.8.1-Alpha6.dmg` | macOS 安装镜像（拖入「应用程序」） | Apple Silicon (arm64) |
| `FlowFinder-0.8.1-Alpha6.zip` | 压缩包（解压即得 `FlowFinder.app`） | Apple Silicon (arm64) |
| `FlowFinder-0.8.1-Alpha6.sha256` | 发布产物 SHA-256 校验文件 | — |

### 安装与校验步骤

1. 下载 DMG 或 ZIP 及同版的 SHA-256 校验文件。在下载目录执行对应命令，确认显示 `OK`。
   ```bash
   # DMG
   grep -F '.dmg' FlowFinder-0.8.1-Alpha6.sha256 | shasum -a 256 -c -
   # ZIP
   grep -F '.zip' FlowFinder-0.8.1-Alpha6.sha256 | shasum -a 256 -c -
   ```
2. 打开 DMG 或解压 ZIP，将 `FlowFinder.app` 拖入「应用程序」。
3. 本预览版尚未公证。如遇系统警告，请参阅 [Apple 支持](https://support.apple.com/zh-cn/102445)。无法确认来源或校验失败时，请停止安装。

---

## 架构概览

```text
+------------------------------------------------------+
|  Swift / AppKit + SwiftUI UI Layer                   |
|  - 卡片轨道舞台（侧边薄纸叠边 + 顶栏药丸轨 + 悬浮底坞）  |
|  - 原生液态玻璃材质、深浅色自适应、QuickLook / 文本编辑 |
|  - Plugin SDK v1 宿主与五大内置插件                    |
+------------------------------------------------------+
                          |
                          | C ABI (FFI)
                          v
+------------------------------------------------------+
|  Rust Core Engine (cdylib / staticlib)               |
|  - bulk_read (getattrlistbulk) · scanner · dir_cache |
|  - cow_copy (APFS clonefile) · dedup_engine (BLAKE3) |
|  - folder_sync · search_engine (FTS5) · path_guard   |
|  - FSEvents 监听 · SQLite 缓存 · 卷管理                |
+------------------------------------------------------+
```

---

## 从源码构建与测试

### 环境要求

- **macOS**（Apple Silicon；当前工程使用 macOS 26 SDK）
- **Xcode**（含完整 `xcodebuild` 与 Swift 工具链）
- **Rust**（`cargo` / `rustc`，支持 `aarch64-apple-darwin`）

### 常用命令

```bash
# 静态规范检查
make static-scan

# 运行 Rust 单元测试
make rust-test

# 运行 Swift XCTest
make swift-test

# Debug 构建并运行
make run

# 本机打包 Alpha / Beta 安装包（生成 .dmg / .zip / .sha256 到 build-beta/）
BETA_LABEL=Alpha6 bash scripts/package-beta.sh
```

更多版本改动详见 **[变更日志（CHANGELOG.md）](CHANGELOG.md)**。

---

## 常见问题（FAQ）

**Q：启动时提示「无法验证开发者」怎么办？**  
A：这是尚未公证的技术预览版，请阅读上方安装步骤和 Apple 的安全说明。

**Q：会上传我的文件或目录信息吗？**  
A：不会。目录扫描、标签规则、重复文件查重、目录同步等核心能力全部在本地离线运行，插件权限默认强制 `network.none`。

**Q：标签能与系统访达同步吗？**  
A：可以。FlowFinder 直接读写 macOS 原生 `com.apple.metadata:_kMDItemUserTags` 扩展属性，在访达中即时可见。

---

## License

GNU General Public License v3.0 (GPL-3.0) — 详见 [LICENSE](LICENSE) 文件。本项目包含 `STTextView`（GPL-3.0）等第三方开源组件。

---

<div align="center">

**[🌐 官方网站](https://waltxao.github.io/FlowFinder/)** · **[📦 下载](https://github.com/waltxao/FlowFinder/releases)** · **[🧩 插件指南](docs/PLUGIN-GUIDE.md)** · **[🐛 报告问题](https://github.com/waltxao/FlowFinder/issues)**

Made with ❤️ for macOS

</div>
