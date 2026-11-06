#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

BASE_ID="com.flowfinder.native"
JSON_PATH="$HOME/Library/Preferences/${BASE_ID}.json"

usage() {
  cat <<'EOF'
Usage:
  shared_state_guard.sh snapshot [--out DIR]
  shared_state_guard.sh verify --snapshot DIR

Reads (never writes) FlowFinder shared state:
  ~/Library/Preferences/com.flowfinder.native.json
  defaults export com.flowfinder.native
  com.flowfinder.native.verify.* domains
  /tmp/flowfinder-verify.* and /tmp/flowfinder-copy.* paths
  processes whose command contains /tmp/flowfinder-verify

snapshot stores md5 hashes plus 0600 backups under /tmp for post-audit diff.
verify compares current state to the snapshot and never deletes or restores.
Exit 0 only when shared hashes match and all verify artifacts are gone.
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 2
}

count_lines() {
  if [ -f "$1" ]; then
    wc -l < "$1" | tr -d ' '
  else
    printf '0\n'
  fi
}

hash_file() {
  if [ -f "$1" ]; then
    md5 -q "$1"
  else
    printf 'MISSING\n'
  fi
}

hash_defaults() {
  local out
  out=$(defaults export "$BASE_ID" - 2>/dev/null || true)
  printf '%s' "$out" | md5 -q
}

list_verify_domains() {
  defaults domains 2>/dev/null \
    | tr ',' '\n' \
    | sed 's/^[[:space:]]*//' \
    | grep -E '^com\.flowfinder\.native\.verify\.' \
    | sort -u || true
}

list_verify_procs() {
  pgrep -fl '/tmp/flowfinder-verify' 2>/dev/null || true
}

list_verify_dirs() {
  # /tmp is a symlink on macOS; -H follows the starting point.
  find -H /tmp -maxdepth 3 -type d \
    \( -name 'flowfinder-verify.*' -o -name 'flowfinder-copy.*' \) \
    -print 2>/dev/null | sort || true
}

snapshot() {
  local out=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --out)
        [ $# -ge 2 ] || die "--out requires a directory"
        out="$2"
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown snapshot argument: $1"
        ;;
    esac
  done

  if [ -z "$out" ]; then
    out=$(mktemp -d /tmp/flowfinder-state.XXXXXX) || die "cannot create snapshot directory"
  fi
  case "$out" in
    /tmp/*|/private/tmp/*) ;;
    *) die "snapshot directory must be under /tmp: $out" ;;
  esac
  mkdir -p "$out"
  chmod 700 "$out"

  date '+%Y-%m-%d %H:%M:%S %z' > "$out/created-at.txt"
  if git -C "$PWD" rev-parse --git-dir >/dev/null 2>&1; then
    git -C "$PWD" rev-parse --abbrev-ref HEAD > "$out/repo-branch.txt" 2>/dev/null || true
    git -C "$PWD" rev-parse --short HEAD > "$out/repo-head.txt" 2>/dev/null || true
    git -C "$PWD" status --short | wc -l | tr -d ' ' > "$out/repo-dirty-count.txt" 2>/dev/null || true
  fi

  hash_file "$JSON_PATH" > "$out/shared-json.md5"
  if [ -f "$JSON_PATH" ]; then
    cp -p "$JSON_PATH" "$out/shared-json.backup.json"
    chmod 600 "$out/shared-json.backup.json"
  fi

  hash_defaults > "$out/bare-defaults.md5"
  defaults export "$BASE_ID" - > "$out/bare-defaults.backup.plist" 2>/dev/null || true
  chmod 600 "$out/bare-defaults.backup.plist" 2>/dev/null || true

  list_verify_domains > "$out/verify-domains.txt"
  list_verify_procs > "$out/verify-processes.txt"
  list_verify_dirs > "$out/verify-dirs.txt"

  printf 'SNAPSHOT=%s\n' "$out"
  printf 'SHARED_JSON=%s\n' "$JSON_PATH"
  printf 'SHARED_JSON_MD5=%s\n' "$(cat "$out/shared-json.md5")"
  printf 'BARE_DEFAULTS_MD5=%s\n' "$(cat "$out/bare-defaults.md5")"
  printf 'VERIFY_DOMAINS=%s\n' "$(count_lines "$out/verify-domains.txt")"
  printf 'VERIFY_PROCESSES=%s\n' "$(count_lines "$out/verify-processes.txt")"
  printf 'VERIFY_DIRS=%s\n' "$(count_lines "$out/verify-dirs.txt")"
}

verify() {
  local snap=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --snapshot)
        [ $# -ge 2 ] || die "--snapshot requires a directory"
        snap="$2"
        shift 2
        ;;
      -h|--help)
        usage
        exit 0
        ;;
      *)
        die "unknown verify argument: $1"
        ;;
    esac
  done

  [ -n "$snap" ] || die "verify requires --snapshot DIR"
  [ -d "$snap" ] || die "snapshot not found: $snap"
  [ -f "$snap/shared-json.md5" ] || die "snapshot is missing shared-json.md5: $snap"
  [ -f "$snap/bare-defaults.md5" ] || die "snapshot is missing bare-defaults.md5: $snap"

  local fail=0
  local expected current
  local cur_domains cur_procs cur_dirs

  expected=$(cat "$snap/shared-json.md5")
  current=$(hash_file "$JSON_PATH")
  if [ "$current" = "$expected" ]; then
    printf 'SHARED_JSON: PASS (%s)\n' "$current"
  else
    printf 'SHARED_JSON: FAIL (expected %s, current %s)\n' "$expected" "$current"
    [ -f "$snap/shared-json.backup.json" ] && printf '  backup: %s/shared-json.backup.json\n' "$snap"
    fail=1
  fi

  expected=$(cat "$snap/bare-defaults.md5")
  current=$(hash_defaults)
  if [ "$current" = "$expected" ]; then
    printf 'BARE_DEFAULTS: PASS (%s)\n' "$current"
  else
    printf 'BARE_DEFAULTS: FAIL (expected %s, current %s)\n' "$expected" "$current"
    [ -f "$snap/bare-defaults.backup.plist" ] && printf '  backup: %s/bare-defaults.backup.plist\n' "$snap"
    fail=1
  fi

  compare_set() {
    local label="$1" snap_file="$2" cur_file="$3"
    local snap_sorted cur_sorted new_file gone_file
    local new_count pre_count

    [ -f "$snap_file" ] || snap_file="/dev/null"
    [ -f "$cur_file" ] || : > "$cur_file"

    snap_sorted=$(mktemp /tmp/flowfinder-snap-sorted.XXXXXX)
    cur_sorted=$(mktemp /tmp/flowfinder-cur-sorted.XXXXXX)
    new_file=$(mktemp /tmp/flowfinder-new.XXXXXX)
    gone_file=$(mktemp /tmp/flowfinder-gone.XXXXXX)

    sort -u "$snap_file" > "$snap_sorted"
    sort -u "$cur_file" > "$cur_sorted"
    comm -13 "$snap_sorted" "$cur_sorted" > "$new_file"
    comm -23 "$snap_sorted" "$cur_sorted" > "$gone_file"

    new_count=$(count_lines "$new_file")
    pre_count=$(count_lines "$snap_sorted")

    if [ "$new_count" -gt 0 ]; then
      printf '%s: FAIL (new=%s, pre-existing=%s)\n' "$label" "$new_count" "$pre_count"
      sed 's/^/  NEW: /' "$new_file"
      fail=1
    else
      printf '%s: PASS (new=0, pre-existing=%s)\n' "$label" "$pre_count"
    fi

    if [ -s "$gone_file" ]; then
      printf '  %s pre-existing entries disappeared (not a failure): %s\n' \
        "$label" "$(count_lines "$gone_file")"
    fi

    rm -f "$snap_sorted" "$cur_sorted" "$new_file" "$gone_file"
  }

  cur_domains=$(mktemp /tmp/flowfinder-cur-domains.XXXXXX)
  cur_procs=$(mktemp /tmp/flowfinder-cur-procs.XXXXXX)
  cur_dirs=$(mktemp /tmp/flowfinder-cur-dirs.XXXXXX)
  list_verify_domains > "$cur_domains"
  list_verify_procs > "$cur_procs"
  list_verify_dirs > "$cur_dirs"

  compare_set "VERIFY_DOMAINS" "$snap/verify-domains.txt" "$cur_domains"
  compare_set "VERIFY_PROCESSES" "$snap/verify-processes.txt" "$cur_procs"
  compare_set "VERIFY_DIRS" "$snap/verify-dirs.txt" "$cur_dirs"

  rm -f "$cur_domains" "$cur_procs" "$cur_dirs"

  if [ "$fail" -ne 0 ]; then
    printf 'CLEANUP: FAIL\n'
    exit 1
  fi

  printf 'CLEANUP: PASS\n'
  printf 'VERIFY_DOMAIN_PATTERN=%s.verify.*\n' "$BASE_ID"
}

case "${1:-}" in
  snapshot)
    shift
    snapshot "$@"
    ;;
  verify)
    shift
    verify "$@"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage >&2
    exit 2
    ;;
esac
