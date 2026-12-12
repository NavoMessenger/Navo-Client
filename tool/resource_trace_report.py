#!/usr/bin/env python3
"""Extract Navo's content-free Profile resource counters from a device log.

Usage: python3 tool/resource_trace_report.py profile.log --csv resources.csv
Run each repeatable workload as a separate log; this tool deliberately does
not infer a leak from RSS alone or read any non-resource log lines.
"""

import argparse
import csv
import json
from pathlib import Path


PREFIX = "[Navo][Resource] "
METRICS = (
    "rss_bytes",
    "process_threads",
    "fvp_live_players",
    "fvp_pending_native_deletes",
    "media_pending_native_releases",
    "media_sessions",
    "group_call_textures",
    "resource_runtime_active",
    "td_live_clients",
    "td_closing_clients",
    "desktop_aux_windows",
    "desktop_aux_hidden_windows",
    "dart_tgs_decode_workers",
    "flutter_image_cache_bytes",
)


def read_samples(path: Path) -> list[dict[str, int]]:
    samples = []
    with path.open(encoding="utf-8", errors="replace") as source:
        for line in source:
            marker = line.find(PREFIX)
            if marker < 0:
                continue
            try:
                raw = json.loads(line[marker + len(PREFIX) :])
            except (json.JSONDecodeError, TypeError):
                continue
            if not isinstance(raw, dict) or not isinstance(raw.get("ts_ms"), int):
                continue
            sample = {"ts_ms": raw["ts_ms"]}
            for key in METRICS:
                value = raw.get(key)
                if isinstance(value, (int, float)) and not isinstance(value, bool):
                    sample[key] = int(value)
            samples.append(sample)
    return sorted(samples, key=lambda sample: sample["ts_ms"])


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log", type=Path)
    parser.add_argument("--csv", type=Path, help="write time-series CSV")
    args = parser.parse_args()
    samples = read_samples(args.log)
    if not samples:
        print("No resource samples found. Use a Profile build with NAVO_RESOURCE_TRACE=true.")
        return 1
    if args.csv:
        with args.csv.open("w", newline="", encoding="utf-8") as target:
            writer = csv.DictWriter(target, fieldnames=("ts_ms", *METRICS))
            writer.writeheader()
            writer.writerows(samples)
    print(f"samples={len(samples)} duration_minutes={(samples[-1]['ts_ms'] - samples[0]['ts_ms']) / 60000:.1f}")
    for key in ("rss_bytes", "process_threads", "fvp_live_players", "media_sessions", "desktop_aux_windows"):
        values = [sample[key] for sample in samples if key in sample]
        if values:
            print(f"{key}: first={values[0]} last={values[-1]} peak={max(values)}")
    print("Compare equal workload phases after warm-up; retained allocator pages alone are not a leak.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
