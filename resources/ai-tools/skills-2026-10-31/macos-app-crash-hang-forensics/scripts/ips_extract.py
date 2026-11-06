#!/usr/bin/env python3
"""Extract crash facts from a macOS .ips report and build an atos command."""

import argparse
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
from pathlib import Path

DIAGNOSTIC_DIR = Path.home() / "Library/Logs/DiagnosticReports"
DEFAULT_MAIN_BASE = 0x100000000
UUID_RE = re.compile(r"UUID:\s*([0-9A-Fa-f-]{36})")


def to_int(value, default=0):
    if value is None or isinstance(value, bool):
        return default
    if isinstance(value, int):
        return value
    if isinstance(value, float):
        return int(value)
    if isinstance(value, str):
        text = value.strip()
        if not text:
            return default
        try:
            return int(text, 0)
        except ValueError:
            try:
                return int(text, 16)
            except ValueError:
                return default
    return default


def resolve_report(argument):
    path = Path(argument).expanduser()
    if path.is_file():
        return path, None

    name = path.name
    for label, directory in (
        ("DiagnosticReports", DIAGNOSTIC_DIR),
        ("Retired", DIAGNOSTIC_DIR / "Retired"),
    ):
        candidate = directory / name
        if candidate.is_file():
            return candidate, label

    candidates = []
    pattern = f"*{name}*" if name else "*.ips"
    for directory in (DIAGNOSTIC_DIR, DIAGNOSTIC_DIR / "Retired"):
        if directory.is_dir():
            candidates.extend(p for p in directory.glob(pattern) if p.suffix == ".ips")
    candidates.sort(key=lambda p: p.stat().st_mtime, reverse=True)
    return None, candidates


def load_ips(path):
    text = path.read_text(encoding="utf-8", errors="replace")
    first, separator, rest = text.partition("\n")
    errors = []
    if separator and rest.strip():
        try:
            meta = json.loads(first)
            body = json.loads(rest)
            if isinstance(meta, dict) and isinstance(body, dict):
                return meta, body
        except json.JSONDecodeError as exc:
            errors.append(str(exc))
    try:
        body = json.loads(text)
        if isinstance(body, dict):
            return {}, body
    except json.JSONDecodeError as exc:
        errors.append(str(exc))
    detail = "; ".join(errors) if errors else "no JSON object found"
    raise ValueError(f"not a two-segment .ips or a single-JSON report: {detail}")


def faulting_thread(body):
    index = body.get("faultingThread")
    threads = body.get("threads") or []
    if isinstance(index, int) and 0 <= index < len(threads):
        return index
    for i, thread in enumerate(threads):
        if thread.get("triggered"):
            return i
    return 0 if threads else None


def main_image_index(body):
    images = body.get("usedImages") or []
    proc_name = body.get("procName") or ""
    proc_path = body.get("procPath") or ""
    normalized_proc = os.path.normpath(proc_path) if proc_path else ""

    for i, image in enumerate(images):
        image_path = str(image.get("path") or "")
        image_name = str(image.get("name") or "")
        if normalized_proc and image_path and os.path.normpath(image_path) == normalized_proc:
            return i
        if proc_name and image_name == proc_name:
            return i
        if ".app/Contents/MacOS/" in image_path:
            return i
    return 0 if images else None


def resolve_binary(path):
    target = Path(path).expanduser()
    if target.is_dir():
        if target.suffix == ".app":
            macos_dir = target / "Contents/MacOS"
            files = [p for p in macos_dir.iterdir() if p.is_file()] if macos_dir.is_dir() else []
            if len(files) == 1:
                return files[0]
        if target.suffix == ".dSYM":
            dwarf_dir = target / "Contents/Resources/DWARF"
            files = [p for p in dwarf_dir.iterdir() if p.is_file()] if dwarf_dir.is_dir() else []
            if len(files) == 1:
                return files[0]
    return target


def image_base(image):
    raw = image.get("imageBaseAddress")
    base = to_int(raw, 0)
    if base:
        return base, "imageBaseAddress"
    return DEFAULT_MAIN_BASE, "missing/0 -> default 0x100000000"


def format_frame(number, frame, images):
    image_index = frame.get("imageIndex")
    image = images[image_index] if isinstance(image_index, int) and 0 <= image_index < len(images) else {}
    image_name = image.get("name") or f"image#{image_index}"
    offset = to_int(frame.get("imageOffset"), 0)
    symbol = frame.get("symbol") or "(no symbol in report)"
    location = frame.get("symbolLocation")
    suffix = f" +{location}" if isinstance(location, int) else ""
    return f"  #{number:<2} {image_name} +{offset}  {symbol}{suffix}"


def dwarfdump_uuids(binary):
    tool = shutil.which("dwarfdump")
    if not tool:
        return None, "dwarfdump not found"
    try:
        result = subprocess.run(
            [tool, "--uuid", str(binary)],
            capture_output=True,
            text=True,
            check=False,
        )
    except OSError as exc:
        return None, str(exc)
    uuids = UUID_RE.findall(result.stdout + result.stderr)
    if not uuids:
        detail = (result.stdout + result.stderr).strip() or "no UUID in dwarfdump output"
        return None, detail
    return [u.upper() for u in uuids], None


def run_atos(binary, arch, base, addresses):
    tool = shutil.which("atos")
    if not tool:
        return None, "atos not found"
    command = [
        tool,
        "-o",
        str(binary),
        "-arch",
        arch,
        "-l",
        hex(base),
        *[hex(address) for address in addresses],
    ]
    try:
        result = subprocess.run(command, capture_output=True, text=True, check=False)
    except OSError as exc:
        return None, str(exc)
    if result.returncode != 0:
        detail = (result.stderr or result.stdout).strip()
        return None, detail or f"atos exited {result.returncode}"
    return result.stdout.rstrip(), None


def main():
    parser = argparse.ArgumentParser(
        description="Extract macOS .ips crash facts and symbolize the main image."
    )
    parser.add_argument("report", help=".ips path or basename; Retired/ is searched automatically")
    parser.add_argument("--binary", help="matching executable, .app, or .dSYM for UUID check and atos")
    parser.add_argument("--arch", default="arm64", help="architecture passed to atos (default: arm64)")
    parser.add_argument("--max-frames", type=int, default=20, help="faulting-thread frames to print")
    parser.add_argument("--no-symbolize", action="store_true", help="print the atos command without running it")
    args = parser.parse_args()

    report, note = resolve_report(args.report)
    if report is None:
        print("ERROR: report not found.", file=sys.stderr)
        if isinstance(note, list) and note:
            print("Candidates (newest first):", file=sys.stderr)
            for candidate in note[:10]:
                print(f"  {candidate}", file=sys.stderr)
        return 2

    try:
        meta, body = load_ips(report)
    except (OSError, ValueError) as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    images = body.get("usedImages") or []
    threads = body.get("threads") or []
    report_uuid = meta.get("slice_uuid")
    thread_index = faulting_thread(body)
    thread = threads[thread_index] if thread_index is not None and thread_index < len(threads) else {}
    frames = thread.get("frames") or []
    main_index = main_image_index(body)
    main_image = images[main_index] if main_index is not None and main_index < len(images) else {}
    main_uuid = str(main_image.get("uuid") or report_uuid or "").upper()
    base, base_source = image_base(main_image)

    print("REPORT")
    print(f"  path: {report}")
    if note:
        print(f"  resolved_from: {note}")
    print(f"  app: {meta.get('app_name') or body.get('procName') or '?'}")
    version = meta.get("app_version") or (body.get("bundleInfo") or {}).get("CFBundleShortVersionString") or "?"
    build = meta.get("build_version") or (body.get("bundleInfo") or {}).get("CFBundleVersion")
    print(f"  version: {version}" + (f" ({build})" if build else ""))
    bundle = meta.get("bundleID") or (body.get("bundleInfo") or {}).get("CFBundleIdentifier") or "?"
    print(f"  bundle: {bundle}")
    print(f"  time: {meta.get('timestamp') or body.get('captureTime') or '?'}")
    print(f"  os: {meta.get('os_version') or body.get('osVersion') or '?'}")
    print(f"  pid: {body.get('pid', '?')}")
    print(f"  proc_path: {body.get('procPath') or '?'}")

    exception = body.get("exception") or {}
    termination = body.get("termination") or {}
    print("\nEXCEPTION")
    print(f"  type: {exception.get('type') or '?'}")
    print(f"  signal: {exception.get('signal') or '?'}")
    print(f"  codes: {exception.get('codes') or '?'}")
    indicator = termination.get("indicator") or "?"
    print(f"  termination: {termination.get('namespace') or '?'} / {indicator}")

    print("\nFAULTING THREAD")
    print(f"  index: {thread_index if thread_index is not None else '?'}")
    print(f"  queue: {thread.get('queue') or thread.get('name') or '?'}")
    print(f"  triggered: {thread.get('triggered', '?')}")
    for number, frame in enumerate(frames[: max(args.max_frames, 0)]):
        print(format_frame(number, frame, images))

    print("\nMAIN IMAGE")
    print(f"  index: {main_index if main_index is not None else '?'}")
    print(f"  name: {main_image.get('name') or body.get('procName') or '?'}")
    print(f"  uuid: {main_uuid or '?'}")
    print(f"  path: {main_image.get('path') or body.get('procPath') or '?'}")
    print(f"  arch: {main_image.get('arch') or args.arch}")
    print(f"  base: {hex(base)} ({base_source})")
    if args.arch != "arm64" and base_source.startswith("missing/0"):
        print("  warning: default 0x100000000 is verified on arm64; read imageBaseAddress or __TEXT vmaddr")

    app_addresses = []
    for frame in frames:
        if frame.get("imageIndex") == main_index:
            address = base + to_int(frame.get("imageOffset"), 0)
            if address not in app_addresses:
                app_addresses.append(address)

    print("\nSYMBOLIZE")
    if not app_addresses:
        print("  no frames from the main image")
        return 0

    binary = resolve_binary(args.binary) if args.binary else None
    if binary is None:
        print("  binary: <pass --binary to check UUID and run atos>")
    else:
        print(f"  binary: {binary}")
        if not binary.exists():
            print(f"  ERROR: binary not found: {binary}", file=sys.stderr)
            return 4
        uuids, error = dwarfdump_uuids(binary)
        if error:
            print(f"  UUID CHECK: skipped ({error})")
        else:
            print(f"  binary_uuids: {', '.join(uuids)}")
            print(f"  report_uuid: {main_uuid or '?'}")
            if main_uuid and main_uuid not in uuids:
                print("  UUID CHECK: MISMATCH -> do not use atos output from this binary", file=sys.stderr)
                return 3
            if main_uuid:
                print("  UUID CHECK: match")

    command = [
        "atos",
        "-o",
        str(binary) if binary else "<matching-binary-or-DWARF>",
        "-arch",
        args.arch,
        "-l",
        hex(base),
        *[hex(address) for address in app_addresses],
    ]
    print("  command:")
    print("    " + " ".join(shlex.quote(part) for part in command))
    print("  note: pass base+imageOffset, not bare imageOffset")

    if binary and not args.no_symbolize:
        symbols, error = run_atos(binary, args.arch, base, app_addresses)
        print("\nSYMBOLS")
        if error:
            print(f"  ERROR: {error}", file=sys.stderr)
            return 5
        print(symbols)

    return 0


if __name__ == "__main__":
    sys.exit(main())
