#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""动态系统色裸 .cgColor 扫描（Step 4 / P0 白底白字的根因闸门）。

为什么是独立脚本而不是 XCTest：UI/ 目录在外置卷上，测试宿主里逐文件读源码会卡在
open() 上（本项目已实测两次，0% CPU 挂死）。因此读源码这件事放在 shell/python 里做。

判据：动态系统色（labelColor / controlBackgroundColor / separatorColor …）后面直接接
.cgColor 的行必须为 0 —— 那种写法拿到的是赋值当刻解析出的死值，切主题后不会跟着变。
两种合法写法不算命中：
  1) ffLayerColor(color, in: appearance) / ffResolvedCGColor(color, in: appearance)
  2) 位于 effectiveAppearance.performAsCurrentDrawingAppearance { ... } 块内
"""
import os, re, sys

DYNAMIC = [
    "labelColor", "secondaryLabelColor", "tertiaryLabelColor", "quaternaryLabelColor",
    "controlBackgroundColor", "windowBackgroundColor", "textBackgroundColor",
    "separatorColor", "secondarySystemFill", "quaternarySystemFill",
    "underPageBackgroundColor",
]
PATTERN = re.compile(
    r"NSColor\.(" + "|".join(DYNAMIC) + r")[A-Za-z.()0-9]*\.cgColor"
)


def inside_perform(lines, idx):
    """判断 idx 行是否落在 performAsCurrentDrawingAppearance { ... } 块内。"""
    for start in range(idx, max(-1, idx - 60), -1):
        line = lines[start]
        if "performAsCurrentDrawingAppearance" in line and line.rstrip().endswith("{"):
            depth = 0
            for k in range(start, idx + 1):
                depth += lines[k].count("{") - lines[k].count("}")
            if depth >= 1:
                return True
    return False


def main() -> int:
    base = sys.argv[1]
    hits = []
    for name in sorted(os.listdir(base)):
        if not name.endswith(".swift"):
            continue
        path = os.path.join(base, name)
        lines = open(path, encoding="utf-8").read().split("\n")
        for i, line in enumerate(lines):
            if ".cgColor" not in line:
                continue
            stripped = line.strip()
            if stripped.startswith("//"):
                continue
            context = line + (lines[i - 1] if i >= 1 else "")
            if not PATTERN.search(context):
                continue
            if "ffLayerColor" in line or "ffResolvedCGColor" in line:
                continue
            if inside_perform(lines, i):
                continue
            hits.append("%s:%d: %s" % (name, i + 1, stripped))
    for hit in hits:
        print(hit)
    print(len(hits))
    return 0


if __name__ == "__main__":
    sys.exit(main())