#!/usr/bin/env python3
"""N06 门禁第 10 项：SwiftUI 里「只画一个图标」的按钮必须带 .help(。

为什么需要它：底坞 / 顶栏 / 卡片上大量按钮的可见内容只有一个 SF Symbol，
既没有文字标签也没有 .help 时，鼠标悬停什么都不显示 —— 可发现性与无障碍双缺口。

判据（保守，宁可漏报不误报）：
  1. 只扫描给定目录下的 .swift；
  2. 只认 Button 的**标签闭包**（`Button { } label: { }` 取 label 组，
     `Button { }` 取唯一那个闭包）；
  3. 标签闭包里必须有 Image(systemName: 且没有 Text( —— 有文字的按钮自带标签；
  4. 标签闭包之后 400 字符内必须出现 .help( 或 .accessibilityLabel(；
  5. 先剥离 // 与 /* */ 注释，避免注释里的示例误报（static-scan 第 ⑨ 项踩过这个坑）。

输出：明细行 + 最后一行违规数量。
"""

import os
import re
import sys


def strip_comments(text):
    out = []
    i = 0
    n = len(text)
    in_block = False
    in_string = False
    while i < n:
        if in_block:
            if text.startswith("*/", i):
                in_block = False
                out.append("  ")
                i += 2
            else:
                out.append("\n" if text[i] == "\n" else " ")
                i += 1
            continue
        ch = text[i]
        if in_string:
            out.append(ch)
            if ch == "\\":
                out.append(text[i + 1] if i + 1 < n else "")
                i += 2
                continue
            if ch == '"':
                in_string = False
            i += 1
            continue
        if text.startswith("//", i):
            while i < n and text[i] != "\n":
                out.append(" ")
                i += 1
            continue
        if text.startswith("/*", i):
            in_block = True
            out.append("  ")
            i += 2
            continue
        if ch == '"':
            in_string = True
        out.append(ch)
        i += 1
    return "".join(out)


def match_brace(text, open_index):
    depth = 0
    i = open_index
    n = len(text)
    while i < n:
        if text[i] == "{":
            depth += 1
        elif text[i] == "}":
            depth -= 1
            if depth == 0:
                return i
        i += 1
    return -1


BUTTON_RE = re.compile(r"\bButton\s*(?:\([^()]*\))?\s*\{")


def modifier_chain(text, button_start, label_close):
    """从标签闭包结束处往后取「同一条修饰符链」。

    关键：不能简单地取固定长度窗口 —— 那样会跨到下一个按钮的 .help( 上，
    把真正缺 tooltip 的按钮判成通过（首版就踩了这个坑，三条用例全绿）。
    规则：逐行前进，遇到空行继续；遇到以 . 开头的行视为链的延续；
    遇到缩进 <= 按钮起始缩进且不以 . 开头的行即停止。
    """
    line_start = text.rfind("\n", 0, button_start) + 1
    indent = len(text[line_start:button_start]) - len(text[line_start:button_start].lstrip())
    pos = label_close + 1
    chunks = []
    n = len(text)
    while pos < n:
        nl = text.find("\n", pos)
        if nl < 0:
            chunks.append(text[pos:])
            break
        line = text[pos:nl]
        stripped = line.strip()
        if stripped == "":
            chunks.append(line)
            pos = nl + 1
            continue
        line_indent = len(line) - len(line.lstrip())
        # 链可以跨过带闭包的修饰符（如 .contextMenu）：块内的 } 行缩进等于按钮缩进，
        # 但它仍属于这条链，不能据此判定链结束。
        if line_indent < indent:
            break
        if line_indent == indent and not stripped.startswith(".") and not stripped.startswith("}"):
            break
        chunks.append(line)
        pos = nl + 1
    return "\n".join(chunks)

def scan_file(path):
    try:
        raw = open(path, encoding="utf-8").read()
    except Exception:
        return []
    code = strip_comments(raw)
    raw_lines = raw.splitlines()
    problems = []
    for m in BUTTON_RE.finditer(code):
        open_brace = code.find("{", m.start())
        if open_brace < 0:
            continue
        close_brace = match_brace(code, open_brace)
        if close_brace < 0:
            continue
        label_open = open_brace
        label_close = close_brace
        # `Button { } label: { }`：把标签闭包换到 label: 后面那个。
        between = code[close_brace + 1:close_brace + 41]
        lm = re.match(r"\s*label\s*:", between)
        if lm:
            next_brace = code.find("{", close_brace + 1 + lm.end())
            if next_brace >= 0:
                next_close = match_brace(code, next_brace)
                if next_close > 0:
                    label_open, label_close = next_brace, next_close
        body = code[label_open + 1:label_close]
        if "Image(systemName:" not in body:
            continue
        if re.search(r"\bText\s*\(", body):
            continue
        tail = modifier_chain(code, m.start(), label_close)
        if ".help(" in tail or ".accessibilityLabel(" in tail:
            continue
        line = code.count("\n", 0, m.start()) + 1
        snippet = raw_lines[line - 1].strip() if line - 1 < len(raw_lines) else ""
        problems.append("%s:%d: 图标按钮缺 .help(  ->  %s" % (path, line, snippet))
    return problems


def main():
    root = sys.argv[1] if len(sys.argv) > 1 else "."
    problems = []
    for dirpath, _dirnames, filenames in os.walk(root):
        for name in sorted(filenames):
            if name.endswith(".swift"):
                problems.extend(scan_file(os.path.join(dirpath, name)))
    for p in problems:
        print(p)
    print(len(problems))
    return 0


if __name__ == "__main__":
    sys.exit(main())