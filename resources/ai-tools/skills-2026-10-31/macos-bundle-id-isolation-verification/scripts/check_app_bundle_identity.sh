#!/bin/bash
set -uo pipefail

usage() {
  cat <<'EOF'
Usage: check_app_bundle_identity.sh --app <App.app> --expect <bundle-id> [options]

Read-only checks for macOS bundle identity isolation.
Does not build, launch, sign, or kill processes.

Required:
  --app <path>            Path to the .app bundle
  --expect <bundle-id>    Expected isolated CFBundleIdentifier

Options:
  --base <bundle-id>      Original/desktop bundle ID; fail if the product equals it
  --info-plist <path>     Build Info.plist to inspect (mirror or source, not the product)
  --require-template      Fail unless --info-plist uses $(PRODUCT_BUNDLE_IDENTIFIER)
  --strict                Treat warnings as failures
  -h, --help              Show this help

Output:
  PRODUCT_IDENTITY        PASS / FAIL
  PLIST_ISOLATION         PASS / WARN / FAIL / NOT_CHECKED
  RUNNING_INSTANCE        PASS / WARN / NONE / FAIL
  VERDICT                 PASS / PARTIAL / FAIL
                          PASS = product + build plist + running instance all checked and passing
                          PARTIAL = checked layers pass, some layer unchecked or warning

Exit: 0 pass/partial, 1 fail, 2 usage/blocked
EOF
}

APP=""
EXPECT=""
BASE=""
INFO_PLIST=""
REQUIRE_TEMPLATE=0
STRICT=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --app)
      [[ $# -ge 2 ]] || { echo "missing value for --app" >&2; exit 2; }
      APP="$2"; shift 2 ;;
    --expect)
      [[ $# -ge 2 ]] || { echo "missing value for --expect" >&2; exit 2; }
      EXPECT="$2"; shift 2 ;;
    --base)
      [[ $# -ge 2 ]] || { echo "missing value for --base" >&2; exit 2; }
      BASE="$2"; shift 2 ;;
    --info-plist)
      [[ $# -ge 2 ]] || { echo "missing value for --info-plist" >&2; exit 2; }
      INFO_PLIST="$2"; shift 2 ;;
    --require-template)
      REQUIRE_TEMPLATE=1; shift ;;
    --strict)
      STRICT=1; shift ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 2 ;;
  esac
done

if [[ -z "$APP" || -z "$EXPECT" ]]; then
  echo "--app and --expect are required" >&2
  usage >&2
  exit 2
fi

if [[ -n "$BASE" && "$EXPECT" == "$BASE" ]]; then
  echo "EXPECT_EQUALS_BASE: --expect and --base are both '$BASE'" >&2
  exit 2
fi

if [[ ! -d "$APP" ]]; then
  echo "APP_NOT_FOUND: $APP" >&2
  exit 2
fi
APP="$(cd "$APP" && pwd -P)" || { echo "APP_PATH_UNRESOLVED: $APP" >&2; exit 2; }

PLIST="$APP/Contents/Info.plist"
if [[ ! -f "$PLIST" ]]; then
  echo "INFO_PLIST_NOT_FOUND: $PLIST" >&2
  exit 2
fi

REASONS=""
WARNINGS=""
STATUS=0
PRODUCT_STATE=PASS
PLIST_STATE=NOT_CHECKED
RUNNING_STATE=NONE

fail_product() {
  REASONS+="[PRODUCT] $1"$'\n'
  PRODUCT_STATE=FAIL
  STATUS=1
}

fail_plist() {
  REASONS+="[PLIST] $1"$'\n'
  PLIST_STATE=FAIL
  STATUS=1
}

warn_plist() {
  WARNINGS+="[PLIST] $1"$'\n'
  if [[ "$PLIST_STATE" == "PASS" || "$PLIST_STATE" == "NOT_CHECKED" ]]; then
    PLIST_STATE=WARN
  fi
}

fail_running() {
  REASONS+="[RUNNING] $1"$'\n'
  RUNNING_STATE=FAIL
  STATUS=1
}

warn_running() {
  WARNINGS+="[RUNNING] $1"$'\n'
  if [[ "$RUNNING_STATE" == "PASS" || "$RUNNING_STATE" == "NONE" ]]; then
    RUNNING_STATE=WARN
  fi
}

plist_value() {
  plutil -extract "$2" raw "$1" 2>/dev/null || true
}

PRODUCT_ID="$(plist_value "$PLIST" CFBundleIdentifier)"
SHORT_VERSION="$(plist_value "$PLIST" CFBundleShortVersionString)"
BUILD_VERSION="$(plist_value "$PLIST" CFBundleVersion)"
EXECUTABLE="$(plist_value "$PLIST" CFBundleExecutable)"
MTIME="$(stat -f '%Sm' -t '%Y-%m-%d %H:%M:%S' "$PLIST" 2>/dev/null || echo unknown)"

if [[ -z "$PRODUCT_ID" ]]; then
  fail_product "PRODUCT_ID_UNREADABLE: $PLIST"
elif [[ "$PRODUCT_ID" != "$EXPECT" ]]; then
  fail_product "PRODUCT_ID_MISMATCH: got '$PRODUCT_ID', expected '$EXPECT'"
fi

if [[ -n "$BASE" && -n "$PRODUCT_ID" && "$PRODUCT_ID" == "$BASE" ]]; then
  fail_product "PRODUCT_EQUALS_BASE: '$PRODUCT_ID' is the desktop/base identity"
fi

CODESIGN_OUT="$(codesign -dv --verbose=4 "$APP" 2>&1 || true)"
CS_ID="$(printf '%s\n' "$CODESIGN_OUT" | sed -n 's/^Identifier=//p' | head -1)"
CS_VERIFY=FAIL
if [[ -z "$CS_ID" ]]; then
  fail_product "CODESIGN_IDENTIFIER_UNREADABLE"
elif [[ -n "$PRODUCT_ID" && "$CS_ID" != "$PRODUCT_ID" ]]; then
  fail_product "CODESIGN_IDENTIFIER_MISMATCH: codesign='$CS_ID', product='$PRODUCT_ID'"
fi

if codesign --verify --deep --strict "$APP" >/dev/null 2>&1; then
  CS_VERIFY=OK
else
  fail_product "CODESIGN_VERIFY_FAILED"
fi

if [[ -z "$EXECUTABLE" ]]; then
  fail_product "CFBundleExecutable_UNREADABLE"
elif [[ ! -x "$APP/Contents/MacOS/$EXECUTABLE" ]]; then
  fail_product "EXECUTABLE_MISSING: $APP/Contents/MacOS/$EXECUTABLE"
fi

NESTED_LINES=""
while IFS= read -r nested_plist; do
  [[ -z "$nested_plist" ]] && continue
  [[ "$nested_plist" == "$PLIST" ]] && continue
  # Only bundle-style paths carry a nested identity; Contents/Resources/Info.plist is a resource.
  case "$nested_plist" in
    */Contents/Info.plist) ;;
    *.framework/Resources/Info.plist) ;;
    *.framework/Versions/*/Resources/Info.plist) ;;
    *) continue ;;
  esac
  nested_id="$(plist_value "$nested_plist" CFBundleIdentifier)"
  NESTED_LINES+="  $nested_plist"$'\t'"${nested_id:-(none)}"$'\n'
  if [[ -n "$BASE" && -n "$nested_id" && "$nested_id" == "$BASE" ]]; then
    fail_product "NESTED_BUNDLE_EQUALS_BASE: $nested_plist ($nested_id)"
  fi
  if [[ -n "$nested_id" && "$nested_id" == "$EXPECT" ]]; then
    fail_product "NESTED_BUNDLE_DUPLICATES_ISOLATED_ID: $nested_plist ($nested_id)"
  fi
done < <(find "$APP/Contents" -maxdepth 5 -name Info.plist -print 2>/dev/null | sort)

PLIST_KIND=NOT_CHECKED
PLIST_ID=""
if [[ -n "$INFO_PLIST" ]]; then
  if [[ ! -f "$INFO_PLIST" ]]; then
    PLIST_KIND=MISSING
    fail_plist "INFO_PLIST_NOT_FOUND: $INFO_PLIST"
  else
    PLIST_ID="$(plist_value "$INFO_PLIST" CFBundleIdentifier)"
    if [[ "$PLIST_ID" == *'$(PRODUCT_BUNDLE_IDENTIFIER)'* ]]; then
      PLIST_KIND=template
      PLIST_STATE=PASS
    elif [[ -n "$BASE" && "$PLIST_ID" == "$BASE" ]]; then
      PLIST_KIND=literal-base
    elif [[ -z "$PLIST_ID" ]]; then
      PLIST_KIND=unreadable
    else
      PLIST_KIND=literal-other
    fi

    if [[ "$PLIST_KIND" == "unreadable" ]]; then
      fail_plist "BUILD_PLIST_ID_UNREADABLE: $INFO_PLIST"
    elif [[ "$PLIST_KIND" == "literal-base" ]]; then
      if [[ "$REQUIRE_TEMPLATE" -eq 1 ]]; then
        fail_plist "PLIST_LITERAL_BASE: $INFO_PLIST hardcodes '$BASE'; pbxproj-only isolation will not change the product"
      else
        warn_plist "PLIST_LITERAL_BASE: $INFO_PLIST hardcodes '$BASE'; isolate the product separately"
      fi
    elif [[ "$PLIST_KIND" == "literal-other" ]]; then
      if [[ "$REQUIRE_TEMPLATE" -eq 1 ]]; then
        fail_plist "PLIST_NOT_TEMPLATE: $INFO_PLIST uses literal '$PLIST_ID'"
      else
        warn_plist "PLIST_LITERAL_OTHER: $INFO_PLIST uses '$PLIST_ID' instead of \$(PRODUCT_BUNDLE_IDENTIFIER)"
      fi
    fi
  fi
fi

RUNNING_LINES=""
if [[ -n "$EXECUTABLE" ]]; then
  APP_BIN="$APP/Contents/MacOS/$EXECUTABLE"
  while IFS=$'\t' read -r pid command; do
    [[ -z "$pid" ]] && continue
    case "$command" in
      "$APP_BIN"*) ;;
      *) continue ;;
    esac

    ls_bid=""
    if command -v lsappinfo >/dev/null 2>&1; then
      ls_bid="$(lsappinfo info -only bundleID -pid "$pid" 2>/dev/null | sed -n 's/.*bundleID="\([^"]*\)".*/\1/p' | head -1)"
    fi
    if [[ "$ls_bid" == "[ NULL ]" ]]; then
      ls_bid=""
    fi
    RUNNING_LINES+="  pid=$pid bundleID=${ls_bid:-unknown} command=$command"$'\n'

    if [[ -n "$ls_bid" && -n "$PRODUCT_ID" && "$ls_bid" != "$PRODUCT_ID" ]]; then
      fail_running "RUNNING_INSTANCE_ID_MISMATCH: pid=$pid bundleID='$ls_bid', product='$PRODUCT_ID'"
    elif [[ -z "$ls_bid" ]]; then
      warn_running "RUNNING_INSTANCE_BUNDLE_ID_UNKNOWN: pid=$pid (no bundleID line in lsappinfo output)"
    fi
  done < <(ps -axo pid=,command= | awk '{pid=$1; $1=""; sub(/^[ \t]+/, ""); print pid "\t" $0}')

  if [[ -n "$RUNNING_LINES" && "$RUNNING_STATE" == "NONE" ]]; then
    RUNNING_STATE=PASS
  fi
fi

if [[ "$STRICT" -eq 1 && -n "$WARNINGS" ]]; then
  REASONS+="[STRICT] warnings treated as failures"$'\n'
  STATUS=1
fi

if [[ "$STATUS" -ne 0 ]]; then
  VERDICT=FAIL
elif [[ "$PRODUCT_STATE" == "PASS" && "$PLIST_STATE" == "PASS" && "$RUNNING_STATE" == "PASS" ]]; then
  VERDICT=PASS
else
  VERDICT=PARTIAL
fi

echo "APP=$APP"
echo "PRODUCT_ID=${PRODUCT_ID:-<unreadable>}"
echo "EXPECTED_ID=$EXPECT"
echo "BASE_ID=${BASE:-<not-provided>}"
echo "PRODUCT_VERSION=${SHORT_VERSION:-?} (${BUILD_VERSION:-?})"
echo "INFO_PLIST_MTIME=$MTIME"
echo "EXECUTABLE=${EXECUTABLE:-<unreadable>}"
echo "CODESIGN_IDENTIFIER=${CS_ID:-<unreadable>}"
echo "CODESIGN_VERIFY=$CS_VERIFY"
echo "PRODUCT_IDENTITY=$PRODUCT_STATE"
echo "PLIST_PATH=${INFO_PLIST:-<not-provided>}"
echo "PLIST_ID=${PLIST_ID:-<unreadable>}"
echo "PLIST_KIND=$PLIST_KIND"
echo "PLIST_ISOLATION=$PLIST_STATE"
echo "NESTED_BUNDLES:"
if [[ -n "$NESTED_LINES" ]]; then
  printf '%s' "$NESTED_LINES"
else
  echo "  (none)"
fi
echo "RUNNING_INSTANCES:"
if [[ -n "$RUNNING_LINES" ]]; then
  printf '%s' "$RUNNING_LINES"
else
  echo "  (none)"
fi
echo "RUNNING_INSTANCE=$RUNNING_STATE"
if [[ -n "$WARNINGS" ]]; then
  echo "WARNINGS:"
  printf '%s' "$WARNINGS"
else
  echo "WARNINGS: (none)"
fi
if [[ -n "$REASONS" ]]; then
  echo "REASONS:"
  printf '%s' "$REASONS"
else
  echo "REASONS: (none)"
fi
echo "VERDICT=$VERDICT"
exit "$STATUS"
