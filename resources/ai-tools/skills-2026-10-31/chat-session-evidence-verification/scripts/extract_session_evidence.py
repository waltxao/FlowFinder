#!/usr/bin/env python3
"""Read-only extraction of bounded evidence from a Qoder session transcript.

Locates ~/.qoder-cn/projects/*/<sessionId>.jsonl, or accepts --jsonl directly.
Never writes to disk. Output is truncated per record and globally.
"""

import argparse
import glob
import json
import sys
from pathlib import Path

MAX_DEFAULT = 400
LIMIT_DEFAULT = 60
EXIT_OK = 0
EXIT_USAGE = 2
EXIT_EMPTY = 3


def parse_args(argv):
    parser = argparse.ArgumentParser(
        description="Extract bounded evidence from a Qoder session .jsonl (read-only).",
        epilog=(
            "Examples:\n"
            "  %(prog)s --session <id> --keywords \"OUTPUT TRUNCATED,hasMoreBefore\"\n"
            "  %(prog)s --session <id> --keywords \"确认UI,逐一调整\" --around 1\n"
            "  %(prog)s --jsonl <path> --format json --limit 20\n"
        ),
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--session", help="Qoder session ID; resolves under ~/.qoder-cn/projects/*/")
    source.add_argument("--jsonl", help="Explicit transcript path")
    parser.add_argument(
        "--keywords",
        default="",
        help="Comma-separated keywords (ASCII or Chinese comma); match is case-insensitive OR",
    )
    parser.add_argument(
        "--kinds",
        default="",
        help="Filter record kinds: user_text,assistant_text,tool_use,tool_result,ask_answer",
    )
    parser.add_argument("--around", type=int, default=1, help="Context records before/after each match (default 1)")
    parser.add_argument("--limit", type=int, default=LIMIT_DEFAULT, help=f"Max emitted records (default {LIMIT_DEFAULT})")
    parser.add_argument("--max-chars", type=int, default=MAX_DEFAULT, help=f"Max chars per record (default {MAX_DEFAULT})")
    parser.add_argument("--format", choices=("text", "json"), default="text")
    return parser.parse_args(argv)


def find_session_file(session_id):
    pattern = str(Path.home() / ".qoder-cn" / "projects" / "*" / f"{session_id}.jsonl")
    matches = sorted(glob.glob(pattern))
    if not matches:
        pattern = str(Path.home() / ".qoder-cn" / "projects" / "*" / f"{session_id}*.jsonl")
        matches = sorted(glob.glob(pattern))
    if not matches:
        raise FileNotFoundError(f"No transcript found for session {session_id!r}")
    if len(matches) > 1:
        joined = "\n  ".join(matches)
        raise RuntimeError(f"Multiple transcripts matched; pass --jsonl explicitly:\n  {joined}")
    return Path(matches[0])


def iter_jsonl(path):
    with path.open(encoding="utf-8", errors="replace") as handle:
        for number, line in enumerate(handle, 1):
            line = line.strip()
            if not line:
                continue
            try:
                record = json.loads(line)
            except json.JSONDecodeError:
                continue
            if isinstance(record, dict):
                yield number, record


def flatten_content(content):
    if isinstance(content, str):
        return content
    if isinstance(content, list):
        parts = []
        for block in content:
            if isinstance(block, str):
                parts.append(block)
            elif isinstance(block, dict):
                for key in ("text", "content", "output", "stdout", "stderr"):
                    value = block.get(key)
                    if isinstance(value, str):
                        parts.append(value)
                        break
        return "\n".join(parts)
    if isinstance(content, dict):
        return json.dumps(content, ensure_ascii=False)
    return "" if content is None else str(content)


def collect_tool_names(path):
    names = {}
    for _, record in iter_jsonl(path):
        if record.get("type") != "assistant":
            continue
        content = (record.get("message") or {}).get("content")
        if not isinstance(content, list):
            continue
        for block in content:
            if isinstance(block, dict) and block.get("type") == "tool_use":
                tool_id = block.get("id")
                if tool_id:
                    names[tool_id] = block.get("name") or "?"
    return names


def collect_items(path, tool_names):
    items = []
    for number, record in iter_jsonl(path):
        record_type = record.get("type")
        if record_type not in ("user", "assistant"):
            continue
        message = record.get("message") or {}
        content = message.get("content")
        timestamp = record.get("timestamp") or ""

        def add(kind, text, tool="", is_error=False):
            body = (text or "").strip()
            if not body:
                return
            items.append(
                {
                    "line": number,
                    "kind": kind,
                    "tool": tool,
                    "is_error": bool(is_error),
                    "timestamp": timestamp,
                    "full": body,
                }
            )

        if isinstance(content, str):
            add("user_text" if record_type == "user" else "assistant_text", content)
            continue
        if not isinstance(content, list):
            continue

        for block in content:
            if not isinstance(block, dict):
                continue
            block_type = block.get("type")
            if record_type == "user" and block_type == "text":
                add("user_text", block.get("text"))
            elif record_type == "user" and block_type == "tool_result":
                body = flatten_content(block.get("content"))
                tool = tool_names.get(block.get("tool_use_id"), "?")
                marker = "Your questions have been answered"
                is_answer = marker in body and (tool == "AskUserQuestion" or body.lstrip().startswith(marker))
                add("ask_answer" if is_answer else "tool_result", body, tool=tool, is_error=block.get("is_error"))
            elif record_type == "assistant" and block_type == "text":
                add("assistant_text", block.get("text"))
            elif record_type == "assistant" and block_type == "tool_use":
                payload = json.dumps(block.get("input"), ensure_ascii=False)
                add("tool_use", payload, tool=block.get("name") or "?")
    return items


def split_keywords(raw):
    return [part.strip() for part in raw.replace("，", ",").split(",") if part.strip()]


def one_line(text, limit):
    collapsed = " ".join(text.split())
    if len(collapsed) <= limit:
        return collapsed, False
    return collapsed[: max(0, limit - 1)].rstrip() + "…", True


def main(argv):
    args = parse_args(argv)
    try:
        path = Path(args.jsonl) if args.jsonl else find_session_file(args.session)
    except (FileNotFoundError, RuntimeError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return EXIT_USAGE
    if not path.is_file():
        print(f"ERROR: transcript not found: {path}", file=sys.stderr)
        return EXIT_USAGE

    keywords = [keyword.lower() for keyword in split_keywords(args.keywords)]
    kinds = {kind.strip() for kind in args.kinds.split(",") if kind.strip()}
    args.limit = max(1, args.limit)
    args.max_chars = max(40, args.max_chars)

    try:
        tool_names = collect_tool_names(path)
        items = collect_items(path, tool_names)
    except OSError as exc:
        print(f"ERROR: cannot read transcript: {exc}", file=sys.stderr)
        return EXIT_USAGE

    total_records = len(items)
    if kinds:
        items = [item for item in items if item["kind"] in kinds]

    if keywords:
        match_indexes = [
            index
            for index, item in enumerate(items)
            if any(keyword in item["full"].lower() for keyword in keywords)
        ]
    else:
        match_indexes = list(range(len(items)))

    selected = set()
    span = max(0, args.around)
    for index in match_indexes:
        low = max(0, index - span)
        high = min(len(items), index + span + 1)
        selected.update(range(low, high))
    ordered = sorted(selected)
    truncated = len(ordered) > args.limit
    emitted = ordered[: args.limit]

    payload = []
    for index in emitted:
        item = items[index]
        display, clipped = one_line(item["full"], args.max_chars)
        payload.append(
            {
                "line": item["line"],
                "kind": item["kind"],
                "tool": item["tool"],
                "is_error": item["is_error"],
                "timestamp": item["timestamp"],
                "text": display,
                "clipped": clipped,
                "matched": index in set(match_indexes),
            }
        )

    summary = {
        "session": args.session or "",
        "jsonl": str(path),
        "total_records": total_records,
        "records": len(items),
        "matched": len(match_indexes),
        "emitted": len(payload),
        "truncated": truncated,
    }

    if args.format == "json":
        output = dict(summary)
        output["items"] = payload
        print(json.dumps(output, ensure_ascii=False, indent=2))
    else:
        print(f"session: {summary['session'] or '(explicit jsonl)'}")
        print(f"jsonl: {summary['jsonl']}")
        print(
            f"records: {summary['records']}/{summary['total_records']} | "
            f"matched: {summary['matched']} | emitted: {summary['emitted']} | "
            f"limited: {str(summary['truncated']).lower()}"
        )
        for item in payload:
            marker = "*" if item["matched"] else " "
            error = " ERROR" if item["is_error"] else ""
            tool = f"({item['tool']})" if item["tool"] else ""
            stamp = f" | {item['timestamp']}" if item["timestamp"] else ""
            print(f"{marker}[{item['line']}] {item['kind']}{tool}{error}{stamp} | {item['text']}")
        if truncated:
            print(f"... output truncated by --limit {args.limit}; raise it or narrow --keywords")

    if summary["matched"] == 0:
        print("NO_MATCH: no records matched the requested filters", file=sys.stderr)
        return EXIT_EMPTY
    return EXIT_OK


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
