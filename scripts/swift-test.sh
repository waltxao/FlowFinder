#!/usr/bin/env bash
set -o pipefail 2>/dev/null || true
# M00 注意：macOS 自带 bash 3.2 在 `set -u` 下对**空数组**展开 `"${ARR[@]}"` 会报
# `ARR[@]: unbound variable`。本脚本由 make 以 `bash -u` 语义调用时必踩，故显式关闭 nounset，
# 并改用 `"${SPM_ARGS[@]+\"${SPM_ARGS[@]}\"}"` 的安全展开形式（见 build-for-testing 调用处）。
set +u
# ============================================================================
# FlowFinder — Swift XCTest 门禁（M00 2026-12-02：外置编译 + 内置轻量运行）
#
# 为什么不是一条 `xcodebuild test`：
#
# ① 仓库与缓存都在外置卷 /Volumes/Iris-Data。缓存目录放在**仓库之外**是安全的
#    （仓库内 build/ 才会触发 llbuild condition_variable 死锁，见 Makefile 注意 3）。
# ② 测试宿主是 FlowFinder.app，主二进制 FlowFinder.debug.dylib 有 119 MB。
#    冷启动时 dyld 读它会停在 __open 上不动（sample 栈顶全部帧都在
#    dyld::SyscallDelegate::mapFileReadOnly → open_with_subsystem → __open），
#    xcodebuild 等 341 秒后报：
#      FlowFinder (NNN) encountered an error
#      (The test runner hung before establishing connection.)
#    同一 bundle 页面缓存预热后连跑多次全过；隔离单跑也全过 —— 这是外置盘首读停顿。
# ③ 所以三步分开：build-for-testing → 预读 bundle → test-without-building。
# ④ M00 起：编译产物放外置 XCTEST_BUILD_DERIVED（不吃内置盘），运行前把
#    Build/Products 整体 rsync 到内置 XCTEST_RUN_ROOT，再用那份 .xctestrun 跑。
#    __TESTROOT__ 是相对 .xctestrun 所在目录解析的，所以拷贝后无需改 plist 内容。
# ⑤ 即便预热，偶尔仍会被别的大文件挤掉缓存而复现 hang，所以带一次自动重试。
#
# 4 条历史 skip（v0.8.1 定稿）：外置卷 I/O 停顿导致的假失败，隔离单跑必过。
# 静态扫描不在这里（读源码会卡 open()），走 make static-scan 的 shell 版。
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
XCODEPROJ="$ROOT/FlowFinder/FlowFinder.xcodeproj"
# 编译缓存（外置）：历史变量 XCTEST_DERIVED 仍兼容。
DERIVED="${XCTEST_DERIVED:-/Volumes/Iris-Data/FF-Cache/XCTestDerived}"
# 运行产物（内置 /tmp）：测试宿主只在本地卷上启动。
RUN_ROOT="${XCTEST_RUN_ROOT:-/tmp/ff-xctest-run}"
RUN_PRODUCTS="$RUN_ROOT/Products"
TEST_HOME="${TEST_HOME:-/tmp/flowfinder-test-home}"
SPM_ARGS=()
if [ -n "${SPM_SOURCE_PACKAGES:-}" ]; then
  SPM_ARGS+=("-clonedSourcePackagesDirPath" "$SPM_SOURCE_PACKAGES")
fi
if [ -n "${SPM_CACHE:-}" ]; then
  SPM_ARGS+=("-packageCachePath" "$SPM_CACHE")
fi

if [ -z "${DEVELOPER_DIR:-}" ]; then
  DEVELOPER_DIR="$(ls -d /Applications/Xcode*.app/Contents/Developer 2>/dev/null | head -1)"
  export DEVELOPER_DIR
fi

SKIPS=(
  "-skip-testing:FlowFinderTests/FFBatch2IntegrationTests/testHardcodedTokenBudget"
  "-skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted"
  "-skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver"
  "-skip-testing:FlowFinderTests/DuplicateScanBrowseRegressionTests/testBrowseSheetReappearsAfterDeleteAndRescan"
)

mkdir -p "$TEST_HOME/Desktop" "$TEST_HOME/Documents" "$DERIVED" "$RUN_PRODUCTS"
pkill -f "MacOS/FlowFinder" 2>/dev/null || true

# R09（2026-12-03，Plan 05）：把冒烟测试要断言的几个源文件预拷贝到内置 /tmp。
# 为什么：测试宿主读**外置卷**上的 .swift 会卡死在 open()（sample 实测 1535s 停在
# libsystem_kernel __open，0% CPU，TCC 与此无关）；shell 侧读同一批文件只要 9ms。
# 断言语义不变（同一份源码内容），只把读盘挪到内置卷。
SRC_SNAPSHOT=/tmp/ff-src-snapshot
rm -rf "$SRC_SNAPSHOT"; mkdir -p "$SRC_SNAPSHOT"
SRCROOT="$ROOT/FlowFinder/FlowFinder"
cp "$SRCROOT/UI/MainWindowController+Tabs.swift"         "$SRC_SNAPSHOT/tabs.swift" 2>/dev/null || true
cp "$SRCROOT/UI/SwiftUI/FFPluginCenterSwiftUIView.swift" "$SRC_SNAPSHOT/plugincenter.swift" 2>/dev/null || true
cp "$SRCROOT/UI/SwiftUI/FFSettingsCardSwiftUIView.swift" "$SRC_SNAPSHOT/settings.swift" 2>/dev/null || true
cp "$SRCROOT/UI/SwiftUI/FFDedupCardSwiftUIView.swift"    "$SRC_SNAPSHOT/dedup.swift" 2>/dev/null || true
cp "$SRCROOT/UI/SwiftUI/FFFolderSyncSwiftUIView.swift"   "$SRC_SNAPSHOT/sync.swift" 2>/dev/null || true

# Plan 08 · M6（T08）：FFPlan08DecouplingAndFixesTests 按「路径 / → __」压平读取源码，
# 断言的仍是同一份源码内容，只是把读盘从外置卷挪到内置 /tmp（同上 R09 原因）。
for rel in \
  "UI/MainWindowController+Tabs.swift" \
  "UI/MainWindowController+PaneSlots.swift" \
  "UI/SwiftUI/BottomDock/FFBottomDockInspectorView.swift" \
  "UI/SwiftUI/BottomDock/FFUnifiedBottomDockView.swift" \
  "UI/SwiftUI/FFSettingsCardSwiftUIView.swift" \
  "UI/SwiftUI/FFNewCardStartSwiftUIView.swift" \
  "UI/SwiftUI/FFTopBarSearchDropdownSwiftUIView.swift" \
  "UI/SwiftUI/FFFolderSyncSwiftUIView.swift" \
  "UI/PaneTabs.swift" \
  "UI/MainWindowController+DockOverlays.swift" \
  "UI/SwiftUI/FFTopBarClustersSwiftUIView.swift" \
  "UI/SwiftUI/FFSearchCardSwiftUIView.swift" \
  "UI/SwiftUI/FFDedupCardSwiftUIView.swift" \
  "UI/FFTagManagerPage.swift" \
  "UI/FileGridView.swift" \
  "UI/FileListView.swift" \
  "UI/FFWorkspaceCardView.swift" \
  "UI/PaneToolbar.swift" \
  "UI/BreadcrumbBar.swift" \
  "UI/FFBottomDockHostingView.swift" \
  "UI/SwiftUI/BottomDock/FFBottomDockHostingView.swift" \
  "UI/SwiftUI/BottomDock/FFBottomDockSwiftUIView.swift" \
  "UI/SwiftUI/BottomDock/FFBottomDockInspectorView.swift" \
  "UI/SwiftUI/FFPluginCenterSwiftUIView.swift" \
  "UI/SwiftUI/FFSettingsCardSwiftUIView.swift" \
  "UI/SwiftUI/FFTopBarSearchDropdownSwiftUIView.swift" ; do
  flat="${rel//\//__}"
  cp "$SRCROOT/$rel" "$SRC_SNAPSHOT/$flat" 2>/dev/null || true
done
echo "== [0/4] 源码快照 → ${SRC_SNAPSHOT}（$(ls -1 "$SRC_SNAPSHOT" | wc -l | tr -d " ") 份）"
echo "== [1/4] build-for-testing（编译缓存外置：${DERIVED}）"
xcodebuild build-for-testing -project "$XCODEPROJ" -scheme FlowFinderTests \
  -destination "platform=macOS" -derivedDataPath "$DERIVED" \
  ${SPM_ARGS[@]+"${SPM_ARGS[@]}"} \
  CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  > /tmp/ff-swift-test-build.log 2>&1
if ! grep -q "TEST BUILD SUCCEEDED" /tmp/ff-swift-test-build.log; then
  echo "BUILD FAILED（详见 /tmp/ff-swift-test-build.log）"
  grep -E "error:" /tmp/ff-swift-test-build.log | head -20
  exit 1
fi
echo "TEST BUILD SUCCEEDED"

echo "== [2/4] rsync 产物到内置运行目录：$RUN_PRODUCTS"
if ! rsync -a --delete --exclude '*.dSYM' "$DERIVED/Build/Products/" "$RUN_PRODUCTS/" > /tmp/ff-swift-test-rsync.log 2>&1; then
  echo "rsync 失败（详见 /tmp/ff-swift-test-rsync.log）"
  tail -20 /tmp/ff-swift-test-rsync.log
  exit 1
fi
XCTESTRUN="$(ls -t "$RUN_PRODUCTS"/*.xctestrun 2>/dev/null | head -1)"
if [ -z "$XCTESTRUN" ]; then
  echo "未找到 .xctestrun（${RUN_PRODUCTS}）"
  exit 1
fi
echo "xctestrun: $XCTESTRUN"
APPDIR="$RUN_PRODUCTS/Debug/FlowFinder.app"

# M04（2026-12-02）：关掉 XCTest 的「进程内激进符号化」。
# 断言失败时 XCTest 会对整条调用栈做 in-process symbolication，落到
# CoreSymbolicationDT 的 CSCppSymbolOwnerCache::create_symbol_owner_data 上，
# 在 /tmp 拷贝出来的 dSYM 上解符号会**永久挂住**（sample 实测 100% 卡在
# XCTInProcessSymbolicationService → CSSymbolOwnerGetSymbolWithAddress）。
# 表现是「一条断言失败 → 整轮测试停在 started 不再前进」，与产品代码无关。
# 处置：① 运行目录不留 dSYM（符号化只用于报告，跑测不需要）；
#       ② 给测试宿主传 -XCTDisableAggressiveSymbolication YES（XCTestCore 支持的开关）。
find "$RUN_PRODUCTS" -maxdepth 6 -name "*.dSYM" -prune -exec rm -rf {} + 2>/dev/null || true
python3 - "$XCTESTRUN" <<'PY' 2>/dev/null || true
import plistlib, sys
p = sys.argv[1]
d = plistlib.load(open(p, 'rb'))
for key, target in d.items():
    if not isinstance(target, dict) or 'TestHostPath' not in target:
        continue
    args = [a for a in (target.get('CommandLineArguments') or [])
            if a != '-XCTDisableAggressiveSymbolication']
    args += ['-XCTDisableAggressiveSymbolication', 'YES']
    target['CommandLineArguments'] = args
plistlib.dump(d, open(p, 'wb'))
PY

warm() {
  if [ -d "$APPDIR" ]; then
    find "$APPDIR" -type f -size +1k -exec cat {} + > /dev/null 2>&1 || true
  fi
}

attempt=1
while [ "$attempt" -le 2 ]; do
  LOG="/tmp/ff-swift-test-run$attempt.log"
  echo "== [3/4] warm bundle（第 ${attempt} 次）"
  warm
  echo "== [4/4] test-without-building（第 ${attempt} 次，日志 ${LOG}）"
  # Plan 08 · M5 Q03：make test-fast 通过 FF_FAST_ONLY 传一串 -only-testing。
  # 不设时行为与之前逐字一致（只带 4 条历史 skip），零回归风险。
  FOCUS_ARGS=()
  if [ -n "${FF_FAST_ONLY:-}" ]; then
    # shellcheck disable=SC2206
    FOCUS_ARGS=(${FF_FAST_ONLY})
    echo "== [4/4] 快通道：只跑 ${#FOCUS_ARGS[@]} 个测试类"
  fi
  xcodebuild test-without-building -xctestrun "$XCTESTRUN" \
    -destination "platform=macOS" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
    "${SKIPS[@]}" ${FOCUS_ARGS[@]+"${FOCUS_ARGS[@]}"} > "$LOG" 2>&1
  if grep -q "hung before establishing connection" "$LOG"; then
    echo "检测到 dyld 首读停顿（测试宿主未连上），重新预热后重试…"
    attempt=$((attempt + 1))
    continue
  fi
  grep -E "error:|error: -\[|Executed .* tests|TEST EXECUTE SUCCEEDED|TEST SUCCEEDED|TEST FAILED" "$LOG" | tail -12
  if grep -qE "TEST EXECUTE SUCCEEDED|TEST SUCCEEDED" "$LOG"; then exit 0; fi
  exit 1
done

echo "两次都因 dyld 首读停顿挂住 —— 确认产物可读（ls ${APPDIR}）后重跑"
exit 1
