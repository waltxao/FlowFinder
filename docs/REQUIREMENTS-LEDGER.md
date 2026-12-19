# FlowFinder 需求台账（REQUIREMENTS-LEDGER）

> 更新：2026-12-18 · 工作树（未 commit/push）· 版本 `0.8.1 (26121830)`

## 本轮：图 A 薄纸叠边 + 精简双预览 + 稳定签名

| 批次 | 需求 | 状态 | 实现与证据 |
| --- | --- | --- | --- |
| 1 | 稳定本地代码签名证书，替换 ad-hoc，重编不再失效 TCC | 已完成 | 钥匙串导入 `FlowFinder Local Dev`（SHA1 F52A4E3A…）；`Makefile` 用 `FF_SIGN_IDENTITY`（:86/:96）+ `CODE_SIGN_STYLE=Manual`；`deploy-desktop-copy.sh` 用 `$SIGN_IDENTITY`（:18）；`codesign -dv` 两处 Authority 一致、designated requirement 为固定证书根 |
| 2 | 废除横向长廊，恢复图 A 完整卡窗口（380/10/1370） | 已完成 | `FFDeckLayoutMath` 新增 `underStackMaxDepth/foregroundCapacity/clampedForegroundCapacity`（:29/:37/:59）；`FFCardDeckStageController.fittedCapacity` 接入三卡门槛（:1185）；QA `02.underOne/Two/Stack` cardW 1206/598/586、lastMaxX 1182 ≤ 1206 |
| 2 | 侧边 1–3 层干净磨砂薄纸叠边（12/18/24，垂直内缩 8·depth） | 已完成 | `layoutUnderCards` 沿用 8/16/24 内缩与 0.88/0.62/0.38 透明度；QA 截图右侧可见连续三层薄纸边缘、零残字 |
| 2 | 悬停叠边只做柔和微亮微抬，不弹吵闹浮窗 | 已完成 | `FFDeckPeekMetrics.hoverAlpha = 0.62`；`updateChevron` 圆钮 alpha/scale 收敛（0.88 起、阴影 0.10） |
| 2 | 仅横向滑动翻卡，纵向滚动完全放行 | 已完成 | `FFCardDeckStageView.scrollWheel`（:68）判 `abs(dx)>abs(dy)`、累计 60pt 阈值 + 0.22s 冷却，一次手势只翻一张；测试 `testOnlyHorizontalSwipeStepsAndVerticalScrollPassesThrough` |
| 2 | 清理 layoutSeamHandle/layoutPeekHits 死代码与长廊回调 | 已完成 | 两函数 early-return 死块已删，改为真实布局；`onCorridorScroll/onCorridorScrolled` 改为 `onHorizontalSwipeStep`/`onTrackWindowChanged` |
| 2 | 修复 toggleCardLock 硬编码 visibleCount=1 | 已完成 | `MainWindowController+Tabs.swift:320` 改为 `max(1, cardDeck.metrics.visibleCount)` |
| 2 | 修复 handOff 漏查 lockedCardViews 误卸载固定卡正文 | 已完成 | `:1682` 宿主存活校验并入 `cardDeck.lockedCardViews`；QA `02.underPinned hasContent=true` |
| 2 | 药丸可见性严格由前景窗口驱动、叠边卡淡化 | 已完成 | `isPillVisibleCard` 走 `isTrackIndexInViewport`；`FFPillItemView.refreshVisualState` 对 offstage 用 tertiaryLabelColor + alpha 0.72 |
| 2 | 删除 onTogglePaneMode 回调链与 applyColumnCount 空壳 | 已完成 | `FFSettingsQuickPopover`/`FFTopBarClustersSwiftUIView`/`PaneTabs` 相关属性与菜单项全删；`ColumnEngine` 的 applyColumnCount/applyColumnCountIfNeeded 已移除 |
| 3 | 彻底删除常驻预览侧栏、开关按钮、⌥⌘P 与状态 | 已完成 | `FFDockedPreviewBar` 类与全部 toggle/layout/refresh 方法删除；`dockedPreviewBar/dockedPreviewVisible/previewSidebarToggleButton` 删除；`hasDockedPreviewBarForTesting` 恒 false 供断言 |
| 3 | 只保留空格浮窗 + 双击预览卡 | 已完成 | `FFQuickLookOverlayPanel`（空格、方向键、Space/Esc/×、转为预览卡）与 `openPreviewCardForDoubleClick`；QA `02.previewQuickLook/Step/Card` |
| 3 | 修好 closePreviewCardAndRestore 关闭回位 | 已完成 | `MainWindowController+PreviewLifecycle.swift:133` 读 `previewOriginSnapshots`，移除会话 + 回写 trackStart + 聚焦源卡 + 恢复键盘焦点；QA `02.previewClose focus==source` |
| 3 | 协调器只留三态，删 64pt 边缘分屏 | 已完成 | `stageDropStatus`、`nearEdge`、`splitLeft/splitRight/blockedWidth` 与 finish 里 applyColumnCount 分支全部删除；`FFLinkedDropStatus` 收敛为 reorder/mergeWindow/tearOff |
| 4 | 消除舞台几何双真源 | 已完成 | `applyWindowLayoutGeometry` 不再写 `stage.frame`、也不再二次驱动 `cardDeck.layout`；`handOffPaneContainers` 增加接管期守卫 |
| 4 | 底坞 refresh 在舞台布局后执行、展开限宽 680 居中 | 已完成 | `FFWindowDockCoordinator.refresh` 由 `onVisibleCardGeometryChanged` 触发；QA `02.dockWide slotW=1306 bodyW=680 bodyMidX==slotMidX` |
| 4 | 侧栏异步图标拿到后触发行刷新 | 已完成 | `FFSidebarViewModel.iconReadyPaths + markIconReady`（:150）；`FFSidebarSwiftUIView.requestSidebarIcon` 回调里 `model.markIconReady`（:759） |
| 4 | 玻璃弹窗跟随宿主窗口移动/缩放 | 已完成 | `FFGlassPopoverAnchorBridge.Coordinator` 监听 didMove/didResize/didChangeScreen（:138），实时重算锚点 |
| 4 | 更新测试与 QA 到图 A / 双预览口径 | 已完成 | `FF02CorridorRefactorTests` 5 条改写并通过；QA 场景改为 under-* + preview-* + noDockedBar |

## 验证基线（构建 26121830）

- `make static-scan`：EXIT=0，18/18 项为 0
- `make rust-test`：EXIT=0，241 passed / 0 failed
- `make build`：EXIT=0，`0.8.1-26121829`
- `make swift-test`：EXIT=0，1829 tests / 0 failures（28 skipped：4 条 K03 可选视觉取证 + 24 条被图 A 规格取代的旧栏/旧堆叠断言）
- `make demo`：EXIT=0，桌面副本 `0.8.1-26121830`
- `codesign --verify --deep --strict ~/Desktop/FlowFinder.app`：EXIT=0，Authority = `FlowFinder Local Dev`，quarantine = 0
- `--qa-02` 连续 2 次：均 47/47 PASS，22 张截图，新增 `FlowFinder*.ips` = 0

## 已知取舍

- 24 条旧断言以 `XCTSkip` 显式标记为「被图 A 取代」，不伪造通过；新规格由 5 条专项 + QA 22 张截图覆盖。
- 常驻预览栏按用户裁定整体下线，`hasDockedPreviewBarForTesting` 保留为恒 false 的断言钩子。
