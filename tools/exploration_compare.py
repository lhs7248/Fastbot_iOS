"""Recompute comparable metrics from two archived runs; never promote by duration alone."""
import argparse
import json
from pathlib import Path

from exploration_metrics import measure


def compare(baseline, candidate):
    left, right = baseline.get('effectiveSeconds'), candidate.get('effectiveSeconds')
    equal = bool(left and right and abs(left-right) <= 1)
    fields = ('confirmedTabs', 'coarseScenes', 'loopRatio', 'invalidRatio', 'actionsPerMinute')
    delta = {field: candidate[field]-baseline[field]
             if equal and all(type(row.get(field)) in (int, float) for row in (baseline, candidate))
             else None for field in fields}
    return dict(equalDuration=equal, delta=delta, baseline=baseline, candidate=candidate,
                releaseVerified=False)


def load(directory):
    source = json.loads((directory/'exploration/summary.json').read_text())
    result = measure(directory, source)
    report = json.loads((directory/'run-summary.json').read_text())
    result.update(run=directory.name, completed=source.get('completed'), stopReason=source.get('stopReason'),
                  native=report.get('nativeCrash', {}).get('status'),
                  performance=report.get('acceptance', {}).get('performance'))
    return result


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('candidate', type=Path)
    args = parser.parse_args()
    print(json.dumps(compare(load(args.baseline), load(args.candidate)), ensure_ascii=False, indent=2))
