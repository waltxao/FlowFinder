#!/bin/bash
# Read-only FlowFinder handover baseline audit. Writes nothing to the repository.

set -u

REPO="${FF_REPO:-/Volumes/Iris-Data/文件管理系统/flowfinder-native}"
EVIDENCE_DIR=""
EXPECTED_DIRTY=""
EXPECTED_BUILD=""
EXPECTED_TESTS=""
DOCUMENTED_PID=""
DESKTOP_APP="${FF_DESKTOP_APP:-$HOME/Desktop/FlowFinder.app}"

PASSES=0
DIFFS=0
WARNS=0
UNVERIFIED=0

usage() {
  cat <<'EOF'
Usage: handover_audit.sh [options]

Read-only FlowFinder handover baseline audit. Never modifies the repo.

Options:
  --repo PATH              Repo root (default: /Volumes/Iris-Data/文件管理系统/flowfinder-native)
  --evidence-dir PATH      Evidence dir (default: <repo>/docs/images/audit-2026-10-23-r4fix)
  --expected-dirty N       Documented dirty file count
  --expected-build STR     Documented desktop CFBundleVersion (e.g. 26102301)
  --expected-tests N       Documented XCTest total (e.g. 516)
  --documented-pid PID     PID documented as the running desktop instance
  --desktop-app PATH       Desktop app bundle (default: ~/Desktop/FlowFinder.app)
  -h, --help               Show this help

Output: PASS/DIFF/WARN/UNVERIFIED lines + RESULT summary. Exit 0 when the audit ran.
EOF
}

section() {
  printf '\n=== %s ===\n' "$*"
}

flag_pass() {
  PASSES=$((PASSES + 1))
  printf 'PASS  %s\n' "$*"
}

flag_diff() {
  DIFFS=$((DIFFS + 1))
  printf 'DIFF  %s\n' "$*"
}

flag_warn() {
  WARNS=$((WARNS + 1))
  printf 'WARN  %s\n' "$*"
}

flag_unverified() {
  UNVERIFIED=$((UNVERIFIED + 1))
  printf 'UNVERIFIED  %s\n' "$*"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --repo)
      [ "$#" -ge 2 ] || { echo "ERROR: --repo needs a value" >&2; exit 2; }
      REPO="$2"; shift 2 ;;
    --evidence-dir)
      [ "$#" -ge 2 ] || { echo "ERROR: --evidence-dir needs a value" >&2; exit 2; }
      EVIDENCE_DIR="$2"; shift 2 ;;
    --expected-dirty)
      [ "$#" -ge 2 ] || { echo "ERROR: --expected-dirty needs a value" >&2; exit 2; }
      EXPECTED_DIRTY="$2"; shift 2 ;;
    --expected-build)
      [ "$#" -ge 2 ] || { echo "ERROR: --expected-build needs a value" >&2; exit 2; }
      EXPECTED_BUILD="$2"; shift 2 ;;
    --expected-tests)
      [ "$#" -ge 2 ] || { echo "ERROR: --expected-tests needs a value" >&2; exit 2; }
      EXPECTED_TESTS="$2"; shift 2 ;;
    --documented-pid)
      [ "$#" -ge 2 ] || { echo "ERROR: --documented-pid needs a value" >&2; exit 2; }
      DOCUMENTED_PID="$2"; shift 2 ;;
    --desktop-app)
      [ "$#" -ge 2 ] || { echo "ERROR: --desktop-app needs a value" >&2; exit 2; }
      DESKTOP_APP="$2"; shift 2 ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "ERROR: unknown argument: $1" >&2
      usage >&2
      exit 2 ;;
  esac
done

if [ ! -d "$REPO/.git" ]; then
  echo "RESULT: ERROR repo not found: $REPO"
  exit 2
fi

[ -n "$EVIDENCE_DIR" ] || EVIDENCE_DIR="$REPO/docs/images/audit-2026-10-23-r4fix"

section "FLOWFINDER HANDOVER BASELINE AUDIT (read-only)"
printf 'time: %s\nrepo: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$REPO"

section "1. WORKTREE"
BRANCH=$(git -C "$REPO" rev-parse --abbrev-ref HEAD 2>/dev/null || echo "?")
HEAD=$(git -C "$REPO" rev-parse --short HEAD 2>/dev/null || echo "?")
LAST=$(git -C "$REPO" log -1 --format='%h %ad %s' --date=short 2>/dev/null || echo "?")
DIRTY=$(git -C "$REPO" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
UNTRACKED=$(git -C "$REPO" status --porcelain 2>/dev/null | grep -c '^??' 2>/dev/null || true)
STASH=$(git -C "$REPO" stash list 2>/dev/null | wc -l | tr -d ' ')
DIFFSTAT=$(git -C "$REPO" diff --stat 2>/dev/null | tail -1 || true)

printf 'branch: %s\nhead: %s\nlast_commit: %s\ndirty_files: %s\nuntracked_files: %s\nstash_entries: %s\n' \
  "$BRANCH" "$HEAD" "$LAST" "$DIRTY" "${UNTRACKED:-0}" "$STASH"
[ -n "$DIFFSTAT" ] && printf 'diffstat: %s\n' "$DIFFSTAT"

if [ -n "$EXPECTED_DIRTY" ]; then
  if [ "$DIRTY" = "$EXPECTED_DIRTY" ]; then
    flag_pass "dirty_files matches documented $EXPECTED_DIRTY"
  else
    flag_diff "dirty_files=$DIRTY documented=$EXPECTED_DIRTY"
  fi
else
  flag_unverified "dirty_files (no --expected-dirty)"
fi

if [ "$STASH" = "0" ]; then
  flag_pass "stash is empty"
else
  flag_warn "stash has $STASH entrie(s); document may not mention them"
fi

section "2. DESKTOP INSTANCE"
if [ -d "$DESKTOP_APP" ]; then
  INFO="$DESKTOP_APP/Contents/Info.plist"
  SHORT=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INFO" 2>/dev/null || echo "?")
  BUILD=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INFO" 2>/dev/null || echo "?")
  BID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$INFO" 2>/dev/null || echo "?")
  MTIME=$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$DESKTOP_APP" 2>/dev/null || echo "?")
  printf 'desktop_app: %s\nbundle_short_version: %s\nbundle_version: %s\nbundle_identifier: %s\napp_mtime: %s\n' \
    "$DESKTOP_APP" "$SHORT" "$BUILD" "$BID" "$MTIME"

  if codesign --verify --deep "$DESKTOP_APP" >/dev/null 2>&1; then
    printf 'codesign: valid\n'
    flag_pass "desktop codesign valid"
  else
    flag_warn "desktop codesign verification failed"
  fi

  if [ -n "$EXPECTED_BUILD" ]; then
    if [ "$BUILD" = "$EXPECTED_BUILD" ]; then
      flag_pass "desktop build matches documented $EXPECTED_BUILD"
    else
      flag_diff "desktop build=$BUILD documented=$EXPECTED_BUILD"
    fi
  else
    flag_unverified "desktop build (no --expected-build)"
  fi
else
  flag_diff "desktop app missing: $DESKTOP_APP"
fi

DESKTOP_BIN="$DESKTOP_APP/Contents/MacOS/FlowFinder"
RUNNING=$(ps -axo pid=,command= 2>/dev/null | grep -F "$DESKTOP_BIN" | grep -v grep || true)
if [ -n "$RUNNING" ]; then
  printf 'desktop_processes:\n%s\n' "$RUNNING"
  flag_pass "desktop instance running by exact path"
else
  printf 'desktop_processes: none\n'
  flag_warn "desktop instance not running now; documented 'started' is historical"
fi

if [ -n "$DOCUMENTED_PID" ]; then
  FULLCMD=$(ps -p "$DOCUMENTED_PID" -o command= 2>/dev/null || true)
  if [ -n "$FULLCMD" ]; then
    printf 'documented_pid: %s ALIVE %s\n' "$DOCUMENTED_PID" "$(printf '%s' "$FULLCMD" | cut -c1-160)"
    case "$FULLCMD" in
      *"$DESKTOP_BIN"*) flag_pass "documented PID $DOCUMENTED_PID belongs to the desktop binary" ;;
      *) flag_diff "documented PID $DOCUMENTED_PID is alive but not the desktop binary" ;;
    esac
  else
    printf 'documented_pid: %s DEAD\n' "$DOCUMENTED_PID"
    flag_diff "documented PID $DOCUMENTED_PID is not alive; 'started' is not current state"
  fi
else
  printf 'documented_pid: not supplied\n'
  flag_unverified "documented PID liveness (no --documented-pid)"
fi

section "3. TOOLCHAIN / ENV"
XCODE=$(xcode-select -p 2>&1 || true)
DEVTOOLS=$(DevToolsSecurity -status 2>&1 || true)
RUSTC=$(rustc --version 2>&1 || true)
DISK=$(df -h / 2>/dev/null | tail -1 || true)
FREE_G=$(df -g / 2>/dev/null | awk 'NR==2 {print $4}' || true)

printf 'xcode_select: %s\ndevtools_security: %s\nrustc: %s\ndisk: %s\ndisk_free_gib: %s\n' \
  "$XCODE" "$DEVTOOLS" "$RUSTC" "$DISK" "${FREE_G:-?}"

case "$DEVTOOLS" in
  *enabled*) flag_pass "Developer mode enabled" ;;
  *) flag_warn "Developer mode is not enabled" ;;
esac

case "$XCODE" in
  *Xcode-beta*) flag_pass "xcode-select points at Xcode-beta" ;;
  *) flag_warn "xcode-select is not Xcode-beta: $XCODE" ;;
esac

case "$FREE_G" in
  ''|*[!0-9]*)
    flag_unverified "disk free parsing ($FREE_G)" ;;
  *)
    if [ "$FREE_G" -lt 10 ]; then
      flag_warn "disk free < 10 GiB ($FREE_G GiB)"
    else
      flag_pass "disk free >= 10 GiB ($FREE_G GiB)"
    fi ;;
esac

HOLDERS=$(pgrep -fl 'ff-fix-mirror|flowfinder-xctest' 2>/dev/null || true)
if [ -n "$HOLDERS" ]; then
  printf 'mirror_holders:\n%s\n' "$HOLDERS"
  flag_warn "another process may hold a mirror/derivedData"
else
  printf 'mirror_holders: none\n'
  flag_pass "no mirror/derivedData holder process"
fi

MIRRORS=$(ls -d /tmp/ff-fix-mirror /tmp/flowfinder-xctest-mirror-* 2>/dev/null || true)
if [ -n "$MIRRORS" ]; then
  printf 'mirrors:\n%s\n' "$MIRRORS"
  flag_warn "existing /tmp mirror(s) present; confirm ownership before reuse"
else
  printf 'mirrors: none\n'
fi

for d in /tmp/flowfinder-xctest-derived /tmp/flowfinder-test-home/Desktop /tmp/flowfinder-test-home/Documents; do
  if [ -e "$d" ]; then
    printf 'present: %s\n' "$d"
  else
    printf 'missing: %s\n' "$d"
  fi
done

section "4. EVIDENCE"
if [ ! -d "$EVIDENCE_DIR" ]; then
  flag_diff "evidence dir missing: $EVIDENCE_DIR"
else
  printf 'evidence_dir: %s\n' "$EVIDENCE_DIR"
  printf '%s\n' '--- files ---'
  for f in "$EVIDENCE_DIR"/*; do
    [ -e "$f" ] || continue
    printf '  %8s  %s\n' "$(stat -f %z "$f" 2>/dev/null || echo '?')" "$(basename "$f")"
  done

  printf '%s\n' '--- expected files ---'
  for name in xctest-516-batch-summary.txt xctest-516-final-rerun-summary.txt flaky-dupbrowse-isolated-rerun.log selftest-153-final.log xctest-batch03-rerun.log; do
    if [ -f "$EVIDENCE_DIR/$name" ]; then
      printf '  present: %s\n' "$name"
    else
      flag_diff "missing evidence: $name"
    fi
  done

  printf '%s\n' '--- summaries ---'
  SUMMARY_FAIL_TOTAL=0
  FIRST_SUMMARY=""
  for f in "$EVIDENCE_DIR"/*summary*.txt; do
    [ -e "$f" ] || continue
    base=$(basename "$f")
    size=$(stat -f %z "$f" 2>/dev/null || echo '?')
    hash=$(md5 -q "$f" 2>/dev/null || echo '?')
    stats=$(awk '
      /^BATCH [0-9]+ / {
        for (i = 1; i <= NF; i++) {
          if ($i ~ /^tests=/) { split($i, a, "="); total += a[2] }
          if ($i ~ /^failed_tests=/) { split($i, a, "="); failed += a[2] }
        }
        if ($0 ~ /class=TEST-FAILURES/) bad++
      }
      END { printf "%d %d %d\n", total, failed, bad }
    ' "$f")
    set -- $stats
    total=${1:-0}
    failed=${2:-0}
    bad=${3:-0}

    printf '  %s size=%s md5=%s tests=%s failed_tests=%s failing_batches=%s\n' \
      "$base" "$size" "$hash" "$total" "$failed" "$bad"
    SUMMARY_FAIL_TOTAL=$((SUMMARY_FAIL_TOTAL + bad))

    if [ "$bad" -gt 0 ]; then
      grep 'class=TEST-FAILURES' "$f" | sed 's/^/    /'
    fi

    if [ -n "$EXPECTED_TESTS" ]; then
      if [ "$total" = "$EXPECTED_TESTS" ]; then
        flag_pass "$base tests=$total matches documented"
      else
        flag_diff "$base tests=$total documented=$EXPECTED_TESTS"
      fi
    else
      flag_unverified "$base tests total (no --expected-tests)"
    fi

    if [ -z "$FIRST_SUMMARY" ]; then
      FIRST_SUMMARY="$f"
    else
      size1=$(stat -f %z "$FIRST_SUMMARY" 2>/dev/null || echo '?')
      hash1=$(md5 -q "$FIRST_SUMMARY" 2>/dev/null || echo '?')
      if [ "$hash1" = "$hash" ]; then
        printf '  pair: %s vs %s IDENTICAL\n' "$(basename "$FIRST_SUMMARY")" "$base"
      elif [ "$size1" = "$size" ]; then
        printf '  pair: %s vs %s SAME-SIZE-DIFFERENT-CONTENT\n' "$(basename "$FIRST_SUMMARY")" "$base"
        flag_warn "summary files share size $size but differ; do not treat as duplicates"
      else
        printf '  pair: %s vs %s DIFFERENT\n' "$(basename "$FIRST_SUMMARY")" "$base"
      fi
    fi
  done

  if [ "$SUMMARY_FAIL_TOTAL" -gt 0 ]; then
    if grep -qE '净 0 失败|17 批.*0 失败' "$REPO/docs/HANDOVER.md" "$REPO/docs/REQUIREMENTS-LEDGER.md" 2>/dev/null; then
      flag_diff "docs claim net 0 failures but $SUMMARY_FAIL_TOTAL summary batch(es) are TEST-FAILURES; require stitched rerun evidence"
    else
      flag_warn "$SUMMARY_FAIL_TOTAL summary batch(es) are TEST-FAILURES and docs do not state net 0; check wording"
    fi
  fi

  printf '%s\n' '--- rerun logs ---'
  for name in flaky-dupbrowse-isolated-rerun.log xctest-batch03-rerun.log; do
    f="$EVIDENCE_DIR/$name"
    [ -f "$f" ] || continue
    line=$(grep -E 'Executed [0-9]+ tests?, with 0 failures' "$f" 2>/dev/null | tail -1 || true)
    ok=$(grep -E '\*\* TEST SUCCEEDED \*\*' "$f" 2>/dev/null | tail -1 || true)
    printf '  %s: %s | %s\n' "$name" "${line:-NO-ZERO-FAILURE-SUMMARY}" "${ok:-NO-SUCCEEDED-MARKER}"
    if [ -z "$line" ] || [ -z "$ok" ]; then
      flag_warn "rerun $name lacks 0-failure summary or TEST SUCCEEDED"
    fi
  done

  printf '%s\n' '--- selftest ---'
  SELFTEST="$EVIDENCE_DIR/selftest-153-final.log"
  if [ -f "$SELFTEST" ]; then
    FAILCOUNT=$(grep -c 'FAIL' "$SELFTEST" 2>/dev/null || true)
    LAYOUT=$(grep '布局压力自检 20轮 失败0' "$SELFTEST" 2>/dev/null | tail -1 || true)
    CATSTATS=$(grep -E '\[(POLICY|REGION|BEHAVIOR|WELD|AVOID|WIDTH|SHELL)\] .*通过[0-9]+ 失败[0-9]+' "$SELFTEST" 2>/dev/null | sed -E 's/.*通过([0-9]+) 失败([0-9]+).*/\1 \2/' | awk '{p += $1; f += $2} END {print p + 0, f + 0}')
    LANDING=$(grep -c '\[SELFTEST\]' "$SELFTEST" 2>/dev/null || true)

    printf '  selftest_FAIL_count: %s\n' "${FAILCOUNT:-?}"
    printf '  selftest_7_categories: %s (expect 153 0)\n' "${CATSTATS:-?}"
    printf '  selftest_landing_assertions: %s (expect 10; 153+10=163)\n' "${LANDING:-?}"
    printf '  selftest_layout: %s\n' "${LAYOUT:-MISSING}"

    if [ "${FAILCOUNT:-1}" != "0" ]; then
      flag_diff "selftest log contains FAIL ($FAILCOUNT)"
    fi
    if [ "$CATSTATS" = "153 0" ]; then
      flag_pass "selftest 7 categories = 153 / 0"
    else
      flag_warn "selftest 7 categories = $CATSTATS (expected 153 0)"
    fi
    if [ "${LANDING:-0}" = "10" ]; then
      flag_pass "selftest landing assertions = 10"
    else
      flag_warn "selftest landing assertions = ${LANDING:-0} (expected 10)"
    fi
    if [ -n "$LAYOUT" ]; then
      flag_pass "selftest layout 20 rounds = 0 failures"
    else
      flag_diff "selftest layout completion line missing"
    fi
  else
    flag_unverified "selftest evidence missing"
  fi
fi

section "5. DOC CURRENT-STATE"
LEDGER="$REPO/docs/REQUIREMENTS-LEDGER.md"
HANDOVER="$REPO/docs/HANDOVER.md"
REQ="$REPO/docs/REQUIREMENTS.md"

for f in "$LEDGER" "$HANDOVER" "$REQ"; do
  [ -f "$f" ] || flag_diff "missing doc: $f"
done

printf '%s\n' '--- current-baseline candidates ---'
grep -nE '当前总览以 §0 的 430|当前基线以顶部|当前总览|为准|交接完成.*430|163 项' \
  "$LEDGER" "$HANDOVER" 2>/dev/null | head -30 | sed 's/^/  /'

if grep -q '当前总览以 §0 的 430' "$LEDGER" 2>/dev/null; then
  flag_diff "ledger still points current overview at 430/163"
fi
if grep -q '交接完成.*430 条' "$HANDOVER" 2>/dev/null; then
  flag_diff "HANDOVER closing still states 430 as current"
fi
if grep -q '当前基线以顶部 516' "$HANDOVER" 2>/dev/null; then
  flag_pass "HANDOVER top points current baseline at 516"
fi

printf '%s\n' '--- batch table / latest section ---'
LAST_BATCH=$(grep -nE '^\| 第[^|]+轮 \|' "$LEDGER" 2>/dev/null | tail -1 || true)
LATEST_SEC=$(grep -nE '^### 1\.[0-9]+' "$HANDOVER" 2>/dev/null | tail -1 || true)
printf '  ledger_last_batch_row: %s\n' "${LAST_BATCH:-none}"
printf '  handover_latest_section: %s\n' "${LATEST_SEC:-none}"
case "$LAST_BATCH" in
  *第二十八轮*) flag_diff "ledger §0 batch table stops at round 28; later R4 rounds are only in §3/HANDOVER" ;;
esac

printf '%s\n' '--- status pair ---'
J4=$(grep -n 'J4-08' "$REQ" 2>/dev/null | head -1 || true)
R26=$(grep -n 'R-26' "$LEDGER" 2>/dev/null | head -1 || true)
printf '  requirements: %s\n' "${J4:-missing}"
printf '  ledger: %s\n' "${R26:-missing}"
if printf '%s' "$J4" | grep -q '✅' 2>/dev/null && printf '%s' "$R26" | grep -q '部分完成' 2>/dev/null; then
  flag_diff "J4-08 is marked done in REQUIREMENTS but R-26 is partial in ledger"
fi

printf '%s\n' '--- build references ---'
grep -nE '0\.8\.0-[0-9]{8}' "$HANDOVER" 2>/dev/null | head -5 | sed 's/^/  /'

section "6. ISOLATION CONTRACT"
INFO_PLIST="$REPO/FlowFinder/FlowFinder/Resources/Info.plist"
PBX="$REPO/FlowFinder/FlowFinder.xcodeproj/project.pbxproj"
INFO_ID=""
APP_ID=""

if [ -f "$INFO_PLIST" ]; then
  INFO_ID=$(plutil -extract CFBundleIdentifier raw "$INFO_PLIST" 2>/dev/null || echo "?")
  printf 'source_info_plist_id: %s (%s)\n' "$INFO_ID" "$INFO_PLIST"
else
  flag_diff "missing Info.plist: $INFO_PLIST"
fi

if [ -f "$PBX" ]; then
  printf '%s\n' 'pbxproj_bundle_ids:'
  grep -n 'PRODUCT_BUNDLE_IDENTIFIER = ' "$PBX" | head -6 | sed 's/^/  /'
  APP_ID=$(grep 'PRODUCT_BUNDLE_IDENTIFIER = ' "$PBX" | grep -v '\.tests' | head -1 | sed -E 's/.*= ([^;]+);.*/\1/' || true)
  printf 'app_target_id: %s\n' "${APP_ID:-?}"
else
  flag_diff "missing pbxproj: $PBX"
fi

if [ -n "$INFO_ID" ] && [ -n "$APP_ID" ] && [ "$INFO_ID" = "$APP_ID" ]; then
  flag_warn "Info.plist pins $INFO_ID; changing pbxproj alone will not change the built product identity"
fi

MIRROR_INFO="/tmp/flowfinder-xctest-derived/Build/Products/Debug/FlowFinder.app/Contents/Info.plist"
if [ -f "$MIRROR_INFO" ]; then
  MIRROR_ID=$(plutil -extract CFBundleIdentifier raw "$MIRROR_INFO" 2>/dev/null || echo "?")
  printf 'mirror_built_id: %s\n' "$MIRROR_ID"
  if [ -n "$INFO_ID" ] && [ "$MIRROR_ID" = "$INFO_ID" ]; then
    flag_diff "mirror built app still uses base bundle id $MIRROR_ID; isolation is fake"
    if [ -n "$RUNNING" ]; then
      flag_diff "P0: desktop instance is running while the test host shares its bundle id; the test runner may be killed"
    fi
  else
    flag_pass "mirror built app bundle id differs from base ($MIRROR_ID vs $INFO_ID)"
  fi
else
  printf 'mirror_built_id: none (no built mirror app)\n'
  flag_unverified "mirror built product isolation (no mirror build)"
fi

DIRTY_AFTER=$(git -C "$REPO" status --porcelain 2>/dev/null | wc -l | tr -d ' ')
DIFFSTAT_AFTER=$(git -C "$REPO" diff --stat 2>/dev/null | tail -1 || true)
if [ "$DIRTY" != "$DIRTY_AFTER" ] || [ "$DIFFSTAT" != "$DIFFSTAT_AFTER" ]; then
  flag_diff "CONCURRENT-CHANGE: worktree changed during audit ($DIRTY -> $DIRTY_AFTER); re-run before trusting results"
fi

section "7. SUMMARY"
printf 'PASSES=%d DIFFS=%d WARNS=%d UNVERIFIED=%d\n' "$PASSES" "$DIFFS" "$WARNS" "$UNVERIFIED"
if [ "$DIFFS" -eq 0 ]; then
  echo "RESULT: CLEAN (no deterministic diffs; still review UNVERIFIED items)"
else
  echo "RESULT: DIFFS=$DIFFS (read the DIFF lines above; do not auto-fix)"
fi
echo "NEXT: ask exactly one question about rerun intensity (full / sample / docs-first)."
exit 0
