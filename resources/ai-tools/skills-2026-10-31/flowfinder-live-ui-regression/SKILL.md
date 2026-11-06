---
name: flowfinder-live-ui-regression
description: "FlowFinder 两条导航缺陷的真机复跑闭环：make build 自动备份并重启桌面副本 → 处理/绕开 TCC 后按完整路径定位 PID → 证据与自造夹具只放 /tmp（不写用户卷）→ 复跑「收藏已选中复点应回根」与「清空搜索后 Return 不得进入首项」→ 清空前 AX 确认搜索框焦点并核对目录/废纸篓计数 → 只读核验并用物理取消恢复未选择基线 → 同轮同步 REQUIREMENTS-LEDGER.md 与 HANDOVER.md，不 commit/push。Use when asked to 复跑 fix1/fix2、复核收藏复点、复核清空搜索 Return、验证 26102501 起两条导航修复，或改动 SidebarView 收藏导航 / MainWindowController 搜索回车后做真机回归。"
---

# FlowFinder 两条导航回归 · 真机复跑

## 适用与不适用

适用于以下改动后的固定真机回归：

- `SidebarView.swift` 的 `FFFNoDisclosureOutlineView` / `navigateToSelectedFavorite()`：收藏行已选中时再次单击必须回到收藏根。
- `MainWindowController.paneToolbarDidRequestOpenResult` / `PaneToolbar` 搜索框：清空搜索词后按 Return 不得落到首项并打开。

不适用：

| 需求 | 改用 |
|---|---|
| 构建产物覆盖桌面副本的完整部署判定 | `flowfinder-desktop-copy-deploy` |
| 全量 / 分批 XCTest、镜像与聚焦红绿 | `flowfinder-xctest-batch-verification` |
| 台账逐条对账、通用 UI 审计 | `flowfinder-ledger-claims-audit` |
| 只更新台账 / 交接 | `flowfinder-docs-sync` |

## 安全红线

1. **不代点 TCC。** `make build` 重签并重启桌面副本后会重置 TCC，可能弹出系统「访问桌面」与应用内「需要文件访问权限」。让用户处理；未处理前把真机步骤记为 Blocked。`FF_SKIP_PERMISSION_GATE=1` 只跳过应用内权限门，不绕过系统 TCC。
2. **不写用户卷。** 自造夹具只放 `/tmp/ff-live-regression.<timestamp>/`；收藏回归只用已存在的收藏与子目录，不在收藏内新建、改名或删除。
3. **禁止写 AX `AXSelectedRows`。** [FileListView.swift:147](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/FlowFinder/FlowFinder/UI/FileListView.swift#L147) 存在 `unsafeBitCast` 崩溃路径，现有审计已 2/2 复现 SIGTRAP。只读取选中态；恢复基线用空白处单击 / Esc / 切目录 / ⌘R。
4. **⌘A/Delete 前必须过焦点闸门。** 先由 `scripts/live_regression_preflight.sh --assert-search-focus` 同时确认「前台 PID = 桌面副本 PID」与「AX 焦点 = 搜索框」。任一不成立就停止，不发送合成按键。
5. **清空前后的计数必须一致。** 记录当前目录顶层项数与 `~/.Trash` 项数（预检经 Finder 统计）；清空后只要任一变化，立即停止并检查废纸篓，不继续按 Return。
6. **不按名字杀进程。** 只按 `~/Desktop/FlowFinder.app/Contents/MacOS/FlowFinder` 完整路径定位 PID；不运行 `make swift-test`（含 `pkill -f "MacOS/FlowFinder"`）。
7. **不 commit、不 push。** 只改工作区文档；提交与发布等用户明确指令。

## 固定流程

### 1. 记录现场

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native
git status --short | wc -l
git log -1 --format='%h %ad %s' --date=short
make version
```

记录分支、HEAD、未提交条数、当前版本。桌面副本版本只从产物读，不从文档推断。

### 2. 构建并确认桌面副本

```bash
make build
```

`build` 会递增构建号、备份旧桌面副本到 `/tmp/ff-desktop-backup/`、覆盖并重启 `~/Desktop/FlowFinder.app`（见 [Makefile:65](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/Makefile#L65)）。构建后用只读预检确认：

```bash
set -o pipefail
bash /Users/waltxao/.qoder-cn/skills/flowfinder-live-ui-regression/scripts/live_regression_preflight.sh \
  --dir "$HOME/Downloads" | tee /tmp/ff-live-regression.preflight.txt
```

记录输出中的 `BUNDLE_VERSION`、`PID`、`CODESIGN`、`DIR_COUNT`、`TRASH_COUNT`。若已有预期构建号（例如来自 CI 或用户指定），再加 `--expect-version <值>` 做硬校验。若预检退出 2/3/4，按输出处理，不绕过。

### 3. 处理 TCC 与权限门

重启后若出现系统 TCC 或应用内权限门：

- 请用户手动处理，不代点「允许」。
- 用户处理后重新跑预检；仍被挡住则记 `Blocked — TCC/permission gate`，保留截图与弹窗原文。
- 预检用 Finder 统计废纸篓；首次可能弹出「Qoder 想控制访达」自动化授权，同样由用户处理。`TRASH_COUNT=unreadable` 时不得清空搜索。

### 4. 复跑回归 1：收藏已选中复点回根

1. 单击一个**已存在且含子目录**的收藏，进入其根目录。
2. 进入其中一个子目录，记录当前路径。
3. 单击同一收藏行**一次**（不是双击），期望回到收藏根。
4. 截图 `fix1-inside.png`（进入子目录后）与 `fix1-after-reselect.png`（复点后）。
5. 仍停在子目录 = 回归复现；检查 `onReselectRow` 是否接线、位移阈值是否吞掉单击。

### 5. 复跑回归 2：清空搜索后 Return 不进入首项

1. 回到收藏根。按 `⌘F` 聚焦搜索框，输入一个能命中的词，等待列表过滤，截图 `fix2-search.png`。
2. 再按 `⌘F`，运行焦点闸门并把输出留档：

```bash
set -o pipefail
LOG=/tmp/ff-live-regression.<timestamp>
mkdir -p "$LOG"
bash /Users/waltxao/.qoder-cn/skills/flowfinder-live-ui-regression/scripts/live_regression_preflight.sh \
  --assert-search-focus --dir "<当前目录>" | tee "$LOG/pre.txt"
PRE_DIR_COUNT=$(awk -F= '$1=="DIR_COUNT"{print $2}' "$LOG/pre.txt")
PRE_TRASH_COUNT=$(awk -F= '$1=="TRASH_COUNT"{print $2}' "$LOG/pre.txt")
```

只有退出码为 `0` 才继续；`DIR_COUNT` 或 `TRASH_COUNT` 为 `unreadable` 也停止，并记 Blocked。

3. 立即发送 `⌘A`、`Delete`，确认搜索框已空。再跑一次只读预检并比较计数：

```bash
set -o pipefail
bash /Users/waltxao/.qoder-cn/skills/flowfinder-live-ui-regression/scripts/live_regression_preflight.sh \
  --dir "<当前目录>" | tee "$LOG/post.txt"
POST_DIR_COUNT=$(awk -F= '$1=="DIR_COUNT"{print $2}' "$LOG/post.txt")
POST_TRASH_COUNT=$(awk -F= '$1=="TRASH_COUNT"{print $2}' "$LOG/post.txt")
printf 'dir %s -> %s | trash %s -> %s\n' "$PRE_DIR_COUNT" "$POST_DIR_COUNT" "$PRE_TRASH_COUNT" "$POST_TRASH_COUNT"
```

任一计数变化或变为 `unreadable` 就**停止**：检查废纸篓、报告可能的误删，不继续 Return。

4. 在确认计数一致且可读后按 `Return`，期望仍停留在当前收藏根，不进入任何文件夹。
5. 截图 `fix2-after-empty-return.png`，并用窗口标题 / 面包屑 / AX 路径确认仍在原目录。

### 6. 恢复未选择基线

- 在文件列表空白处单击，或按 `Esc`；必要时切到另一目录再切回并 `⌘R`。
- 只读确认详情栏显示「未选择文件」。
- **不要**用 AX 写 `AXSelectedRows`。若仍残留旧选中项，记录为已知缺陷（详情栏与选中同步问题）并停止，不写 AX。

### 7. 同轮同步文档

按 `flowfinder-docs-sync` 更新：

- `docs/REQUIREMENTS-LEDGER.md`：对应 R-xx 行补当轮构建号、两条回归的通过/失败、证据文件名、未验项。
- `docs/HANDOVER.md`：新增或更新 §1.x，写清构建号、TCC 状态、真机结果、未验项。
- 只写当轮实测数字；只跑单测时写「仅单项，全套未重跑」。
- 未提交、未推送。

## 聚焦单测（可选，改代码后）

在 `/tmp` 镜像内跑，不在源工程跑：

```bash
mkdir -p /tmp/flowfinder-test-home/Desktop /tmp/flowfinder-test-home/Documents
timeout 300 xcodebuild test \
  -project "$MIRROR/FlowFinder/FlowFinder.xcodeproj" \
  -scheme FlowFinderTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/flowfinder-xctest-derived \
  -only-testing:FlowFinderTests/FFBatch2IntegrationTests/testSearchEnterWithEmptyQueryDoesNotOpenFirstItem \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO | tee /tmp/ff-fix2-focused.log
grep -E 'Executed [0-9]+ tests, with [0-9]+ failures?' /tmp/ff-fix2-focused.log | tail -1
```

测试存在位置：[FFBatch2IntegrationTests.swift:261](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/FlowFinder/Tests/FlowFinderTests/FFBatch2IntegrationTests.swift#L261)。镜像、隔离与红绿口径见 `flowfinder-xctest-batch-verification`。

## 证据命名

统一写入 `/tmp/ff-live-regression.<yyyymmddHHMM>/`：

| 文件 | 内容 |
|---|---|
| `preflight.txt` | PID、路径、版本、签名、前台归属、目录/废纸篓计数、AX 焦点输出 |
| `fix1-inside.png` | 进入收藏子目录后 |
| `fix1-after-reselect.png` | 单击同一收藏一次后 |
| `fix2-search.png` | 搜索命中、清空前 |
| `fix2-after-empty-return.png` | 清空并 Return 后仍在原目录 |
| `ff-fix2-focused.log` | 聚焦单测原始输出（若跑） |

归档到 `docs/images/` 只在用户明确要求时执行。

## 失败判定

| 现象 | 判定 | 动作 |
|---|---|---|
| 复点同一收藏仍停在子目录 | 回归 1 复现 | 查 `onReselectRow` 接线与 ≤3pt 位移判定 |
| 清空后 Return 进入首项 | 回归 2 复现 | 查空词 guard 是否在 `activatePane` 之后仍继续落首项 |
| 预检退出 3 | 前台或焦点不是搜索框 | 停止，不发送 ⌘A/Delete；请用户点搜索框后重试 |
| 预检退出 4 | AX 不可用/无权限 | 记 Blocked；不盲发合成按键 |
| 清空后目录或废纸篓计数变化 | 可能发生误删 | 立即停止，检查废纸篓并报告；不继续 Return |
| 详情栏残留已删/旧选中 | 已知未修缺陷 | 记录现象与证据；不写 AX 选中 |
| 应用弹出 TCC / 权限门 | 环境阻塞 | 请用户处理；未处理前记 Blocked |

## 完成检查

- [ ] `make build` 版本、桌面副本 `CFBundleVersion`、PID 归属三者一致
- [ ] TCC 状态已记录，未代点允许
- [ ] 回归 1 有 `fix1-inside.png` 与 `fix1-after-reselect.png`
- [ ] 回归 2 有 `fix2-search.png` 与 `fix2-after-empty-return.png`
- [ ] 清空前焦点闸门退出码 0；清空前后目录/废纸篓计数一致
- [ ] 未写 AX `AXSelectedRows`；基线恢复方式与残留现象已记录
- [ ] 台账与 HANDOVER 同轮更新，数字来自当轮实测
- [ ] 未 commit、未 push

## 资源

- [references/runbook.md](references/runbook.md)：逐步命令、判定表与失败签名。
- `scripts/live_regression_preflight.sh`：只读预检；`--assert-search-focus` 是 ⌘A/Delete 前的硬闸门。

## 来源

- 来源会话：`7ca3afbf-ffba-4298-bedd-73125b13eb76`（2026-10-25，两条导航缺陷修复与真机复核）。
- 当轮记录：`docs/HANDOVER.md` §1.34、`docs/REQUIREMENTS-LEDGER.md` 2026-10-25 行（构建 `0.8.0-26102501`；后续构建沿用同一回归）。
- 安全闸门：2026-10-26 用户要求「先验焦点、后验废纸篓」；预检脚本在本机实测（当次：桌面副本 `0.8.0-26102601`，Finder 废纸篓计数 606，前台非 FlowFinder 时闸门退出 3；数字仅作脚本验证记录，不作为当前基线）。
- AX 写选中风险：`flowfinder-ledger-claims-audit/references/live-audit-runbook.md` 与 `FileListView.swift:147`。
