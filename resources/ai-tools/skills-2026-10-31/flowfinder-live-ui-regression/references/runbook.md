# 真机复跑 Runbook

## 0. 前置条件

| 项 | 要求 |
|---|---|
| 仓库 | `/Volumes/Iris-Data/文件管理系统/flowfinder-native` |
| 桌面副本 | `~/Desktop/FlowFinder.app`，由 `make build` 自动覆盖并重启 |
| 构建号 | 从桌面副本 `Contents/Info.plist` 读取，不沿用文档或上一轮数字 |
| 权限 | 系统 TCC 与应用内权限门已由用户处理 |
| 证据目录 | `/tmp/ff-live-regression.<yyyymmddHHMM>/` |

先记录：

```bash
cd /Volumes/Iris-Data/文件管理系统/flowfinder-native
git status --short | wc -l
git log -1 --format='%h %ad %s' --date=short
make version
```

## 1. 构建与预检

```bash
make build
```

构建末尾会调用 `scripts/deploy-desktop-copy.sh`：签名门禁 → 备份旧版到 `/tmp/ff-desktop-backup/FlowFinder-<旧版本>.app` → 覆盖桌面副本 → 校验 → 重启（见 [deploy-desktop-copy.sh:62](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/scripts/deploy-desktop-copy.sh#L62)）。

只读预检：

```bash
set -o pipefail
SKILL=/Users/waltxao/.qoder-cn/skills/flowfinder-live-ui-regression
bash "$SKILL/scripts/live_regression_preflight.sh" \
  --dir "$HOME/Downloads" | tee /tmp/ff-live-regression.preflight.txt
```

记录 `BUNDLE_VERSION`、`PID`、`CODESIGN`、`DIR_COUNT`、`TRASH_COUNT`。若已有预期构建号，再加 `--expect-version <值>` 硬校验；不要把「从桌面副本读出的版本」再传回 `--expect-version`，那会变成自比较。

预检退出码：

| 码 | 含义 | 动作 |
|---|---|---|
| 0 | PID、版本、签名、计数与 AX 读取正常 | 继续 |
| 1 | 版本/签名/参数错误 | 修正后重跑，不绕过 |
| 2 | 桌面副本未运行 | `open ~/Desktop/FlowFinder.app` 后重跑 |
| 3 | 焦点/证据闸门失败：前台或焦点不对，或目录/废纸篓计数不可读 | 停止，不发送按键 |
| 4 | AX 不可用或无辅助功能权限 | 记 Blocked |

## 2. TCC 与权限门

`make build` 后首次启动可能依次出现：

1. 系统「FlowFinder 想访问『桌面』」TCC。
2. 应用内「需要文件访问权限」门。

处理纪律：

- 不代点「允许」。
- 请用户先处理 TCC，再点应用内「稍后」。
- 处理后重跑预检；仍被挡住就记 `Blocked — TCC/permission gate`，保留弹窗截图与原文。
- 预检用 Finder 统计废纸篓；首次可能弹出「Qoder 想控制访达」自动化授权，由用户处理。`TRASH_COUNT=unreadable` 时不得清空搜索。

## 3. 回归 1：收藏已选中复点回根

前置：选一个**已存在且含至少一个子目录**的收藏。示例使用「AI 生图」；不要为了测试在收藏内新建或删除文件。

| 步骤 | 操作 | 期望 | 证据 |
|---|---|---|---|
| 1 | 单击收藏，进入根目录 | 面包屑/标题为收藏根 | — |
| 2 | 进入一个子目录 | 路径含子目录名 | `fix1-inside.png` |
| 3 | 单击同一收藏行一次 | 回到收藏根，仍停留在该收藏 | `fix1-after-reselect.png` |
| 4 | 检查收藏行选中态 | 仍为选中 | 截图内可见 |

判定：

- 回到根 = 通过。
- 仍停在子目录 = 回归复现。检查：
  - `FFFNoDisclosureOutlineView` 的 `mouseDown` 是否记录按下前选中行；
  - `onReselectRow` 是否接到 `navigateToSelectedFavorite()`；
  - `super` 后位移是否 ≤3pt（拖拽重排不应触发导航）。

## 4. 回归 2：清空搜索后 Return 不进入首项

前置：回到收藏根。当前目录必须有至少两个顶层项，且第一项是可进入的文件夹，才能区分「留在原地」与「进入首项」。

若现有收藏无法提供可区分的首项，在 `/tmp/ff-live-regression.<yyyymmddHHMM>/fixture/` 建 `a-folder/` 与 `b.txt`，用 `⌘⇧G` 进入；不要在用户收藏或用户目录里造数据。

### 4.1 准备变量

```bash
CUR="<当前目录绝对路径>"
LOG=/tmp/ff-live-regression.<yyyymmddHHMM>
mkdir -p "$LOG"
```

### 4.2 执行搜索

1. 按 `⌘F` 聚焦当前面板搜索框。
2. 输入一个能命中的词，等待列表过滤。
3. 截图 `fix2-search.png`，记录结果数。

### 4.3 焦点闸门 + 清空前计数（硬性）

```bash
set -o pipefail
bash "$SKILL/scripts/live_regression_preflight.sh" \
  --assert-search-focus --dir "$CUR" | tee "$LOG/pre.txt"
PRE_DIR_COUNT=$(awk -F= '$1=="DIR_COUNT"{print $2}' "$LOG/pre.txt")
PRE_TRASH_COUNT=$(awk -F= '$1=="TRASH_COUNT"{print $2}' "$LOG/pre.txt")
```

必须同时满足：

- 退出码为 `0`；
- `FRONTMOST_PID` 等于桌面副本 PID；
- `FOCUSED_IS_SEARCH=1`；
- `DIR_COUNT` 与 `TRASH_COUNT` 都不是 `unreadable`。

任一不满足就停止。不要「先按了再说」；`CGEvent` / AppleScript 按键不按 PID 作用域，焦点错时 `⌘A/Delete` 会落到文件列表。

### 4.4 清空并核对

在闸门通过后立即发送 `⌘A`、`Delete`。然后：

```bash
set -o pipefail
bash "$SKILL/scripts/live_regression_preflight.sh" \
  --dir "$CUR" | tee "$LOG/post.txt"
POST_DIR_COUNT=$(awk -F= '$1=="DIR_COUNT"{print $2}' "$LOG/post.txt")
POST_TRASH_COUNT=$(awk -F= '$1=="TRASH_COUNT"{print $2}' "$LOG/post.txt")
printf 'dir %s -> %s | trash %s -> %s\n' \
  "$PRE_DIR_COUNT" "$POST_DIR_COUNT" "$PRE_TRASH_COUNT" "$POST_TRASH_COUNT"
```

| 结果 | 动作 |
|---|---|
| 两个计数都不变且可读 | 继续 |
| 任一变化或变为 `unreadable` | 立即停止；检查 `~/.Trash`；报告可能误删；不按 Return |
| 搜索框未清空 | 停止；重新聚焦后重试，仍失败记 Blocked |

### 4.5 按 Return

- 期望：仍停留在当前收藏根，未进入任何文件夹。
- 截图 `fix2-after-empty-return.png`。
- 用窗口标题、面包屑或 AX 路径确认目录未变化。

判定：进入首项 = 回归复现。检查 [MainWindowController.swift:3384](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/FlowFinder/FlowFinder/UI/MainWindowController.swift#L3384) 的空词 guard 是否在落首项之前返回。

## 5. 恢复未选择基线

允许的操作：

1. 在文件列表空白处单击。
2. 按 `Esc`。
3. 切到另一目录再切回，必要时 `⌘R`。

只读确认详情栏显示「未选择文件」。

禁止：

- 写 AX `AXSelectedRows`（SIGTRAP 风险，见 [FileListView.swift:147](file:///Volumes/Iris-Data/文件管理系统/flowfinder-native/FlowFinder/FlowFinder/UI/FileListView.swift#L147)）。
- 用 AX 写选中来「清理」详情栏。

若上述物理操作后仍残留旧选中项：记录为「详情栏与选中同步残留」已知缺陷，保存截图，停止，不改产品代码。

## 6. 聚焦单测

只在 `/tmp` 镜像内跑；源工程零改动：

```bash
set -o pipefail
mkdir -p /tmp/flowfinder-test-home/Desktop /tmp/flowfinder-test-home/Documents
MIRROR=${MIRROR:-/tmp/ff-fix-mirror}
timeout 300 xcodebuild test \
  -project "$MIRROR/FlowFinder/FlowFinder.xcodeproj" \
  -scheme FlowFinderTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/flowfinder-xctest-derived \
  -only-testing:FlowFinderTests/FFBatch2IntegrationTests/testSearchEnterWithEmptyQueryDoesNotOpenFirstItem \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO 2>&1 | tee /tmp/ff-fix2-focused.log
echo "exit=$?"
grep -E 'Executed [0-9]+ tests, with [0-9]+ failures?' /tmp/ff-fix2-focused.log | tail -1
```

判定：

- 有 `Executed 1 test, with 0 failures` 且 `** TEST SUCCEEDED **` = 通过。
- 有 `Executed` 但 failures > 0 = 真失败。
- 无 `Executed` 且有 `Testing cancelled because the build failed` = 编译失败，不是产品回归。
- 不要运行 `make swift-test`。

## 7. 文档同步

使用 `flowfinder-docs-sync`，同一轮完成：

| 文件 | 至少写入 |
|---|---|
| `docs/REQUIREMENTS-LEDGER.md` | 构建号、两条回归结果、证据文件名、未验项 |
| `docs/HANDOVER.md` | 新 §1.x 或更新当前 §1.x、TCC 状态、下一步 |
| `CHANGELOG.md` | 仅行为/版本变化时补「未发版」段 |

数字口径：

- 只跑单测：写「仅单项，全套未重跑」，不改 XCTest 总数。
- 真机结果：写实际点击/按键与截图，不写「应该没问题」。
- 未提交、未推送。

## 8. 证据与报告模板

```text
日期 / 分支 / HEAD / 未提交条数:
构建号 / 桌面副本版本 / PID / 证据目录:
TCC: 已处理 / Blocked
回归 1: pass / fail | fix1-inside.png / fix1-after-reselect.png
回归 2: pass / fail | fix2-search.png / fix2-after-empty-return.png
清空计数: dir A->B | trash A->B
聚焦单测: exit / Executed N tests, M failures（或未跑）
基线恢复: 未选择文件 / 残留（已知缺陷）
文档: 台账行 / HANDOVER §x.x
提交: 未提交、未推送
```
