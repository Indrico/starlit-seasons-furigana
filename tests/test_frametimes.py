"""Synthetic PresentMon v1 captures for the aggregate performance report."""
import tempfile
import unittest
from pathlib import Path

from tools.summarize_frametimes import summarize


class FrameTimeTests(unittest.TestCase):
    def report(self, csv_text):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / 'sample.csv'
            path.write_text(csv_text, encoding='utf-8-sig')
            return summarize(path)

    def test_original_output_without_gpu_column(self):
        result = self.report('msBetweenPresents\n0\n-10\n60\n10\n50\n35\n')
        self.assertEqual(result, {
            'capture': 'sample.csv', 'frames': 4, 'p50_ms': 35, 'p95_ms': 60,
            'p99_ms': 60, 'max_ms': 60, 'over_33ms': 3, 'over_50ms': 1,
        })

    def test_gpu_groups_use_same_frame_and_unrounded_threshold(self):
        result = self.report(
            'msBetweenPresents,msGPUActive\n'
            '34,35\n0,100\n33.3333,6\n33.3334,37\n12,0\n-5,100\n')
        self.assertEqual(result['frames'], 4)
        self.assertEqual(result['over_33ms'], 2)
        self.assertEqual(result['gpu_active'], {
            'over_33ms': {'samples': 2, 'median_ms': 36},
            'other': {'samples': 2, 'median_ms': 3},
        })

    def test_missing_gpu_values_do_not_discard_frame_intervals(self):
        result = self.report(
            'msBetweenPresents,msGPUActive\n'
            '7,3.12349\n55,NA\n89,-1\n100,\n40,inf\n45,NaN\n')
        self.assertEqual(result['frames'], 6)
        self.assertEqual(result['over_33ms'], 5)
        self.assertEqual(result['max_ms'], 100)
        self.assertEqual(result['gpu_active'], {
            'over_33ms': {'samples': 0, 'median_ms': None},
            'other': {'samples': 1, 'median_ms': 3.123},
        })

    def test_empty_capture_still_rejected(self):
        with self.assertRaisesRegex(ValueError, 'No positive frame intervals'):
            self.report('msBetweenPresents,msGPUActive\n0,99\n')


if __name__ == '__main__':
    unittest.main()
