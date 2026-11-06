# 隔离副本 UI 验证：失败模式与来源证据

来源：Qoder 会话 `8e8ea484-01b5-4565-8e7c-e1034f1d68a1`（2026-10-21/22）与 `faddf2ae-84bd-4742-83fa-2491ffc4dd72`（2026-10-23 接手实测，§15–§21）。以下命令、输出和错误文本均来自会话转录；路径、PID 和构建号只是当时的实例，不要在新任务中直接复用。

## 1. 进程名歧义：副本和桌面版都叫 FlowFinder

**现象**

改了 Info.plist 的 `CFBundleName`，但 System Events 里的进程名仍是二进制名：

```text
75913 /private/tmp/FlowFinder-Phase2.app/Contents/MacOS/FlowFinder
FlowFinder
FlowFinder
```

两个进程都叫 `FlowFinder`。按 `process "FlowFinder"` 或 `tell application "FlowFinder"` 操作时，命中的可能是用户正在用的桌面副本。

**根因**

`CFBundleName` / `CFBundleDisplayName` 是显示名；System Events 的进程名来自可执行文件。不能把显示名当作进程定位依据。

**处理**

先用副本可执行路径取 PID，再按 `unix id` 操作：

```bash
pgrep -fl -- "/private/tmp/FlowFinder-Phase2.app/Contents/MacOS/FlowFinder"
ps -p 75913 -o pid=,command=
osascript -e 'tell application "System Events" to tell (item 1 of (every application process whose unix id is 75913)) to get {name, count of windows}'
```

新 Skill 使用 `every application process whose unix id is ...` 取 `item 1`，避免 `first ... whose` 的索引问题。

## 2. `first ... whose unix id` 报 `-1719`

**错误原文**

```text
execution error: “System Events”遇到一个错误：不能获得“application process 1 whose unix id = 49728”。无效的索引。 (-1719)
```

**处理**

- 等待进程完成 AX 注册后重试。
- 改用：

```applescript
tell application "System Events"
  set procs to every application process whose unix id is 49728
  if (count of procs) = 0 then return "no-process"
  set p to item 1 of procs
end tell
```

会话后续用 `every ... whose unix id is 50057` 成功拿到了进程。

## 3. `position` / `size` 返回 `missing value`

**输出**

```text
FlowFinder, missing value, missing value, 1
```

**处理**

改读 AX 属性：

```applescript
tell application "System Events"
  tell (item 1 of (every application process whose unix id is 49728))
    get {name of window 1, ¬
      value of attribute "AXPosition" of window 1, ¬
      value of attribute "AXSize" of window 1, ¬
      value of attribute "AXMain" of window 1}
  end tell
end tell
```

会话随后得到：

```text
FlowFinder, 311, 92, 856, 900, true
```

## 4. 激活后窗口几何变化，旧坐标失效

**输出**

激活前：`311, 92, 856, 900`  
激活后：`311, 92, 1609, 900`

**原因**

窗口可能处于单/双栏切换、布局动画或权限弹窗后的恢复过程。按旧尺寸截取会裁掉右侧内容，或截到目标窗口之外的区域。

**处理**

每次 `activate`、切模式、隐藏侧栏、弹窗关闭后都重新读取 `AXPosition` / `AXSize`，再执行 `screencapture -R`。

## 5. 坐标点击误伤：不要跨实例复用坐标

**经过**

第一次截图 `260,30,1400,900` 时出现 TCC 权限弹窗。助手尝试用 AppleScript 点「不允许」失败，随后用坐标点击弹窗按钮；点击后临时副本的几何从 `856×900` 变为 `1609×900`，并且出现了用户窗口/Qoder 被激活的迹象。转录无法确认点击最终落在哪个实例，但这正是「进程名歧义 + 跨实例坐标」的典型风险。

**处理**

- 不用上一个实例的坐标去点另一个实例。
- 先按 PID 确认窗口，再在同一轮内重新截图、取坐标、点击、复核。
- 能 AXPress 就不坐标点击。
- 权限弹窗无法通过 AX 找到按钮时，截全屏确认并交还用户，不要盲点。

## 6. 新 Bundle ID 触发新的 TCC 身份

**现象**

临时副本首次启动后出现文件夹访问权限弹窗，遮挡了顶栏截图。

**根因**

TCC 授权按 Bundle ID（以及签名身份）记录；换了 Bundle ID 就是新的授权主体，不会继承桌面副本的权限。

**处理**

- 不修改 TCC 数据库，不尝试绕过。
- 让用户点「允许」，或在确认不需要该权限时点「不允许」。
- 弹窗存在时先截全屏确认文案，不要循环点击或反复重试。
- 把「截图中有 TCC 弹窗」写进证据，不能当作干净的 UI 截图。

## 7. 权限弹窗按钮 `-1728`

**错误原文**

```text
execution error: “System Events”遇到一个错误：不能获得“button "不允许" of window 1 of process "FlowFinderPhase2"”。 (-1728)
```

**处理**

- 弹窗可能是 sheet，也可能属于另一个进程；按 PID 重新枚举窗口和 `sheet`。
- 仍找不到时，读取全屏截图，交还用户处理。
- 不要因为 AX 找不到按钮就改用未经验证的坐标点击。

## 8. 快捷键被前台应用抢走

**经过**

向临时副本 PID 发送 `⌃⌘F` 后，截图显示的是 Qoder，窗口几何仍是普通窗口；最终报告记录「全屏只做了几何单测（实机快捷键被 Qoder 抢走）」。

**处理**

- 发送快捷键前先 `activate`，并读取 `frontmost` 确认目标在前台。
- 菜单快捷键不可靠时，优先 AXPress 具体控件。
- 无法稳定驱动时，把该项标为「未实机验证」，不要用单测冒充实机结果。

## 9. `screencapture -l` 空白或过期

**经过**

会话早期执行 `screencapture -x -l 7938 /tmp/flowfinder-window.png` 没有产出可用截图；随后改用全屏截图和 `-R` 区域截图。转录没有单独确认根因，屏幕录制权限不足、window id 过期、窗口最小化都可能。

**处理**

- 先确认屏幕录制权限和 window id 仍有效。
- 没有可靠 window id 时用 `-R` + 新鲜 AX 几何。
- 能拿到稳定 window id 时，优先 `window_capture.swift` 按窗口号截图。

## 10. 收尾：只结束自己的临时 PID

**风险**

`pkill -f "<AppName>"` 会同时杀掉用户的桌面副本和临时副本。

**处理**

```bash
cmd=$(ps -p "$PID" -o command= 2>/dev/null || true)
case "$cmd" in
  "$APP_COPY/Contents/MacOS/"*) kill "$PID" ;;
  *) echo "拒绝结束 pid $PID：$cmd" >&2 ;;
esac
```

先 `kill` 并等待退出；不要直接用 `kill -9`。删除临时目录时也要带 `/tmp/macos-ui-verify.*` 守卫。

## 11. 桌面副本实测：测试者启动 vs 用户正在使用

**来源**：2026-10-22 的 FlowFinder 实机走查（0.8.0-26102209）。用户要求“继续，完成后进行实机测试”；执行者选择桌面副本，记录 PID 49151/49308、窗口 1400×900，并在走查中重启过测试实例。

**风险**

- 桌面副本可能承载用户真实偏好、最近路径和 TCC 授权；改设置或路径会直接影响用户。
- 走查中设置页三个开关被外部改动，Computer Use 多次判定 `user changed`，转录无法确认来源。
- 结束后执行者恢复了左右栏路径和“移动前确认”开关，桌面副本保持运行（PID 49308，RSS 188MB）。

**处理**

- 先确认副本是测试者启动还是用户正在使用。前者可重启，后者只读。
- 改偏好前 `defaults read "$BUNDLE_ID"` 全量留档，只逐键恢复本次改过的键。
- 不要用 `defaults import` 整域覆盖；测试期间用户可能改了别的键。
- 用户介入或 CU 连续报 `user changed` 时停止改动，保留用户状态。

## 12. Computer Use 状态拦截：user changed / No active app state

**错误原文**

```text
[node_repl error] Error: The user changed 'FlowFinder'. Re-query the latest state with `get_app_state` before sending more actions.
[node_repl error] Error: No active app state. Call get_app_state first.
[node_repl error] Error: Screenshot coordinates require a current screenshot whose target window still belongs to the app and has unchanged geometry. Re-query get_app_state before retrying.
[node_repl error] Error: No visible target window for coordinate action. Re-query get_app_state after the target window is visible.
```

**根因**

- `user changed`：真人或外部进程改了 App 状态。
- `No active app state`：状态在 node_repl cell 之间丢失，后续调用没有当前基线。
- 坐标错误：截图过期、窗口几何变化或窗口不可见。

**处理**

- 同一 cell 内重新 `get_app_state`，拿到完整树后再操作；返回出现 `New accessibility baseline: discard all previous element ID references` 才说明基线已更新。
- 丢弃旧元素 ID，按新树编号操作。
- 坐标点击只用本轮截图，并在同一 cell 内点击、复核。
- 连续 `user changed` 视为真实用户操作，停止并询问；不要判成应用 bug。
- 会话转录没有保留工具入参，`disableDiffing` 参数名未在原文中出现；可核实的是重新调用 `get_app_state` 会返回完整基线。若当前 CUA 版本支持关闭 diff 的参数，再显式使用。

## 13. 5000 行全量 AX 枚举：RSS 183 → 792/893MB

**实测**

- 5000 项目录首屏 500 条约 0.46s，窗口同步就绪；枚举前 RSS 约 236MB。
- 不调用 AX 时，重启后静置 RSS 稳定在 183MB（11s/31s 两次采样）。
- 一次 AX 全量枚举后 RSS 升到 792MB，并超过 10s 无响应；后续记录为 183→792/893MB。
- 根因：表格把 5000 行全部物化为辅助功能元素；直接截断行索引会破坏 VoiceOver 的行索引语义。

**处理**

- 只查可见行、当前选中行，或按 role/description/help 定位；不要对数千行表格跑 `entire contents`。
- 必须全量枚举时，先在可丢弃副本上采样 `ps -o rss= -p "$PID"`，记录枚举前后与耗时。
- 超过基线 2 倍或 500MB 即停止，重启副本，把该项标为未验。
- 这是被测应用的 AX 行虚拟化问题，不是测试脚本可以“修好”的；不要在同一实例上反复触发。

## 14. 测试后偏好恢复与缺少 ⌘⇧G

**观察到的键（恢复前）**

```text
{
    "last_active_pane" = left;
    "last_left_path" = "/tmp/ff-ax-5000";
    "last_right_path" = "/tmp/ff-ax-5000";
    "onboarding_completed" = 1;
    "single_pane_mode" = 0;
    "startup_location" = 0;
}
```

**恢复**

- 走查中通过 `defaults` 打开“移动前确认”开关；结束后恢复左右栏路径到桌面、关闭该开关。
- 恢复后复核 `defaults read`、PID 和窗口几何；报告写“已恢复/未恢复”。
- 应用退出时可能回写偏好：先退出副本，再 `defaults write`，再启动。

**缺少 ⌘⇧G**

- 该版本没有“前往文件夹”（⌘⇧G）；CU 在导航点击上连续超时。
- 执行者改用 App 内置的会话恢复直接打开 `/tmp/ff-ax-5000`，也用面包屑逐级进入。
- 结论：标准快捷键缺失或 CU 无法驱动导航时，优先用 App 内部导航，不要盲点坐标；仍不行才在征得同意后用 `last_left_path`/`last_right_path` 重启进入。

## 15. `/tmp` 与 `/private/tmp`：PID 取空、双实例、过期 PID 文件

**来源**：2026-10-23 03:41–03:42、05:49–05:51，FlowFinder 0.8.0-26102301 隔离副本。

**现象**

03:41:21 用逻辑路径 `/tmp/macos-ui-verify.M28J3g/FlowFinderVerify.app` 启动并取 PID，循环里的 `case` 用 `"$APP/Contents/MacOS/"*` 匹配 `ps` 输出，结果：

```text
PID=
=== 其他同名进程（应为空）===
none
```

但进程实际存在。03:41:29 的 `ps -axo` 显示：

```text
26512 /private/tmp/macos-ui-verify.M28J3g/FlowFinderVerify.app/Contents/MacOS/FlowFinder
--- 直接检查目录 ---
/tmp/macos-ui-verify.M28J3g/FlowFinderVerify.app
```

同一次命令重试 `open -n` 后变成两个实例：

```text
26512 .../FlowFinderVerify.app/Contents/MacOS/FlowFinder
26630 .../FlowFinderVerify.app/Contents/MacOS/FlowFinder
```

随后按完整路径保留 26512、结束 26630：

```text
candidate pid=26512 cmd=/private/tmp/.../FlowFinderVerify.app/Contents/MacOS/FlowFind
candidate pid=26630 cmd=/private/tmp/.../FlowFinderVerify.app/Contents/MacOS/FlowFind
killed 26630 (path-verified)
26512 .../FlowFinderVerify.app/Contents/MacOS/FlowFinder
```

05:49:40 重启后新 PID 是 38991，但没有写回 `/tmp/ff-verify-pid.txt`；05:50:00 收尾仍读旧 PID，输出 `no-window`，38991 继续运行；05:50:39 才按完整路径结束它。

**根因**

- `/tmp` 是 `/private/tmp` 的符号链接；`ps` 的 `command` 显示 canonical 路径，`$APP_COPY` 仍是逻辑路径，前缀 `case` 匹配失败。
- `open -n` 无条件再开一个实例；第一次没取到 PID 就重试，叠出双实例。
- 收尾依赖 PID 文件；重启后 PID 变化或文件没更新，就会漏杀。

**处理**

```bash
APP_REAL="$(cd "$APP_COPY" && pwd -P)"
BIN_NAME=$(plutil -extract CFBundleExecutable raw "$APP_COPY/Contents/Info.plist")
APP_EXEC_REAL="$APP_REAL/Contents/MacOS/$BIN_NAME"
ps -axo pid=,command= | awk -v p="$APP_EXEC_REAL" '{ pid=$1; $1=""; sub(/^[ \t]+/, "", $0); if ($0==p || index($0,p " ")==1) print pid }'
```

- 只 `open` 一次；要求 PID 数恰好为 1，多出的按完整路径结束后再测。
- 不要用 `pgrep -f` 取 PID；它可能匹配到执行脚本的 shell。也不要 `head -1` 后直接操作。
- 收尾不读 PID 文件；按 canonical 路径重新枚举存活 PID。

## 16. 工具窗口为 key：菜单/快捷键假失效，`enabled=false` 不是证据

**来源**：2026-10-23 03:50–04:26；另见项目审计文档 §6.3。

**现象**

03:50:44 对主窗口 PID 26512 读“前往”菜单，11 项全部 `enabled=false`：

```text
OPENED '前往' ITEMS=11
  '后退' enabled=false key=[ submenus=0
  '前进' enabled=false key=] submenus=0
  '上一级' enabled=false key= submenus=0
  '桌面' enabled=false submenus=0
  '文档' enabled=false submenus=0
  '前往文件夹…' enabled=false key=G submenus=0
  '连接服务器…' enabled=false key=K submenus=0
```

03:50:51 `activate` 后 `front-assert` 返回 `OWNERSHIP=OK`，菜单仍全 `enabled=false`。03:51:25 直接 `AXPress` “前往文件夹…”，返回 `PRESS err=OK`，随后 AX 树出现：

```text
AXSheet desc='警告' 784,399 352x162
  AXStaticText =前往文件夹 805,418 310x18
```

也就是说，`enabled=false` 并不代表动作一定不可用。04:17/04:26 的复盘记录：`设置 ⌘,`、`工具 › 重复文件扫描…`、`⌘T` 在“工具窗口为键窗口”时全部无响应，关掉任务中心/设置后恢复。审计文档 §6.3 也记录同一现象：工具窗口为键窗口时整片菜单灰掉，关闭多余窗口后重测全部可用。

**根因**

菜单校验和快捷键分发依赖 key window 的 responder chain；工具窗口是 key 时，主窗口的菜单项可能被错误地校验为不可用，快捷键也可能落到工具窗口或静默丢弃。App 级 `frontmost` 为 true 不代表主窗口是 key。

**处理**

- 驱动菜单/快捷键前关闭所有工具窗口；确认主窗口 `AXMain=true` 且 `AXFocused=true`。
- 每次开关工具窗口、弹 sheet、切标签后重新确认。
- `enabled=false` 只记录，不直接判缺陷；执行一次 AXPress/真实快捷键并核对期望状态。
- 该因果在本轮是“会话复盘 + 审计文档互证”，不是单独受控实验；报告里应区分“现象已复现”和“根因已证实”。

## 17. 写 `AXSelectedRows` 触发 SIGTRAP：`.ips` + `atos` 取证

**来源**：2026-10-23 04:27–04:32，两个独立隔离副本。

**现象**

对文件列表设置 `AXSelectedRows`（VoiceOver/自动化脚本的标准选中操作）后应用立即崩溃。两个副本：

- PID 33380，2026-10-23 12:27:05
- PID 34556，2026-10-23 12:31:57

崩溃报告：

```text
term: {'flags': 0, 'code': 5, 'namespace': 'SIGNAL', 'indicator': 'Trace/BPT trap: 5', ...}
exception: {'type': 'EXC_BREAKPOINT', 'signal': 'SIGTRAP', ...}
#0 libswiftCore.dylib +1326348
#1 libswiftCore.dylib +271056
#2 libswiftCore.dylib +96344
#3 libswiftCore.dylib +1354200
#4 FlowFinder +89588
#5 FlowFinder +788128
#6 FlowFinder +788860
#7 AppKit +6504796
#8 AppKit +19917460
#9 AppKit +6499228
#10 AppKit +3746360
#11 HIServices +158540
```

`.ips` 位于 `~/Library/Logs/DiagnosticReports/`（后移到 `Retired/`）。`imageBaseAddress` 读出 `0x0`，UUID `f251230b-9160-3f28-ac99-e68ac11f7230`；`dwarfdump --uuid` 与 Debug 产物 `F251230B-…7230` 一致。

**符号化**

第一次 `atos -l 0x100000000 0x15E54` 只返回原始地址；正确做法是把 `imageOffset` 加固定 PIE 基址：

```bash
BIN=~/Library/Caches/FlowFinderBuild/Products/Debug/FlowFinder.app/Contents/MacOS/FlowFinder
xcrun atos -o "$BIN" -arch arm64 -l 0x100000000 0x100015E54 0x1000C06A0 0x1000C097C
```

输出：

```text
Collection.map<A, B>(_:) (in FlowFinder)
FFQuickLookTableView.setAccessibilitySelectedRows(_:) (in FlowFinder) (FileListView.swift:153)
@objc FFQuickLookTableView.setAccessibilitySelectedRows(_:) (in FlowFinder) (/<compiler-generated>:0)
```

**根因方向**

`FileListView.swift:134-149` 用 `unsafeBitCast` 把 `FFAXRowElement` 伪装成 `NSAccessibilityRow`；setter 无条件对传入对象调用 `accessibilityIndex()`。AX 客户端传入的对象不一定是自家元素，`Collection.map` 内踩空 → SIGTRAP。后续源码复核（07:13）确认 `accessibilityRows()` 等三处存在同类硬转。

**定性**

- 这是产品 AX 契约缺陷，不是“AX 工具问题”；栈落在 App 的 AX setter 就按产品缺陷记录。
- 只为选中一项时，不要写 `AXSelectedRows`；用真实单击、`AXPress` 行元素，或让用户点一下。
- 崩溃探针只在可丢弃副本上做一次；不要反复重试。若栈落在 XCTest 内存校验/测试宿主，按 ENV/HARNESS 记录。

## 18. 共享非 bundle 状态：硬编码 JSON、退出回写、verify 域/plist 残留

**来源**：2026-10-23 03:40、04:20–04:25、05:49–05:51、06:36。

**共享文件与快照**

启动前快照：

```bash
SNAP=/tmp/ff-verify-snapshot
mkdir -p "$SNAP"
cp ~/Library/Preferences/com.flowfinder.native.json "$SNAP/native.json.before"
defaults read com.flowfinder.native > "$SNAP/native-defaults.before.txt"
```

会话记录明确标注：“Rust JSON 已快照（共享，与 bundle id 无关）”。共享 JSON 初始 `appearance.theme='1'`。

**写入与退出回写**

04:20:59 点击“调高亮度”后：

```text
md5 before: 593aeccbffbf55df516b7210b06aacb4
md5 after:  f44c9fcf4c6d9aaa5f88d2623f567f44
{'theme': '2', 'icon_size': 48, 'font_size': 14}
```

04:25:34 先还原、核对 md5 一致（theme=1）；04:25:43 结束 PID 32064 后**再次**还原，才稳定在 theme=1。说明 App 退出时会回写共享 JSON；如果先还原后杀进程，退出回写会覆盖还原结果。

05:49:40 重启后 theme 又变 2；05:50:00 收尾用了过期 PID，38991 未退出；05:50:39 按路径结束 38991 后还原，theme=1。

06:36 物理轮再次 diff 到：

```text
appearance.theme: 原始='1' 现在='2'
```

还原后 md5 一致。

**verify 域与 plist 残留**

05:50:50 批量 `defaults delete` 7 个 verify 域，命令看起来执行了，但 `defaults domains` 仍显示 7 个。05:50:59 逐个删除返回：

```text
Error: Domain 'com.flowfinder.native.verify.1792726820' not found.
Error: Domain 'com.flowfinder.native.verify.1792729121' not found.
Error: Domain 'com.flowfinder.native.verify.1792729587' not found.
```

05:51:10 检查磁盘：

```text
/Users/waltxao/Library/Preferences/com.flowfinder.native.verify.1792726820.plist
/Users/waltxao/Library/Preferences/com.flowfinder.native.verify.1792729121.plist
/Users/waltxao/Library/Preferences/com.flowfinder.native.verify.1792729587.plist
...
```

05:51:20 显式删除后才清空；用户真实域 `com.flowfinder.native.plist` 与 `com.flowfinder.native.json` 仍在。

**处理**

```bash
# 启动前；SHARED_JSON / ORIG_BUNDLE_ID 按实际发现替换
SHARED_JSON="$HOME/Library/Preferences/<hardcoded-id>.json"
ORIG_BUNDLE_ID=$(plutil -extract CFBundleIdentifier raw "/path/to/original.app/Contents/Info.plist")
SNAP="$VERIFY_DIR/snapshot"; mkdir -p "$SNAP"
cp "$SHARED_JSON" "$SNAP/shared.json.before"
md5 -q "$SHARED_JSON" > "$SNAP/shared.md5.before"
defaults read "$ORIG_BUNDLE_ID" > "$SNAP/orig-defaults.before.txt" 2>&1 || true

# 收尾：先杀进程，等退出，再还原
# （按 canonical 路径结束所有副本 PID，见 §15）
cp "$SNAP/shared.json.before" "$SHARED_JSON"
A=$(md5 -q "$SHARED_JSON"); B=$(md5 -q "$SNAP/shared.json.before")
[ "$A" = "$B" ] || echo "md5 不一致：$A vs $B" >&2

if [ -n "$VERIFY_ID" ]; then
  defaults delete "$VERIFY_ID" 2>/dev/null || true
  rm -f "$HOME/Library/Preferences/$VERIFY_ID.plist"
  [ -e "$HOME/Library/Preferences/$VERIFY_ID.plist" ] && echo "verify plist 仍有残留" >&2
fi
```

- 不只 UserDefaults：Rust/自研设置常用硬编码 `~/Library/Preferences/<bundle>.json` 或 `~/Library/Application Support/<App>/`；换 Bundle ID 不隔离它们。启动前用 `strings` 或源码检索确认。
- 本会话还在 `~/Library/Application Support/FlowFinder/` 看到 `TagIndex.json`、`content_index.sqlite`、`dir_cache.db`；本轮未改，但涉及标签/索引/缓存的测试要先记录 mtime/size，必要时在可丢弃的 test home 里做。
- `defaults domains` 可能因 cfprefsd 缓存仍列出已删域；以 plist 文件是否存在为准。
- 不要删除原 bundle ID 的 `.plist`/`.json`；只删 `<verify-id>.plist`。
- 桌面副本模式 App 仍在运行时不要写回偏好；先正常退出或取得用户同意。

## 19. 预置启动落点：方便，但会绕过受保护目录首启

**来源**：2026-10-23 04:31–04:32；J1-07 与 C1。

```bash
defaults write "$VERIFY_ID" last_left_path -string "/tmp/ffv3/A"
defaults write "$VERIFY_ID" last_right_path -string "/tmp/ffv3"
open -n "$VERIFY_DIR/FlowFinderVerify.app"
```

当时执行的是 `open -n`；新流程应只 `open` 一次并确认只有一个实例，见 §15。

结果：副本首帧直接进入 `/tmp` 夹具，J1-07“记住上次目录”通过。同一轮 C1 的首启 `~/Desktop`/`~/Documents` 却卡在 `open(2)`，报“目录响应超时（磁盘或网络无响应）”；预置 `/tmp` 后立即出内容。

**处理**

- 只用于需要固定目录的 UI 取证；验证首启、权限门、TCC、“目录响应超时”时另起不预置的干净副本。
- 只对读取 UserDefaults 的 App 有效；若路径来自共享 JSON/Application Support，写 verify 域不会生效。
- 启动后核对实际路径，不要只信 `defaults write` 成功。
- 不要为构造落点改共享 JSON 或用户真实偏好。

## 20. `sample` 卡死三分类

**来源**：2026-10-23 04:31。

`sample <pid> 2 -file /tmp/ff-sample.txt` 后，工作线程 1648/1648 采样停在 `open()`：

```text
1648 ... flowfinder_core::ffi::ff_list_dir ... mod.rs:308
1648 ... flowfinder_core::core::bulk_read::list_dir_bulk ... bulk_read.rs:53
1648 ... flowfinder_core::core::bulk_read::native::list_dir_bulk_native ... bulk_read.rs:114
1648 open  (in libsystem_kernel.dylib) + 64
1648 __open  (in libsystem_kernel.dylib) + 8
```

主线程空闲在事件循环。因此“目录响应超时”不是 UI 死锁，而是工作线程卡在文件系统 `open(2)`（受保护目录/TCC/I-O）。

**分类**

| 采样形态 | 分类 | 处理 |
|---|---|---|
| 主线程持续在 App 布局/AX 枚举，工作线程空闲 | 主线程卡死/忙循环 | 记录栈；可能是产品缺陷或 AX 资源耗尽；停止全量枚举，重启副本复测 |
| 主线程空闲在 run loop，工作线程 100% 停在 `open/read/stat` | I/O 或权限等待 | 用 `/tmp` 夹具对照；检查 TCC/受保护目录；错误文案不能当根因 |
| 进程消失、`sample` 失败 | 崩溃 | 查 `.ips`，按 §17 定性 |

本轮实测命中第二类；第一、第三类是排查分支，未在本轮独立复现。

- 不要只凭“磁盘或网络无响应”判磁盘/网络故障；先看采样。
- 如果主线程空闲+工作线程 syscall，仍可能是产品问题（超时/文案/权限门误报），但不是 UI 死锁，不要混为一类。

## 21. 宿主窗口遮挡：`-R` 不能当证据

**来源**：2026-10-23 04:12；项目审计文档 §6.5–§6.6。

04:12 对 PID 26512 执行：

```bash
bash front-assert.sh 26512 --point 700 400
```

输出：

```text
OWNERSHIP=MISMATCH — do not record this capture as evidence for PID 26512
```

当时 Qoder 窗口压在主窗口上方，坐标点击也不可用。项目审计文档 §6.5–§6.6 与台账记录：本机被用户自有窗口完全遮挡时，视觉取证只用窗口 ID 截图 + AX frame + 视图内 `cacheDisplay` 自绘位图，整屏目视与鼠标坐标点击未做。

**处理**

- 截图前先做 `front-assert`；`OWNERSHIP=MISMATCH` 或宿主窗口遮挡时，`-R` 结果不得作为目标证据。
- 改用窗口号截图（优先 `window_capture.swift`，必要时 `screencapture -l <windowid>`），并记录 owner、window id、title、尺寸。
- `screencapture -l` 本身可能空白或同几何窗口串扰；优先用已验证的 helper，并核对 owner/尺寸。
- 目标窗口不在当前 Space/副屏时，先移回主屏当前 Space，或标未验。

## 已验证的成功路径

会话中实际跑通的命令序列（路径为当时实例）：

```bash
cp -R "/tmp/flowfinder-xctest-derived/Build/Products/Debug/FlowFinder.app" /tmp/FlowFinder-Phase2.app
plutil -replace CFBundleIdentifier -string com.flowfinder.native.phase2 /tmp/FlowFinder-Phase2.app/Contents/Info.plist
plutil -replace CFBundleName -string FlowFinderPhase2 /tmp/FlowFinder-Phase2.app/Contents/Info.plist
codesign --force --deep --sign - /tmp/FlowFinder-Phase2.app
open /tmp/FlowFinder-Phase2.app
```

结果：

- 重签：`sign=0`
- 窗口：`260, 30, 1400, 900`
- 截图：`/tmp/ff-phase2-dual.png`，2800×1800（Retina 2x），但画面中有 TCC 权限弹窗
- 按 PID `75913` 定位后：`AXPosition/AXSize = 311, 92, 856, 900`，激活后变为 `311, 92, 1609, 900`
- 干净双栏截图：`/tmp/ff-phase2-current.png`，3218×1800
- 隐藏侧栏截图：`/tmp/ff-phase2-hidden-sidebar.png`，窗口 `311, 92, 1609, 900`；转录记录文件 720,624 bytes，未单独记录图像尺寸
- 清理：`kill 75913`

**结论的准确边界**

会话最终报告原文：「双栏/隐藏侧栏实机截图均符合 C2；全屏只做了几何单测（实机快捷键被 Qoder 抢走）。」

因此：

- 不能把自动摘要里的「1400 双栏/隐藏侧栏证据」理解为两张干净的 1400 截图；1400 那张有 TCC 弹窗，干净的双栏和隐藏侧栏证据是 1609×900 的。
- 全屏只做了几何单测，没有实机通过。
- 来源会话没有用户对「隔离副本」的逐字纠正；可核实的纠正是助手发现按进程名误点后改为按 PID。
- 2026-10-22 的桌面副本走查中，用户只要求“实机测试”，没有逐字指定“桌面副本”；执行者选择了测试者启动的桌面副本。新 Skill 因此要求桌面副本模式先确认归属和同意。

## 安全边界

- 不退出、不覆盖、不重签用户的 App。
- 不修改 TCC 数据库，不伪造权限。
- 不默认复制用户的偏好、容器或数据库；需要时先征得同意。
- 桌面副本改偏好前先留档，测后逐键恢复；用户正在使用的副本只读。
- 大列表不做全量 AX 枚举；必须诊断时先采样 RSS，异常即重启副本。
- ad-hoc 签名只用于本机验证，不用于分发。
- 只操作自己创建的临时目录和临时 PID。
