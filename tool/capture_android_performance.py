#!/usr/bin/env python3
"""Collect local, scenario-labelled Android performance evidence without changing app settings.

Use Profile for attribution and Release for acceptance. No install, cache clear,
logcat dump, account data, or system tuning. Requires an already connected device.
"""
import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import re
import subprocess
import sys
import time
import uuid

SCENARIOS = (
    'listIdle', 'settingsIdle', 'textChatIdle', 'chatScroll', 'animatedChat',
    'composer', 'glassWallpaper', 'mediaReturnIdle', 'backgroundResume', 'mixed',
)


def trace_config(seconds):
    return f'''duration_ms: {seconds * 1000}
buffers {{ size_kb: 32768 fill_policy: RING_BUFFER }}
write_into_file: true
file_write_period_ms: 5000
max_file_size_bytes: 536870912
data_sources {{ config {{ name: "linux.ftrace" ftrace_config {{
  ftrace_events: "sched/sched_switch"
  ftrace_events: "sched/sched_waking"
  ftrace_events: "power/cpu_frequency"
  ftrace_events: "power/cpu_idle"
  atrace_categories: "gfx"
  atrace_categories: "view"
  atrace_categories: "dalvik"
  atrace_apps: "im.navo.app"
}} }} }}
data_sources {{ config {{ name: "linux.process_stats" process_stats_config {{
  scan_all_processes_on_start: true
  proc_stats_poll_ms: 1000
}} }} }}
data_sources {{ config {{ name: "android.surfaceflinger.frametimeline" }} }}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--device', help='ADB device identifier; required if several are connected')
    parser.add_argument('--scenario', choices=SCENARIOS, required=True)
    parser.add_argument('--run', choices=('baseline', 'optimized'), required=True)
    parser.add_argument('--mode', choices=('profile', 'release'), required=True)
    parser.add_argument('--duration', type=int, default=60)
    parser.add_argument('--output', type=Path, required=True, help='A new local output directory')
    parser.add_argument('--conditions', default='', help='Brightness/network/ambient temperature and cache state; no credentials')
    args = parser.parse_args()
    if not 10 <= args.duration <= 1800:
        parser.error('--duration must be between 10 and 1800 seconds')
    devices = subprocess.run(['adb', 'devices'], capture_output=True, text=True, check=True)
    connected = [line.split()[0] for line in devices.stdout.splitlines()[1:]
                 if line.strip().endswith('\tdevice')]
    if args.device:
        if args.device not in connected:
            parser.error('Selected device is not connected and authorized')
        device = args.device
    elif len(connected) == 1:
        device = connected[0]
    else:
        parser.error('Connect one authorized Android device or select it with --device')
    adb = ['adb', '-s', device]

    def read(*command):
        try:
            result = subprocess.run(adb + ['shell', *command], capture_output=True,
                                    text=True, timeout=15)
            return result.stdout.strip() if result.returncode == 0 else None
        except subprocess.TimeoutExpired:
            return None

    initial_pid = read('pidof', 'im.navo.app')
    if not initial_pid:
        parser.error('Start Navo and prepare the scenario before collecting')
    args.output.mkdir(parents=True, exist_ok=False)
    config = trace_config(args.duration)
    (args.output / 'trace.pbtx').write_text(config)
    metadata = {
        'scenario': args.scenario, 'run': args.run, 'build_mode_label': args.mode,
        'duration_seconds': args.duration, 'conditions': args.conditions,
        'started_utc': datetime.now(timezone.utc).isoformat(),
        'device_model': read('getprop', 'ro.product.model'),
        'android_release': read('getprop', 'ro.build.version.release'),
        'android_sdk': read('getprop', 'ro.build.version.sdk'),
        'build_fingerprint': read('getprop', 'ro.build.fingerprint'),
        'package_version': None,
        'screen_brightness': read('settings', 'get', 'system', 'screen_brightness'),
        'peak_refresh_setting': read('settings', 'get', 'system', 'peak_refresh_rate'),
        'complete': False,
        'app_process_changed': False,
    }
    package = read('dumpsys', 'package', 'im.navo.app') or ''
    version = re.search(r'versionName=(\S+)', package)
    metadata['package_version'] = version.group(1) if version else None
    remote = f'/data/misc/perfetto-traces/navo-{uuid.uuid4().hex}.pftrace'
    manifest = args.output / 'manifest.json'

    def save_manifest():
        manifest.write_text(json.dumps(metadata, indent=2, ensure_ascii=False) + '\n')

    def sample():
        record = {'at_utc': datetime.now(timezone.utc).isoformat()}
        if read('pidof', 'im.navo.app') != initial_pid:
            metadata['app_process_changed'] = True
        battery = read('dumpsys', 'battery') or ''
        for key in ('level', 'temperature', 'voltage', 'AC powered', 'USB powered', 'Wireless powered'):
            value = re.search(r'^\s*' + re.escape(key) + r':\s*(\S+)', battery, re.M)
            record['battery_' + key.replace(' ', '_')] = value.group(1) if value else None
        thermal = read('dumpsys', 'thermalservice') or ''
        status = re.search(r'Thermal Status:\s*(\d+)', thermal)
        record['thermal_status'] = int(status.group(1)) if status else None
        memory = read('dumpsys', 'meminfo', 'im.navo.app') or ''
        for key in ('TOTAL PSS', 'TOTAL RSS'):
            value = re.search(re.escape(key) + r':\s*(\d+)', memory)
            record[key.lower().replace(' ', '_') + '_kb'] = int(value.group(1)) if value else None
        cpu = read('dumpsys', 'cpuinfo') or ''
        match = re.search(r'^\s*([\d.]+)%\s+\d+/im\.navo\.app:', cpu, re.M)
        record['app_cpu_percent'] = float(match.group(1)) if match else None
        with (args.output / 'samples.jsonl').open('a') as output:
            output.write(json.dumps(record) + '\n')

    save_manifest()
    started = time.monotonic()
    process = None
    try:
        with (args.output / 'perfetto.log').open('w') as log:
            process = subprocess.Popen(adb + ['shell', 'perfetto', '--txt', '-c', '-', '-o', remote],
                                       stdin=subprocess.PIPE, stdout=log, stderr=log, text=True)
            process.stdin.write(config)
            process.stdin.close()
            print('Recording; perform the selected scenario on the phone.', flush=True)
            sample()
            while process.poll() is None:
                if time.monotonic() - started > args.duration + 60:
                    raise TimeoutError('Perfetto did not finish within the capture deadline')
                time.sleep(1)
                if int(time.monotonic() - started) // 10 > metadata.get('sample_window', 0):
                    metadata['sample_window'] = int(time.monotonic() - started) // 10
                    sample()
            sample()
        if process.returncode != 0:
            raise RuntimeError('Perfetto failed; inspect the local perfetto.log')
        subprocess.run(adb + ['pull', remote, str(args.output / 'trace.pftrace')], check=True)
        metadata['trace_collected'] = (args.output / 'trace.pftrace').stat().st_size > 0
        metadata['complete'] = (metadata['trace_collected'] and
                                time.monotonic() - started >= args.duration - 2 and
                                not metadata['app_process_changed'])
        metadata['acceptance_passed'] = False  # Collection alone is never acceptance.
        print('Collected. Check trace duration, dropped events and available data sources before comparing.')
    except (KeyboardInterrupt, RuntimeError, TimeoutError, subprocess.SubprocessError) as error:
        metadata['error'] = type(error).__name__
        raise
    finally:
        if process is not None and process.poll() is None:
            process.terminate()
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
        metadata['elapsed_seconds'] = round(time.monotonic() - started, 2)
        metadata['ended_utc'] = datetime.now(timezone.utc).isoformat()
        save_manifest()
        # Remove only this invocation's uniquely named trace; retain host evidence.
        subprocess.run(adb + ['shell', 'rm', '-f', remote], capture_output=True, timeout=10)


if __name__ == '__main__':
    try:
        main()
    except (OSError, subprocess.SubprocessError, RuntimeError, TimeoutError) as error:
        print(f'Capture failed: {type(error).__name__}', file=sys.stderr)
        sys.exit(1)
