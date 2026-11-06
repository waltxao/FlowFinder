#!/usr/bin/env python3
"""Static checks for a Qoder skill directory.

Checks frontmatter, name, description, fences, unfinished markers, referenced
files, JS syntax, and HTML tag balance. Prints a short JSON report.
Exit code 0 only when there are no errors.
"""

import argparse
import json
import re
import subprocess
import sys
import tempfile
from html.parser import HTMLParser
from pathlib import Path

VOID = {
    "area", "base", "br", "col", "embed", "hr", "img", "input",
    "link", "meta", "param", "source", "track", "wbr",
}
MARKER = "TO" + "DO"
FENCE = re.compile(r"^```([^\n`]*)\n(.*?)^```\s*$", re.M | re.S)
SCRIPT = re.compile(r"<script\b([^>]*)>(.*?)</script>", re.I | re.S)
REF = re.compile(r"(?:references|scripts)/[A-Za-z0-9._/-]+")
FM_LINE = re.compile(r"^([A-Za-z0-9_-]+):\s*(.*)$")


class Balance(HTMLParser):
    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack = []
        self.errors = []

    def handle_starttag(self, tag, attrs):
        if tag not in VOID:
            self.stack.append(tag)

    def handle_startendtag(self, tag, attrs):
        pass

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        if not self.stack:
            self.errors.append(f"unexpected </{tag}>")
            return
        if self.stack[-1] == tag:
            self.stack.pop()
            return
        self.errors.append(f"mismatched </{tag}>; open={self.stack[-6:]}")
        if tag in self.stack:
            while self.stack and self.stack[-1] != tag:
                self.stack.pop()
            if self.stack:
                self.stack.pop()


def parse_frontmatter(text):
    if not text.startswith("---\n"):
        raise ValueError("frontmatter must start with --- on line 1")
    end = text.find("\n---\n", 4)
    if end < 0:
        raise ValueError("frontmatter must close with ---")
    fields = {}
    for line in text[4:end].splitlines():
        match = FM_LINE.match(line)
        if match:
            fields[match.group(1)] = match.group(2).strip()
    return fields, text[end + 5:]


def unquote(value):
    if len(value) >= 2 and value[0] == value[-1] and value[0] in "\"'":
        return value[1:-1]
    return value


def fenced_blocks(text):
    return [
        ((match.group(1).strip().split() or [""])[0].lower(), match.group(2))
        for match in FENCE.finditer(text)
    ]


def node_check(source, workdir, label):
    path = Path(workdir) / f"{label}.js"
    path.write_text(source, encoding="utf-8")
    try:
        proc = subprocess.run(
            ["node", "--check", str(path)],
            capture_output=True,
            text=True,
            timeout=20,
        )
    except FileNotFoundError:
        return "warn", "node not found; skipped JS syntax check"
    except subprocess.TimeoutExpired:
        return "error", f"{label}: node --check timed out"
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip().splitlines()
        return "error", f"{label}: {detail[-1] if detail else 'node --check failed'}"
    return "ok", None


def html_errors(html):
    parser = Balance()
    parser.feed(html)
    parser.close()
    errors = list(parser.errors)
    if parser.stack:
        errors.append("unclosed: " + ", ".join(parser.stack[-8:]))
    return errors


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("skill_dir")
    args = ap.parse_args()
    skill = Path(args.skill_dir).expanduser().resolve()

    errors = []
    warnings = []
    report = {
        "ok": False,
        "skill": str(skill),
        "name": None,
        "description_length": None,
        "skill_lines": None,
        "fences": None,
        "blocks": {"js": 0, "html": 0},
        "references": [],
        "errors": errors,
        "warnings": warnings,
    }

    skill_md = skill / "SKILL.md"
    if not skill_md.is_file():
        errors.append("SKILL.md not found")
        print(json.dumps(report, ensure_ascii=False, indent=2))
        return 1

    text = skill_md.read_text(encoding="utf-8")
    report["skill_lines"] = text.count("\n") + (0 if text.endswith("\n") else 1)
    if report["skill_lines"] > 500:
        errors.append(f"SKILL.md has {report['skill_lines']} lines (max 500)")
    elif report["skill_lines"] > 450:
        warnings.append(f"SKILL.md has {report['skill_lines']} lines; split soon")

    try:
        fields, body = parse_frontmatter(text)
    except ValueError as exc:
        errors.append(str(exc))
        fields, body = {}, text

    name = unquote(fields.get("name", ""))
    report["name"] = name
    if not re.fullmatch(r"[a-z0-9-]+", name):
        errors.append(f"bad name: {name!r}; use lowercase letters, digits, hyphens")
    if name and name != skill.name:
        errors.append(f"folder name {skill.name!r} does not match name {name!r}")

    desc = fields.get("description", "")
    if not desc:
        errors.append("description missing")
    else:
        value = unquote(desc)
        report["description_length"] = len(value)
        if len(value) > 1024:
            errors.append(f"description is {len(value)} chars (max 1024)")

    fence_lines = [line for line in text.splitlines() if line.startswith("```")]
    report["fences"] = len(fence_lines)
    if len(fence_lines) % 2:
        errors.append(f"unbalanced fences in SKILL.md: {len(fence_lines)}")

    md_files = [skill_md, *sorted((skill / "references").glob("*.md"))]
    js_blocks = []
    html_blocks = []
    for md in md_files:
        for info, code in fenced_blocks(md.read_text(encoding="utf-8")):
            if info in ("js", "javascript"):
                js_blocks.append((md.name, code))
            elif info == "html":
                html_blocks.append((md.name, code))
    report["blocks"] = {"js": len(js_blocks), "html": len(html_blocks)}

    seen_refs = []
    for raw in REF.findall(body):
        ref = raw.rstrip(".,;:)]}")
        if not ref or ref in seen_refs:
            continue
        seen_refs.append(ref)
        if not (skill / ref).exists():
            errors.append(f"missing referenced path: {ref}")
    report["references"] = seen_refs

    for md in [skill_md, *sorted((skill / "references").glob("*.md"))]:
        content = md.read_text(encoding="utf-8")
        if MARKER in content:
            errors.append(f"{md.relative_to(skill)} contains {MARKER}")
        if content.count("```") % 2:
            errors.append(f"{md.relative_to(skill)} has an odd number of fence lines")

    for extra in ("README.md", "CHANGELOG.md", "INSTALLATION_GUIDE.md"):
        if (skill / extra).exists():
            warnings.append(f"extraneous file: {extra}")

    with tempfile.TemporaryDirectory(prefix="verify-skill-") as tmp:
        for index, (source_name, code) in enumerate(js_blocks, 1):
            status, message = node_check(code, tmp, f"js-{index}")
            if status == "error":
                errors.append(f"{source_name} js-{index}: {message}")
            elif status == "warn":
                warnings.append(message)

        for index, (source_name, code) in enumerate(html_blocks, 1):
            for message in html_errors(code):
                errors.append(f"{source_name} html-{index}: {message}")
            for script_index, (attrs, script) in enumerate(SCRIPT.findall(code), 1):
                if "src=" in attrs.lower() or not script.strip():
                    continue
                status, message = node_check(
                    script, tmp, f"html-{index}-script-{script_index}"
                )
                if status == "error":
                    errors.append(f"{source_name}: {message}")
                elif status == "warn":
                    warnings.append(message)

    report["ok"] = not errors
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0 if not errors else 1


if __name__ == "__main__":
    sys.exit(main())
