import argparse
import collections
import json
import pathlib


parser = argparse.ArgumentParser()
parser.add_argument("summaries", nargs="+", type=pathlib.Path)
args = parser.parse_args()
groups = collections.defaultdict(list)
for file in args.summaries:
    for line in file.read_text().splitlines():
        r = json.loads(line)
        groups[(file.parent.name, r["phase"], r["mode"], r["method"], r["case"])].append(r)
print("| 証拠 | Aの段階 | PID | 方式 | 試行 | Bの成功 C/S/T | 同時合格 | 前面・順序 / ポインタ / Aフォーカス 最大ms |")
print("|---|---|---|---|---|---|---|---|")
for (source, phase, mode, method, case), rows in groups.items():
    total = len(rows)
    ops = " / ".join(str(sum(row["b"].get(op, False) for row in rows))
                     if op in rows[0]["b"] else "—" for op in ("click", "scroll", "text"))
    maximum = " / ".join(f"{max(row[field] for row in rows):.1f}" for field in
                         ("max_front_or_z_ms", "max_pointer_ms", "max_focus_ms"))
    evidence = f"[{source}](evidence/{source}/summary.jsonl)"
    full = f'{sum(row["pass"] for row in rows)}/{total}'
    print(f"| {evidence} | {phase} | {mode} | {method} | {case} n={total} | {ops} | {full} | {maximum} |")
