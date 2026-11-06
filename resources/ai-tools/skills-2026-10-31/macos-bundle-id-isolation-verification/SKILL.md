---
name: macos-bundle-id-isolation-verification
description: "验证 macOS App 的 Bundle ID 隔离是否真实：不只看 project.pbxproj 的 PRODUCT_BUNDLE_IDENTIFIER，而是读取构建产物 Info.plist 的 CFBundleIdentifier，核对 INFOPLIST_FILE 是否硬编码、codesign Identifier 是否一致、内嵌 test/xpc 的 ID 是否保留，并在运行副本上按完整可执行路径和 lsappinfo 核对实例身份。用于独立副本、XCTest 镜像、测试宿主隔离、单实例或 LaunchServices 冲突、假隔离、改了 pbxproj 但产物 ID 没变、改 plist 后签名失效、验证前需要判定真隔离/未隔离/无法验证的场景。不替代 UI 走查或测试执行。"
---

# macOS Bundle ID 隔离真实校验

## 目标

把“我改了 Bundle ID”变成可复核的三层证据：构建源、产物、运行实例。任一层缺失都只能写“未验证”，不能写“已隔离”。

## 适用与不适用

适用：

- 准备用独立 Bundle ID 的 `/tmp` 副本跑 UI 验证或 XCTest。
- 镜像内已改 `PRODUCT_BUNDLE_IDENTIFIER`，需要确认测试宿主真的换了身份。
- 桌面 App 正在运行，担心单实例守卫或 LaunchServices 让测试宿主连到错误实例。
- 出现“pbxproj 已改、产物仍是基础 ID”“改 plist 后签名失效”“test runner hung”等症状。
- 需要在报告里判定真隔离、假隔离、产物过期或仅运行副本隔离。

不适用：

- 纯 UI 截图、AX 操作、像素测量：用 `macos-isolated-app-ui-verification` 或 `macos-app-ui-verification`。
- 全量 XCTest 分批与 FlowFinder 自检：用 `flowfinder-xctest-batch-verification` / `xctest-host-isolation`。
- 分发签名、公证、Team ID 配置：不是本 Skill 的范围。
- 只改业务代码、不涉及实例身份的任务。

## 名词

- **基础 ID（base）**：桌面 App 或源工程原来的 Bundle ID。
- **隔离 ID（isolated）**：镜像或副本期望使用的不同 ID。
- **构建源隔离**：镜像内的 pbxproj 与 `INFOPLIST_FILE` 都指向隔离 ID。
- **产物隔离**：构建出的 `.app/Contents/Info.plist` 与 codesign Identifier 都是隔离 ID。
- **运行副本隔离**：实际运行的进程路径在副本内，运行实例 Bundle ID 是隔离 ID。

## 铁律

1. 不以 pbxproj 断言代替产物实测。`grep PRODUCT_BUNDLE_IDENTIFIER` 只能证明工程文件被改过，不能证明产物身份。
2. 只改镜像或 `/tmp` 副本；源工程和用户桌面实例保持只读。
3. 不按进程名杀进程，不 `pkill -f <AppName>`；只按完整可执行路径核对 PID。
4. 改产物 Info.plist 后必须重签；改 pbxproj 或源 plist 后必须重建，并删除旧产物或确认产物时间戳。
5. 不把“能启动”“有窗口”“测试跑了几条”当成隔离成立；必须有产物 ID、codesign、运行实例路径三项证据。
6. 不猜 Info.plist 路径；用 `xcodebuild -showBuildSettings` 或 pbxproj 的 `INFOPLIST_FILE` 解析，并确认文件存在。
7. 桌面实例正在运行且产物仍等于基础 ID 时，停止启动测试宿主；先修隔离，避免单实例守卫或 LaunchServices 干扰。
8. 新 Bundle ID 是新的 TCC/UserDefaults 身份；不要假设继承桌面实例的权限或偏好。

## 判定表

| 构建源 | 产物 ID | 运行实例 | 判定 |
|---|---|---|---|
| 已改为隔离 ID | 隔离 ID | 副本路径 + 隔离 ID | `PASS`：真隔离 |
| 已改为隔离 ID | 基础 ID | 未启动 | `FAKE_ISOLATION`：硬编码或旧产物覆盖 |
| 已改为隔离 ID | 基础 ID | 桌面实例运行 | 高风险假隔离；不要启动测试宿主 |
| 已改为隔离 ID | 基础 ID | 副本路径 | `STALE_PRODUCT` 或产物路径错误；未验证 |
| 基础 ID | 隔离 ID | 副本路径 | `PRODUCT_ONLY_ISOLATION`：仅运行副本隔离 |
| 已改为隔离 ID | 隔离 ID | 桌面实例路径 | 启动错实例；按完整路径重新取 PID |
| 已改为隔离 ID | 隔离 ID | 无进程 | 产物隔离成立，运行身份未验证 |
| 无法读取产物 | 未知 | 未知 | `UNVERIFIED` / `BLOCKED` |

判定词只用：`PASS`、`FAKE_ISOLATION`、`STALE_PRODUCT`、`PRODUCT_ONLY_ISOLATION`、`UNVERIFIED`、`BLOCKED`。

脚本的 `PARTIAL` 表示已检查层通过、但有层未检查或存在警告；在报告中对应 `UNVERIFIED`，不能写成 `PASS`。

## 流程

### 0. 记录现场

```bash
SOURCE="/path/to/source"
MIRROR="/tmp/your-mirror"
APP="$MIRROR/path/to/Built.app"
BASE_ID="com.example.app"
ISOLATED_ID="com.example.app.fulltest"

git -C "$SOURCE" status --short | wc -l
shasum -a 256 "$SOURCE/path/to/Info.plist"   # 路径按第 1 步解析后替换
ps -axo pid=,command= | grep -F "/path/to/Desktop/App.app/Contents/MacOS/" || true
```

记录桌面实例的 PID、完整路径、版本号、窗口；不要结束它。若桌面实例与产物同为 `BASE_ID`，先按判定表处理，不要启动测试。

### 1. 找构建真源

优先用 Xcode 解析，不猜路径：

```bash
PROJECT="$SOURCE/path/to/App.xcodeproj"
SCHEME="AppTests"

xcodebuild -project "$PROJECT" -scheme "$SCHEME" \
  -showBuildSettings -destination 'platform=macOS' 2>/dev/null \
  | grep -E '^ *(TARGET_NAME|INFOPLIST_FILE|GENERATE_INFOPLIST_FILE|PRODUCT_BUNDLE_IDENTIFIER) = ' \
  | sort -u
```

输出可能包含多个 target；按 `TARGET_NAME` / `WRAPPER_NAME` 取被测 App target，不要拿测试 target 的设置判断 App 身份。

如果 `-showBuildSettings` 不可用，才回退到 pbxproj：

```bash
grep -n -E 'PRODUCT_BUNDLE_IDENTIFIER|INFOPLIST_FILE|GENERATE_INFOPLIST_FILE' \
  "$PROJECT/project.pbxproj" | head -40
```

拿到 `INFOPLIST_FILE` 后，相对路径按 `$SRCROOT`（通常是 `.xcodeproj` 的上一级）解析，并确认文件存在：

```bash
INFO_PLIST="$SOURCE/path/to/Info.plist"   # 用上一步结果替换
test -f "$INFO_PLIST" || { echo "INFO_PLIST 不存在，停止" >&2; exit 1; }
plutil -extract CFBundleIdentifier raw "$INFO_PLIST"
```

判定：

- 值是 `$(PRODUCT_BUNDLE_IDENTIFIER)`：模板化，改 pbxproj 能控制产物。
- 值是 `BASE_ID` 字面量：硬编码，只改 pbxproj 是假隔离；要在镜像内改这个 plist 或改成模板后重建。
- 值是其他字面量：可能已是隔离 ID，但构建设置不再控制它；标记为脆弱，仍需产物实测。
- `GENERATE_INFOPLIST_FILE = YES` 且没有 `INFOPLIST_FILE`：产物身份通常由 `PRODUCT_BUNDLE_IDENTIFIER` 生成，但仍必须做产物实测。

### 2. 选择隔离路径

#### A. 构建/镜像隔离（XCTest 测试宿主、需要重建的场景）

只在镜像内操作：

```bash
# 1) 把镜像的源 Info.plist 改成模板
plutil -replace CFBundleIdentifier -string '$(PRODUCT_BUNDLE_IDENTIFIER)' \
  "$MIRROR/path/to/Info.plist"

# 2) 确认 pbxproj 的 App target 使用隔离 ID
grep -n 'PRODUCT_BUNDLE_IDENTIFIER' "$MIRROR/path/to/App.xcodeproj/project.pbxproj"

# 3) 删除旧产物，强制重建
rm -rf "$DERIVED/Build/Products/Debug/App.app"
xcodebuild build -project "$MIRROR/path/to/App.xcodeproj" -scheme "$SCHEME" \
  -configuration Debug -derivedDataPath "$DERIVED" \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
```

`plutil -replace` 写入 `$(PRODUCT_BUNDLE_IDENTIFIER)` 后，Xcode 构建时会做变量替换。如果该 plist 已经是构建产物而不是源 plist，变量不会被展开，必须改源 plist 或直接写隔离字面量。不要对源工程执行这一步。

#### B. 运行副本隔离（UI 验证、已有产物的场景）

```bash
VERIFY_DIR=$(mktemp -d /tmp/bundle-id-verify.XXXXXX)
APP_COPY="$VERIFY_DIR/AppVerify.app"
cp -R "/path/to/Built.app" "$APP_COPY"

VERIFY_ID="com.example.app.verify.$(date +%s)"
plutil -replace CFBundleIdentifier -string "$VERIFY_ID" "$APP_COPY/Contents/Info.plist"
codesign --force --deep --sign - "$APP_COPY"
codesign --verify --deep --strict "$APP_COPY"
plutil -extract CFBundleIdentifier raw "$APP_COPY/Contents/Info.plist"
```

这条路径绕过了构建源，所以只能证明“运行副本隔离”，不能证明镜像或测试宿主隔离。报告必须写清是哪一种。

### 3. 产物级硬校验

```bash
APP="/path/to/App.app"
EXPECTED_ID="com.example.app.fulltest"
BASE_ID="com.example.app"

plutil -extract CFBundleIdentifier raw "$APP/Contents/Info.plist"
plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist"
plutil -extract CFBundleVersion raw "$APP/Contents/Info.plist"
plutil -extract CFBundleExecutable raw "$APP/Contents/Info.plist"
codesign -dv --verbose=4 "$APP" 2>&1 | grep -E 'Identifier=|Signature=|TeamIdentifier='
codesign --verify --deep --strict "$APP"
find "$APP/Contents" -maxdepth 5 -name Info.plist -print | while read -r p; do
  if [[ "$p" == "$APP/Contents/Info.plist" ]]; then
    continue
  fi
  case "$p" in
    */Contents/Info.plist|*.framework/Resources/Info.plist|*.framework/Versions/*/Resources/Info.plist) ;;
    *) continue ;;
  esac
  printf '%s\t' "$p"; plutil -extract CFBundleIdentifier raw "$p" 2>/dev/null || echo "(none)"
done
```

逐项判定：

- 产物 ID 必须等于 `EXPECTED_ID`；等于 `BASE_ID` 直接判 `FAKE_ISOLATION`。
- `codesign` 的 `Identifier=` 必须与产物 ID 一致；不一致判签名/身份不一致。
- `codesign --verify --deep --strict` 必须通过；改 plist 后未重签会失败。
- `CFBundleExecutable` 指向的文件必须存在。
- 内嵌 `.xctest` / `.appex` / `.xpc` 的 ID 逐个记录；测试 bundle 通常应保留 `.tests`，不能被误改成 App 的隔离 ID。任何内嵌 bundle 仍等于 `BASE_ID`，判身份冲突。
- 内嵌身份只认 bundle 型路径（`*/Contents/Info.plist`、framework `Resources/Info.plist`）；`Contents/Resources/Info.plist` 等普通资源 plist 即使含裸 ID 也忽略，不能据此判冲突。
- 记录产物 Info.plist 的 mtime；若本次修改源码后产物仍显示旧 ID，说明构建或复制路径不对，不是“已经隔离”。

脚本用法：

```bash
# 产物身份 + 运行实例（不检查构建源）
bash scripts/check_app_bundle_identity.sh \
  --app "$APP" --expect "$EXPECTED_ID" --base "$BASE_ID"

# 构建源 + 产物；--require-template 让硬编码 plist 直接 FAIL
bash scripts/check_app_bundle_identity.sh \
  --app "$APP" --expect "$EXPECTED_ID" --base "$BASE_ID" \
  --info-plist "$INFO_PLIST" --require-template
```

`VERDICT=PARTIAL` 表示已检查层通过、但有层未检查或存在警告；不能当作 `PASS`。只有 `PRODUCT_IDENTITY`、`PLIST_ISOLATION`、`RUNNING_INSTANCE` 全为 `PASS` 时脚本才返回 `VERDICT=PASS`。

### 4. 启动并按路径核对实例

```bash
open -n "$APP_COPY"   # 或 open -n "$APP"
sleep 3

EXECUTABLE=$(plutil -extract CFBundleExecutable raw "$APP_COPY/Contents/Info.plist")
BIN="$APP_COPY/Contents/MacOS/$EXECUTABLE"
ps -axo pid=,command= | grep -F "$BIN" | grep -v grep
```

对每个候选 PID：

```bash
ps -p "$PID" -o pid=,command=
lsappinfo info -only bundleID -pid "$PID" 2>/dev/null || true
```

- `command` 必须以副本可执行路径开头；否则不是本次启动的实例，不要操作。
- `lsappinfo info -only bundleID -pid "$PID"` 的首行可能是 `[ NULL ]  ASN:...`，`bundle path` / `executable path` 也可能是 `[ NULL ]`；这不代表身份读取失败。解析 `bundleID="..."` 行后与产物 ID 比较：
  ```bash
  lsappinfo info -only bundleID -pid "$PID" 2>/dev/null \
    | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p'
  ```
  只有整段没有 `bundleID` 行（或 `lsappinfo` 不可用）才记 `UNVERIFIED`；不要因为首行 `[ NULL ]` 判失败。
- 用 `plutil -extract CFBundleShortVersionString` 和 `CFBundleVersion` 记录版本标签；与预期版本不一致时不要继续取证。
- 桌面实例只读；只结束本次按完整路径核对通过的 PID。

### 5. 判定与报告

```text
source_root:
source_head:
source_dirty_files_before / after:
desktop_instance: pid / path / version
base_bundle_id:
isolated_bundle_id:
info_plist: path / literal-or-template
mirror_or_copy:
product_path:
product_id:
product_version:
codesign_identifier:
codesign_verify:
nested_bundles:
running_instances: pid / path / lsappinfo bundleID
verdict: PASS / FAKE_ISOLATION / STALE_PRODUCT / PRODUCT_ONLY_ISOLATION / UNVERIFIED / BLOCKED
evidence:
unverified:
```

判定规则：

- 只有构建源、产物、运行实例三层都指向隔离 ID，才写 `PASS`。
- 只改了 pbxproj 或只改了产物 plist，分别写 `FAKE_ISOLATION` / `PRODUCT_ONLY_ISOLATION`，不要笼统写“已隔离”。
- 产物存在但没启动，写“产物隔离成立，运行身份未验证”，不要写 `PASS`。
- 任何一项无法读取，写 `UNVERIFIED` 或 `BLOCKED`，并说明缺哪项证据。

## 故障对照表

| 现象 | 根因 | 处理 |
|---|---|---|
| pbxproj 已是隔离 ID，产物仍是基础 ID | `INFOPLIST_FILE` 里 `CFBundleIdentifier` 硬编码 | 在镜像内改 plist 为模板或隔离字面量，删旧产物重建 |
| 改了 plist 但产物没变 | 构建缓存/旧产物未删除，或 xcodebuild 没重新处理 plist | 删 derivedData 下目标 `.app`，确认产物 mtime 和 ID |
| 改产物 plist 后 App 拒绝启动/签名报错 | 改 plist 破坏了签名 | `codesign --force --deep --sign -` 后 `codesign --verify --deep --strict` |
| 启动后找不到副本 PID | `open` 打开了已注册的桌面实例 | 按完整可执行路径过滤；确认执行的是 `open -n "$APP_COPY"` |
| `lsappinfo` 首行出现 `[ NULL ]`，后续仍有 `bundleID="..."` | 正常输出格式；首行是 ASN 行的占位显示，不是身份结果 | 解析 `bundleID` 行并比较；不要因首行 `[ NULL ]` 判失败 |
| `lsappinfo` 整段没有 `bundleID` 行 | 实例未注册到 LaunchServices、已退出，或 `lsappinfo` 不可用 | 保留 `ps` 完整路径证据，标 `UNVERIFIED`，不判 `PASS` |
| 测试宿主仍弹单实例/挂起 | 产物 ID 仍等于桌面 ID | 按本 Skill 修产物；先退出本次测试宿主，不碰桌面实例 |
| 内嵌 `.xctest` 的 ID 被改成 App ID | 批量替换 `PRODUCT_BUNDLE_IDENTIFIER` 或 plist 时误伤 | 恢复测试 bundle 的 `.tests` ID；只改 App target |
| `Contents/Resources/Info.plist` 被当成内嵌 bundle | 扫描只按文件名匹配，没有按 bundle 路径过滤 | 只认 `*/Contents/Info.plist` 和 framework `Resources/Info.plist`；资源 plist 忽略 |
| 镜像同步后又变回基础 ID | 整树 `rsync` 把源 pbxproj/plist 带回镜像 | 同步后重新隔离并重跑产物校验，不用 `rsync --delete` 覆盖隔离结果 |
| `INFO_PLIST` 不存在 | 猜了错误路径（如 `App/App/Info.plist`） | 用 `xcodebuild -showBuildSettings` 的 `INFOPLIST_FILE` 解析 |
| 新 ID 下权限/偏好为空 | 新 Bundle ID 是新的 TCC/UserDefaults 身份 | 不要假设继承；需要真实数据时先征得同意并显式迁移 |

## 与现有 Skill 的分工

- 运行副本的 AX、截图、TCC、窗口几何：`macos-isolated-app-ui-verification` / `macos-app-ui-verification`。
- FlowFinder 全量 XCTest 分批、镜像同步、`FF_SELFTEST`：`flowfinder-xctest-batch-verification`。
- 通用 XCTest 宿主隔离与分批：`xctest-host-isolation`。
- AppKit 布局回归与实机验收：`macos-appkit-ui-testing`。
- 本 Skill 只负责“Bundle ID 是否真的隔离”的判定与取证顺序；不重复 UI 操作和测试编排。

## 已验证案例（2026-10-23，FlowFinder）

- 镜像 `project.pbxproj` 的 App target 已改为 `com.flowfinder.native.fulltest`，但镜像 `Info.plist` 仍是字面量 `com.flowfinder.native`，构建产物实测仍为基础 ID；判定为 `FAKE_ISOLATION`。
- 当前机器桌面实例未运行，未触发单实例守卫；该事实只说明本轮没撞上，不证明隔离成立。
- 在 `/tmp` 复制产物后执行 `plutil -replace CFBundleIdentifier` + `codesign --force --deep --sign -`，产物 ID 变为新 ID，`codesign Identifier` 同步更新，`codesign --verify --deep --strict` 通过；内嵌 `FlowFinderTests.xctest` 保留 `com.flowfinder.native.tests`。
- 用临时假 App `DummyVerify.app` 执行 `open -n` 后，`lsappinfo info -only bundleID -pid` 首行为 `[ NULL ]  ASN:...`，下一行才是 `bundleID="com.example.dummy.verify.<timestamp>"`；按 `bundleID` 行解析后脚本返回 `RUNNING_INSTANCE=PASS`、`VERDICT=PASS`。
- 在阳性副本的 `Contents/Resources/Info.plist` 写入裸 ID 后，修正后的脚本只把 `.xctest` 列入 `NESTED_BUNDLES`，没有把资源 plist 误判为内嵌 bundle。
- 该案例证明：构建源隔离与运行副本隔离必须分开报告；前者不能由后者反推。

## 验收清单

- [ ] 记录了源工程 HEAD、未提交条数、源 plist 哈希，结束后复核未变。
- [ ] 用 `xcodebuild -showBuildSettings` 或 pbxproj 解析了真实 `INFOPLIST_FILE`，没有猜路径。
- [ ] 判断了 `CFBundleIdentifier` 是模板还是字面量；硬编码已显式记录。
- [ ] 构建/镜像隔离在镜像内完成；源工程未被修改。
- [ ] 产物 `CFBundleIdentifier`、`codesign Identifier`、`codesign --verify` 三项一致且通过。
- [ ] 内嵌身份只记录了 bundle 型 `Info.plist`；`Contents/Resources/Info.plist` 等资源 plist 未被当作内嵌 bundle。
- [ ] 测试 bundle 的 `.tests` 未被误改。
- [ ] 运行实例按完整可执行路径取 PID；`lsappinfo` 按 `bundleID` 行判定，首行 `[ NULL ]` 未导致误判。
- [ ] 桌面实例 PID/路径/版本在操作前后一致；未按名字杀进程。
- [ ] 报告明确写出隔离类型（构建/产物/运行副本）和未验证项。
- [ ] 临时副本、夹具、进程已按路径清理；没有删除用户实例或源工程。

## Resources

- `scripts/check_app_bundle_identity.sh`：只读检查产物 ID、codesign、内嵌 bundle（仅 bundle 型 `Info.plist`）、运行实例与可选源 plist；不构建、不启动、不杀进程。
