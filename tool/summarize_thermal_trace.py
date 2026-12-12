#!/usr/bin/env python3
"""Summarize content-free [thermal] lines; no temperature or power inference."""
import argparse
import collections
import json
import math
import re
from pathlib import Path

SCENARIOS = ('listIdle', 'settingsIdle', 'textChatIdle', 'animatedChatIdle',
             'mediaReturnIdle', 'backgroundResume', 'unspecified')
COUNTERS = ('clockWakeups clockDeliveries clockCallbacks videoScans videoReads '
            'videoNewFrames videoDuplicateFrames videoImages videoNotifications '
            'videoPrepares videoPrepareFailures videoTailRetries videoTailRecoveries videoPrepareGenericErrors videoPrepareOutOfRange '
            'videoPrepareEndOfStream videoPrepareInvalidMetadata videoPrepareOtherErrors '
            'videoPrepareTailErrors videoPrepareInteriorErrors videoReadTimeouts videoInvalidFrames '
            'videoOperationTimeouts videoImageFailures videoUnavailableFrames videoOtherFailures '
            'videoReleases videoStateWrites videoDuplicateStateWritesAvoided '
            'nativeFrameCopy_observed nativeFrameCopy_skipped nativeFrameCopy_converted nativeFrameCopy_reads '
            'tgsPictureRecords tgsPictureReuses tgsProgressCalls tgsProgressCallsAvoided tgsHistoryModelUpdatesAvoided chatListResorts chatListNotifications chatListBuilds chatRowBuilds '
            'tgsPaintNotifications tiltEvents tiltNotifications warmupStarts warmupCancelled '
            'tdMediaRequests tdHistoryRequests tdMaintenanceRequests tdUserRequests').split()
THERMAL = {'nominal', 'fair', 'serious', 'critical', 'none', 'light', 'moderate',
           'severe', 'emergency', 'shutdown', 'unknown'}
META = ('work_run', 'work_scenario', 'work_device_model', 'work_os_version',
        'work_version', 'work_revision')
SAFE_LABEL = re.compile(r'[a-zA-Z0-9 .,_()+-]{1,80}\Z')


def label(value):
    return value if isinstance(value, str) and SAFE_LABEL.fullmatch(value) else 'unknown'


def number(value):
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value) and value >= 0


def summarize(paths, scenario=None):
    groups = {}
    ignored = 0
    for path in paths:
        with Path(path).open(errors='replace') as stream:
            for line in stream:
                marker = line.find('[thermal] ')
                if marker < 0:
                    continue
                try:
                    data = json.loads(line[marker + len('[thermal] '):])
                except (ValueError, TypeError):
                    ignored += 1
                    continue
                if not isinstance(data, dict) or data.get('work_schema') != 1:
                    ignored += 1
                    continue
                interval = data.get('work_interval_ms')
                # First sample covers startup; suspended/disconnected intervals
                # are never mistaken for a continuous foreground measurement.
                if not number(interval) or not 0 < interval <= 30000:
                    ignored += 1
                    continue
                run = data.get('work_run')
                if run not in ('baseline', 'optimized', 'unspecified'):
                    ignored += 1
                    continue
                recorded_scenario = data.get('work_scenario')
                if recorded_scenario not in SCENARIOS:
                    ignored += 1
                    continue
                selected_scenario = scenario or recorded_scenario
                meta = {key: label(data.get(key)) for key in META}
                meta['work_scenario'] = selected_scenario
                key = tuple(meta.items())
                group = groups.setdefault(key, {
                    **meta, 'samples': 0, 'seconds': 0, 'thermal_states': collections.Counter(),
                    'totals': collections.Counter(), 'pages': collections.Counter(),
                    'frame_count': 0, 'background_samples': 0,
                })
                group['samples'] += 1
                group['seconds'] += interval / 1000
                state = data.get('thermal_status', 'unknown')
                group['thermal_states'][state if state in THERMAL else 'unknown'] += 1
                page = data.get('work_page', 'other')
                group['pages'][page if page in ('chat', 'settings', 'profile', 'media', 'other') else 'other'] += 1
                if data.get('work_lifecycle') not in ('resumed', 'inactive'):
                    group['background_samples'] += 1
                for counter in COUNTERS:
                    value = data.get(f'work_{counter}_delta')
                    if number(value):
                        group['totals'][counter] += value
                if number(data.get('frame_count')):
                    group['frame_count'] += data['frame_count']
    rows = []
    for group in groups.values():
        group['per_second'] = {key: round(value / group['seconds'], 3)
                               for key, value in group['totals'].items()}
        group['acceptance'] = 'pending_device_cpu_gpu_and_visual_review'
        rows.append(group)
    pairs = {}
    for row in rows:
        if row['work_run'] not in ('baseline', 'optimized'):
            continue
        identity = tuple((key, row[key]) for key in META if key != 'work_run')
        pairs.setdefault(identity, {})[row['work_run']] = row
    comparisons = []
    for identity, pair in pairs.items():
        if set(pair) != {'baseline', 'optimized'}:
            continue
        before, after = pair['baseline']['per_second'], pair['optimized']['per_second']
        comparisons.append({
            **dict(identity),
            'rate_changes': {
                counter: {
                    'baseline_per_second': before[counter],
                    'optimized_per_second': after[counter],
                    'change_percent': round((after[counter] / before[counter] - 1) * 100, 2)
                                      if before[counter] else (0 if after[counter] == 0 else None),
                } for counter in COUNTERS if counter in before and counter in after
            },
            'acceptance': 'pending_device_cpu_gpu_and_visual_review',
        })
    return {'schema': 1, 'ignored_samples': ignored, 'groups': rows, 'comparisons': comparisons,
            'note': 'Thermal states are OS labels, not temperatures; request counts are API entries, not network bytes.'}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('logs', nargs='+')
    parser.add_argument('--scenario', choices=SCENARIOS,
                        help='Operator-assigned scenario for separately captured scenario logs.')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    report = summarize(args.logs, args.scenario)
    if not report['groups']:
        parser.exit(2, 'No valid interval samples. Use a NAVO_THERMAL_TRACE Profile build and capture at least two samples.\n')
    rendered = json.dumps(report, ensure_ascii=False, indent=2) + '\n'
    if args.output:
        args.output.write_text(rendered)
    else:
        print(rendered, end='')


if __name__ == '__main__':
    main()
