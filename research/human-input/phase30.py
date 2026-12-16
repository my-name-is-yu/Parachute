import argparse
from collections import Counter, defaultdict
from dataclasses import dataclass
import json
import math
from statistics import median


NEXT = "next-released"
TARGETS = {"first": (16, 0), "motion": (16, 1), "second": (13, 5), "next": (29, 0)}


@dataclass
class Case:
    arm: str
    trial: int
    gesture: tuple
    samples: dict
    edges: dict
    timing: dict

    def history(self, time):
        return tuple(step for step, (_, tap) in sorted(self.edges.items(), key=lambda item: item[1][1])
                     if tap < time)


def cases(path, ordinal_offset=0):
    trials = defaultdict(list)
    with open(path) as log:
        for line in log:
            row = json.loads(line)
            if "-phase29-timing-text-human-" in row["mode"]:
                trials[row["mode"].split("-text-human-")[1], row["trial"] + ordinal_offset].append(row)
    for (arm, trial), rows in trials.items():
        if not any(r["kind"] == "summary" and r["status"] == 0 and r["normalRestore"] for r in rows):
            raise ValueError(f"{path}: incomplete {arm} trial {trial}")
        sent = [r for r in rows if r["kind"] == "phase29-a" and r["type"] in (1, 2, 6)]
        taps = [r for r in rows if r["kind"] == "drag-trace-event" and r["tap"] == 2]
        if len(sent) != len(taps) or any(
            s["type"] != t["type"] or s["clickCount"] != t["clickCount"]
            or math.dist(s["point"], t["point"]) > .05 or s["sendNs"] > t["ns"]
            for s, t in zip(sent, taps)
        ):
            raise ValueError(f"{path}: no one-to-one ordered tap match for {arm} trial {trial}")
        arrival = {s["ns"]: t["ns"] for s, t in zip(sent, taps)}
        start = None
        for index, row in enumerate(rows):
            if row["kind"] == "phase29-case":
                start = index
            elif row["kind"] == "phase29-case-end":
                gesture = rows[start]["double"], rows[start]["movement"]
                segment = rows[start:index]
                edges = {r["step"]: (r["sendNs"], arrival[r["ns"]]) for r in segment if r["ns"] in arrival
                         and not r["step"].startswith("reset")}
                samples = {}
                previous = rows[start]["ns"]
                for item in segment:
                    if item["kind"] == "phase29-ax":
                        value = tuple(item["range"]) if item["range"] else None
                        samples[item["step"]] = value, previous, item["ns"]
                    if item["kind"] in ("phase29-a", "phase29-b", "phase29-ax"):
                        previous = item["ns"]
                if not all(value is not None for value, _, _ in samples.values()) or NEXT not in samples:
                    raise ValueError(f"{path}: unreadable AX sample for {arm} trial {trial}: {gesture}")
                timing = {step: (tap - post) / 1e6 for step, (post, tap) in edges.items()}
                yield Case(arm, trial, gesture, samples, edges, timing)


def window(case, step):
    value, before, after = case.samples[step]
    return value, case.history(before), case.history(after)


def variants(solo):
    observed = defaultdict(set)
    for case in solo:
        for step in case.samples:
            value, lower, upper = window(case, step)
            if lower == upper:
                observed[case.gesture, lower].add(value)
    return observed


def classify(case, control, observed, scheduled):
    differences = []
    for step, (value, _, _) in case.samples.items():
        expected = control.samples[step][0]
        if value == expected:
            continue
        value, early, late = window(case, step)
        _, solo_early, solo_late = window(control, step)
        if early != late or solo_early != solo_late:
            if value in scheduled[case.gesture, step]:
                reason = "nominal-solo-variance-prefix-uncertain"
            else:
                reason = "AX-window-crosses-tap"
        elif value not in observed[case.gesture, late]:
            reason = ("no-solo-sample-at-prefix" if not observed[case.gesture, late]
                      else "outside-sampled-solo-range")
        elif late != solo_late:
            reason = "same-prefix-solo-match"
        else:
            reason = "same-prefix-solo-variance"
        differences.append((step, reason, value, late, expected, solo_late))
    return differences


def first_seen(case, target, trigger, stop):
    if trigger not in case.edges:
        return None
    post, tap = case.edges[trigger]
    until = case.edges[stop][1] if stop else math.inf
    previous_absent = None
    for value, before, after in case.samples.values():
        if before >= tap and after < until and value == target:
            if previous_absent is None:
                return None
            return max(0, previous_absent - tap) / 1e6, (after - tap) / 1e6, (after - post) / 1e6
        if after < until and value != target:
            previous_absent = before
    return None


def latency(cases_by_arm):
    stages = (
        ("first", "first-down", "first-move", lambda c: "first-move" in c.edges),
        ("first", "first-down", "second-down", lambda c: c.gesture == (True, 0)),
        ("first", "first-down", "next-down", lambda c: c.gesture == (False, 0)),
        ("motion", "first-move", "second-down", lambda c: c.gesture[0] and c.gesture[1] != 0),
        ("motion", "first-move", "next-down", lambda c: not c.gesture[0] and c.gesture[1] != 0),
        ("second", "second-down", "next-down", lambda c: c.gesture[0]),
        ("next", "next-down", None, lambda c: True),
    )
    for arm, group in cases_by_arm.items():
        print("latency", arm)
        for description, event in (("all edges", None), ("next-down", "next-down"), ("second-down", "second-down")):
            values = [delay for c in group for step, delay in c.timing.items() if event in (None, step)]
            if values:
                print(f"  post to PID {description}: n={len(values)} median={median(values):.1f} "
                      f"range={min(values):.1f}–{max(values):.1f} ms; >=50ms={sum(v >= 50 for v in values)}")
        for name in TARGETS:
            attempts = [first_seen(c, TARGETS[name], trigger, stop) for n, trigger, stop, eligible in stages
                        if n == name for c in group if eligible(c)]
            values = [value for value in attempts if value is not None]
            if values:
                lower, upper, post_upper = zip(*values)
                print(f"  {name} AX transition: {len(values)}/{len(attempts)} observed; "
                      f"PID-to-AX median interval=[{median(lower):.1f}, {median(upper):.1f}] ms, "
                      f"post-to-AX median upper bound={median(post_upper):.1f} ms")


def main():
    parser = argparse.ArgumentParser(description="Compare TextEdit AX samples by tagged PID arrival.")
    parser.add_argument("matrix", help="original Phase 29 matrix JSONL")
    parser.add_argument("solo", help="six additional solo repetitions as JSONL")
    args = parser.parse_args()
    original = list(cases(args.matrix))
    solo = [c for c in original if c.arm == "solo"] + list(cases(args.solo, ordinal_offset=3))
    if set(Counter(c.gesture for c in solo).values()) != {9}:
        raise ValueError("expected nine solo repetitions per gesture")
    observed = variants(solo)
    scheduled = defaultdict(set)
    for case in solo:
        for step, (value, _, _) in case.samples.items():
            scheduled[case.gesture, step].add(value)
    controls = {(c.gesture, c.trial): c for c in solo if c.trial <= 3}
    by_arm = {"solo": solo}
    for arm in ("held", "inside", "between"):
        by_arm[arm] = [c for c in original if c.arm == arm]
    print("solo repeats", sorted(Counter(c.gesture for c in solo).items()))
    for gesture in sorted({c.gesture for c in solo}):
        group = [c for c in solo if c.gesture == gesture]
        print("solo", gesture, "nominal AX ranges",
              {step: dict(Counter(c.samples[step][0] for c in group)) for step in group[0].samples})

    categories = Counter()
    for arm in ("held", "inside", "between"):
        for case in by_arm[arm]:
            control = controls[case.gesture, case.trial]
            diffs = classify(case, control, observed, scheduled)
            if not diffs:
                continue
            if case.samples[NEXT][0] != control.samples[NEXT][0]:
                for diff in diffs:
                    if diff[0] == NEXT:
                        print("different follow-up endpoint", arm, case.trial, case.gesture, diff,
                              f"PID delay={case.timing['next-down']:.1f} ms")
                continue
            reasons = {diff[1] for diff in diffs}
            matched = {"same-prefix-solo-match", "same-prefix-solo-variance",
                       "nominal-solo-variance-prefix-uncertain"}
            category = ("timing-only-compatible" if reasons == {"same-prefix-solo-match"}
                        else "within-solo-variance" if reasons <= matched else "undetermined")
            categories[category] += 1
            print("original difference", arm, case.trial, case.gesture, category, diffs)
    print("original difference totals:", dict(categories))
    for arm, group in by_arm.items():
        misses = [c for c in group if c.samples[NEXT][0] != TARGETS["next"]]
        for c in misses:
            value, _, sample = c.samples[NEXT]
            post, tap = c.edges["next-down"]
            print(f"next caret not observed: {arm} {c.trial} {c.gesture} {value}; "
                  f"AX log {(sample-post)/1e6:.1f} ms; PID callback {(tap-post)/1e6:.1f} ms after post")
    latency(by_arm)


if __name__ == "__main__":
    main()
