# 真机对账 Runbook（FlowFinder）

> 通用 AX / 截图 / PID 纪律见 `macos-isolated-app-ui-verification`；本文件只写 FlowFinder 对账所需的步骤与判定。
> 每轮开始先 `shared_state_guard.sh snapshot`，结束必须 `verify`。

## 0. 入场

```bash
REPO="/Volumes/Iris-Data/文件管理系统/flowfinder-native"
BUILD_APP="$HOME/Library/Caches/FlowFinderBuild/Products/Debug/FlowFinder.app"
BASE_ID="com.flowfinder.native"

# 先做共享状态快照，输出里的 SNAPSHOT= 就是 SNAPSHOT_DIR
~/.qoder-cn/skills/flowfinder-ledger-claims-audit/scripts/shared_state_guard.sh snapshot

# 用上一行输出的 SNAPSHOT= 替换这里
SNAPSHOT_DIR="/tmp/flowfinder-state.XXXXXX"
```

1. 确认构建来源、版本、构建号、mtime；不要用桌面副本做实验。
2. 记录桌面副本 PID / 路径 / 版本；只读，不启动、不退出、不改偏好。
3. 记录已存在的 `/tmp/flowfinder-verify.*` 与 `com.flowfinder.native.verify.*`；如果本轮开始前就有，先报告，不要当成本轮残留。
4. 若桌面实例正在运行：允许运行副本，但必须确认副本产物 ID 与桌面不同（假隔离检查见 `macos-bundle-id-isolation-verification`）。

## 1. 创建独立副本

```bash
COPY_OUT=$(mktemp -d /tmp/flowfinder-copy.XXXXXX)
~/.qoder-cn/skills/flowfinder-ledger-claims-audit/scripts/make_verify_copy.sh \
  --app "$BUILD_APP" \
  --base-id "$BASE_ID" \
  --out-root "$COPY_OUT"
```

脚本会输出：

```text
VERIFY_DIR=...
APP_COPY=...
VERIFY_ID=com.flowfinder.native.verify.<timestamp>.<pid>
SOURCE_ID=...
ACTUAL_ID=...
EXECUTABLE=...
```

继续前确认：

- `ACTUAL_ID == VERIFY_ID`，且 `ACTUAL_ID != BASE_ID`。
- `codesign --verify --deep "$APP_COPY"` 通过。
- 可执行文件存在且可执行。

脚本默认拒绝从 `~/Desktop` 与 `/Applications` 复制；需要测桌面产物时，先由用户明确同意并手动复制，不要改脚本绕过。

## 2. 夹具

统一使用 `/tmp/flowfinder-audit.<timestamp>/`：

```bash
AUDIT_DIR=$(mktemp -d /tmp/flowfinder-audit.XXXXXX)
FIXTURE="$AUDIT_DIR/fixtures"
mkdir -p "$FIXTURE/left" "$FIXTURE/right" "$FIXTURE/deep/nested"
```

```text
fixtures/
├── left/
│   ├── 普通文件.txt
│   ├── 重复A.txt
│   ├── 重复B.txt
│   ├── f1.dat ... f5.dat
│   ├── 深路径目录/
│   └── symlink -> 普通文件.txt
├── right/
└── deep/
    └── nested/
```

- 文件内容、尺寸、mtime 可控；重复文件用于查重；小文件用于单位显示；深路径用于截断。
- 需要测删除 / 废纸篓时，夹具必须是一次性、可安全丢弃的。
- 不要用真实 `~/Desktop` / `~/Documents` 做常规测试；只有 C1 类「新身份首启受保护目录」需要真实目录，且必须用全新副本单独测。
- 夹具里不要放用户的真实文件；测完整个 `/tmp/flowfinder-audit.*` 删除。

## 3. 预置路径与首次启动

```bash
defaults write "$VERIFY_ID" last_left_path -string "$FIXTURE/left"
defaults write "$VERIFY_ID" last_right_path -string "$FIXTURE/right"
```

- 只写本轮需要的键，不 `defaults import` 基础域，不复制用户收藏 / 标签 / 窗口状态。
- 写偏好前副本必须未运行；运行中写会被退出回写覆盖。
- 首启受保护目录测试不要预置路径，用全新副本直接启动。

启动：

```bash
open -n "$APP_COPY"
sleep 1
PID=""
for p in $(pgrep -f -- "$APP_COPY/Contents/MacOS/"); do
  cmd=$(ps -p "$p" -o command= 2>/dev/null || true)
  case "$cmd" in
    "$APP_COPY/Contents/MacOS/"*) PID="$p"; break ;;
  esac
done
[ -n "$PID" ] || { echo "未找到副本进程" >&2; exit 1; }
ps -p "$PID" -o pid=,command=
```

- 不按名字取 PID；`pgrep -x FlowFinder` 会命中桌面副本。
- 记录 `CFBundleShortVersionString` / `CFBundleVersion` / 窗口 ID / AXPosition / AXSize。
- 若 `open -n` 仍打开桌面实例，按完整路径重新找；找不到就停止，不猜。

## 4. 取证与驱动

### 4.1 菜单 / 快捷键前置

测试任何菜单项、快捷键前：

1. 关闭设置、任务中心、查重、批量重命名等所有工具窗口。
2. 确认主窗口是键窗口（`AXMain` / `AXFocused`）。
3. 重新读菜单项的 `enabled`，再驱动。

2026-10-23 实测：工具窗口为键窗口时，`设置 ⌘,`、`工具 › 重复文件扫描…`、`⌘T` 全部表现为无响应，关掉工具窗口后恢复。不要把这类假象记成产品缺陷。

### 4.2 AX 清点

- 只查当前窗口 / 可见行；不要对整个大列表跑 `entire contents`。
- 每次激活、切单双栏、改侧栏、弹 sheet 后重新取 AX 几何；不复用旧坐标。
- **不要设置 `AXSelectedRows`**：FlowFinder 在 `FileListView.swift:153` 有必崩路径（SIGTRAP，2/2 复现）。需要选中一行时，请用户单击一次；不要用 AX 写选中。
- 需要 AXPress 的元素先检查 action 是否支持；返回「不支持」时转人工点击或记未验。
- 要把 SIGTRAP / `open(2)` 卡死符号化到源码行时，用 `macos-app-crash-hang-forensics`；本文件只记录阻塞位置与根因方向。

### 4.3 截图

- 优先按窗口 ID 截图；拿不到窗口 ID 时用 `screencapture -R`，但 `-R` 取最上层内容，Qoder 压顶时会截错。
- 截图后必须实际读取图片，记录尺寸与遮挡物；文件存在不等于证据干净。
- Qoder 长期压住副本时，视觉项可能只能记「未验（遮挡）」，不要用 AX 文本冒充视觉通过。

### 4.4 文件操作核对

涉及拖拽、移动、删除、重命名、批量整理：

- 操作前后各记一次两栏计数与路径。
- 操作后核对文件系统：源是否消失、目标是否出现、是否多出副本、是否残留。
- 同盘默认移动，跨盘默认复制；必须在报告里写清是移动还是复制。
- 应用内操作会刷新列表；外部终端变更可能不刷新。不要把两者混成「列表不响应变更」。

### 4.5 窗口识别

不要用「左边的窗口」「新窗口」这种相对描述。用：

- 窗口标题 / 标签名；
- `AXPosition` + `AXSize`；
- 窗口 ID；
- 当前路径与项数。

2026-10-23 实测：让用户点「新窗口」红灯，实际关掉的是原窗口；原因是口头定位不准，不是产品缺陷。操作前先确认目标窗口的唯一标识。

## 5. 物理动作协议

一次只给一个动作，格式：

```text
请做一件事：<精确目标 + 精确操作>
预期：<可观察结果>
完成回我「好了」；没反应/异常回「没反应」或「崩了」。
```

- 不在一轮里让用户点两下、拖两次或先点再关。
- 用户说「大概拖了一下」「不确定」时，记为无效动作，重新给受控步骤；不要拿不确定的操作当证据。
- 用户说「这个我测不了」时，记未验 + 原因，不反复要求。
- 每次用户操作后，先读现场（AX、窗口、文件系统、截图），再下结论；不要凭预期写「通过」。
- 用户纠正路径 / 窗口时，立即按要求核对，不辩解；以现场为准修正结论。

## 6. 声称拆分与判定

对每个 R4 / R-xx / J-xx：

| 字段 | 内容 |
|---|---|
| 原文 | 台账 / R4 的一句话原话 + `file:line` |
| 子项 | 入口、文案、机制、状态、行为、持久化…… |
| 测法 | 自动化 / AX / 截图 / 文件系统 / 用户物理动作 |
| 结果 | 成立 / 部分成立 / 冲突 / 未验 |
| 证据 | 日志、截图、AX 输出、文件系统前后 |

已核实的拆分样例：

- **R4-05**：不是「tooltip 置灰」，而是「FTP 内联提示 + 连接按钮禁用 + 端口 445→21 联动」；先验证机制，再判文档对错。
- **C2 全屏**：菜单里有系统注入的「进入全屏幕」，不等于工程声明了全屏支持，也不等于行为已验证。
- **C4 外部变更**：应用内拖拽 / 删除会刷新；外部终端变更不刷新。结论必须限定「外部变更」。
- **R4-18**：只选中新项 ≠ 进入内联重命名；必须看到行内编辑框与光标。
- **R4-21**：位置完整路径、说明占位、其他子项要分开；被 AX 崩溃挡住时只能写部分成立 / 未验。

## 7. 收尾

```bash
# 1) 按完整路径确认 PID 后退出副本
cmd=$(ps -p "$PID" -o command= 2>/dev/null || true)
case "$cmd" in
  "$APP_COPY/Contents/MacOS/"*) kill "$PID" ;;
  *) echo "拒绝结束 pid $PID：$cmd" >&2 ;;
esac
sleep 1

# 2) 删除本轮副本与夹具；先确认路径前缀
case "$COPY_OUT" in
  /tmp/flowfinder-copy.*) rm -rf "$COPY_OUT" ;;
  *) echo "拒绝删除 $COPY_OUT" >&2 ;;
esac
case "$AUDIT_DIR" in
  /tmp/flowfinder-audit.*) rm -rf "$AUDIT_DIR" ;;
  *) echo "拒绝删除 $AUDIT_DIR" >&2 ;;
esac

# 3) 删除本轮 verify 域
for d in $(defaults domains | tr ',' '\n' | sed 's/^[[:space:]]*//' | grep -E '^com\.flowfinder\.native\.verify\.'); do
  defaults delete "$d" 2>/dev/null || true
  plist="$HOME/Library/Preferences/${d}.plist"
  if [ -f "$plist" ]; then
    # defaults delete 可能留下空 plist，域仍会出现在 defaults domains
    if ! defaults read "$d" 2>/dev/null | grep -q '='; then
      rm -f "$plist"
    else
      echo "WARN: verify domain still has keys: $d" >&2
    fi
  fi
done

# 4) 核对共享状态与残留
~/.qoder-cn/skills/flowfinder-ledger-claims-audit/scripts/shared_state_guard.sh verify \
  --snapshot "$SNAPSHOT_DIR"
```

若共享 JSON / 裸 ID defaults 的 md5 变了：

1. 用快照里的 `shared-json.backup.json` 与当前文件 `diff`，确认改了哪个键。
2. 用 `bare-defaults.backup.plist` 与当前 `defaults export` 对比。
3. 只有确认是本轮副本点击导致，才恢复；恢复后重跑 `verify`。
4. 如果可能是用户自己改了设置，先问用户，不覆盖。

最终报告必须写：

```text
shared_json_md5_before / after
bare_defaults_md5_before / after
verify_domains: 0
verify_processes: 0
verify_dirs: 0
desktop_copy: pid/path/version unchanged
evidence: ...
```

## 8. 常见未验及阻塞原因

| 项 | 阻塞 | 写法 |
|---|---|---|
| VoiceOver 全走查 | 用户不测 / 系统级开关 | 未验：用户明确不测，未启动 VoiceOver |
| 高对比度 | 需改系统辅助功能设置 | 未验：未改系统设置 |
| 60fps / 手感 | 需 Instruments 或主观评价 | 未验：只有几何证据，无帧率采样 |
| SMB 真实连接 | 无服务器凭据 | 未验：无可用 SMB 服务器 |
| 查重「实际执行删除 / 失败 sheet」 | 只验到确认弹窗 / 无失败样本 | 未验：未执行最终删除或未构造失败 |
| R4-31 色点 | `AXPress` 不支持，需真实鼠标 | 未验：等待一次物理点击 |
| 长路径中段截断 | 缺极端路径样本 | 未验：夹具未覆盖 |
| 被 AX 崩溃挡住的选择类验收 | `AXSelectedRows` SIGTRAP | 未验：改用物理单击仍未完成时明确写 |
