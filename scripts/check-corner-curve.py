#!/usr/bin/env python3
"""K01 连续曲率防回退扫描。

两个判据（都必须为 0）：
  assign —— 直接写 `.cornerRadius =` 却没走 `ff_applyContinuousCorner` 的赋值行；
  shape  —— SwiftUI `RoundedRectangle(` / `UnevenRoundedRectangle(` 没带 `style: .continuous`。

用法：check-corner-curve.py <SRC> --mode assign|shape
输出：命中行（stdout 前若干行）+ 最后一行命中总数。
"""
import os, re, sys

ROOT = sys.argv[1]
MODE = sys.argv[3] if len(sys.argv) > 3 else 'assign'

# 唯一合法写入口（CALayer.ff_applyContinuousCorner 本体）
ALLOW_FILES = {'FFContinuousCorner.swift'}
# NSGlassEffectView 只有 cornerRadius 属性、没有 cornerCurve（SDK 头 NSGlassEffectView.h:31），
# 它的赋值按设计保留，不算回退。
GLASS_RECEIVERS = {'glassView', 'glass'}

ASSIGN = re.compile(r'^(?P<indent>\s*)(?P<recv>[A-Za-z_][A-Za-z0-9_]*(?:(?:\?\.|\.)[A-Za-z_][A-Za-z0-9_]*)*\??)\.cornerRadius\s*=(?!=)\s*(?P<expr>.+?)\s*$')
SHAPE = re.compile(r'(?P<kind>UnevenRoundedRectangle|RoundedRectangle)\s*\(')


def swift_files():
    for dirpath, _dirnames, filenames in os.walk(ROOT):
        for name in sorted(filenames):
            if name.endswith('.swift'):
                yield os.path.join(dirpath, name)


def read(path):
    try:
        with open(path, encoding='utf-8') as fh:
            return fh.read()
    except OSError:
        return None


def scan_assign():
    hits = []
    for path in swift_files():
        if os.path.basename(path) in ALLOW_FILES:
            continue
        text = read(path)
        if text is None:
            continue
        for number, raw in enumerate(text.splitlines(), 1):
            if raw.lstrip().startswith('//'):
                continue
            match = ASSIGN.match(raw)
            if not match:
                continue
            receiver = match.group('recv')
            if receiver == 'self':
                continue
            if receiver.split('.')[-1].rstrip('?') in GLASS_RECEIVERS:
                continue
            hits.append(f"{os.path.relpath(path, ROOT)}:{number}: {raw.strip()}")
    return hits


def scan_shape():
    hits = []
    for path in swift_files():
        text = read(path)
        if text is None:
            continue
        for match in SHAPE.finditer(text):
            start = match.end()
            depth = 1
            index = start
            while index < len(text) and depth:
                if text[index] == '(':
                    depth += 1
                elif text[index] == ')':
                    depth -= 1
                index += 1
            call = text[start:index]
            if 'style: .continuous' in call:
                continue
            line = text.count('\n', 0, match.start()) + 1
            # 注释里提到的形状名（文档说明用）不算回退
            line_start = text.rfind('\n', 0, match.start()) + 1
            if text[line_start:match.start()].lstrip().startswith('//'):
                continue
            hits.append(f"{os.path.relpath(path, ROOT)}:{line}: {match.group('kind')}(...)")
    return hits


hits = scan_assign() if MODE == 'assign' else scan_shape()
for hit in hits[:20]:
    print(hit)
print(len(hits))