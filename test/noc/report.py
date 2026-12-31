#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Summarise results/faults_*.csv."""
import collections
import csv
from pathlib import Path

for check, name in ((1, "CRC and sequence bit on"), (0, "control: checks off")):
    rows = [r for f in sorted((Path(__file__).parent / "results").glob(f"faults_{check}_*.csv"))
            for r in csv.DictReader(open(f))]
    if not rows:
        continue
    print(f"\n{name}: {len(rows)} faults")
    cls = ["MASKED", "RECOVERED", "CORRUPTED", "LOST"]
    t = collections.Counter((r["line"], r["result"]) for r in rows)
    for ln in ("TD", "CK", "FRM"):
        print(f"  {ln:4}" + "".join(f"{c} {t[ln, c]:4}   " for c in cls))
    if not check:      # the model predicts wire damage, not what a fabric does with bad flits
        continue
    m = collections.Counter("uncertain" if r["model"] == "UNCERTAIN" else
                            "agree" if r["model"] == r["result"] else "disagree" for r in rows)
    print("  model:", dict(m))
    pairs = collections.Counter((r["model"], r["result"]) for r in rows)
    for k, v in sorted(pairs.items()):
        print(f"    predicted {k[0]:10} got {k[1]:10} {v}")
