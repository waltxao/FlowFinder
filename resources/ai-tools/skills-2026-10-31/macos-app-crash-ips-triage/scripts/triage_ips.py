#!/usr/bin/env python3
from __future__ import annotations

import argparse
import glob
import json
import re
import subprocess
import sys
from pathlib import Path

HOME = Path.home()
USER_DIAG = HOME / "Library/Logs/DiagnosticReports"
SYSTEM_DIAG = Path("/Library/Logs/DiagnosticReports")
DEFAULT_VMADDR = 0x100000000
MAX_RUN_OUTPUT = 2000
UUID_RE = re.compile(r"UUID:\s*([0-9A-Fa-f-]+)\s+\(([^)]+)\)\s+(.*)")


def run(cmd):
    try:
        proc = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
    except FileNotFoundError:
        raise RuntimeError(f"missing tool: {cmd[0]}")
    if proc.returncode != 0:
        detail = (proc.stderr or proc.stdout).strip()
        if len(detail) > MAX_RUN_OUTPUT:
            detail = detail[:MAX_RUN_OUTPUT] + "..."
        raise RuntimeError(f"{' '.join(cmd)} failed: {detail}")
    return proc.stdout


def as_int(value, default=0):
    try:
        if isinstance(value, str):
            return int(value, 0)
        return int(value)
    except (TypeError, ValueError):
        return default


def parse_ips(path):
    try:
        text = Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        raise RuntimeError(f"cannot read {path}: {exc}")
    lines = text.splitlines()
    if not lines:
        raise RuntimeError(f"empty .ips: {path}")
    header = {}
    try:
        parsed_header = json.loads(lines[0])
        if isinstance(parsed_header, dict):
            header = parsed_header
    except json.JSONDecodeError:
        pass
    try:
        body = json.loads("\n".join(lines[1:]))
    except json.JSONDecodeError:
        try:
            body = json.loads(text)
        except json.JSONDecodeError as exc:
            raise RuntimeError(f"cannot parse .ips JSON: {exc}")
    if not isinstance(body, dict):
        raise RuntimeError(".ips body is not a JSON object")
    return header, body


def report_roots():
    roots = []
    for root in (USER_DIAG, SYSTEM_DIAG):
        for candidate in (root, root / "Retired"):
            if candidate.is_dir():
                roots.append(candidate)
    return roots


def file_mtime(path):
    try:
        return Path(path).stat().st_mtime
    except OSError:
        return 0


def find_reports(app):
    escaped = glob.escape(app)
    paths = []
    for root in report_roots():
        try:
            paths.extend(glob.glob(str(root / f"{escaped}-*.ips")))
        except OSError:
            pass
    paths = sorted(set(p for p in paths if Path(p).is_file()), key=file_mtime, reverse=True)
    if not paths:
        raise RuntimeError(
            f"no .ips found for {app} under {USER_DIAG} or {SYSTEM_DIAG} (including Retired/)"
        )
    return paths[0]


def infer_app(body, header):
    return body.get("procName") or header.get("app_name") or header.get("name")


def find_app_image(body, app):
    images = body.get("usedImages") or []
    proc = body.get("procName")
    names = [name for name in (app, proc) if name]
    matches = []
    for idx, img in enumerate(images):
        if not isinstance(img, dict):
            continue
        name = img.get("name") or ""
        path = img.get("path") or ""
        if name in names or Path(path).name in names:
            matches.append((idx, img))
    for idx, img in matches:
        if "/Contents/MacOS/" in (img.get("path") or ""):
            return idx, img
    if matches:
        return matches[0]
    return None, None


def get_uuids(path):
    try:
        out = run(["xcrun", "dwarfdump", "--uuid", str(path)])
    except RuntimeError:
        return []
    result = []
    for line in out.splitlines():
        match = UUID_RE.search(line)
        if match:
            result.append((match.group(1).lower(), match.group(2), match.group(3).strip()))
    return result


def dsym_paths(binary):
    binary = Path(binary)
    result = [Path(str(binary) + ".dSYM/Contents/Resources/DWARF/" + binary.name)]
    parts = binary.parts
    if "Contents" in parts:
        idx = parts.index("Contents")
        if idx > 0:
            app_bundle = Path(*parts[:idx])
            result.append(Path(str(app_bundle) + ".dSYM/Contents/Resources/DWARF/" + app_bundle.stem))
    return result


def binary_candidates(app, img):
    escaped = glob.escape(app)
    candidates = []
    report_path = img.get("path") or ""
    if "*" in report_path:
        try:
            candidates.extend(glob.glob(report_path))
        except OSError:
            pass
    elif Path(report_path).is_file():
        candidates.append(report_path)
    patterns = [
        HOME / "Library/Developer/Xcode/DerivedData" / "*" / "Build" / "Products" / "*" / f"{escaped}.app" / "Contents" / "MacOS" / escaped,
        HOME / "Library/Caches" / "*" / "Products" / "*" / f"{escaped}.app" / "Contents" / "MacOS" / escaped,
        HOME / "Library/Caches" / "*" / "*" / "Products" / "*" / f"{escaped}.app" / "Contents" / "MacOS" / escaped,
    ]
    for pattern in patterns:
        try:
            candidates.extend(glob.glob(str(pattern)))
        except OSError:
            pass
    for candidate in list(candidates):
        candidates.extend(str(p) for p in dsym_paths(candidate))
    seen = set()
    result = []
    for candidate in candidates:
        path = Path(candidate)
        if not path.is_file():
            continue
        try:
            key = str(path.resolve())
        except OSError:
            key = str(path)
        if key in seen:
            continue
        seen.add(key)
        result.append(path)
    return result


def select_binary(app, img, report_uuid, report_arch, explicit):
    if explicit:
        candidates = [Path(explicit).expanduser()]
        if not candidates[0].is_file():
            raise RuntimeError(f"--binary not found: {candidates[0]}")
    else:
        candidates = binary_candidates(app, img)
    if not candidates:
        raise RuntimeError(f"no binary candidate for {app}; pass --binary <executable-or-dSYM>")
    checked = []
    for candidate in candidates:
        uuids = get_uuids(candidate)
        checked.append((candidate, uuids))
        for uuid, arch, _ in uuids:
            if uuid == report_uuid:
                chosen_arch = report_arch if any(a == report_arch for _, a, _ in uuids) else arch
                return candidate, chosen_arch, checked
    details = []
    for candidate, uuids in checked[:8]:
        found = ", ".join(f"{uuid} ({arch})" for uuid, arch, _ in uuids) or "no UUID"
        details.append(f"  {candidate} -> {found}")
    raise RuntimeError(
        f"no binary UUID matches report {report_uuid} (arch {report_arch}). Candidates:\n"
        + "\n".join(details)
        + "\nPass --binary with the exact build or dSYM."
    )


def preferred_vmaddr(binary, arch):
    commands = [
        ["xcrun", "otool", "-arch", arch, "-l", str(binary)],
        ["xcrun", "otool", "-l", str(binary)],
    ]
    for cmd in commands:
        try:
            out = run(cmd)
        except RuntimeError:
            continue
        lines = out.splitlines()
        for i, line in enumerate(lines):
            if line.strip() == "segname __TEXT":
                for j in range(i, min(i + 8, len(lines))):
                    match = re.search(r"vmaddr\s+(0x[0-9A-Fa-f]+)", lines[j])
                    if match:
                        return int(match.group(1), 16)
    return DEFAULT_VMADDR


def fmt_hex(value):
    try:
        return hex(int(value))
    except (TypeError, ValueError):
        return str(value)


def repair_path_text(text):
    # atos --fullPath decodes UTF-8 source paths as Mac Roman on this host.
    markers = ("Ã", "Â", "Ê", "‰", "Á", "Æ", "≥", "ª", "ü", "ñ")
    if not text or not any(marker in text for marker in markers):
        return text
    try:
        return text.encode("mac_roman").decode("utf-8")
    except (UnicodeEncodeError, UnicodeDecodeError):
        return text


def symbolize(binary, arch, vmaddr, offsets):
    if not offsets:
        return []
    addresses = [vmaddr + offset for offset in offsets]
    cmd = [
        "xcrun", "atos", "-o", str(binary), "-arch", arch,
        "-l", hex(vmaddr), "--fullPath",
    ] + [hex(address) for address in addresses]
    try:
        out = run(cmd)
    except RuntimeError as exc:
        return [f"<atos failed: {exc}>"] * len(offsets)
    lines = out.splitlines()
    result = []
    for i, address in enumerate(addresses):
        line = lines[i].strip() if i < len(lines) else ""
        line = repair_path_text(line)
        if not line or line.lower() == hex(address).lower():
            result.append("<UNRESOLVED>")
        else:
            result.append(line)
    return result


def frame_rows(body, app_idx, limit):
    images = body.get("usedImages") or []
    ft = as_int(body.get("faultingThread"), 0)
    threads = body.get("threads") or []
    if not (0 <= ft < len(threads)):
        raise RuntimeError(f"faultingThread {ft} out of range (threads={len(threads)})")
    thread = threads[ft]
    frames = thread.get("frames") or []
    rows = []
    app_frames = []
    for i, frame in enumerate(frames):
        image_idx = as_int(frame.get("imageIndex"), -1)
        image = images[image_idx] if 0 <= image_idx < len(images) else {}
        offset = as_int(frame.get("imageOffset"), 0)
        is_app = image_idx == app_idx
        if is_app:
            app_frames.append((i, offset))
        rows.append({
            "index": i,
            "image": image.get("name") or "?",
            "offset": offset,
            "symbol": frame.get("symbol") or "",
            "is_app": is_app,
        })
    return thread, rows[:limit], app_frames


def analyze(path, app, explicit_binary, limit):
    header, body = parse_ips(path)
    app = app or infer_app(body, header)
    if not app:
        raise RuntimeError(f"cannot infer app name from {path}; pass --app")
    app_idx, img = find_app_image(body, app)
    if img is None:
        names = [i.get("name", "?") for i in (body.get("usedImages") or []) if isinstance(i, dict)][:10]
        raise RuntimeError(f"app image {app!r} not found in usedImages; images={names}")
    report_uuid = (img.get("uuid") or "").lower()
    if not report_uuid:
        raise RuntimeError("report has no app UUID; cannot align the build product")
    report_arch = img.get("arch") or "arm64"
    binary, arch, _ = select_binary(app, img, report_uuid, report_arch, explicit_binary)
    vmaddr = preferred_vmaddr(binary, arch)
    thread, rows, app_frames = frame_rows(body, app_idx, limit)
    symbols = symbolize(binary, arch, vmaddr, [offset for _, offset in app_frames])
    symbol_by_frame = {frame_index: symbols[i] for i, (frame_index, _) in enumerate(app_frames)}

    exception = body.get("exception") or {}
    termination = body.get("termination") or {}
    bundle_info = body.get("bundleInfo") or {}
    term_parts = [str(termination.get(k)) for k in ("namespace", "code", "indicator") if termination.get(k) is not None]

    print(f"path: {path}")
    print(f"captured: {body.get('captureTime') or header.get('timestamp') or 'unknown'}")
    print(f"pid: {body.get('pid')}")
    print(f"process: {body.get('procPath') or img.get('path')}")
    print(f"bundle: {header.get('bundleID') or bundle_info.get('CFBundleIdentifier') or 'unknown'}")
    print(f"exception: {exception.get('type')} / {exception.get('signal')}")
    print(f"codes: {exception.get('codes')}")
    print(f"termination: {' '.join(term_parts) or 'unknown'}")
    thread_desc = thread.get("name") or thread.get("queue") or ""
    print(f"faultingThread: {body.get('faultingThread')} {thread_desc}".rstrip())
    print(
        f"app image: {img.get('name')} uuid={report_uuid} arch={report_arch} "
        f"report_base={fmt_hex(img.get('base'))} (do not use for atos)"
    )
    print(f"binary: {binary} (uuid match)")
    print(f"load address: {hex(vmaddr)} (__TEXT vmaddr)")
    if not rows:
        print("faulting thread has no frames")
    else:
        print(f"faulting thread frames (top {len(rows)}):")
        for row in rows:
            suffix = f" {row['symbol']}" if row["symbol"] else ""
            print(f"  #{row['index']} {row['image']} +0x{row['offset']:x}{suffix}")
            if row["is_app"]:
                print(f"       -> {symbol_by_frame.get(row['index'], '<UNRESOLVED>')}")
    beyond = [(i, offset) for i, offset in app_frames if i >= limit]
    if beyond:
        print("app frames beyond top limit:")
        for frame_index, offset in beyond:
            print(f"  #{frame_index} {app} +0x{offset:x} -> {symbol_by_frame.get(frame_index, '<UNRESOLVED>')}")
    if not app_frames:
        print(f"WARNING: no {app} frames in faulting thread; inspect other threads or raise --limit")
    signature = {
        "type": exception.get("type"),
        "signal": exception.get("signal"),
        "codes": exception.get("codes"),
        "uuid": report_uuid,
        "arch": report_arch,
        "offsets": tuple(offset for _, offset in app_frames[:3]),
        "pid": body.get("pid"),
    }
    offsets = ",".join(hex(offset) for offset in signature["offsets"]) or "-"
    print(
        f"signature: {signature['type']}|{signature['signal']}|codes={signature['codes']}|"
        f"uuid={signature['uuid']}|arch={signature['arch']}|frames={offsets} (first 3 app frames)"
    )
    return signature


def compare_signatures(signatures):
    print("=== REPRODUCTION SUMMARY ===")
    for index, signature in enumerate(signatures, 1):
        offsets = ",".join(hex(offset) for offset in signature["offsets"]) or "-"
        print(
            f"{index}/{len(signatures)} {signature['type']}/{signature['signal']} "
            f"uuid={signature['uuid']} frames={offsets} pid={signature['pid']}"
        )
    keys = [
        (s["type"], s["signal"], s["codes"], s["uuid"], s["offsets"])
        for s in signatures
    ]
    pids = [s["pid"] for s in signatures]
    if len(set(keys)) == 1 and len(set(pids)) >= 2:
        print(f"REPRO SIGNATURE: MATCH ({len(signatures)}/{len(signatures)})")
    elif len(set(keys)) == 1:
        print("REPRO SIGNATURE: MATCH, but reports share the same PID; not independent")
    else:
        print("REPRO SIGNATURE: DIFF")


def main():
    parser = argparse.ArgumentParser(
        description="Read-only macOS .ips triage: parse faulting thread, match UUID, symbolize with atos."
    )
    parser.add_argument("--app", help="app name, e.g. FlowFinder")
    parser.add_argument("--ips", action="append", help="path to .ips; repeat to compare reproductions")
    parser.add_argument("--binary", help="executable or dSYM DWARF; must match the report UUID")
    parser.add_argument("--limit", type=int, default=16, help="frames to print per report (default 16)")
    args = parser.parse_args()
    if args.limit < 1:
        parser.error("--limit must be >= 1")

    paths = args.ips or []
    if not paths:
        if not args.app:
            parser.error("provide --app or --ips")
        try:
            paths = [find_reports(args.app)]
        except RuntimeError as exc:
            print(f"ERROR: {exc}", file=sys.stderr, flush=True)
            return 1

    signatures = []
    for index, path in enumerate(paths, 1):
        print(f"=== REPORT {index}/{len(paths)} ===", flush=True)
        try:
            signatures.append(analyze(path, args.app, args.binary, args.limit))
        except RuntimeError as exc:
            print(f"ERROR: {exc}", file=sys.stderr, flush=True)
            return 1
        print()

    if len(signatures) > 1:
        compare_signatures(signatures)
    else:
        print("REPRO: 1 report. Need a second independent process for 2/2.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
