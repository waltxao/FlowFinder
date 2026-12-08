
# -*- coding: utf-8 -*-
"""
Q02（Plan 08 · M5）· 离线视觉对比报告生成器。

零依赖：只用 Python 3 标准库（json / base64 / pathlib / html）。
产物：单文件 visual-diff.html —— 顶部是 qa-report.json 的 7 项断言结果，
下方逐张卡片并排展示「浅色 / 深色」，并附一张 mix-blend-mode: difference 叠层
（两态差异越大越亮），用于肉眼确认主题切换真的生效、而不是同一张图复制两次。

用法：
    python3 scripts/qa-visual-diff.py --input <evidence-dir> [--output <html>]
<evidence-dir> 里应有 qa-report.json 与 shots/*.png（FFQATourRunner 的产物）。
"""
import base64
import json
import subprocess
import sys
import tempfile
from pathlib import Path


def parse_args(argv):
    input_dir = None
    output = None
    index = 0
    while index < len(argv):
        token = argv[index]
        if token == "--input" and index + 1 < len(argv):
            input_dir = argv[index + 1]
            index += 2
        elif token == "--output" and index + 1 < len(argv):
            output = argv[index + 1]
            index += 2
        else:
            index += 1
    return input_dir, output


# 单张真机截图是 2800x1800 的 2x Retina PNG（约 1.5–2 MB）。直接内嵌 20 张会产出
# 120 MB+ 的 HTML —— 打不开也发不出去。这里用系统自带的 sips 生成 900px 宽的缩略图再内嵌，
# 单张降到 100–200 KB，整份报告 3–5 MB，肉眼仍能判读布局与配色差异。
THUMB_MAX_EDGE = "900"
_thumb_cache = {}


def thumb_path(path):
    """用 /usr/bin/sips 生成（或复用）缩略图；失败时回退原图。"""
    key = str(path)
    if key in _thumb_cache:
        return _thumb_cache[key]
    target_dir = Path(tempfile.gettempdir()) / "ff-qa-thumbs"
    target_dir.mkdir(parents=True, exist_ok=True)
    # 用 JPEG 70% 而不是 PNG：UI 截图的 PNG 缩到 900px 仍有 ~900 KB/张，
    # 20 张内嵌出来 18 MB，浏览器打开会卡；JPEG 70% 同尺寸降到 ~120 KB，判读无差别。
    target = target_dir / (path.stem + "-thumb.jpg")
    if not target.exists() or target.stat().st_mtime < path.stat().st_mtime:
        result = subprocess.run(
            ["/usr/bin/sips", "-Z", THUMB_MAX_EDGE, "-s", "format", "jpeg",
             "-s", "formatOptions", "70", str(path), "--out", str(target)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        if result.returncode != 0 or not target.exists():
            _thumb_cache[key] = path
            return path
    _thumb_cache[key] = target
    return target


def data_uri(path):
    embedded = thumb_path(path)
    suffix = embedded.suffix.lower().lstrip(".")
    mime = "image/png" if suffix == "png" else ("image/jpeg" if suffix in ("jpg", "jpeg") else "application/octet-stream")
    payload = base64.b64encode(embedded.read_bytes()).decode("ascii")
    return "data:%s;base64,%s" % (mime, payload)


def esc(text):
    return (str(text).replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))


def main():
    input_dir, output = parse_args(sys.argv[1:])
    if not input_dir:
        print("[visual-diff] 缺少 --input <evidence-dir>")
        return 2
    root = Path(input_dir)
    report_path = root / "qa-report.json"
    if not report_path.exists():
        print("[visual-diff] 找不到 %s（先跑 make qa-tour）" % report_path)
        return 2
    report = json.loads(report_path.read_text(encoding="utf-8"))
    assertions = report.get("assertions", [])
    screenshots = report.get("screenshots", [])

    # 按卡片名聚合深浅两态。
    cards = {}
    for shot in screenshots:
        name = shot.get("card", "unknown")
        appearance = shot.get("appearance", "light")
        file_path = Path(shot.get("file", ""))
        if not file_path.is_absolute():
            file_path = root / file_path.name
        cards.setdefault(name, {})[appearance] = file_path

    rows = []
    for name in sorted(cards):
        pair = cards[name]
        light = pair.get("light")
        dark = pair.get("dark")
        if not light or not dark or not light.exists() or not dark.exists():
            missing = []
            if not light or not light.exists():
                missing.append("浅色")
            if not dark or not dark.exists():
                missing.append("深色")
            rows.append(
                '<section class="card"><h2>%s</h2>'
                '<p class="warn">缺少%s截图，无法并排比对。</p></section>'
                % (esc(name), "、".join(missing))
            )
            continue
        rows.append(
            """<section class="card">
  <h2>%s</h2>
  <div class="pair">
    <figure><img src="%s" alt="%s 浅色"><figcaption>浅色</figcaption></figure>
    <figure><img src="%s" alt="%s 深色"><figcaption>深色</figcaption></figure>
  </div>
  <div class="diff">
    <div class="diff-stack">
      <img src="%s" alt="">
      <img class="overlay" src="%s" alt="">
    </div>
    <p class="hint">difference 叠层：越亮处表示深浅两态差异越大（全黑代表两态完全一致，多半是没真正切主题）。</p>
  </div>
</section>""" % (
                esc(name),
                data_uri(light), esc(name),
                data_uri(dark), esc(name),
                data_uri(light), data_uri(dark),
            )
        )

    assertion_rows = []
    for item in assertions:
        state = "pass" if item.get("passed") else "fail"
        assertion_rows.append(
            '<tr class="%s"><td>%s</td><td>%s</td><td>%s</td><td>%s</td></tr>'
            % (state,
               esc(item.get("id", "")),
               esc(item.get("title", "")),
               "通过" if item.get("passed") else "未通过",
               esc(item.get("detail", "")))
        )
    passed = sum(1 for item in assertions if item.get("passed"))
    overall = "PASS" if report.get("allPassed") else "FAIL"

    html = """<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<title>FlowFinder Plan 08 · QA 视觉对比</title>
<style>
  :root { color-scheme: light dark; }
  body { margin: 0; padding: 24px 28px 48px; font: 14px/1.6 -apple-system, "PingFang SC", sans-serif;
         background: #f5f6f8; color: #10151f; }
  h1 { font-size: 20px; margin: 0 0 4px; }
  .meta { color: #5b6675; font-size: 12px; margin-bottom: 18px; }
  .badge { display: inline-block; padding: 2px 10px; border-radius: 999px; font-weight: 600; font-size: 12px; }
  .badge.pass { background: #d7f5e0; color: #0d6b31; }
  .badge.fail { background: #ffe0e0; color: #9b1c1c; }
  table { border-collapse: collapse; width: 100%%; background: #fff; border-radius: 10px; overflow: hidden;
          box-shadow: 0 1px 3px rgba(15,23,42,.08); font-size: 12.5px; }
  th, td { text-align: left; padding: 7px 10px; border-bottom: 1px solid #eceff3; vertical-align: top; }
  th { background: #f7f8fa; font-weight: 600; }
  tr.fail td { background: #fff5f5; }
  .card { background: #fff; border-radius: 12px; padding: 14px 16px 16px; margin-top: 18px;
          box-shadow: 0 1px 3px rgba(15,23,42,.08); }
  .card h2 { font-size: 14px; margin: 0 0 10px; }
  .pair { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; }
  figure { margin: 0; }
  figure img { width: 100%%; border-radius: 8px; border: 1px solid #e3e7ee; display: block; }
  figcaption { font-size: 11.5px; color: #5b6675; margin-top: 4px; }
  .diff { margin-top: 12px; }
  .diff-stack { position: relative; border-radius: 8px; overflow: hidden; border: 1px solid #e3e7ee; }
  .diff-stack img { width: 100%%; display: block; }
  .diff-stack .overlay { position: absolute; inset: 0; mix-blend-mode: difference; }
  .hint { font-size: 11.5px; color: #5b6675; margin: 6px 0 0; }
  .warn { color: #9b1c1c; font-size: 12.5px; }
</style></head><body>
<h1>FlowFinder Plan 08 · QA 视觉对比</h1>
<p class="meta">构建 %s · 版本 %s · 生成于 %s · 断言 <span class="badge %s">%s %d/%d</span></p>
<table>
  <thead><tr><th>断言</th><th>标题</th><th>结果</th><th>实测明细</th></tr></thead>
  <tbody>
    %s
  </tbody>
</table>
%s
</body></html>
""" % (
        esc(report.get("buildVersion", "?")),
        esc(report.get("shortVersion", "?")),
        esc(report.get("generatedAt", "?")),
        "pass" if report.get("allPassed") else "fail",
        overall, passed, len(assertions),
        "\n    ".join(assertion_rows) if assertion_rows else "<tr><td colspan=4>没有断言记录</td></tr>",
        "\n".join(rows) if rows else '<p class="warn">没有可并排比对的截图。</p>',
    )

    target = Path(output) if output else (root / "visual-diff.html")
    target.write_text(html, encoding="utf-8")
    print("[visual-diff] 写出 %s（%d 张卡片，%d 项断言）" % (target, len(cards), len(assertions)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
