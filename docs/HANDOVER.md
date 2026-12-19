# FlowFinder 交接文档（HANDOVER）

> 版本：`MARKETING_VERSION 0.8.1` / `CURRENT_PROJECT_VERSION 26121830`（桌面副本同版本）
> 分支：当前工作树，未 commit / 未 push

## 本轮完成（2026-12-18 · 图 A 薄纸叠边 + 精简双预览 + 稳定签名）

### 批次 1 · 签名与 TCC 稳态
- 钥匙串导入稳定本地证书 `FlowFinder Local Dev`（RSA 2048 / codeSigning / 10 年，SHA1 `F52A4E3AD8D02AA2F2FDDDC3D51C5C4CBAA041CC`），信任为本地代码签名根。
- `Makefile`：新增 `FF_SIGN_IDENTITY ?= FlowFinder Local Dev`，`XCB` 用 `CODE_SIGN_IDENTITY="$(FF_SIGN_IDENTITY)"` + `CODE_SIGN_STYLE=Manual`（:86/:96）。
- `scripts/deploy-desktop-copy.sh`：`SIGN_IDENTITY`（:18）替换两处 ad-hoc `--sign -`。
- 效果：两处产物的 designated requirement 都是「identifier + 固定证书根」，主体不再随重编变化 → TCC 授权可长期保留。

### 批次 2 · 图 A 侧边薄纸叠边
- `FFDeckLayoutMath` 删除长廊几何（`corridorMetrics`/`corridorVisibleRange`/`minComfortCardWidth`），改为 `underStackMaxDepth`（:29）、`underStackMaxSpan`、`foregroundCapacity`（:37）、`clampedForegroundCapacity`（:59）。
- `FFCardDeckStageController.layout(in:)` 重写为「完整卡窗口 + 侧边叠边」：先 `FFDeckLayoutMath.compute` → `fittedCapacity`（按 380 下限 + 两侧叠边 + 10pt 中缝收敛）→ `planSlots`/`window` 解槽位 → 布局锁卡/前景/叠边/中缝/露边。
- 三卡门槛 `threeColumnMinAvailableWidth = 1370`（:1185）；1000pt 舞台只给 2 张完整卡，其余退到叠边。
- `layoutUnderCards` 保留 12/18/24pt 露边 + 垂直内缩 8·depth + 0.88/0.62/0.38 透明度。
- 悬停只做柔和微亮：`FFDeckPeekMetrics.hoverAlpha = 0.62`，圆钮 0.88→1.0 缩放、阴影 0.10。
- `FFCardDeckStageView.scrollWheel`（:68）只认横向：`abs(dx) > abs(dy)` 且累计 ≥60pt、0.22s 冷却，一次手势翻一张；纵向原样 `super`。
- `layoutSeamHandle` / `layoutPeekHits` 的 early-return 死代码删除，改为真实布局。
- `toggleCardLock` 的 `visibleCount` 改为 `max(1, cardDeck.metrics.visibleCount)`（:320）。
- `handOffPaneContainers` 宿主存活校验并入 `lockedCardViews`（:1682），并加接管期守卫。
- 药丸：`isPillVisibleCard` 走 `isTrackIndexInViewport`；叠边卡药丸 tertiary 色 + alpha 0.72；拖拽收尾 `clearDragInteractionState` 清空 hover/external hover 并隐藏浮窗。
- 清理：`onTogglePaneMode` 全链（顶栏/快捷面板/PaneTabs）、`paneModeTapped` 菜单项、`applyColumnCount`/`applyColumnCountIfNeeded` 空壳全部删除。

### 批次 3 · 精简双预览 + 去边缘分屏
- 删除 `FFDockedPreviewBar` 整个类与 `toggleDockedPreviewBar/show/hide/layout/refreshDockedPreviewFor*`、`dockedPreviewBar/dockedPreviewVisible/previewSidebarToggleButton`、⌥⌘P 键路、`layoutDockedPreviewBar` 调用、选中刷新调用。
- 保留两条路径：① 空格 `FFQuickLookOverlayPanel`（QLPreviewView、方向键换文件、Space/Esc/×、转为预览卡）；② 双击可预览文件在源卡右侧插 `.preview` 卡。
- `closePreviewCardAndRestore`（PreviewLifecycle:133）真正实现：读 `previewOriginSnapshots` → 移除会话/舞台卡 → 回写 trackStart → 聚焦源卡 → 恢复键盘焦点 → 刷药丸与底坞。
- `addPreviewTab` 恢复记录 `recordPreviewOrigin`（源卡 + 打开前 trackStart）。
- `FFLinkedCardDragCoordinator`：删 `stageDropStatus`、`nearEdge`、`splitLeft/splitRight/blockedWidth` 与 finish 里的 `applyColumnCount` 分支；`FFLinkedDropStatus` 收敛为 reorder/mergeWindow/tearOff。

### 批次 4 · 防抖 / 底坞 / 侧栏图标 / 弹窗跟随
- `applyWindowLayoutGeometry` 不再写 `stage.frame`、不再二次驱动舞台布局（几何唯一真源 = Auto Layout）。
- `handOffPaneContainers` 增加 `guard deckTakeoverApplied`；`onTrackWindowChanged` 在合批期与合批提交期（`isPerformingStageCommit`）一律闭嘴，只在槽位集合真变时回调 —— 消除「单次 + 两轮换绑」。
- `focusTrackIndex` 改用 `FFDeckTrackMath.minimalTrackStart`（最小滑动），点视口内卡不动窗口。
- 底坞：`refresh()` 由 `onVisibleCardGeometryChanged` 在舞台布局后触发，展开态 `min(slotWidth, 680)` 居中。
- 侧栏：`FFSidebarViewModel.iconReadyPaths` + `markIconReady`（:150），`requestSidebarIcon` 回调里触发行刷新（:759）。
- 玻璃弹窗：`FFGlassPopoverAnchorBridge.Coordinator` 监听 didMove/didResize/didChangeScreen（:138），实时重算锚点，Esc/点外关闭语义不变。

## 关键文件
- 签名：`Makefile`、`scripts/deploy-desktop-copy.sh`
- 舞台：`Model/FFDeckLayoutMath.swift`、`UI/FFCardDeckStageController.swift`、`UI/FFDeckTrackMath.swift`、`UI/FFCardLockPolicy.swift`
- 窗口：`UI/MainWindowController+Tabs.swift`、`+WindowChrome.swift`、`MainWindowController.swift`、`+ColumnEngine.swift`
- 顶栏：`UI/FFPillRail.swift`、`UI/SwiftUI/FFTopBarClustersSwiftUIView.swift`、`UI/SwiftUI/FFSettingsQuickPopover.swift`、`UI/PaneTabs.swift`
- 预览：`UI/MainWindowController+PreviewLifecycle.swift`、`+FileOps.swift`、`+ToolTabs.swift`
- 拖拽：`UI/FFLinkedCardDragCoordinator.swift`、`UI/FFLiftedCardOverlayPanel.swift`
- 其他：`UI/Window/FFWindowDockCoordinator.swift`、`UI/SwiftUI/Sidebar/FFSidebarViewModel.swift`、`UI/SwiftUI/Sidebar/FFSidebarSwiftUIView.swift`、`UI/SwiftUI/Dialogs/FFGlassPopoverAnchorBridge.swift`
- 测试：`Tests/FlowFinderTests/FF02CorridorRefactorTests.swift`（5 条图 A 验收）
- QA：`QA/FFQATourRunner.swift`（under-one/two/stack/pinned/drag、preview-quicklook/card、noDockedBar、dock-wide-expanded）

## 最终门禁（构建 26121830）
| 门禁 | 结果 |
| --- | --- |
| `make static-scan` | EXIT=0，18/18 项为 0 |
| `make rust-test` | EXIT=0，241 passed / 0 failed |
| `make build` | EXIT=0，`0.8.1-26121829` |
| `make swift-test` | EXIT=0，1829 tests / 0 failures / 28 skipped |
| `make demo` | EXIT=0，桌面副本 `0.8.1-26121830` |
| `codesign --verify --deep --strict` | EXIT=0，Authority `FlowFinder Local Dev`，quarantine 0 |
| `--qa-02` ×2 | 均 47/47 PASS，22 张截图，新增 ips 0 |

## QA 关键数值
- `02.underOne`：cardW=1206 stage=1206 visible=1 under=0
- `02.underTwo`：cardW=598 expected=598 rightEdge=1206 stage=1206
- `02.underStack`：cardW=586 visible=2 under=3 lastMaxX=1182 stage=1206 pills=8
- `02.underPinned`：pinned=1 lockedViews=1 hasContent=true
- `02.underDrag`：pillGhost=true cardGhost=true noOverlap=true pill=224x32 badge=224x22
- `02.previewQuickLook`：shown=true cardsUnchanged=true slotsUnchanged=true
- `02.previewCard` / `02.previewClose`：index=1 source=0；关闭后 focus == source
- `02.noDockedBar`：hasDockedBar=false
- `02.dockWide`：slotW=1306 bodyW=680 bodyMidX==slotMidX

## 已知取舍
- 24 条旧断言以 `XCTSkip` 显式标记为「被图 A 规格取代」，不伪造通过。
- 常驻预览栏按裁定整体下线；`hasDockedPreviewBarForTesting` 恒 false 作为断言钩子保留。
- 玻璃弹窗跟随监听三个窗口通知；跨 Space 或外接屏切换时仍由 SwiftUI 布局兜底同步。
