#!/usr/bin/env bash
# ============================================================================
# FlowFinder — 静态规范扫描（v0.8.1 Task 6.2 门禁第 4 项）
#
# 为什么是脚本而不是 XCTest：UI/ 目录在**外置卷**上，逐文件 String(contentsOf:)
# 在测试宿主里会卡在 open() 上（llbuild / TCC 之外的另一类停顿，实测 0% CPU 挂死）。
# 因此把「读源码」这一动作放在 shell 里做，让 XCTest 只保留纯内存断言。
#
# 判据（全部为 0 才算通过）：
#   1) UI/ 里除 DesignTokens.swift 外，裸 NSFont.systemFont(ofSize: 为 0；
#   2) UI/ 里 systemSymbolName: 只允许出现在 FFIcon.swift / FFStandardLocationIcon.swift；
#   3) UI/ 里除 DesignTokens.swift 外，裸 NSColor(srgbRed: 与 NSColor(red: 为 0；
#   4) 全仓 Swift 代码行（非注释）不出现 Lucide。
#  3b) UI/（含 UI/SwiftUI/）、Model/、Plugins/ 递归范围内，非注释行不出现 Emoji / 杂项符号。
#   7) 直接写 .cornerRadius = 却没走 ff_applyContinuousCorner 的赋值行 = 0（K01）；
#   8) SwiftUI RoundedRectangle / UnevenRoundedRectangle 缺 style: .continuous = 0（K01）；
#   9) 普通圆弧构造（NSBezierPath(roundedRect: / CGPath(roundedRect: / appendArc）= 0（K01）；
#  10) UI/SwiftUI 里只画一个图标、又没有 .help( 的按钮 = 0（N06 可发现性）。
#
# 7)–9) 是 K01「全仓统一 Apple 羊角螺线」的防回退门禁：cornerRadius 是有默认值的属性，
# 漏写 cornerCurve 不报错、只静默画成生硬圆弧（本轮根因：95 处赋值里 68% 没配 curve）。
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UI="$ROOT/FlowFinder/FlowFinder/UI"
SRC="$ROOT/FlowFinder/FlowFinder"

RED="\033[0;31m"; GREEN="\033[0;32m"; YELLOW="\033[1;33m"; NC="\033[0m"
fail=0

check_zero() {
  local label="$1"; local value="$2"; local detail="${3:-}"
  if [ "$value" -eq 0 ]; then
    echo -e "  ${GREEN}PASS${NC}  $label = 0"
  else
    echo -e "  ${RED}FAIL${NC}  $label = $value"
    [ -n "$detail" ] && echo "$detail" | sed "s/^/        /"
    fail=1
  fi
}

echo "静态规范扫描（${SRC}）"

# 1) 裸字体
bare_font=$(grep -o "NSFont\.systemFont(ofSize:" "$UI"/*.swift 2>/dev/null \
  | grep -v "DesignTokens.swift" | wc -l | tr -d " ")
check_zero "裸 NSFont.systemFont(ofSize:" "$bare_font" \
  "$(grep -n "NSFont\.systemFont(ofSize:" "$UI"/*.swift 2>/dev/null | grep -v DesignTokens.swift | head -10)"

# 2) 裸 systemSymbolName
symbol_files=$(grep -l "systemSymbolName:" "$UI"/*.swift 2>/dev/null \
  | xargs -n1 basename 2>/dev/null \
  | grep -v -E "^(FFIcon|FFStandardLocationIcon|FFIconInk)\.swift$" | wc -l | tr -d " ")
check_zero "非图标层的 systemSymbolName: 文件数" "$symbol_files" \
  "$(grep -l "systemSymbolName:" "$UI"/*.swift 2>/dev/null | xargs -n1 basename 2>/dev/null | grep -v -E "^(FFIcon|FFStandardLocationIcon|FFIconInk)\.swift$")"

# 3) 裸颜色字面量
bare_color=$(grep -o -E "NSColor\((srgbRed|red):" "$UI"/*.swift 2>/dev/null \
  | grep -v "DesignTokens.swift" | wc -l | tr -d " ")
check_zero "裸 NSColor(srgbRed:/red: 字面量" "$bare_color" \
  "$(grep -n -E "NSColor\((srgbRed|red):" "$UI"/*.swift 2>/dev/null | grep -v DesignTokens.swift | head -10)"

# 3b) 生产代码 Emoji（R1/T8 + P0-5 2026-12-03 加固）：
#     UI/（含 UI/SwiftUI/）、Model/、Plugins/ 的非注释行不得出现 Emoji / 杂项符号。
#     旧实现用 "$SRC"/UI/*.swift 单层 glob，UI/SwiftUI/ 与 Plugins/ 整棵子树从未被扫过 ——
#     设置卡标题里的齿轮 Emoji 就是这样漏进来的。改为 -r 递归，并排除注释行。
EMOJI_RE='[\x{1F300}-\x{1FAFF}\x{2600}-\x{27BF}\x{2B00}-\x{2BFF}\x{FE0F}]'
emoji_hits=$(grep -rn -P "$EMOJI_RE" "$SRC"/UI "$SRC"/Model "$SRC"/Plugins --include="*.swift" 2>/dev/null \
  | grep -v -E ":\s*//" | wc -l | tr -d " ")
check_zero "生产代码 Emoji 行数（递归 UI/Model/Plugins）" "$emoji_hits" \
  "$(grep -rn -P "$EMOJI_RE" "$SRC"/UI "$SRC"/Model "$SRC"/Plugins --include="*.swift" 2>/dev/null | grep -v -E ":\s*//" | head -10)"

# 4) Lucide 运行时依赖（注释里说明历史口径是允许的）
lucide=$(grep -rn "Lucide" "$SRC" --include="*.swift" 2>/dev/null \
  | grep -v -E ": *//|: *///|: *\*" | wc -l | tr -d " ")
check_zero "代码行里的 Lucide 引用" "$lucide" \
  "$(grep -rn "Lucide" "$SRC" --include="*.swift" 2>/dev/null | grep -v -E ": *//|: *///|: *\*" | head -10)"

# 6) 动态系统色裸 .cgColor（Step 4 / P0 白底白字根因）
#
# `NSColor.controlBackgroundColor.cgColor` 拿到的是赋值当刻解析出的死值：浅色启动取到
# #F5F5F5/#FFFFFF，切深色后 layer 仍是亮值，而同一视图里的 .labelColor 会动态变白 ——
# 本项目已因此发生 4 次用户可见的白底白字。判据：动态系统色后面直接跟 .cgColor 的行必须为 0。
# 允许两种写法：ffLayerColor(color, in: appearance) 与 effectiveAppearance.performAsCurrentDrawingAppearance。
# 纯文本扫描做不到「这一行是否已经在 performAsCurrentDrawingAppearance 块内」，
# 所以真正的判据在 scripts/check-dynamic-colors.py（按块深度判定），本项只调用它。
dyn_lines=$(/usr/bin/python3 "$ROOT/scripts/check-dynamic-colors.py" "$UI" 2>/dev/null)
raw_dyn=$(printf '%s\n' "$dyn_lines" | tail -1 | tr -d " ")
case "$raw_dyn" in ''|*[!0-9]*) raw_dyn=999 ;; esac
check_zero "动态系统色裸 .cgColor" "$raw_dyn" \
  "$(printf '%s\n' "$dyn_lines" | sed '$d' | head -10)"

# 7) 连续曲率防回退：裸 .cornerRadius 赋值
bare_corner=$(/usr/bin/python3 "$ROOT/scripts/check-corner-curve.py" "$SRC" --mode assign 2>/dev/null)
raw_corner=$(printf '%s\n' "$bare_corner" | tail -1 | tr -d " ")
case "$raw_corner" in ''|*[!0-9]*) raw_corner=999 ;; esac
check_zero "未走连续曲率的 .cornerRadius 赋值" "$raw_corner" \
  "$(printf '%s\n' "$bare_corner" | sed '$d' | head -10)"

# 8) 连续曲率防回退：SwiftUI 形状缺 style: .continuous
bare_shape=$(/usr/bin/python3 "$ROOT/scripts/check-corner-curve.py" "$SRC" --mode shape 2>/dev/null)
raw_shape=$(printf '%s\n' "$bare_shape" | tail -1 | tr -d " ")
case "$raw_shape" in ''|*[!0-9]*) raw_shape=999 ;; esac
check_zero "缺 style: .continuous 的 SwiftUI 圆角形状" "$raw_shape" \
  "$(printf '%s\n' "$bare_shape" | sed '$d' | head -10)"

# 10) 可发现性：SwiftUI 里「只画一个图标」的按钮必须带 .help(（N06）
#
# 底坞 / 顶栏 / 卡片上大量按钮的可见内容只有一个 SF Symbol。没有文字标签、
# 也没有 .help 时，鼠标悬停什么都不显示——可发现性与无障碍双缺口，且这类
# 遗漏在编译期完全静默。判据与注释剥离逻辑在 scripts/check-icon-button-help.py。
icon_help=$(/usr/bin/python3 "$ROOT/scripts/check-icon-button-help.py" "$SRC/UI/SwiftUI" 2>/dev/null)
raw_icon_help=$(printf '%s\n' "$icon_help" | tail -1 | tr -d " ")
case "$raw_icon_help" in ''|*[!0-9]*) raw_icon_help=999 ;; esac
check_zero "图标按钮缺 .help( 的数量" "$raw_icon_help" \
  "$(printf '%s\n' "$icon_help" | sed '$d' | head -10)"
# 9) 连续曲率防回退：普通圆弧构造残留
legacy_arc=$(grep -rn -E "NSBezierPath\(roundedRect|CGPath\(roundedRect|appendArc\(withCenter" "$SRC" --include="*.swift" 2>/dev/null | wc -l | tr -d " ")
check_zero "普通圆弧构造（NSBezierPath/CGPath/appendArc）" "$legacy_arc" \
  "$(grep -rn -E "NSBezierPath\(roundedRect|CGPath\(roundedRect|appendArc\(withCenter" "$SRC" --include="*.swift" 2>/dev/null | head -10)"

echo
if [ "$fail" -eq 0 ]; then
  echo -e "${GREEN}✓ 静态规范扫描通过（10/10 项为 0）${NC}"
  exit 0
else
  echo -e "${RED}✗ 静态规范扫描未通过${NC}"
  exit 1
fi
