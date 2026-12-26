#!/usr/bin/env bash
# FlowFinder 本地构建桥接脚本（随用随开）
# 在用户真实终端中运行，接收 Agent 通过 /Volumes/Iris-Data/FF-Cache/.ff-bridge/ 发来的白名单构建请求，
# 使用本机完整 Xcode / Cargo / FlowFinder Local Dev 钥匙串签名并重启桌面副本。

set -u

SCRIPT_SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BRIDGE_DIR="${FF_BRIDGE_DIR:-/Volumes/Iris-Data/FF-Cache/.ff-bridge}"
REQUEST_FILE="$BRIDGE_DIR/request"
STATUS_FILE="$BRIDGE_DIR/status"
LOG_FILE="$BRIDGE_DIR/response.log"
HEARTBEAT_FILE="$BRIDGE_DIR/heartbeat"
RELEASE_NOTES_FILE="$BRIDGE_DIR/release-notes.md"
RELEASE_TITLE_FILE="$BRIDGE_DIR/release-title.txt"
GH_COMMENT_FILE="$BRIDGE_DIR/gh-comment.md"

mkdir -p "$BRIDGE_DIR"
rm -f "$REQUEST_FILE" "$STATUS_FILE"

SCRIPT_MTIME="$(stat -f '%m' "$SCRIPT_SELF" 2>/dev/null || echo 0)"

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

run_release_alpha() {
  local label="$1"
  local gh_bin
  gh_bin="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
  if [ ! -x "$gh_bin" ]; then
    echo "[ERROR] 未找到 gh CLI: $gh_bin"
    return 1
  fi
  if [ ! -s "$RELEASE_NOTES_FILE" ]; then
    echo "[ERROR] 发布说明不存在或为空: $RELEASE_NOTES_FILE"
    return 1
  fi

  cd "$REPO_DIR" || return 1
  # shellcheck source=scripts/lib-version.sh
  source "$REPO_DIR/scripts/lib-version.sh" || return 1

  local tag="V${FF_VERSION}-${label}"
  local prefix="build-beta/FlowFinder-${FF_VERSION}-${label}"

  echo "=== [1/4] 打包 ${tag} (Build ${FF_BUILD}) ==="
  BETA_LABEL="$label" bash "$REPO_DIR/scripts/package-beta.sh" || return 1

  for f in "${prefix}.dmg" "${prefix}.zip" "${prefix}.sha256"; do
    if [ ! -f "$f" ]; then
      echo "[ERROR] 缺少发布产物: $f"
      return 1
    fi
  done

  echo "=== [2/4] 推送当前分支 ==="
  git push origin HEAD || return 1

  echo "=== [3/4] 创建并推送标签 ${tag} ==="
  local head_sha tag_sha
  head_sha="$(git rev-parse HEAD)"
  if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null; then
    tag_sha="$(git rev-parse "refs/tags/${tag}^{commit}")"
    if [ "$tag_sha" != "$head_sha" ]; then
      echo "[ERROR] 标签 ${tag} 已存在且指向 ${tag_sha}（当前 HEAD 为 ${head_sha}），已中止避免覆盖。"
      return 1
    fi
    echo "[INFO] 标签 ${tag} 已指向当前 HEAD，跳过创建。"
  else
    git tag -a "$tag" -m "Release ${tag} (Build ${FF_BUILD})" || return 1
  fi
  git push origin "$tag" || return 1

  echo "=== [4/4] 发布 GitHub Prerelease ${tag} ==="
  "$gh_bin" release create "$tag" \
    "${prefix}.dmg" \
    "${prefix}.zip" \
    "${prefix}.sha256" \
    --title "FlowFinder ${tag} (build ${FF_BUILD})" \
    --notes-file "$RELEASE_NOTES_FILE" \
    --prerelease || return 1

  echo "=== 完成发布: ${tag} ==="
}

echo "=========================================="
echo "✓ FlowFinder 本地构建桥接已启动 (PID $$)"
echo "  仓库目录: $REPO_DIR"
echo "  监听目录: $BRIDGE_DIR"
echo "  白名单命令: build / test-fast / rust-test / swift-test / static-scan / desktop-copy / clean / git-push / release-alpha:<Label>"
echo "  按 Ctrl+C 随时停止"
echo "=========================================="

write_heartbeat
LAST_BEAT=$(date +%s)

while true; do
  NOW=$(date +%s)
  if [ $((NOW - LAST_BEAT)) -ge 2 ]; then
    write_heartbeat
    LAST_BEAT=$NOW
    CUR_MTIME="$(stat -f '%m' "$SCRIPT_SELF" 2>/dev/null || echo 0)"
    if [ "$CUR_MTIME" != "$SCRIPT_MTIME" ] && [ "$CUR_MTIME" != "0" ]; then
      echo "[$(date '+%H:%M:%S')] ↻ 检测到桥接脚本更新，自动重载..."
      trap - INT TERM EXIT
      exec bash "$SCRIPT_SELF"
    fi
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
    RELEASE_LABEL=""
    case "$CMD" in
      build)        MAKE_TARGET="build" ;;
      test-fast)    MAKE_TARGET="test-fast" ;;
      rust-test)    MAKE_TARGET="rust-test" ;;
      swift-test)   MAKE_TARGET="swift-test" ;;
      static-scan)  MAKE_TARGET="static-scan" ;;
      desktop-copy) MAKE_TARGET="desktop-copy" ;;
      clean)        MAKE_TARGET="clean" ;;
      git-push)     ACTION_KIND="git-push" ;;
      gh-triage)    ACTION_KIND="gh-triage" ;;
      gh-close-issue:*|gh-close-pr:*|gh-comment-issue:*)
        ACTION_KIND="${CMD%%:*}"
        RELEASE_LABEL="${CMD#*:}"
        if [[ ! "$RELEASE_LABEL" =~ ^[0-9]+$ ]]; then
          echo "[$(date '+%H:%M:%S')] ✗ 拒绝非法编号: $RELEASE_LABEL"
          printf '拒绝非法编号: %s\n' "$RELEASE_LABEL" > "$LOG_FILE"
          write_status "done|${REQ_ID}|126"
          continue
        fi
        ;;
      gh-edit-release:*)
        RELEASE_LABEL="${CMD#gh-edit-release:}"
        if [[ ! "$RELEASE_LABEL" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$ ]]; then
          echo "[$(date '+%H:%M:%S')] ✗ 拒绝非法发布标签: $RELEASE_LABEL"
          printf '拒绝非法发布标签: %s\n' "$RELEASE_LABEL" > "$LOG_FILE"
          write_status "done|${REQ_ID}|126"
          continue
        fi
        ACTION_KIND="gh-edit-release"
        ;;
      release-alpha:*)
        RELEASE_LABEL="${CMD#release-alpha:}"
        if [[ ! "$RELEASE_LABEL" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,31}$ ]]; then
          echo "[$(date '+%H:%M:%S')] ✗ 拒绝非法发布标签: $RELEASE_LABEL"
          printf '拒绝非法发布标签: %s\n' "$RELEASE_LABEL" > "$LOG_FILE"
          write_status "done|${REQ_ID}|126"
          continue
        fi
        ACTION_KIND="release-alpha"
        ;;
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
    elif [ "$ACTION_KIND" = "release-alpha" ]; then
      echo "[$(date '+%H:%M:%S')] ▶ 收到请求 #${REQ_ID}: release-alpha (${RELEASE_LABEL})"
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
    elif [ "$ACTION_KIND" = "gh-triage" ]; then
      (
        GH_BIN="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
        cd "$REPO_DIR"
        echo "=== PAGES ==="
        "$GH_BIN" api repos/waltxao/FlowFinder/pages --jq '{source: .source, html_url: .html_url, status: .status}' 2>&1 || true
        echo "=== OPEN ISSUES ==="
        "$GH_BIN" issue list --state open --limit 50 --json number,title,author,labels,createdAt,updatedAt,body 2>&1 || true
        echo "=== OPEN PRS ==="
        "$GH_BIN" pr list --state open --limit 50 --json number,title,author,headRefName,baseRefName,labels,createdAt,updatedAt,body 2>&1 || true
      ) 2>&1 | tee "$LOG_FILE"
    elif [ "$ACTION_KIND" = "gh-close-issue" ]; then
      (
        GH_BIN="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
        cd "$REPO_DIR"
        "$GH_BIN" issue close "$RELEASE_LABEL" --reason completed --comment "$(cat "$GH_COMMENT_FILE")"
      ) 2>&1 | tee "$LOG_FILE"
    elif [ "$ACTION_KIND" = "gh-close-pr" ]; then
      (
        GH_BIN="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
        cd "$REPO_DIR"
        "$GH_BIN" pr close "$RELEASE_LABEL" --comment "$(cat "$GH_COMMENT_FILE")"
      ) 2>&1 | tee "$LOG_FILE"
    elif [ "$ACTION_KIND" = "gh-comment-issue" ]; then
      (
        GH_BIN="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
        cd "$REPO_DIR"
        "$GH_BIN" issue comment "$RELEASE_LABEL" --body-file "$GH_COMMENT_FILE"
      ) 2>&1 | tee "$LOG_FILE"
    elif [ "$ACTION_KIND" = "gh-edit-release" ]; then
      (
        GH_BIN="$(command -v gh 2>/dev/null || echo /opt/homebrew/bin/gh)"
        cd "$REPO_DIR"
        "$GH_BIN" release edit "$RELEASE_LABEL" \
          --title "$(cat "$RELEASE_TITLE_FILE")" \
          --notes-file "$RELEASE_NOTES_FILE"
      ) 2>&1 | tee "$LOG_FILE"
    elif [ "$ACTION_KIND" = "release-alpha" ]; then
      (
        run_release_alpha "$RELEASE_LABEL"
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
