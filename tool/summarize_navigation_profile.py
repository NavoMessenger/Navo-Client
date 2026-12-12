#!/usr/bin/env python3
"""Summarize only content-free [navo-navigation] Profile records."""
import argparse
import json
import math
from collections import defaultdict
from pathlib import Path

CATEGORIES = {"chat", "profile", "settings", "media", "other"}
MOTIONS = {"enter", "back", "gesture"}
OUTCOMES = {"completed", "cancelled", "removed"}
FIELDS = {
    "animation_ms", "first_frame_delay_ms", "frame_samples", "frame_budget_ms",
    "frame_build_p95_ms", "frame_raster_p95_ms", "frame_build_max_ms",
    "frame_raster_max_ms", "frame_over_budget", "frame_over_100ms",
    "settle_frame_samples", "settle_frame_build_p95_ms",
    "settle_frame_raster_p95_ms", "settle_frame_build_max_ms",
    "settle_frame_raster_max_ms", "settle_frame_over_100ms",
}


def read_records(path):
    records = []
    for line in Path(path).read_text(errors="replace").splitlines():
        if "[navo-navigation] " not in line:
            continue
        try:
            value = json.loads(line.split("[navo-navigation] ", 1)[1])
        except (ValueError, TypeError):
            continue
        if not isinstance(value, dict):
            continue
        if (value.get("category") not in CATEGORIES or value.get("motion") not in MOTIONS
                or value.get("outcome") not in OUTCOMES):
            continue
        record = {key: value[key] for key in ("category", "motion", "outcome")}
        record.update({key: number for key, number in value.items() if key in FIELDS
                       and type(number) in (int, float) and math.isfinite(number) and number >= 0})
        records.append(record)
    return records


def summarize(records):
    groups = defaultdict(list)
    for record in records:
        groups[(record["category"], record["motion"], record["outcome"])].append(record)
    result = []
    for (category, motion, outcome), rows in sorted(groups.items()):
        count = sum(row.get("frame_samples", 0) for row in rows)
        measured = [row for row in rows if row.get("frame_samples", 0) > 0]
        def maximum(field):
            return max((row[field] for row in rows if field in row), default=None)
        complete = len(measured) == len(rows) and bool(measured)
        p95_ok = complete and all(
            "frame_budget_ms" in row and "frame_build_p95_ms" in row and "frame_raster_p95_ms" in row
            and row["frame_build_p95_ms"] <= row["frame_budget_ms"]
            and row["frame_raster_p95_ms"] <= row["frame_budget_ms"] for row in measured)
        max_ok = complete and all(
            "frame_build_max_ms" in row and "frame_raster_max_ms" in row
            and row["frame_build_max_ms"] <= 100 and row["frame_raster_max_ms"] <= 100 for row in measured)
        result.append({
            "category": category, "motion": motion, "outcome": outcome,
            "navigation_count": len(rows), "frame_samples": count,
            "over_budget_percent": round(100 * sum(row.get("frame_over_budget", 0) for row in rows) / count, 2) if count else None,
            # These are worst per-navigation P95s, not a pooled sample P95.
            "worst_navigation_build_p95_ms": maximum("frame_build_p95_ms"),
            "worst_navigation_raster_p95_ms": maximum("frame_raster_p95_ms"),
            "build_max_ms": maximum("frame_build_max_ms"),
            "raster_max_ms": maximum("frame_raster_max_ms"),
            "first_frame_delay_max_ms": maximum("first_frame_delay_ms"),
            "settle_build_max_ms": maximum("settle_frame_build_max_ms"),
            "settle_raster_max_ms": maximum("settle_frame_raster_max_ms"),
            "measured": complete, "p95_within_frame_budget": p95_ok,
            "no_frame_over_100ms": max_ok,
        })
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("log")
    parser.add_argument("--baseline")
    parser.add_argument("--output")
    args = parser.parse_args()
    records = read_records(args.log)
    if not records:
        parser.exit(2, "No navigation Profile samples found; performance acceptance is unmeasured.\n")
    result = {"current": summarize(records)}
    if args.baseline:
        baseline = read_records(args.baseline)
        if not baseline:
            parser.exit(2, "Baseline has no navigation Profile samples.\n")
        result["baseline"] = summarize(baseline)
    output = json.dumps(result, indent=2, ensure_ascii=False) + "\n"
    if args.output:
        Path(args.output).write_text(output)
    else:
        print(output, end="")


if __name__ == "__main__":
    main()
