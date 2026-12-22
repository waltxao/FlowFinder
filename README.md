<div align="center">

<img src="docs/images/app-icon.png" width="128" height="128" alt="FlowFinder Icon" />

# FlowFinder

**流方达** · 原生 macOS 卡片式文件工作台 — Swift / AppKit · Rust Core · Liquid Glass

![Version](https://img.shields.io/badge/version-V0.8.1--Alpha3-orange)
![Status](https://img.shields.io/badge/status-Technical%20Preview-red)
![Platform](https://img.shields.io/badge/platform-macOS-green)
![Swift](https://img.shields.io/badge/Swift-5.9+-F05138)
![Rust](https://img.shields.io/badge/Rust-2021+-DEA584)
![License](https://img.shields.io/badge/license-GPL--3.0-blue)

🌐 [官方网站](https://waltxao.github.io/FlowFinder/) · 📦 [下载 V0.8.1-Alpha3](https://github.com/waltxao/FlowFinder/releases/tag/V0.8.1-Alpha3) · 🧩 [插件适配指南](docs/PLUGIN-GUIDE.md) · 📝 [变更日志](CHANGELOG.md)

**当前状态：** **`V0.8.1-Alpha3` 技术预览** · 开源协议 **`GPL-3.0`** · **插件系统 SDK v1 已公开**

</div>

> ⚠️ **技术预览警告（必读）**
>
> 当前版本为 **`V0.8.1-Alpha3` 技术预览测试版**，**使用过程中可能存在大量 bug**，部分功能仍在快速迭代中。请勿将其用于唯一重要的生产文件操作；测试前请务必做好备份。
>
> **macOS 首次打开提示**：本预览版尚未经过苹果官方 Developer ID 公证。下载解压并拖入「应用程序」后，如提示「无法验证开发者」，请右键打开，或在终端执行：
> ```bash
> xattr -cr /Applications/FlowFinder.app
> ```

> 🧩 **插件系统先公开**
>
> FlowFinder 现已公开 Plugin SDK v1 清单规范（`plugin.json`）、四大 UI 挂载点与权限白名单，欢迎提前验证并提交反馈：详见 **[插件适配指南（docs/PLUGIN-GUIDE.md）](docs/PLUGIN-GUIDE.md)**。

---

## 界面预览（实机运行截图）

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero-dark.png" />
    <source media="(prefers-color-scheme: light)" srcset="docs/images/hero-light.png" />
    <img src="docs/images/hero-light.png" alt="FlowFinder 双栏卡片工作台" width="100%" />
  </picture>
</p>

<table>
  <tr>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/preview-card-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/preview-card-light.png" />
        <img src="docs/images/preview-card-light.png" alt="内联预览与文本编辑卡" width="100%" />
      </picture>
      <sub><b>内联预览与文本编辑卡</b>：双击文件在来源卡右侧平滑展开，支持直接编辑与保存</sub>
    </td>
    <td width="50%" align="center">
      <picture>
        <source media="(prefers-color-scheme: dark)" srcset="docs/images/plugin-center-dark.png" />
        <source media="(prefers-color-scheme: light)" srcset="docs/images/plugin-center-light.png" />
        <img src="docs/images/plugin-center-light.png" alt="插件中心 SDK v1" width="100%" />
      </picture>
      <sub><b>插件中心（Plugin SDK v1）</b>：5 个官方内置插件零重启启停，支持本地扩展扫描</sub>
    </td>
  </tr>
</table>

---

## 核心设计

FlowFinder（中文名：**流方达**）是一款原生 macOS 文件管理器，界面使用 **Swift / AppKit + SwiftUI**，底层文件操作与并发由 **Rust Core** 通过 C ABI（FFI）提供。不依赖 WebView，目标是尽量少干扰、操作可预期、响应够快。

- **侧边薄纸叠边卡片轨道**：按窗口宽度自动显示 1 / 2 / 3 张完整前景卡，其余卡片收至左右两侧作为磨砂叠边，避免残卡干扰；顶部药丸栏支持联动切换和拖拽排序。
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

## V0.8.1-Alpha3 更新亮点

- **非相邻多栏并排与锁定左栏**：可并排查看轨道中不相邻的目录卡；锁定卡片后会固定在左侧防误切，选择目录时内容精准进入当前焦点栏。
- **卡头 / 药丸拖拽排序与拖出成窗**：抓住卡头空白处或顶部药丸即可调序或直接拖出独立新窗，拖动时实时显示卡片缩略图与对应药丸，后台标签保留相对顺序。
- **自适应栏数与通高磨砂侧栏**：顶栏 1/2/3 栏选择器随窗口可用宽度动态显隐；侧栏采用访达同款通高磨砂玻璃，右侧工作区 99% 不透明，侧栏与栏间调宽手柄统一视觉与手感。
- **导航轨悬停提示与强调色同步**：悬停紧凑药丸可查看完整标题，切换目录卡时返回/前进/向上按钮随过渡收起；「更多」菜单新增强调色切换并与设置同步。

<p align="center">
  <img src="docs/images/alpha3-dock-light.png" alt="FlowFinder V0.8.1-Alpha3 单栏宽屏、自适应顶栏与展开详情底坞实拍" width="100%" />
</p>

## 下载与安装（V0.8.1-Alpha3）

系统要求为 macOS 26.0 或更高版本，使用 Apple Silicon 芯片。

前往顶部 **下载 V0.8.1-Alpha3** 链接（GitHub Releases `V0.8.1-Alpha3`）获取以下安装包：

| 文件 | 说明 | 适用架构 |
|---|---|---|
| `FlowFinder-0.8.1-Alpha3.dmg` | macOS 安装镜像（拖入「应用程序」） | Apple Silicon (arm64) |
| `FlowFinder-0.8.1-Alpha3.zip` | 压缩包（解压即得 `FlowFinder.app`） | Apple Silicon (arm64) |
| `FlowFinder-0.8.1-Alpha3.sha256` | 发布产物 SHA-256 校验文件 | — |

### 安装与校验步骤

1. 下载 `.dmg` 或 `.zip` 及 `.sha256` 文件，可选执行完整性校验：
   ```bash
   shasum -a 256 -c FlowFinder-0.8.1-Alpha3.sha256
   ```
2. 将 `FlowFinder.app` 拖入「应用程序（`/Applications`）」。
3. 因当前预览版尚未进行苹果 Developer ID 公证，首次启动如提示「无法验证开发者」，请执行：
   ```bash
   xattr -cr /Applications/FlowFinder.app
   ```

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
BETA_LABEL=Alpha3 bash scripts/package-beta.sh
```

更多版本改动详见 **[变更日志（CHANGELOG.md）](CHANGELOG.md)**。

---

## 常见问题（FAQ）

**Q：启动时提示「无法验证开发者」怎么办？**  
A：当前 `V0.8.1-Alpha3` 为未公证技术预览版。拖入 `/Applications` 后在终端运行 `xattr -cr /Applications/FlowFinder.app` 即可解除隔离属性正常打开。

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
