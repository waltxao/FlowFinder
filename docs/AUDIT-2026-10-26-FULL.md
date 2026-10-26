# FlowFinder 全面审计（代码 + UI/UX + 真机）· 2026-10-26

> 基线：桌面副本 **0.8.0-26102601**（PID 33875，窗口 804×900 @ 945,30，屏幕 1920×1080）
> 代码：173 个 Swift 文件 / 58,676 行；47 个测试文件 / 545 个测试函数；rust-core FFI
> 方法：两个只读代码审计代理（标准轴 + 规格轴）+ 真机逐态走查 + 窗口/AX/像素证据
> 范围：全项目代码、全部用户可达界面、弹窗与浮层；未改任何代码

---

## 0. 结论

1. **最严重的问题不是视觉，而是可靠性**：本地 57 个文件、`ls` 0.007s 的目录，在双栏首开时被报「目录读取超时」；代码侧存在 10s 超时后线程永久泄漏在 `.concurrent` 队列的实现，重试只会再排一个。
2. **双栏核心有硬伤**：切到双栏会把窗口从 804×900 撑到 1400×900，在 1920 屏、x=945 时右侧 425pt 跑出屏幕；切回单栏当前目录还会从 Desktop 变成另一个面板的 AI 生图。
3. **UI 不是「不美观」，是「不一致 + 不可发现」**：同一详情块随工具开关变形状、工具簇 4 个无文字圆钮、跑一次查重后查重入口消失、列表红点 / 网格红药丸两套标签表达、两套设计令牌互相矛盾。
4. **数据安全有 P1 风险**：撤销「复制」直接删目标文件，若目标已被替换会误删；4 套撤销/重做实现且失败全 `try?` 静默。

---

## 1. 真机 P0 / P1（已复现，证据在 `/tmp/ff-audit/`）

| 级别 | 现象 | 证据与条件 |
|---|---|---|
| P0 | 双栏首次打开 `/Volumes/Iris-Data/Download/AI/AI 生图` 报「目录读取超时」；点「重试」立即成功 | 同目录 `ls` 0.007s、57 项、APFS 本地卷；错误页文案见真机截图 |
| P1 | 切双栏窗口 804×900 → 1400×900，右侧 425pt 超出 1920 屏 | `window_capture list` + 全屏截图 |
| P1 | 双栏→单栏后当前目录从 Desktop 变为 AI 生图（聚焦面板标签胜出） | 真机切换前后截图 |
| P1 | 底部详情块随工具开关变形：工具开时只剩图标、选中文件名消失 | 单栏工具开/关两态 |
| P1 | 工具簇无文字；执行查重后整簇变成「任务中心」，查重/批量入口消失 | 真机 |
| P1 | 列表标签是 6px 红点、网格是红色药丸；网格文件名约 9 字截断 | 列表/网格截图 |
| P2 | 侧栏收藏统一蓝色方块；标签区为文本 + 红点 + 孤立「+ 1」，AX 暴露为 StaticText | AX 树 |
| P2 | 网格视图 AX 只有拼接 StaticText，读屏无法逐项浏览；视图切换无选中态 | AX 树 |
| P2 | 查重空结果仍显示「选择扫描路径和条件，然后开始查找重复文件」 | 扫完 0 组后的截图 |
| P2 | 详情卡 132pt 装不下 6 行元数据，内部出现滚动条；长路径无复制入口 | 真机展开详情 |

---

## 2. 代码 P1（标准轴）

| 问题 | 证据 | 影响 |
|---|---|---|
| 上帝类 MainWindowController：3,544 行 / 155 方法 / 475 属性 | `UI/MainWindowController.swift:1273,2100` | 改一处牵全窗，回归面不可控 |
| PaneStore 假单一真值；activePane 由 focus + firstResponder 双源 | `Model/PaneStore.swift:57`；`MainWindowController.swift:413,3194` | 菜单动作可能打到另一面板 |
| CoreBridge 10s 超时后阻塞线程永久泄漏，重试再排一个 | `Bridge/CoreBridge.swift:205,264,309` | 并发线程（约 64）耗尽后全应用目录列举永久超时；与真机 P0 高度吻合 |
| 撤销/重做 4 套近逐字复制（约 230 行），失败全 `try?` | `FileListView.swift:1463-1540`、`FileGridView.swift:1143-1220`、`MainWindowController+MenuActions.swift:380-460`、`PaneState.swift:627-720` | 语义分叉、失败无提示 |
| 撤销「复制」直接删目标 | `FileGridView.swift:1216` | 目标被用户覆盖/替换时误删他人文件 |
| 1 万文件 O(n²)：分页 append 后整数组深比较 + 全量 rebuild + 每行 NSCache 查标签 | `MainWindowController.swift:3501`、`FileListView.swift:846` | 大目录明显卡顿 |
| 渲染路径同步 xattr，违反自设 cachedTags 约束 | `FileListView.swift:901,2099`、`FileGridView.swift:451` | 滚动掉帧、网络卷卡死 |
| 主线程同步 LaunchServices（侧栏收藏 / 工具簇图标） | `SidebarView.swift:1172`、`FFToolsBar.swift:1036` | 首帧与交互卡顿 |
| AX 以 unsafeBitCast 伪装行元素，崩因在 getter | `FileListView.swift:135-148` | 读屏/自动化访问可能崩溃 |
| 全库 0 个 `@MainActor`，166 处手工 `DispatchQueue.main.async` | 全库 | 线程正确性靠约定 |
| 62 个 `@_silgen_name` 与 `ff_ffi.h` 68 个声明重复 | `Bridge/FFIFunctions.swift:497` | 签名变更无编译期校验 |
| 失败一律回退 copy+delete | `MenuActions.swift:611-618` | 非跨卷错误也可能删源 |
| 只监听家目录 FSEvents | `App/AppDelegate.swift:168` | /Volumes、/tmp 外部变更不刷新 |
| 冲突决策 ConflictResolver、TaskService、SMB、权限门零测试 | `ConflictResolver.swift:36` 等 | 数据安全与断线最薄层 |

---

## 3. UI/UX 代码 P1（规格轴）

| 问题 | 证据 | 文档要求 vs 实际 |
|---|---|---|
| 列表实际四列，规格已合并两列 | `FileListView.swift:1110-1112`、`FFListColumns.swift:74-79` | L-01/L-02：名称 + 元信息（定宽 180）；实际 名称/类型/大小/日期 |
| 活动面板「边缘发光」只剩一层阴影 | `FFComponents.swift:219-241` | W-08：14 层描边 + 高对比降级；实际 `draw()` 为空 |
| 按钮/标签条尺寸三处越规 | `PaneToolbar.swift:578-584`、`FFInteractionPolicy.swift:174,177` | T-05 24×24 实际 28×24；T-01/T-10 32/26 实际 36/30 |
| 只读卷完全无 UI | `VolumeInfo.swift:14,29`；`MenuActions.swift:802-866` | 只读时写操作仍全亮，点了才失败 |
| 十处原始英文错误直出、无下一步 | `FileListView.swift:1545`、`FileGridView.swift:1228`、`SearchPanelController.swift:763` 等 | F-03 要求中文 + 下一步 |
| 外置/网络卷不能推出，内外置图标不分 | `SidebarView.swift:1848-1875`、`VolumeInfo.swift:13` | 位置行应有「推出」与可区分图标 |
| 删除键显示 ⌘⌫、实绑裸 ⌫ | `FFCommon.swift:438` vs `FFShortcutSettings.swift:34` | 指示与绑定不一致 |

### P2 规格与令牌

- 两套令牌互相矛盾：`FFVisualTokens.swift:110-124` vs `DesignTokens.swift:164-185`（toolbarHeight 34 无人使用、searchFieldHeight 28 vs 实际 24、Font 11/15/17 重复）。
- 字面量绕过令牌：`systemFont(ofSize:)` 约 122 处字面量；`constant:` 间距 229 处，6/10 不在 4/8/12/16/20/24；圆角并存 5/6/8/9/12/27。
- 面板圆角 12 vs 规格 16（`MainWindowController.swift:1209`）。
- 侧栏图标 18×20 非方形、分区标题 medium（`SidebarView.swift:28,1144-1145,1829`）。
- 网格 132 高 / 8 间距 / 11pt 文件名，规格 124 / 16 / 13（`FileGridView.swift:1009-1012,271`）。
- 同一动作两套图标：隐藏/显示侧栏都解析为 `sidebar.leading`；眼睛表示显示设置；Lucide 104 个闲置（`FFIcon.swift:128-133,206-207`）。
- 空态三套字号/结构：主窗口 13 medium、子窗口 17 semibold、任务面板 13 单行（`FFCommon.swift:943`、`SearchPanelController.swift:466`、`TaskPanelWindowController.swift:155`）。
- 术语不统一：类型/种类、图标视图/网格视图、复制/拷贝、另一面板/对侧面板、删除/移到废纸篓。
- 「面板」泄漏给普通用户；入口「按类型自动打标签」结果窗称「AI 标签」，与 PRODUCT §7 不以 AI 为卖点冲突。
- 图标按钮只有 toolTip 无 AX label；标签仅靠颜色、热区 4pt；隐藏文件用 tertiary（≈2.5:1）。
- 全局搜索 0 结果无说明；弹窗 19 处「好」、1 处「确定」；批量部分失败只一行字符串。
- 快捷键页「删除」实为「移动到废纸篓」。

---

## 4. 已核对无问题（避免重复检查）

- 颜色层干净：全库仅 10 处颜色字面量；C-01/C-02 精确；列表/网格/侧栏选中同取 FFAccent。
- 详情栏 54/132/240、27/12 圆角、93/186 吸附、38×4 拉手、8pt 边距、18pt 状态栏与 D-02/D-03/D-04 相符。
- 删除确认唯一入口、永久删除无「不再询问」、⌘Z 可撤销；移动确认可配。
- 加载/空/错误/无权限 + 重试 +「打开系统设置」齐全；错误中文化主路径成立。
- 任务中心有真实任务与进度；减少动态效果、工具簇 AX label/help/进度、拖放高亮 8% accent 到位。
- FFI 已收敛在 `Bridge/*.swift`，UI 层 0 处 `ff_` 调用；无 `DispatchQueue.main.sync`；`fatalError` 均为不可达 `init(coder:)`；`try!` 仅两处静态正则；51 处强制解包有边界检查。
- 测试与源码 100% 注册在 pbxproj；FFDebug 已 `#if DEBUG`；无 `@AppStorage`，设置读取集中。

---

## 5. Top 10 优先修复（可靠性优先）

1. CoreBridge 超时线程泄漏与并发上限（真机 P0 的根因候选）
2. 撤销/重做四套合并；失败不再 `try?` 静默
3. 撤销「复制」误删目标
4. AX unsafeBitCast getter
5. 双栏窗口越屏 + 模式切换目录上下文
6. 渲染路径同步 xattr
7. 分页 O(n²) 与每行 NSCache
8. PaneStore 假单一真值 / activePane 双源
9. FFI 双份声明与编译期校验
10. 主线程同步 LaunchServices

---

## 6. 仍未验

设置窗口逐项、搜索三档范围、批量整理执行、跨栏拖拽全链路、键盘全流程、主题切换、撤销删除实机、SMB 断线、查重「确认删除」是否走废纸篓、1 万文件压测、深色模式对比度实测。

---

## 7. 证据

- 真机窗口：`/tmp/ff-audit/01-list.png`、`/tmp/ff-audit/03-menu-screen.png`
- 窗口几何：`window_capture list` → 804×900 @ 945,30；双栏 1400×900
- 目录实测：`ls` 0.007s / 57 项 / `/dev/disk7s1` APFS local
- 设计方向对比稿：`visualizations/ff-skeleton-direction.html`
