#!/usr/bin/env python3
"""Summarize a macOS `sample` report: main-thread state and blocking threads."""

import argparse
import re
import sys
from pathlib import Path

THREAD_RE = re.compile(r"^\s*(\d+)\s+(Thread_\d+)(.*)$")
FRAME_RE = re.compile(r"^\s*\+?\s*(\d+)\s+(.+?)\s+\(in ([^)]+)\)")
PROCESS_RE = re.compile(r"^(.+?)\s+\[(\d+)\]\s*$")

HEADER_KEYS = (
    "Process:",
    "Path:",
    "Load Address:",
    "Identifier:",
    "Version:",
    "Date/Time:",
    "Launch Time:",
    "OS Version:",
    "Analysis Tool:",
)

EVENT_TOKENS = (
    "mach_msg",
    "__CFRunLoopServiceMachPort",
    "nextEventMatchingMask",
    "_DPSNextEvent",
    "_BlockUntilNextEventMatchingListInMode",
    "RunCurrentEventLoopInMode",
    "__CFRunLoopRun",
)

IO_LEAVES = {
    "open",
    "__open",
    "read",
    "__read",
    "pread",
    "__pread",
    "recv",
    "recvfrom",
    "recvmsg",
    "connect",
    "accept",
    "fsync",
    "fdatasync",
    "getattrlist",
    "getattrlistbulk",
    "stat",
    "__stat",
    "lstat",
    "__lstat",
    "fstat",
    "__fstat",
    "semaphore_wait",
    "psynch_cvwait",
    "psynch_mutexwait",
    "copyfile",
    "mmap",
    "__mmap",
    "fcntl",
    "ioctl",
    "select",
    "poll",
    "kevent",
    "wait4",
    "waitid",
    "__wait4",
}


def parse_report(text):
    lines = text.splitlines()
    header = []
    call_start = None
    for index, line in enumerate(lines):
        if line.strip() == "Call graph:":
            call_start = index + 1
            break
        if any(line.startswith(key) for key in HEADER_KEYS):
            header.append(line.strip())

    if call_start is None:
        raise ValueError("no 'Call graph:' section; is this a `sample` report?")

    threads = []
    current = None
    for line in lines[call_start:]:
        if line.strip().startswith("Binary Images:"):
            break
        match = THREAD_RE.match(line)
        if match and not line.lstrip().startswith("+"):
            if current:
                threads.append(current)
            current = {
                "samples": int(match.group(1)),
                "id": match.group(2),
                "label": match.group(3).strip().lstrip(":").strip(),
                "lines": [],
            }
        elif current is not None and line.strip():
            current["lines"].append(line.rstrip())

    if current:
        threads.append(current)

    for thread in threads:
        frames = []
        for line in thread["lines"]:
            frame = FRAME_RE.match(line)
            if frame:
                frames.append({"samples": int(frame.group(1)), "symbol": frame.group(2), "image": frame.group(3)})
        thread["frames"] = frames
    return header, threads


def header_value(header, key):
    for line in header:
        if line.startswith(key):
            return line[len(key) :].strip()
    return "?"


def main_label(thread):
    return f"{thread['label']} {thread['id']}".strip()


def is_main(thread):
    return "com.apple.main-thread" in thread["label"]


def leaf(thread):
    return thread["frames"][-1] if thread["frames"] else None


def chain(thread, limit=6):
    return " -> ".join(frame["symbol"] for frame in thread["frames"][-limit:])


def main():
    parser = argparse.ArgumentParser(description="Summarize a macOS `sample` report.")
    parser.add_argument("sample", help="path to sample output, e.g. /tmp/app-sample.txt")
    parser.add_argument("--top", type=int, default=8, help="non-main threads to show (default: 8)")
    args = parser.parse_args()

    path = Path(args.sample).expanduser()
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    try:
        header, threads = parse_report(text)
    except ValueError as exc:
        print(f"ERROR: {exc}", file=sys.stderr)
        return 2

    if not threads:
        print("ERROR: no threads found in the call graph.", file=sys.stderr)
        return 2

    process_line = header_value(header, "Process:")
    process_match = PROCESS_RE.search(process_line)
    process_name = process_match.group(1) if process_match else process_line
    pid = process_match.group(2) if process_match else "?"
    total = max(thread["samples"] for thread in threads)
    main_thread = next((thread for thread in threads if is_main(thread)), None)

    print("SAMPLE")
    print(f"  file: {path}")
    print(f"  process: {process_name} [{pid}]")
    print(f"  path: {header_value(header, 'Path:')}")
    print(f"  identifier: {header_value(header, 'Identifier:')}")
    print(f"  version: {header_value(header, 'Version:')}")
    print(f"  load_address: {header_value(header, 'Load Address:')}")
    print(f"  date: {header_value(header, 'Date/Time:')}")
    print(f"  total_samples_per_thread: {total}")

    main_state = "unknown"
    print("\nMAIN THREAD")
    if main_thread is None:
        print("  not identified (no com.apple.main-thread label)")
    else:
        main_leaf = leaf(main_thread)
        main_frames = main_thread["frames"][-5:]
        event_wait = any(token in frame["symbol"] for frame in main_frames for token in EVENT_TOKENS)
        main_state = "event-loop/mach_msg wait" if event_wait else "not in event loop"
        print(f"  label: {main_label(main_thread)}")
        print(f"  samples: {main_thread['samples']}/{total}")
        if main_leaf:
            print(f"  leaf: {main_leaf['symbol']} ({main_leaf['image']})")
        print(f"  chain: {chain(main_thread)}")
        print(f"  state: {main_state}")

    blocking = []
    for thread in threads:
        if thread is main_thread:
            continue
        thread_leaf = leaf(thread)
        if not thread_leaf:
            continue
        if thread["samples"] == total and thread_leaf["symbol"] in IO_LEAVES:
            blocking.append(thread)

    print("\nFULLY SAMPLED NON-MAIN THREADS")
    shown = 0
    for thread in threads:
        if thread is main_thread or thread["samples"] != total:
            continue
        thread_leaf = leaf(thread)
        if not thread_leaf:
            continue
        kind = "I/O or lock wait" if thread_leaf["symbol"] in IO_LEAVES else "not classified as blocking"
        print(f"  [{main_label(thread)}] {thread['samples']}/{total}")
        print(f"    leaf: {thread_leaf['symbol']} ({thread_leaf['image']})")
        print(f"    chain: {chain(thread)}")
        print(f"    kind: {kind}")
        shown += 1
        if shown >= max(args.top, 1):
            break
    if shown == 0:
        print("  none (no non-main thread reached the maximum sample count)")

    print("\nVERDICT")
    if main_state.startswith("event-loop") and blocking:
        print("  background-blocked: main thread is in the event loop; non-main thread(s) are 100% sampled in I/O/lock waits.")
        print("  implication: the UI may look stale, blank, or timed out, but this is not a main-thread hang.")
    elif main_state == "not in event loop":
        print("  main-thread-suspect: main thread is not in the event loop; inspect its leaf before naming a root cause.")
    elif main_state.startswith("event-loop"):
        print("  main-in-event-loop: no fully sampled non-main I/O thread found; inspect other threads or waits.")
    else:
        print("  unknown: main thread not identified; inspect the report manually.")

    print("\nNOTE")
    print("  sample shows where time was spent, not the root cause. Confirm the queue label and source line.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
