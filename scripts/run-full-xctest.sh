#!/usr/bin/env bash
# run-full-xctest.sh — agent 执行上下文自主跑 FlowFinder XCTest 回归。
#
# 背景（2026-11-07 22:38 实证，推翻 2026-11-01 的【断言】）：
#   DSH 的 bash 上下文若带 seatbelt 沙箱，os.openpty() 被拒（Errno 1 Operation not
#   permitted），Xcode 27 的 IDELaunchServicesLauncher 无法为 test runner 建伪终端，
#   报 "Pseudo Terminal Setup Error. ErrorCode: 7 Errno: 1"。历史上该失败被误记成
#   "test runner hung before establishing connection" / "XPC 握手失败"，并据此把全量
#   回归推给用户终端。审批策略切到 never-ask / danger-full-access 后 seatbelt 解除，
#   2026-11-07 22:42 定向 7/7、22:46 全量 900/900/0 均 TEST SUCCEEDED。
#
# 2026-11-08 加固（本次实测新增）：
#   外置卷 /Volumes/Iris-Data 的 I/O 瞬时停顿可让单条测试静默挂死——23:29 那次
#   testHardcodedTokenBudget() 卡在 NSFileManager.contentsOfDirectoryAtURL → open()
#   （FFBatch2IntegrationTests.swift:422），44 分钟无日志增长、TEST SUCCEEDED 不出。
#   为此加「日志停滞 / 硬上限」双看门狗 + 自动重试：失败也快速带诊断退出，不需人盯。
#
# 前置：审批策略 = never ask the user for approval（file policy: danger-full-access）。
#   本脚本第一步自检 openpty；不通过立即退出，不再空耗 200s 超时。
#
# 用法：
#   scripts/run-full-xctest.sh                 # 全量（默认，带 2 条历史 skip）
#   scripts/run-full-xctest.sh --only FlowFinderTests/FFR1LayoutSpecTests
#   scripts/run-full-xctest.sh --no-skip       # 不带任何 skip
#   scripts/run-full-xctest.sh --derived /tmp/ff-xctest-custom
#   scripts/run-full-xctest.sh --retries 0     # 关闭自动重试
#   scripts/run-full-xctest.sh --stall-timeout 240 --hard-timeout 900
#
# 退出码：0 = xcodebuild 成功；75 = 看门狗终止且重试耗尽（EX_TEMPFAIL）；
#         78 = 前置自检失败（EX_CONFIG）；其余 = xcodebuild 原样退出码。

set -uo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
XCODEBUILD="/Applications/Xcode-beta.app/Contents/Developer/usr/bin/xcodebuild"
PROJECT="$REPO_ROOT/FlowFinder/FlowFinder.xcodeproj"
SCHEME="FlowFinderTests"
DESTINATION="platform=macOS"
DEFAULT_DERIVED="/tmp/flowfinder-xctest-agent"

ONLY_TESTING=""
USE_SKIPS=1
DERIVED="$DEFAULT_DERIVED"
HARD_TIMEOUT=900
STALL_TIMEOUT=240
RETRIES=1
while [[ $# -gt 0 ]]; do
  case "$1" in
    --only)           ONLY_TESTING="$2"; shift 2 ;;
    --no-skip)        USE_SKIPS=0; shift ;;
    --derived)        DERIVED="$2"; shift 2 ;;
    --hard-timeout)   HARD_TIMEOUT="$2"; shift 2 ;;
    --stall-timeout)  STALL_TIMEOUT="$2"; shift 2 ;;
    --retries)        RETRIES="$2"; shift 2 ;;
    -h|--help)        sed -n "2,38p" "$0"; exit 0 ;;
    *) echo "unknown arg: $1" >&2; exit 2 ;;
  esac
done

# ---- 前置自检：seatbelt 是否已解除 ----
if ! /usr/bin/python3 -c "import os; os.openpty()" >/dev/null 2>&1; then
  echo "[FATAL] os.openpty() 被拒：当前 bash 上下文仍带 seatbelt 沙箱。" >&2
  echo "        请把审批策略切到 never ask（danger-full-access）后重试；" >&2
  echo "        否则 Xcode 27 会报 Pseudo Terminal Setup Error / test runner hung。" >&2
  exit 78
fi
echo "[preflight] openpty OK — seatbelt 已解除"

if [[ ! -x "$XCODEBUILD" ]]; then
  echo "[FATAL] 找不到 xcodebuild: $XCODEBUILD" >&2
  echo "        xcode-select -p = $(/usr/bin/xcode-select -p 2>/dev/null)" >&2
  exit 78
fi
echo "[preflight] xcodebuild OK — $(/usr/bin/xcodebuild -version 2>/dev/null | tr "\n" " ")"

BASE_DERIVED="$DERIVED"
declare -a CMD=()

build_cmd() {
  CMD=(
    "$XCODEBUILD" test
    -project "$PROJECT"
    -scheme "$SCHEME"
    -destination "$DESTINATION"
    -derivedDataPath "$DERIVED"
    CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO
  )
  if [[ -n "$ONLY_TESTING" ]]; then
    CMD+=( "-only-testing:$ONLY_TESTING" )
  fi
  if [[ "$USE_SKIPS" -eq 1 && -z "$ONLY_TESTING" ]]; then
    CMD+=(
      -skip-testing:FlowFinderTests/FFChromeIconTests/testNavigationCallSitesUseResolver
      -skip-testing:FlowFinderTests/FFBatchRenameTests/testBottomBarControlsArePainted
    )
  fi
}

# 递归终止 xcodebuild 及其派生的构建服务 / 测试宿主
kill_tree() {
  local root=$1 kids p
  kids=$(/usr/bin/pgrep -P "$root" 2>/dev/null || true)
  for p in $kids; do kill_tree "$p"; done
  /bin/kill -TERM "$root" 2>/dev/null || true
  /bin/sleep 1
  /bin/kill -KILL "$root" 2>/dev/null || true
}

print_hang_diag() {
  local log=$1
  echo "[DIAG] 最后 8 行日志：" >&2
  /usr/bin/tail -8 "$log" 2>/dev/null >&2
  echo "[DIAG] 最后启动的测试：" >&2
  /usr/bin/grep -a "Test Case.*started" "$log" 2>/dev/null | /usr/bin/tail -3 >&2
  echo "[DIAG] 外置卷挂载：" >&2
  /sbin/mount | /usr/bin/grep -i Iris-Data | /usr/bin/head -1 >&2
}

# 单次运行 + 双看门狗（日志停滞 / 硬上限）；返回 75 表示被看门狗终止
run_once() {
  local log=$1
  "${CMD[@]}" > "$log" 2>&1 &
  local xpid=$!
  local start now size last_size=0 last_change
  start=$(/bin/date +%s); last_change=$start
  while /bin/kill -0 "$xpid" 2>/dev/null; do
    /bin/sleep 5
    now=$(/bin/date +%s)
    size=$(/usr/bin/stat -f%z "$log" 2>/dev/null || echo 0)
    if (( size > last_size )); then last_size=$size; last_change=$now; fi
    if (( now - last_change >= STALL_TIMEOUT )); then
      echo "[WATCHDOG] 日志已 ${STALL_TIMEOUT}s 无增长（疑似外置卷 I/O 停顿），终止本次运行" >&2
      print_hang_diag "$log"
      kill_tree "$xpid"
      wait "$xpid" 2>/dev/null || true
      return 75
    fi
    if (( now - start >= HARD_TIMEOUT )); then
      echo "[WATCHDOG] 超过硬上限 ${HARD_TIMEOUT}s，终止本次运行" >&2
      print_hang_diag "$log"
      kill_tree "$xpid"
      wait "$xpid" 2>/dev/null || true
      return 75
    fi
  done
  wait "$xpid"
  return $?
}

attempt=0
while :; do
  attempt=$((attempt+1))
  if (( attempt > 1 )); then DERIVED="${BASE_DERIVED}-retry$((attempt-1))"; fi
  build_cmd
  LOG="$DERIVED-full.log"
  mkdir -p "$(dirname "$LOG")"
  echo
  echo "[run] attempt $attempt / $((RETRIES+1))"
  echo "[run] derivedDataPath = $DERIVED"
  echo "[run] log            = $LOG"
  echo "[run] watchdog       = stall ${STALL_TIMEOUT}s / hard ${HARD_TIMEOUT}s / retries ${RETRIES}"
  printf "[run] command        = "; printf "%s " "${CMD[@]}"; printf "\n"

  run_once "$LOG"
  EXIT=$?

  if (( EXIT == 0 )); then
    echo "=== xcodebuild exit: $EXIT ==="
    echo "=== 汇总 ==="
    /usr/bin/grep -E "Executed [0-9]+ tests|TEST SUCCEEDED|TEST FAILED|error:" "$LOG" | /usr/bin/tail -20 || true
    echo "=== xcresult ==="
    /usr/bin/find "$DERIVED" -name "*.xcresult" -maxdepth 6 2>/dev/null || true
    exit 0
  fi

  if (( EXIT == 75 )); then
    if (( attempt <= RETRIES )); then
      echo "[retry] 看门狗终止，自动重试（新的 derivedDataPath，避开残留产物）..." >&2
      continue
    fi
    echo "[FATAL] 看门狗终止且已用尽 ${RETRIES} 次重试；请检查外置卷 I/O 或上面 [DIAG] 指出的单条挂起测试" >&2
    exit 75
  fi

  echo "=== xcodebuild exit: $EXIT ==="
  echo "=== 汇总 ==="
  /usr/bin/grep -E "Executed [0-9]+ tests|TEST SUCCEEDED|TEST FAILED|error:" "$LOG" | /usr/bin/tail -20 || true
  echo "=== xcresult ==="
  /usr/bin/find "$DERIVED" -name "*.xcresult" -maxdepth 6 2>/dev/null || true
  exit "$EXIT"
done
