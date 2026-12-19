#!/usr/bin/env bash
# ============================================================================
# FlowFinder — 静态规范扫描（Plan 10A · T1：10 项 → 16 项硬阻断铁笼）
#
# 为什么是脚本而不是 XCTest：UI/ 目录在**外置卷**上，逐文件 String(contentsOf:)
# 在测试宿主里会卡在 open() 上（llbuild / TCC 之外的另一类停顿，实测 0% CPU 挂死）。
# 因此把「读源码」这一动作放在 shell / python 里做，让 XCTest 只保留纯内存断言。
#
# 前 10 项（历史基线，全部 0 才通过）：
#   1) UI/ 里除 DesignTokens.swift 外，裸 NSFont.systemFont(ofSize: 为 0；
#   2) UI/ 里 systemSymbolName: 只允许出现在 FFIcon.swift / FFStandardLocationIcon.swift；
#   3) UI/ 里除 DesignTokens.swift 外，裸 NSColor(srgbRed: 与 NSColor(red: 为 0；
#   3b) UI/（含 UI/SwiftUI/）、Model/、Plugins/ 递归范围内，非注释行不出现 Emoji；
#   4) 全仓 Swift 代码行（非注释）不出现 Lucide；
#   6) 动态系统色裸 .cgColor = 0（真判据在 scripts/check-dynamic-colors.py）；
#   7) 裸 .cornerRadius 赋值 = 0（K01 连续曲率）；
#   8) SwiftUI 圆角形状缺 style: .continuous = 0（K01）；
#   9) 普通圆弧构造（NSBezierPath(roundedRect/CGPath(roundedRect/appendArc）= 0；
#  10) UI/SwiftUI 里只画一个图标、又没有 .help( 的按钮 = 0（N06 可发现性）。
#
# 新增 6 项（Plan 10A · T1，逐批清零，白名单只许缩短）：
#  11) ScrollView(.horizontal 全仓 0 容忍（本批 T6 已清零，直接硬阻断）；
#  12) 非白名单文件禁止新增 .dockBacking(（10B 清零后全仓阻断）；
#  13) 非白名单 SwiftUI 文件禁止同步调用 NSWorkspace.shared.icon(（10D 清零后全仓阻断）；
#  14) 非白名单文件禁止 hosting.rootView = 刷新视图（10B/10D 清零后全仓阻断）；
#  15) 新建 Swift 源码文件 ≤ 500 行（现有超限旧文件进白名单，禁止再长巨型文件）；
#  16) 测试文件禁止裸写未隔离的 TagCatalog.shared（未设 storeOverride）。
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UI="$ROOT/FlowFinder/FlowFinder/UI"
SRC="$ROOT/FlowFinder/FlowFinder"
TESTS="$ROOT/FlowFinder/Tests/FlowFinderTests"

RED="\033[0;31m"; GREEN="\033[0;32m"; YELLOW="\033[1;33m"; NC="\033[0m"
fail=0
checks=0

check_zero() {
  local label="$1"; local value="$2"; local detail="${3:-}"
  checks=$((checks + 1))
  if [ "$value" -eq 0 ]; then
    echo -e "  ${GREEN}PASS${NC}  $label = 0"
  else
    echo -e "  ${RED}FAIL${NC}  $label = $value"
    [ -n "$detail" ] && echo "$detail" | sed "s/^/        /"
    fail=1
  fi
}

echo "静态规范扫描（${SRC}）"
# W4B-0.15：Gate 1/2/3 改为**递归**扫描。
#
# 旧写法只匹配顶层的三十来个文件，`UI/SwiftUI/`、`UI/Window/`、
# `UI/Components/`、`UI/Controls/` 这几棵大子树全在盲区里 —— 门禁一直报 PASS，
# 而它们才是字体/图标/颜色字面量最密集的地方。
FF_ALL_SWIFT=()
while IFS= read -r f; do FF_ALL_SWIFT+=("$f"); done < <(find "$UI" -name "*.swift" -type f 2>/dev/null)

# 1) 裸字体
bare_font=0
if [ ${#FF_ALL_SWIFT[@]} -gt 0 ]; then
  bare_font=$(grep -o "NSFont\.systemFont(ofSize:" "${FF_ALL_SWIFT[@]}" 2>/dev/null \
    | grep -v "DesignTokens.swift" | wc -l | tr -d " ")
fi
check_zero "裸 NSFont.systemFont(ofSize:" "$bare_font" \
  "$([ ${#FF_ALL_SWIFT[@]} -gt 0 ] && grep -n "NSFont\.systemFont(ofSize:" "${FF_ALL_SWIFT[@]}" 2>/dev/null | grep -v DesignTokens.swift | head -10)"

# 2) 裸 systemSymbolName
symbol_files=0
if [ ${#FF_ALL_SWIFT[@]} -gt 0 ]; then
  symbol_files=$(grep -l "systemSymbolName:" "${FF_ALL_SWIFT[@]}" 2>/dev/null \
    | xargs -n1 basename 2>/dev/null \
    | grep -v -E "^(FFIcon|FFStandardLocationIcon|FFIconInk)\.swift$" | wc -l | tr -d " ")
fi
check_zero "非图标层的 systemSymbolName: 文件数" "$symbol_files" \
  "$([ ${#FF_ALL_SWIFT[@]} -gt 0 ] && grep -l "systemSymbolName:" "${FF_ALL_SWIFT[@]}" 2>/dev/null | xargs -n1 basename 2>/dev/null | grep -v -E "^(FFIcon|FFStandardLocationIcon|FFIconInk)\.swift$")"

# 3) 裸颜色字面量
bare_color=0
if [ ${#FF_ALL_SWIFT[@]} -gt 0 ]; then
  bare_color=$(grep -o -E "NSColor\((srgbRed|red):" "${FF_ALL_SWIFT[@]}" 2>/dev/null \
    | grep -v "DesignTokens.swift" | wc -l | tr -d " ")
fi
check_zero "裸 NSColor(srgbRed:/red: 字面量" "$bare_color" \
  "$([ ${#FF_ALL_SWIFT[@]} -gt 0 ] && grep -n -E "NSColor\((srgbRed|red):" "${FF_ALL_SWIFT[@]}" 2>/dev/null | grep -v DesignTokens.swift | head -10)"

# 3b) 生产代码 Emoji（R1/T8 + P0-5 2026-12-03 加固，Plan 10A 修假绿）
#
# 旧实现用 `grep -rn -P`：macOS 自带 BSD grep **没有 -P**（invalid option -- P），
# 整条命令失败、stderr 被 2>/dev/null 吞掉、wc -l 数出 0 —— 这一项从落地起就是
# 恒真假绿（实测：构造一行带 Emoji 的源码，旧判据仍报 0）。现在改用 python 逐行
# 扫（去掉 // 之后的注释部分再判），并把命中行打印出来。
emoji_hits=$(/usr/bin/python3 - "$SRC" <<'PY'
import os, re, sys
root = sys.argv[1]
pat = re.compile('[\U0001F300-\U0001FAFF\u2600-\u27BF\u2B00-\u2BFF\uFE0F]')
hits = []
for sub in ('UI', 'Model', 'Plugins'):
    base = os.path.join(root, sub)
    for dirpath, _, names in os.walk(base):
        for name in names:
            if not name.endswith('.swift'):
                continue
            path = os.path.join(dirpath, name)
            try:
                lines = open(path, encoding='utf-8', errors='replace').read().splitlines()
            except OSError:
                continue
            for number, line in enumerate(lines, 1):
                code = line.split('//')[0]
                if pat.search(code):
                    hits.append(f'{path}:{number}:{line.strip()[:80]}')
print(len(hits))
for h in hits[:10]:
    print(h)
PY
)
raw_emoji=$(printf "%s\n" "$emoji_hits" | head -1 | tr -d " ")
case "$raw_emoji" in ''|*[!0-9]*) raw_emoji=999 ;; esac
check_zero "生产代码 Emoji 行数（递归 UI/Model/Plugins）" "$raw_emoji" \
  "$(printf "%s\n" "$emoji_hits" | sed '$d' | head -10)"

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
raw_dyn=$(printf "%s\n" "$dyn_lines" | tail -1 | tr -d " ")
case "$raw_dyn" in ''|*[!0-9]*) raw_dyn=999 ;; esac
check_zero "动态系统色裸 .cgColor" "$raw_dyn" \
  "$(printf "%s\n" "$dyn_lines" | sed '$d' | head -10)"

# 7) 连续曲率防回退：裸 .cornerRadius 赋值
bare_corner=$(/usr/bin/python3 "$ROOT/scripts/check-corner-curve.py" "$SRC" --mode assign 2>/dev/null)
raw_corner=$(printf "%s\n" "$bare_corner" | tail -1 | tr -d " ")
case "$raw_corner" in ''|*[!0-9]*) raw_corner=999 ;; esac
check_zero "未走连续曲率的 .cornerRadius 赋值" "$raw_corner" \
  "$(printf "%s\n" "$bare_corner" | sed '$d' | head -10)"

# 8) 连续曲率防回退：SwiftUI 形状缺 style: .continuous
bare_shape=$(/usr/bin/python3 "$ROOT/scripts/check-corner-curve.py" "$SRC" --mode shape 2>/dev/null)
raw_shape=$(printf "%s\n" "$bare_shape" | tail -1 | tr -d " ")
case "$raw_shape" in ''|*[!0-9]*) raw_shape=999 ;; esac
check_zero "缺 style: .continuous 的 SwiftUI 圆角形状" "$raw_shape" \
  "$(printf "%s\n" "$bare_shape" | sed '$d' | head -10)"

# 10) 可发现性：SwiftUI 里「只画一个图标」的按钮必须带 .help(（N06）
#
# 底坞 / 顶栏 / 卡片上大量按钮的可见内容只有一个 SF Symbol。没有文字标签、
# 也没有 .help 时，鼠标悬停什么都不显示——可发现性与无障碍双缺口，且这类
# 遗漏在编译期完全静默。判据与注释剥离逻辑在 scripts/check-icon-button-help.py。
icon_help=$(/usr/bin/python3 "$ROOT/scripts/check-icon-button-help.py" "$SRC/UI/SwiftUI" 2>/dev/null)
raw_icon_help=$(printf "%s\n" "$icon_help" | tail -1 | tr -d " ")
case "$raw_icon_help" in ''|*[!0-9]*) raw_icon_help=999 ;; esac
check_zero "图标按钮缺 .help( 的数量" "$raw_icon_help" \
  "$(printf "%s\n" "$icon_help" | sed '$d' | head -10)"
# 9) 连续曲率防回退：普通圆弧构造残留
legacy_arc=$(grep -rn -E "NSBezierPath\(roundedRect|CGPath\(roundedRect|appendArc\(withCenter" "$SRC" --include="*.swift" 2>/dev/null | wc -l | tr -d " ")
check_zero "普通圆弧构造（NSBezierPath/CGPath/appendArc）" "$legacy_arc" \
  "$(grep -rn -E "NSBezierPath\(roundedRect|CGPath\(roundedRect|appendArc\(withCenter" "$SRC" --include="*.swift" 2>/dev/null | head -10)"

# ============================================================================
# Plan 10A · T1：新增 6 项硬阻断铁笼（第 11–16 项）
# ----------------------------------------------------------------------------
# 判据实现全部在 scripts/check-plan10a-gates.py（需要「剥注释后判定」与「按文件白名单」，
# bash + BSD grep 做不到；本仓刚被「BSD grep 无 -P 导致恒真假绿」坑过一次）。
# 每一项都可单独跑：`python3 scripts/check-plan10a-gates.py . --gate 11`。
# ============================================================================
gate_scan() {
  local number="$1"; local label="$2"
  local out; out=$(/usr/bin/python3 "$ROOT/scripts/check-plan10a-gates.py" "$ROOT" --gate "$number" 2>/dev/null)
  local count; count=$(printf "%s\n" "$out" | tail -1 | tr -d " ")
  case "$count" in ''|*[!0-9]*) count=999 ;; esac
  check_zero "$label" "$count" "$(printf "%s\n" "$out" | sed '$d' | head -10)"
}

gate_scan 11 "ScrollView(.horizontal（全仓 0 容忍）"
gate_scan 12 "非白名单 .dockBacking( 新增"
gate_scan 13 "非白名单 SwiftUI NSWorkspace.shared.icon( 同步调用"
gate_scan 14 "非白名单 hosting.rootView = 刷新"
gate_scan 15 "新建源码文件 > 500 行"
gate_scan 16 "测试裸写未隔离 TagCatalog.shared"
# Wave 4A · W4A-3.3：生产代码 NSAlert 清零（弹窗体系唯一化）。
gate_scan 17 "生产代码 NSAlert( 使用"
# Wave 4B · W4B-1.3：旧 Sheet 壳清零（FFModalSheet / FFChoiceSheet 必须双 0）。
gate_scan 18 "生产代码 FFModalSheet / FFChoiceSheet 残留"

echo
if [ "$fail" -eq 0 ]; then
  echo -e "${GREEN}✓ 静态规范扫描通过（${checks}/${checks} 项为 0）${NC}"
  exit 0
else
  echo -e "${RED}✗ 静态规范扫描未通过（${checks} 项中有非 0）${NC}"
  exit 1
fi
