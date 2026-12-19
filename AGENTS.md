# FlowFinder 项目开发铁律（AGENTS.md）

> 适用范围：`/Volumes/Iris-Data/文件管理系统/flowfinder-native`（原生 macOS Swift / AppKit / SwiftUI + Rust 核心）。  
> 正式计划目录：`/Volumes/Iris-Data/文件管理系统/docs/plans/`。

## 1. 版本与 Git 红线
- 冻结 `MARKETING_VERSION = 0.8.1`，严禁擅自升版本号。
- **严禁 `git commit`、严禁 `git push`**，所有改动留在工作树等待人工实机验收。
- **严禁叠补丁**：修缺陷前必须先删除已证伪的旧补丁，禁止保留坏代码并套 `if` 绕行。
- 严禁触碰当前 Batch 范围外的文件。

## 2. 视觉与渲染硬不变量（血泪踩坑固化）
1. **唯一光源与 AppKit 坐标系**：
   - 全仓统一 12 点钟顶光向下阴影（浅色冷蓝灰 `srgb(15,23,42)`，深色纯黑），严禁向上阴影。
   - **AppKit 非翻转 `CALayer` 中 `shadowOffset.height < 0` 才是向下**（`FFCardOptics.ambient(.floating)` 已返回 `-6`，绝不可再次取反成 `+6`）。如宿主层 `isGeometryFlipped == true` 则显式按 `isGeometryFlipped` 分支判定。
2. **macOS 26 Liquid Glass 阴影铁律**：
   - `GlassEffectContainer` 内部会按玻璃形状并集下 mask 并裁切弥散环；**严禁**在 `GlassEffectContainer` 内靠 `padding(reach) → background → padding(-reach)` 或 `.shadow()` 画悬浮阴影。
   - 阴影必须由位于 `NSHostingView` 下方、与玻璃容器平级的宿主背板（`FFDockShadowPlateView`）绘制；更新 `shadowPath` 时必须 `CATransaction.setDisableActions(true)`，并在展开/收起/失焦动画期间持续同步 + 终态兜底。
   - 严禁在 `.glassEffect()` 下垫半透明灰白实底（如 `.dockBacking(`）假装阴影。
3. **卡片裁切分层**：
   - `FFWorkspaceCardView.contentView` 必须走受圆角裁切的 `clippedContentView`（文件列表与工具卡正文严格在圆角内）。
   - 无裁切层（`clipsToBounds = false`、`masksToBounds = false`）**仅挂载悬浮底坞宿主**，左右及新开目录卡必须走同一套挂载链路。
4. **焦点单一真源**：
   - 全窗任意时刻最多 1 张焦点卡；点击卡头、顶栏药丸或目录列表内容区（`activatePane(slot:)`）都必须经 `cardDeck` 唯一聚焦入口联动更新 `FFWorkspaceCardView.isFocused`、顶栏高亮、焦点描边与 `syncAllBottomDockFocusStates()`，禁止多处各自写 `isFocused`。
5. **强调色响应式真源与色彩科学**：
   - SwiftUI 视图禁止仅读取静态 `FFAccent.current` 而不订阅变更；必须订阅 `FFAccentStore.shared`（`@ObservedObject`）确保切色 1 帧内全窗同步。
   - 图标与焦点描边使用 Apple HIG 清透色表 + WCAG 非文本 **`3.0:1`** 阈值（绝不用正文 `4.5:1` 暴力降 HSB 亮度把粉/橙/绿/黄压成暗脏泥色）。

## 3. 验收铁律（禁止静态首帧图充当验收）
每次提交验收前必须顺序跑完 5 道门禁（全部记录真实退出码与计数，禁止沿用历史数字）：
```bash
make static-scan   # 必须 EXIT=0，全部违规 0
make rust-test     # 必须 EXIT=0
make build         # 必须 EXIT=0
make swift-test    # 必须 EXIT=0
make demo          # 必须 EXIT=0
```
涉及交互、焦点、底坞动画或主题色的改动，必须做**动态操作后稳态取证**（点击列表切焦点、底坞展开→收起 1 秒稳态 4× 局部图、多强调色即时切换、深浅双色回归），取证完成后恢复用户本机原偏好。
