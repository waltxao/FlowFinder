#!/usr/bin/env bash
# Read-only preflight for the FlowFinder two-navigation regression.
# It NEVER sends keys, writes AX attributes, or deletes files.
#
# Usage:
#   live_regression_preflight.sh [--dir PATH] [--expect-version V]
#                                [--assert-search-focus]
#
# Exit codes:
#   0  checks passed (or focus not asserted)
#   1  argument/version/signature failure
#   2  desktop copy not running
#   3  focus/evidence gate failed (frontmost, AX focus, or unreadable counts)
#   4  accessibility unavailable
set -euo pipefail

APP="${FF_DESKTOP_APP:-$HOME/Desktop/FlowFinder.app}"
EXEC="$APP/Contents/MacOS/FlowFinder"
ASSERT_FOCUS=0
EXPECT_VERSION=""
DIR=""

usage() {
  cat <<'EOF'
Usage: live_regression_preflight.sh [options]

  --dir PATH              count top-level entries of PATH
  --expect-version V      require desktop CFBundleVersion == V
                          (do not pass the value read from the same app)
  --assert-search-focus   fail (exit 3) unless FlowFinder is frontmost and
                          the AX-focused element is the search text field
  -h, --help              show this help
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --assert-search-focus) ASSERT_FOCUS=1 ;;
    --expect-version)
      [ $# -ge 2 ] || { echo "ERROR --expect-version needs a value" >&2; exit 1; }
      EXPECT_VERSION="$2"; shift ;;
    --dir)
      [ $# -ge 2 ] || { echo "ERROR --dir needs a path" >&2; exit 1; }
      DIR="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "ERROR unknown argument: $1" >&2; usage >&2; exit 1 ;;
  esac
  shift
done

[ -d "$APP" ] || { echo "APP_MISSING=$APP"; echo "ACTION open the desktop copy after make build"; exit 2; }
[ -x "$EXEC" ] || { echo "EXEC_MISSING=$EXEC"; exit 2; }

PIDS=$(pgrep -f "^$EXEC$" || true)
if [ -z "$PIDS" ]; then
  echo "APP_NOT_RUNNING=$APP"
  echo "ACTION open \"$APP\" then rerun"
  exit 2
fi
PID=$(printf '%s\n' "$PIDS" | awk 'NR==1{print $1}')
COUNT=$(printf '%s\n' "$PIDS" | wc -l | tr -d ' ')
[ "$COUNT" -eq 1 ] || echo "WARN multiple instances on same executable: $PIDS"

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || true)
[ -n "$VERSION" ] || { echo "VERSION_UNREADABLE=$APP"; exit 1; }

echo "APP=$APP"
echo "EXEC=$EXEC"
echo "PID=$PID"
echo "BUNDLE_VERSION=$VERSION"

if [ -n "$EXPECT_VERSION" ] && [ "$EXPECT_VERSION" != "$VERSION" ]; then
  echo "VERSION_MISMATCH expected=$EXPECT_VERSION actual=$VERSION"
  exit 1
fi

if codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  echo "CODESIGN=PASS"
else
  echo "CODESIGN=FAIL"
  exit 1
fi

count_entries() {
  local path="$1" out status
  if [ ! -d "$path" ]; then
    echo "0"
    return
  fi
  out=$(find "$path" -mindepth 1 -maxdepth 1 -print 2>/dev/null) && status=0 || status=$?
  if [ "$status" -ne 0 ]; then
    echo "unreadable"
    return
  fi
  printf '%s\n' "$out" | sed '/^$/d' | wc -l | tr -d ' '
}

count_trash() {
  local out status
  out=$(osascript \
    -e 'with timeout of 10 seconds' \
    -e 'tell application "Finder" to count items in trash' \
    -e 'end timeout' 2>/dev/null) && status=0 || status=$?
  if [ "$status" -eq 0 ] && printf '%s' "$out" | grep -Eq '^[0-9]+$'; then
    printf '%s\n' "$out" | tr -d '[:space:]'
    return
  fi
  count_entries "$HOME/.Trash"
}

if [ -n "$DIR" ]; then
  [ -d "$DIR" ] || { echo "DIR_MISSING=$DIR"; exit 1; }
  DIR_COUNT=$(count_entries "$DIR")
  echo "DIR=$DIR"
  echo "DIR_COUNT=$DIR_COUNT"
else
  echo "DIR_COUNT=skipped"
fi

TRASH_COUNT=$(count_trash)
echo "TRASH_COUNT=$TRASH_COUNT"

set +e
AX_OUT=$(xcrun swift - "$PID" <<'SW' 2>&1
import ApplicationServices
import AppKit
import Foundation

let pid = Int32(CommandLine.arguments[1])!
let app = AXUIElementCreateApplication(pid)

func attr(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    let err = AXUIElementCopyAttributeValue(e, key as CFString, &value)
    return err == .success ? value : nil
}

func stringAttr(_ e: AXUIElement, _ key: String) -> String {
    return (attr(e, key) as? String) ?? ""
}

func boolAttr(_ e: AXUIElement, _ key: String) -> Bool {
    return (attr(e, key) as? Bool) ?? false
}

let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
print("FRONTMOST_PID=\(front)")
let trusted = AXIsProcessTrusted()
print("AX_TRUSTED=\(trusted ? 1 : 0)")

guard trusted else {
    print("FOCUSED_IS_SEARCH=0")
    exit(0)
}

var windowsRef: CFTypeRef?
let winErr = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef)
guard winErr == .success, let windows = windowsRef as? [AXUIElement], !windows.isEmpty else {
    print("AX_WINDOWS=0")
    print("FOCUSED_IS_SEARCH=0")
    exit(0)
}
print("AX_WINDOWS=\(windows.count)")

var searchFields: [AXUIElement] = []
var focusedFromWalk: AXUIElement?
var textFieldCount = 0

func walk(_ e: AXUIElement, _ depth: Int) {
    if depth > 40 { return }
    if stringAttr(e, kAXRoleAttribute) == "AXTextField" {
        textFieldCount += 1
        let placeholder = stringAttr(e, kAXPlaceholderValueAttribute)
        let value = stringAttr(e, kAXValueAttribute)
        let focused = boolAttr(e, kAXFocusedAttribute)
        print("TEXTFIELD placeholder=\"\(placeholder)\" value=\"\(value)\" focused=\(focused ? 1 : 0)")
        let isSearch = placeholder.contains("搜索") || placeholder.lowercased().contains("search")
        if isSearch { searchFields.append(e) }
        if focused { focusedFromWalk = e }
    }
    if let kids = attr(e, kAXChildrenAttribute) as? [AXUIElement] {
        for kid in kids { walk(kid, depth + 1) }
    }
}

for window in windows {
    print("WINDOW title=\"\(stringAttr(window, kAXTitleAttribute))\"")
    walk(window, 0)
}
print("SEARCH_FIELD_COUNT=\(searchFields.count)")
print("TEXTFIELD_COUNT=\(textFieldCount)")

func isSearchElement(_ e: AXUIElement) -> Bool {
    if searchFields.contains(where: { CFEqual($0, e) }) { return true }
    var current = e
    for _ in 0..<4 {
        guard let parentRef = attr(current, kAXParentAttribute),
              CFGetTypeID(parentRef) == AXUIElementGetTypeID() else { break }
        let parent = unsafeBitCast(parentRef, to: AXUIElement.self)
        if searchFields.contains(where: { CFEqual($0, parent) }) { return true }
        current = parent
    }
    return false
}

let system = AXUIElementCreateSystemWide()
var focusedRef: CFTypeRef?
if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
   let focusedRef,
   CFGetTypeID(focusedRef) == AXUIElementGetTypeID() {
    let focused = unsafeBitCast(focusedRef, to: AXUIElement.self)
    let role = stringAttr(focused, kAXRoleAttribute)
    let placeholder = stringAttr(focused, kAXPlaceholderValueAttribute)
    let value = stringAttr(focused, kAXValueAttribute)
    print("FOCUSED role=\(role) placeholder=\"\(placeholder)\" value=\"\(value)\"")
    let isSearch = isSearchElement(focused) || focusedFromWalk != nil
    print("FOCUSED_IS_SEARCH=\(isSearch ? 1 : 0)")
} else {
    print("FOCUSED=none")
    print("FOCUSED_IS_SEARCH=\(focusedFromWalk != nil ? 1 : 0)")
}
SW
)
AX_STATUS=$?
set -e

printf '%s\n' "$AX_OUT"
if [ "$AX_STATUS" -ne 0 ]; then
  echo "AX_STATUS=$AX_STATUS"
  exit 4
fi

get_ax() {
  printf '%s\n' "$AX_OUT" | awk -F= -v k="$1" '$1==k {print $2; exit}'
}

TRUSTED=$(get_ax AX_TRUSTED)
FRONTMOST=$(get_ax FRONTMOST_PID)
FOCUSED_IS_SEARCH=$(get_ax FOCUSED_IS_SEARCH)
echo "FRONTMOST_PID=$FRONTMOST"
echo "AX_TRUSTED=$TRUSTED"
echo "FOCUSED_IS_SEARCH=$FOCUSED_IS_SEARCH"

if [ "$ASSERT_FOCUS" -eq 1 ]; then
  if [ "$DIR_COUNT" = "unreadable" ] || [ "$TRASH_COUNT" = "unreadable" ]; then
    echo "SEARCH_FOCUS=FAIL counts unreadable; cannot prove no files were deleted"
    echo "ACTION do not send Command-A / Delete; restore read access or count manually"
    exit 3
  fi
  if [ "$TRUSTED" != "1" ]; then
    echo "SEARCH_FOCUS=AX_UNAVAILABLE"
    exit 4
  fi
  if [ "$FRONTMOST" != "$PID" ]; then
    echo "SEARCH_FOCUS=FAIL frontmost PID $FRONTMOST != desktop PID $PID"
    echo "ACTION do not send Command-A / Delete; click the search field and rerun"
    exit 3
  fi
  if [ "$FOCUSED_IS_SEARCH" != "1" ]; then
    echo "SEARCH_FOCUS=FAIL AX focus is not the search text field"
    echo "ACTION do not send Command-A / Delete; click the search field and rerun"
    exit 3
  fi
  echo "SEARCH_FOCUS=PASS"
else
  echo "SEARCH_FOCUS=not-asserted"
fi
