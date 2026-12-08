#!/usr/bin/env bash
# ============================================================================
# FlowFinder — 旧兼容层「生产引用归零」扫描（G04 + G05）
#
# 为什么不是 XCTest：UI/ 在**外置卷**上，测试宿主里逐文件 String(contentsOf:) 会
# 卡在 open() 上（0% CPU 挂死，实测可复现）。读源码必须在 shell 里做。
#
# 判据（每项都必须为 0，盖住被替换掉的自绘兼容层仍被偷偷引用）：
#   1) G04 旧取色库：ColorPickerViewController / ColorButtonCell / ColorCell / allSystemColors
#   2) G05 自绘悬停浮层：FFHoverTooltip
#   3) G05 自绘超椭圆层：SquircleView( / SquircleMaskedView / squircleRadius / applySquircleCornerRadius
# 允许出现的例外：注释行。旧实现文件已在 G12 A 档清理中移入废纸篓。
# ============================================================================
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT/FlowFinder/FlowFinder"
fail=0

# G12 A 档清理后：被替换的旧实现文件已整体移入废纸篓，白名单例外随之删除。
# 现在任何命中都是真引用，不再过滤特定文件路径。
scan() {
  local label="$1" pattern="$2"; shift 2
  local hits
  hits=$(grep -rn -E "$pattern" "$SRC" --include="*.swift" 2>/dev/null \
           | grep -v -E ": *//" | wc -l | tr -d " ")
  if [ "$hits" -eq 0 ]; then
    echo "PASS  $label = 0"
  else
    echo "FAIL  $label = $hits"
    grep -rn -E "$pattern" "$SRC" --include="*.swift" 2>/dev/null \
      | grep -v -E ": *//" | head -8 | sed 's/^/        /'
    fail=1
  fi
}

scan "G04 旧取色库生产引用" "ColorPickerViewController|ColorButtonCell|allSystemColors|\bColorCell\b"
scan "G05 自绘悬停浮层引用" "FFHoverTooltip\.shared|FFHoverTooltip\.Metrics"
scan "G05 自绘超椭圆层引用" "SquircleView\(|SquircleMaskedView|squircleRadius|applySquircleCornerRadius|squircleFactor"
# G05 第三项：旧五层磨砂容器 FFGlassView 必须在生产代码里归零（只剩文件自身与注释）。
# 它的 .component + .strokeOnly 用法已全部换成 FFGlassCardView（原生 NSGlassEffectView 兄弟视图）。
scan "G05 旧磨砂玻璃容器引用" "FFGlassView\("
scan "G06 手搓伪终端引用" "FFPTYSession"

# G07：文本编辑卡必须彻底走 STTextView（行号 / 语法高亮 / 分屏预览），
# 不许回退成裸 NSTextView —— 那正是被替换掉的只读壳子。
editor="$SRC/UI/FFTextEditorCardView.swift"
if [ ! -f "$editor" ]; then
  echo "FAIL  G07 文本编辑卡文件缺失：$editor"
  fail=1
else
  leftovers=$(grep -n "NSTextView" "$editor" | grep -v -E ": *//" | wc -l | tr -d " ")
  stcount=$(grep -c "STTextView" "$editor" | tr -d " ")
  if [ "$leftovers" -eq 0 ] && [ "$stcount" -gt 0 ]; then
    echo "PASS  G07 旧 NSTextView 残留 = 0（STTextView 命中 $stcount 处）"
  else
    echo "FAIL  G07 旧 NSTextView 残留 = $leftovers / STTextView 命中 = $stcount"
    fail=1
  fi
fi

# G08：设置页快捷键录制必须走 KeyboardShortcuts.RecorderCocoa。
# 手搓录制器的特征是在 NSView 里自己 keyDown 捕 keyCode 再拼 display 字符串，
# 这类实现既查不到系统保留键、也不认主菜单占用。
handrolled=$(grep -rn "class ShortcutRecorderView" "$SRC" --include="*.swift" | wc -l | tr -d " ")
if [ "$handrolled" -eq 0 ]; then
  echo "PASS  G08 手搓快捷键录制器 = 0"
else
  echo "FAIL  G08 手搓快捷键录制器 = $handrolled"
  fail=1
fi
recorder_uses=$(grep -rn "KeyboardShortcuts.RecorderCocoa\|KeyboardShortcuts.Recorder(" "$SRC" --include="*.swift" | wc -l | tr -d " ")
if [ "$recorder_uses" -gt 0 ]; then
  echo "PASS  G08 原生录制器接线 = $recorder_uses 处"
else
  echo "FAIL  G08 原生录制器未接线"
  fail=1
fi

exit $fail