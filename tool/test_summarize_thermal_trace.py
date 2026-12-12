import json
import tempfile
import unittest
from pathlib import Path
from summarize_thermal_trace import summarize

class ThermalSummaryTest(unittest.TestCase):
    def test_whitelist_intervals_and_unknown_temperature(self):
        row = {'work_schema': 1, 'work_run': 'baseline', 'work_scenario': 'listIdle',
               'work_interval_ms': 10000, 'work_videoReads_delta': 20,
               'work_videoPrepareEndOfStream_delta': 2,
               'work_nativeFrameCopy_skipped_delta': 30,
               'work_tgsPictureReuses_delta': 40,
               'work_device_model': 'iPhone11,6', 'thermal_status': 'nominal',
               'secret': 'chat text', 'work_path': '/secret/path'}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'trace.log'
            path.write_text('ordinary private log\n[thermal] '+json.dumps(row)+'\n[thermal] '+json.dumps({**row, 'work_interval_ms': 0})+'\n')
            report = summarize([path])
        self.assertEqual(report['groups'][0]['per_second']['videoReads'], 2)
        self.assertEqual(report['groups'][0]['totals']['videoPrepareEndOfStream'], 2)
        self.assertEqual(report['groups'][0]['totals']['nativeFrameCopy_skipped'], 30)
        self.assertEqual(report['groups'][0]['totals']['tgsPictureReuses'], 40)
        self.assertEqual(report['ignored_samples'], 1)
        self.assertNotIn('secret', json.dumps(report))
        self.assertEqual(report['groups'][0]['acceptance'], 'pending_device_cpu_gpu_and_visual_review')

    def test_unspecified_run_is_reported_but_never_paired(self):
        row = {'work_schema': 1, 'work_run': 'unspecified',
               'work_scenario': 'unspecified', 'work_interval_ms': 10000,
               'work_videoPrepareEndOfStream_delta': 3}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'trace.log'
            path.write_text('[thermal] '+json.dumps(row)+'\n')
            report = summarize([path], scenario='listIdle')
        self.assertEqual(report['groups'][0]['work_run'], 'unspecified')
        self.assertEqual(report['groups'][0]['totals']['videoPrepareEndOfStream'], 3)
        self.assertEqual(report['comparisons'], [])

    def test_comparisons_pair_only_matching_metadata_and_are_work_rates(self):
        row = {'work_schema': 1, 'work_run': 'baseline', 'work_scenario': 'listIdle',
               'work_interval_ms': 10000, 'work_videoImages_delta': 40,
               'work_device_model': 'iPhone11,6', 'work_os_version': '18.7.10',
               'work_revision': 'abcdef0', 'work_version': '4.3.2+432'}
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'trace.log'
            rows = [row, {**row, 'work_run': 'optimized', 'work_videoImages_delta': 10},
                    {**row, 'work_run': 'optimized', 'work_device_model': 'different'}]
            path.write_text(''.join('[thermal] '+json.dumps(value)+'\n' for value in rows))
            report = summarize([path])
        self.assertEqual(len(report['comparisons']), 1)
        comparison = report['comparisons'][0]['rate_changes']['videoImages']
        self.assertEqual(comparison['change_percent'], -75)
        self.assertNotIn('temperature', comparison)

if __name__ == '__main__':
    unittest.main()
