import argparse
from collections import defaultdict
import json
from pathlib import Path
from statistics import median

EXPECTED = {"click": [1, 2], "drag": [1, 6, 6, 2], "scroll": [22], "key": [10, 11], "text": [1, 2, 10, 11]}


def report(folder):
    groups = defaultdict(list)
    for path in sorted(folder.glob("*/result.json")):
        groups[path.parent.name.rsplit("-", 1)[0]].append(json.loads(path.read_text()))
    print(folder)
    for case, data in groups.items():
        usable = [r for r in data if not r.get("setupFailure")]
        operation = case.rsplit("-", 1)[-1]
        expected = EXPECTED.get(operation)
        latency = [r["effectMs"] for r in usable if r.get("effectMs") is not None]
        def complete(row, name):
            return [t for t in row.get(name, []) if t in EXPECTED[operation]] == expected
        observed = lambda name: sum(complete(r, name) for r in usable)
        print(case, f"usable={len(usable)}/{len(data)}",
              f"activated={sum(r.get('activated', False) for r in usable)}",
              f"key={sum(r.get('proxyKey', False) for r in usable)}",
              f"blur={sum(r.get('aBlur', False) for r in usable)}",
              f"front={sum(r.get('changed', {}).get('front', False) or r.get('frontChanged', False) for r in usable)}",
              f"cursor={sum(any(r.get('changed', {}).get(v, False) for v in ('x', 'y')) or r.get('cursorChanged', False) for r in usable)}",
              f"effects={sum(bool(r.get('effects')) for r in usable)}",
              f"fixture/window/view={observed('fixture')}/{observed('window')}/{observed('surface')}" if expected else "",
              f"latency_ms_p50={median(latency):.1f}" if latency else "",
              "focus-return-ms=" + str([round(r["restoredMs"], 1) for r in usable if r.get("restoredMs") is not None]),
              "status=" + str([r.get("setupFailure", r.get("status")) for r in data]))


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("folders", type=Path, nargs="+")
    for folder in parser.parse_args().folders:
        report(folder)
