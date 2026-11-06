#!/usr/bin/env bash
set -euo pipefail

BASE_ID_DEFAULT="com.flowfinder.native"

usage() {
  cat <<'EOF'
Usage:
  make_verify_copy.sh --app /path/to/FlowFinder.app [--base-id com.flowfinder.native] [--out-root /tmp]

Creates a /tmp copy with a real independent Bundle ID, ad-hoc signs it, and
verifies the product Info.plist, codesign Identifier, and executable.
It never launches the copy, deletes anything, or touches the source app.

Defaults:
  --base-id   com.flowfinder.native
  --out-root  /tmp

Refuses source paths under ~/Desktop or /Applications.
Prints:
  VERIFY_DIR=...
  APP_COPY=...
  VERIFY_ID=...
  SOURCE_ID=...
  ACTUAL_ID=...
  EXECUTABLE=...
EOF
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 2
}

plist_value() {
  local plist="$1" key="$2"
  plutil -extract "$key" raw "$plist" 2>/dev/null || true
}

APP=""
BASE_ID="$BASE_ID_DEFAULT"
OUT_ROOT="/tmp"

while [ $# -gt 0 ]; do
  case "$1" in
    --app)
      [ $# -ge 2 ] || die "--app requires a path"
      APP="$2"
      shift 2
      ;;
    --base-id)
      [ $# -ge 2 ] || die "--base-id requires a value"
      BASE_ID="$2"
      shift 2
      ;;
    --out-root)
      [ $# -ge 2 ] || die "--out-root requires a path"
      OUT_ROOT="$2"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      die "unknown argument: $1"
      ;;
  esac
done

[ -n "$APP" ] || { usage >&2; exit 2; }
[ -n "$BASE_ID" ] || die "base Bundle ID is empty"

case "$BASE_ID" in
  *".verify."*) die "base Bundle ID already contains .verify.: $BASE_ID" ;;
esac
case "$BASE_ID" in
  *[!A-Za-z0-9.-]*) die "base Bundle ID has unsupported characters: $BASE_ID" ;;
esac

# Resolve the source path without following the app bundle itself.
APP_PARENT=$(cd "$(dirname "$APP")" 2>/dev/null && pwd -P) || die "cannot resolve source directory: $APP"
APP="$APP_PARENT/$(basename "$APP")"
[ -d "$APP" ] || die "source app not found: $APP"

case "$APP" in
  "$HOME/Desktop/"*|/Applications/*)
    die "refusing user app source; copy a build product instead: $APP"
    ;;
esac

case "$OUT_ROOT" in
  /tmp|/tmp/*|/private/tmp|/private/tmp/*) ;;
  *) die "--out-root must be under /tmp: $OUT_ROOT" ;;
esac

INFO="$APP/Contents/Info.plist"
[ -f "$INFO" ] || die "source Info.plist not found: $INFO"

SRC_ID=$(plist_value "$INFO" CFBundleIdentifier)
[ -n "$SRC_ID" ] || die "source Info.plist has no CFBundleIdentifier: $INFO"

EXEC_NAME=$(plist_value "$INFO" CFBundleExecutable)
[ -n "$EXEC_NAME" ] || EXEC_NAME="FlowFinder"
[ -x "$APP/Contents/MacOS/$EXEC_NAME" ] || die "source executable not found: $APP/Contents/MacOS/$EXEC_NAME"

if [ "$SRC_ID" = "$BASE_ID" ]; then
  printf 'NOTE: source product uses the base Bundle ID (%s); this is expected for a normal build.\n' "$SRC_ID" >&2
else
  printf 'NOTE: source product uses %s (base is %s).\n' "$SRC_ID" "$BASE_ID" >&2
fi

mkdir -p "$OUT_ROOT"
VERIFY_DIR=$(mktemp -d "$OUT_ROOT/flowfinder-verify.XXXXXX") || die "cannot create copy directory under $OUT_ROOT"
APP_COPY="$VERIFY_DIR/$(basename "$APP")"
VERIFY_ID="${BASE_ID}.verify.$(date +%s).$$"

cleanup_failed_copy() {
  printf 'COPY_LEFT_FOR_INSPECTION=%s\n' "$VERIFY_DIR" >&2
}

trap 'cleanup_failed_copy' ERR

ditto "$APP" "$APP_COPY" || die "ditto failed: $APP"

if ! plutil -replace CFBundleIdentifier -string "$VERIFY_ID" "$APP_COPY/Contents/Info.plist" 2>/dev/null; then
  plutil -insert CFBundleIdentifier -string "$VERIFY_ID" "$APP_COPY/Contents/Info.plist" \
    || die "cannot set CFBundleIdentifier in copy"
fi

if ! codesign --force --deep --sign - "$APP_COPY" >"$VERIFY_DIR/codesign-sign.log" 2>&1; then
  cat "$VERIFY_DIR/codesign-sign.log" >&2
  die "codesign signing failed"
fi

if ! codesign --verify --deep --strict "$APP_COPY" >"$VERIFY_DIR/codesign-verify.log" 2>&1; then
  cat "$VERIFY_DIR/codesign-verify.log" >&2
  die "codesign verification failed"
fi

ACTUAL_ID=$(plist_value "$APP_COPY/Contents/Info.plist" CFBundleIdentifier)
[ -n "$ACTUAL_ID" ] || die "copy Info.plist has no CFBundleIdentifier"
[ "$ACTUAL_ID" = "$VERIFY_ID" ] || die "copy product ID is $ACTUAL_ID, expected $VERIFY_ID"
[ "$ACTUAL_ID" != "$BASE_ID" ] || die "copy product ID still equals base: $ACTUAL_ID"

SIGN_ID=$(codesign -dv --verbose=4 "$APP_COPY" 2>&1 | sed -n 's/^Identifier=//p' | head -1)
[ -n "$SIGN_ID" ] || die "cannot read codesign Identifier"
[ "$SIGN_ID" = "$VERIFY_ID" ] || die "codesign Identifier is $SIGN_ID, expected $VERIFY_ID"

[ -x "$APP_COPY/Contents/MacOS/$EXEC_NAME" ] || die "copy executable not found: $APP_COPY/Contents/MacOS/$EXEC_NAME"

trap - ERR

printf 'VERIFY_DIR=%s\n' "$VERIFY_DIR"
printf 'APP_COPY=%s\n' "$APP_COPY"
printf 'VERIFY_ID=%s\n' "$VERIFY_ID"
printf 'SOURCE_ID=%s\n' "$SRC_ID"
printf 'ACTUAL_ID=%s\n' "$ACTUAL_ID"
printf 'SIGN_ID=%s\n' "$SIGN_ID"
printf 'EXECUTABLE=%s\n' "$APP_COPY/Contents/MacOS/$EXEC_NAME"
printf 'LAUNCH_HINT=open -n "%s"\n' "$APP_COPY"
