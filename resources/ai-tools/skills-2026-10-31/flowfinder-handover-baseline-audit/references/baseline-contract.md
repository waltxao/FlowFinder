# FlowFinder 接手基线快照（2026-10-23）

> 这是快照，不是当前真值。每次接手都要重新测量；这里的数字只用于解释判据和已知陷阱，禁止直接写进当轮文档。
> 同日 15:15 复核时，另一会话仍在更新交接文档：工作区从 108 变为 109，台账第 9 行已从 430 改为 516，J4-08 已从 ✅ 改为 🔧，`/tmp` 镜像也已出现。以下保留 10:30 与 15:15 两个时点的差异，用来说明为什么必须重测。

## 当前基线（2026-10-23 实测）

| 项 | 实测 |
|---|---|
| 仓库 | `/Volumes/Iris-Data/文件管理系统/flowfinder-native` |
| 分支 / HEAD | `feat/v0.9-overhaul` / `925e109` |
| 工作区 | 10:30 为 108 条未提交（含 R-25…R-35、R4 全量、13 个 untracked）、stash 0；15:15 复核为 109 条，另一会话正在追加 §1.28 |
| 桌面副本 | `0.8.0-26102301`；文档记录 PID 16478、窗口 260,30 1400×900；15:15 时 PID 已不存在 |
| XCTest | 516 条 / 17 批；文档声称净 0 失败（实为拼接证据链） |
| 应用内自检 | 7 类 153 通过 / 0 失败 + 布局压力 20 轮 0 失败 |
| 163 的来源 | 153 + 10 条 `[SELFTEST] ①…⑩` 落点断言 |
| Rust | 200 passed / 0 failed |
| 工具链 | Xcode-beta、DevToolsSecurity enabled、rustc 1.96.1 |
| 内置盘余量 | 约 41 GiB |
| 镜像 / derivedData | 10:30 无；15:15 有 `/tmp/ff-fix-mirror` 与 `/tmp/flowfinder-xctest-derived`，构建产物 Bundle ID 仍是基础 ID |

## 证据链（必须一起读）

证据目录：`docs/images/audit-2026-10-23-r4fix/`

| 文件 | 内容 | 关键结论 |
|---|---|---|
| `xctest-516-batch-summary.txt` | 第一批 17 批汇总 | BATCH 3 `TEST-FAILURES`；17 批合计 516 |
| `xctest-516-final-rerun-summary.txt` | 最终源码复跑汇总 | BATCH 1 `TEST-FAILURES`；17 批合计 516 |
| `xctest-batch03-rerun.log` | BATCH 3 单跑 | 48 tests / 0 failures / `TEST SUCCEEDED` |
| `flaky-dupbrowse-isolated-rerun.log` | BATCH 1 的 DuplicateScan 单测单跑 | 1 test / 0 failures / 16.779s / `TEST SUCCEEDED` |
| `selftest-153-final.log` | 自检 | 7 类合计 153 / 0；落点 10；`布局压力自检 20轮 失败0`；`FAIL` 计数 0 |

两份 summary 都是 3226 字节，但**内容不同**：

- batch summary：BATCH 3 失败；
- final rerun summary：BATCH 1 失败。

因此「17 批净 0 失败」不是任意一次 summary 单独成立的结果，而是「16 批通过 + 1 批失败后单跑通过」的拼接口径。写文档时必须写清失败批次、单跑日志和单跑耗时；只引用 summary 文件不足以支撑「净 0」。

## 文档冲突（2026-10-23 核实）

| 位置 | 残留 | 正确当前态 |
|---|---|---|
| `docs/REQUIREMENTS-LEDGER.md:9` | 10:30 仍写「当前总览以 §0 的 430 / 163 为准」；15:15 已改为 516 / 153 | 已解决；以最新读取为准 |
| `docs/HANDOVER.md` 收尾段 | 15:15 仍写「XCTest 430 条…自检 163 项」（约第 1232 行） | 顶部与同步纪律段已是 516 / 153 |
| `docs/REQUIREMENTS-LEDGER.md:41` | §0 批次表停在第二十八轮 | 之后还有 R4 五批/§1.28 |
| `docs/REQUIREMENTS.md:84` | 10:30 标 ✅；15:15 已改为 🔧 | 台账 R-26（`REQUIREMENTS-LEDGER.md:32`）标「部分完成（审计复核）」；两者现在一致 |

行号会随并行写入漂移，用 `grep` 语义定位，不靠固定行号。顶部 `docs/HANDOVER.md:18` 与台账第 9 行已经指向 516 / 153；只有收尾段还是旧数字。不要把历史轮次里的 430/163 全部改掉，只修「当前态」表述。

## 假隔离根因

- `FlowFinder/FlowFinder/Resources/Info.plist:14` 硬编码 `<string>com.flowfinder.native</string>`。
- `FlowFinder/FlowFinder.xcodeproj/project.pbxproj:1101,1146` 的 `PRODUCT_BUNDLE_IDENTIFIER` 也是 `com.flowfinder.native`。
- XCTest 镜像流程只 `sed` pbxproj 时，构建产物的 Bundle ID 仍是基础 ID。2026-10-23 15:15 复核 `/tmp/flowfinder-xctest-derived/Build/Products/Debug/FlowFinder.app/Contents/Info.plist`，实测仍是 `com.flowfinder.native`；此时 `/tmp/ff-fix-mirror` 存在。
- 如果桌面实例正在运行，测试宿主可能被单实例策略结束，表现为 `test runner hung`。修法是在镜像内同时改 `Info.plist` 的 `CFBundleIdentifier`，源工程不动。

## 安全红线

- `Makefile:119` 的 `swift-test` 目标包含 `pkill -f "MacOS/FlowFinder"`，会结束用户正在用的实例；体检和接手阶段不跑。
- `make build` / `make demo` 会递增 `CFBundleVersion`；体检阶段不跑，避免文档构建号与实机号错开。
- 不为了让版本标签可见而 `open ~/Desktop/FlowFinder.app`；用 `PlistBuddy` 读 bundle，进程状态用完整路径 `ps`/`pgrep` 核对。
- `selftest-153-final.log` 末尾的 `[STATE-OVERLAY] mode=error` 是覆盖层状态，不是断言失败；以 `FAIL` 计数、7 类汇总和布局压力行判定。
- 交接会话可能仍在运行并修改文档。体检前后各记一次 `git status` 与 `git diff --stat`；变化时标 `CONCURRENT-CHANGE` 并重跑。15:15 复核时工作区已从 108 变为 109。

## 复跑前必须重测

- 分支、HEAD、dirty 条数、stash；体检前后 `git diff --stat` 是否变化（并行会话）。
- 桌面副本 `CFBundleShortVersionString` / `CFBundleVersion` / `codesign` / 进程存活。
- Xcode、Rust、`DevToolsSecurity`、磁盘余量、镜像持有者。
- 证据文件是否存在、summary 合计、失败批次、单跑日志。
- 台账/HANDOVER 的当前态行是否已更新。
- 镜像构建产物的 Bundle ID 是否真的与桌面副本不同。
