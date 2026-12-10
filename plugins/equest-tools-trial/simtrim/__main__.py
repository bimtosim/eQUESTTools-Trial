"""Command line for pulling reports out of a .SIM file.

    python -m simtrim list    run.SIM
    python -m simtrim extract run.SIM PS-F SV-A [--match EM1] [--raw] [--json] [-o out.txt]
    python -m simtrim loads   run.SIM [-o folder] [--xlsx]
"""
from __future__ import annotations

import argparse
import json
import os
import sys
from collections import Counter

from .extract import extract_reports, extract_text, list_reports


def main(argv=None) -> int:
    ap = argparse.ArgumentParser(prog="python -m simtrim", description="Pull reports out of a DOE-2 / eQUEST .SIM file.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_list = sub.add_parser("list", help="list every report instance in the file")
    p_list.add_argument("sim")
    p_list.add_argument("--json", action="store_true", help="JSON instead of a table")

    p_ex = sub.add_parser("extract", help="extract selected reports as clean text")
    p_ex.add_argument("sim")
    p_ex.add_argument("codes", nargs="+", help="report codes, e.g. BEPS PS-F 'SS-*' (case-insensitive)")
    p_ex.add_argument("--match", help="only instances whose title contains this text, e.g. a meter or system name")
    p_ex.add_argument("--raw", action="store_true", help="keep page banners, repeated headers and padding")
    p_ex.add_argument("--json", action="store_true", help="JSON list of {code,title,pages,start_line,end_line,text}")
    p_ex.add_argument("-o", "--out", help="write to this file instead of stdout")

    p_ld = sub.add_parser("loads", help="building / space / system load tables (LS-C, LS-B, SV-A, SS-J, SS-A) as CSV")
    p_ld.add_argument("sim")
    p_ld.add_argument("-o", "--out", help="output folder (default: '<sim name> loads' next to the SIM)")
    p_ld.add_argument("--xlsx", action="store_true", help="also write loads.xlsx (needs openpyxl)")

    a = ap.parse_args(argv)

    if a.cmd == "loads":
        from .loads import build_tables, default_out_dir, write_tables
        tables, checks = build_tables(a.sim)
        out_dir = a.out or default_out_dir(a.sim)
        for path in write_tables(tables, out_dir, xlsx=a.xlsx):
            print(f"wrote {path}")
        print("\n".join(f"{k:<15} {len(v):>5} rows" for k, v in tables.items()))
        print("\nchecks:")
        print("\n".join("  " + c for c in checks))
        with open(os.path.join(out_dir, "checks.txt"), "w", encoding="utf-8") as f:
            f.write("\n".join(checks) + "\n")
        return 1 if any(c.startswith("WARN") for c in checks) else 0

    if a.cmd == "list":
        rows = list_reports(a.sim)
        if a.json:
            print(json.dumps(rows, indent=2))
        else:
            for r in rows:
                print(f"{r['code']:<6} {r['pages']:>3}p  lines {r['start_line']:>7}-{r['end_line']:<7} {r['title']}")
            counts = Counter(r["code"] for r in rows)
            print(f"\n{len(rows)} report instances, {len(counts)} codes", file=sys.stderr)
        return 0

    if a.json:
        out = json.dumps(extract_reports(a.sim, a.codes, a.match, a.raw), indent=2)
        found = out.strip() != "[]"
    else:
        out = extract_text(a.sim, a.codes, a.match, a.raw)
        found = bool(out)
    if not found:
        print(f"No report matched {a.codes}" + (f" with title containing '{a.match}'" if a.match else ""), file=sys.stderr)
        return 2
    if a.out:
        with open(a.out, "w", encoding="utf-8", newline="\n") as f:
            f.write(out)
        print(f"wrote {a.out}", file=sys.stderr)
    else:
        sys.stdout.write(out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
