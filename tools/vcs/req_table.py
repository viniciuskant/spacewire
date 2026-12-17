#!/usr/bin/env python3
"""Requirement table over router run logs.

Reads the RTR-* requirements of the spec and the per-requirement table that
every router run prints at its end, and prints:
  - each run with its result, and for a run that did not pass its first
    error (errors outside the requirement checks, e.g. the scoreboard's,
    only show up here),
  - each requirement with its pass/fail/xfail counts summed over all runs,
    and whether it was checked at all.

    python3 req_table.py --spec ../../docs/internal/spec.adoc work/router_n*_*_run.log

Exits with 1 if a run failed or did not finish.
"""
import argparse
import os
import re
import sys

REQ_DEF = re.compile(r"^\[\[(RTR-[A-Z]+-\d+)\]\]")
REQ_ROW = re.compile(r"^(RTR-[A-Z]+-\d+)\s+(\d+)\s+(\d+)\s+(\d+)")
LOG_NAME = re.compile(r"router_n(\d+)_(\w+?)_run\.log$")


def read_spec(path):
    """{id: pending} in spec order"""
    reqs = {}
    with open(path) as f:
        for line in f:
            m = REQ_DEF.match(line)
            if m:
                reqs[m.group(1)] = "*[RTL pending]*" in line
    return reqs


def read_log(path):
    """(result, {id: (pass, fail, xfail)}, first error line, error count, last line)"""
    rows = {}
    result = "NO END"  # crashed, killed or timed out before the summary
    first_err, n_err, last = "", 0, ""
    with open(path, errors="replace") as f:
        for line in f:
            if line.strip():
                last = line.rstrip()
            if " ERROR " in line or " FATAL " in line:
                n_err += 1
                if not first_err:
                    first_err = line.rstrip()
            m = REQ_ROW.match(line)
            if m:
                rows[m.group(1)] = tuple(int(x) for x in m.groups()[1:])
            elif "*** TEST PASSED ***" in line:
                result = "PASSED"
            elif "*** TEST FAILED ***" in line:
                result = "FAILED"
    return result, rows, first_err, n_err, last


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--spec", required=True)
    ap.add_argument("logs", nargs="+")
    args = ap.parse_args()

    reqs = read_spec(args.spec)
    totals = {}   # id: [pass, fail, xfail, runs]
    bad_runs = 0

    print("Runs")
    print(f"  {'N':>3}  {'test':<28} result")
    runs = []
    for path in args.logs:
        m = LOG_NAME.search(os.path.basename(path))
        if not m:
            continue
        n, test = int(m.group(1)), m.group(2)
        if test.startswith("router_"):
            test = test[len("router_"):]
        result, rows, first_err, n_err, last = read_log(path)
        if result == "PASSED":
            detail = ""
        elif first_err:
            detail = f"{n_err} errors, first: {first_err}"
        else:
            detail = f"last line: {last}" if last else "empty log"
        runs.append((n, test, result, detail))
        if result != "PASSED":
            bad_runs += 1
        for rid, counts in rows.items():
            t = totals.setdefault(rid, [0, 0, 0, 0])
            for i in range(3):
                t[i] += counts[i]
            t[3] += 1
    for n, test, result, detail in sorted(runs):
        print(f"  {n:>3}  {test:<28} {result}")
        if detail:
            print(f"         {detail[:200]}")

    print()
    print("Requirements")
    print(f"  {'id':<14} {'pending':<8} {'pass':>6} {'fail':>5} {'xfail':>6} {'runs':>5}  status")
    unknown = sorted(set(totals) - set(reqs))
    summary = {}
    for rid in list(reqs) + unknown:
        pending = reqs.get(rid, False)
        p, f, x, r = totals.get(rid, [0, 0, 0, 0])
        if rid not in reqs:
            status = "NOT IN SPEC"
        elif r == 0:
            status = "not checked"
        elif f > 0:
            status = "FAIL"
        elif x > 0:
            status = "xfail"
        elif pending:
            status = "XPASS: take it off the pending list?"
        else:
            status = "ok"
        summary[status] = summary.get(status, 0) + 1
        print(f"  {rid:<14} {'yes' if pending else '':<8} {p:>6} {f:>5} {x:>6} {r:>5}  {status}")

    print()
    print("Summary: " + ", ".join(f"{k}: {v}" for k, v in sorted(summary.items())) +
          f"; {len(runs)} runs, {bad_runs} not passed")
    return 1 if bad_runs else 0


if __name__ == "__main__":
    sys.exit(main())
