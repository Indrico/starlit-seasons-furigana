"""Summarize PresentMon --v1_metrics CSVs without exposing raw process data."""
import argparse
import csv
import json
import math
from pathlib import Path
from statistics import median


SLOW_MS = 1000 / 30


def summarize(path):
    values = []
    gpu = {'over_33ms': [], 'other': []}
    with Path(path).open(newline='', encoding='utf-8-sig') as stream:
        for row in csv.DictReader(stream):
            interval = float(row['msBetweenPresents'])
            if not interval > 0:
                continue
            values.append(interval)
            # Keep the frame even when GPU tracking is absent or unavailable.
            # Same-row GPU time is descriptive, not a cause of the interval.
            try:
                active = float(row.get('msGPUActive') or 'nan')
            except ValueError:
                continue
            if math.isfinite(active) and active >= 0:
                gpu['over_33ms' if interval > SLOW_MS else 'other'].append(active)
    if not values:
        raise ValueError(f'No positive frame intervals: {path}')
    values.sort()

    def percentile(p):
        return round(values[max(0, math.ceil(len(values) * p) - 1)], 3)

    result = {'capture': Path(path).name, 'frames': len(values),
              'p50_ms': percentile(.5), 'p95_ms': percentile(.95),
              'p99_ms': percentile(.99), 'max_ms': round(values[-1], 3),
              'over_33ms': sum(value > SLOW_MS for value in values),
              'over_50ms': sum(value > 50 for value in values)}
    if any(gpu.values()):
        result['gpu_active'] = {
            name: {'samples': len(group), 'median_ms': round(median(group), 3) if group else None}
            for name, group in gpu.items()
        }
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('captures', nargs='+', type=Path)
    args = parser.parse_args()
    print(json.dumps([summarize(path) for path in args.captures], indent=2))
