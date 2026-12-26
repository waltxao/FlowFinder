#!/usr/bin/env bash
# FlowFinder 本地构建桥接脚本（随用随开）
# 在用户真实终端中运行，接收 Agent 通过 /Volumes/Iris-Data/FF-Cache/.ff-bridge/ 发来的白名单构建请求，
# 使用本机完整 Xcode / Cargo / FlowFinder Local Dev 钥匙串签名并重启桌面副本。

set -u

REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BRIDGE_DIR="${FF_BRIDGE_DIR:-/Volumes/Iris-Data/FF-Cache/.ff-bridge}"
REQUEST_FILE="$BRIDGE_DIR/request"
STATUS_FILE="$BRIDGE_DIR/status"
LOG_FILE="$BRIDGE_DIR/response.log"
HEARTBEAT_FILE="$BRIDGE_DIR/heartbeat"

mkdir -p "$BRIDGE_DIR"
rm -f "$REQUEST_FILE" "$STATUS_FILE"

cleanup() {
  rm -f "$HEARTBEAT_FILE"
  echo ""
  echo "⏹ FlowFinder 构建桥接已停止。"
  exit 0
}
trap cleanup INT TERM EXIT

write_heartbeat() {
  printf '%s|%s\n' "$(date +%s)" "$$" > "$HEARTBEAT_FILE.tmp" && mv "$HEARTBEAT_FILE.tmp" "$HEARTBEAT_FILE"
}

write_status() {
  printf '%s\n' "$1" > "$STATUS_FILE.tmp" && mv "$STATUS_FILE.tmp" "$STATUS_FILE"
}

echo "=========================================="
echo "✓ FlowFinder 本地构建桥接已启动 (PID $$)"
echo "  仓库目录: $REPO_DIR"
echo "  监听目录: $BRIDGE_DIR"
echo "  白名单命令: build / test-fast / rust-test / swift-test / static-scan / desktop-copy / clean / git-push"
echo "  按 Ctrl+C 随时停止"
echo "=========================================="

write_heartbeat
LAST_BEAT=$(date +%s)

while true; do
  NOW=$(date +%s)
  if [ $((NOW - LAST_BEAT)) -ge 2 ]; then
    write_heartbeat
    LAST_BEAT=$NOW
  fi

  if [ -f "$REQUEST_FILE" ]; then
    RAW="$(cat "$REQUEST_FILE" 2>/dev/null || true)"
    rm -f "$REQUEST_FILE"
    REQ_ID="${RAW%%|*}"
    CMD="${RAW#*|}"

    if [ -z "$REQ_ID" ] || [ -z "$CMD" ] || [ "$REQ_ID" = "$CMD" ]; then
      continue
    fi

    MAKE_TARGET=""
    ACTION_KIND="make"
    case "$CMD" in
      build)        MAKE_TARGET="build" ;;
      test-fast)    MAKE_TARGET="test-fast" ;;
      rust-test)    MAKE_TARGET="rust-test" ;;
      swift-test)   MAKE_TARGET="swift-test" ;;
      static-scan)  MAKE_TARGET="static-scan" ;;
      desktop-copy) MAKE_TARGET="desktop-copy" ;;
      clean)        MAKE_TARGET="clean" ;;
      git-push)     ACTION_KIND="git-push" ;;
      *)
        echo "[$(date '+%H:%M:%S')] ✗ 拒绝非白名单命令: $CMD"
        printf '拒绝非白名单命令: %s\n' "$CMD" > "$LOG_FILE"
        write_status "done|${REQ_ID}|126"
        continue
        ;;
    esac

    echo ""
    if [ "$ACTION_KIND" = "git-push" ]; then
      echo "[$(date '+%H:%M:%S')] ▶ 收到请求 #${REQ_ID}: git push origin HEAD"
    else
      echo "[$(date '+%H:%M:%S')] ▶ 收到请求 #${REQ_ID}: make ${MAKE_TARGET}"
    fi
    write_status "running|${REQ_ID}|${CMD}"
    : > "$LOG_FILE"

    # 后台保活心跳，防止长编译期间被判定离线
    (
      while true; do
        sleep 2
        printf '%s|%s\n' "$(date +%s)" "$$" > "$HEARTBEAT_FILE.tmp" && mv "$HEARTBEAT_FILE.tmp" "$HEARTBEAT_FILE"
      done
    ) &
    BEAT_PID=$!

    if [ "$ACTION_KIND" = "git-push" ]; then
      (
        cd "$REPO_DIR" && git push origin HEAD && git status -sb
      ) 2>&1 | tee "$LOG_FILE"
    else
      (
        cd "$REPO_DIR" && make "$MAKE_TARGET"
      ) 2>&1 | tee "$LOG_FILE"
    fi
    EXIT_CODE=${PIPESTATUS[0]}

    kill "$BEAT_PID" 2>/dev/null || true
    wait "$BEAT_PID" 2>/dev/null || true
    write_heartbeat
    LAST_BEAT=$(date +%s)

    if [ "$EXIT_CODE" -eq 0 ]; then
      echo "[$(date '+%H:%M:%S')] ✓ 完成 #${REQ_ID} (exit 0)"
    else
      echo "[$(date '+%H:%M:%S')] ✗ 失败 #${REQ_ID} (exit ${EXIT_CODE})"
    fi
    write_status "done|${REQ_ID}|${EXIT_CODE}"
  fi

  sleep 0.4
done
