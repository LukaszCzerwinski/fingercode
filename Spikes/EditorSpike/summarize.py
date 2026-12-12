"""Summarises results/raw.tsv: median over runs for every RESULT key, per candidate."""
import statistics
import sys
from collections import defaultdict

values = defaultdict(list)
units = {}
notes = []
for line in open(sys.argv[1], encoding="utf-8"):
    parts = line.rstrip("\n").split("\t")
    if len(parts) >= 6 and parts[1] == "RESULT":
        label, _, candidate, key, value, unit = parts[:6]
        if label == "init-path":
            key = "INIT-PATH " + key
        values[(key, candidate)].append(float(value))
        units[key] = unit
    elif len(parts) >= 4 and parts[1] == "NOTE" and (parts[3].startswith("check") or parts[3].startswith("language ")):
        notes.append(f"{parts[2]}  {parts[3]}")

keys = sorted({key for key, _ in values})
print(f"{'key':74} {'unit':6} {'A median':>10} {'A range':>19} {'B median':>10} {'B range':>19}  n")
for key in keys:
    row = f"{key:74} {units[key]:6}"
    count = 0
    for candidate in ("A", "B"):
        samples = values.get((key, candidate), [])
        count = max(count, len(samples))
        if samples:
            row += f" {statistics.median(samples):10.2f} {min(samples):9.2f}-{max(samples):<9.2f}"
        else:
            row += f" {'-':>10} {'':19}"
    print(row + f"  {count}")
print()
for note in notes:
    print(note)
