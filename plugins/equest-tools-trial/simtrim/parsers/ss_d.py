"""SS-D (Building HVAC Load Summary) and SS-A (System Loads Summary): same monthly layout.

Per month: cooling energy (MBtu), time and dry/wet bulb of the max cooling load, max cooling load
(kBtu/h), the same for heating, then electric energy (kWh) and max electric load (kW). Followed by
TOTAL and MAX rows. Heating values keep DOE-2's sign (negative).
"""
from __future__ import annotations

import re
from typing import Dict, List

from .common import MONTHS, NUM, lines_of, num


def parse_monthly_loads(text: str) -> Dict:
    out: Dict = {"months": [], "total": {}, "max": {}, "cooling_peak": {}, "heating_peak": {}, "elec_peak": {}}
    for ln in lines_of(text):
        tok = ln.split()
        if not tok:
            continue
        if tok[0] in MONTHS and len(tok) == 15:
            out["months"].append({
                "month": tok[0],
                "cool_mbtu": num(tok[1]), "cool_day": num(tok[2]), "cool_hour": num(tok[3]),
                "cool_drybulb_f": num(tok[4]), "cool_wetbulb_f": num(tok[5]), "cool_max_kbtuh": num(tok[6]),
                "heat_mbtu": num(tok[7]), "heat_day": num(tok[8]), "heat_hour": num(tok[9]),
                "heat_drybulb_f": num(tok[10]), "heat_wetbulb_f": num(tok[11]), "heat_max_kbtuh": num(tok[12]),
                "elec_kwh": num(tok[13]), "elec_max_kw": num(tok[14]),
            })
        elif m := re.match(rf"^TOTAL\s+({NUM})\s+({NUM})\s+({NUM})\s*$", ln):
            out["total"] = {"cool_mbtu": num(m.group(1)), "heat_mbtu": num(m.group(2)), "elec_kwh": num(m.group(3))}
        elif m := re.match(rf"^MAX\s+({NUM})\s+({NUM})\s+({NUM})\s*$", ln):
            out["max"] = {"cool_kbtuh": num(m.group(1)), "heat_kbtuh": num(m.group(2)), "elec_kw": num(m.group(3))}
    # When each annual peak happened: the month whose max equals the annual MAX
    ms = out["months"]
    if ms:
        c = max(ms, key=lambda r: r["cool_max_kbtuh"] or 0.0)
        h = min(ms, key=lambda r: r["heat_max_kbtuh"] or 0.0)
        e = max(ms, key=lambda r: r["elec_max_kw"] or 0.0)
        out["cooling_peak"] = {"kbtuh": c["cool_max_kbtuh"], "when": f"{c['month']} {c['cool_day']:.0f} {c['cool_hour']:.0f}h",
                               "drybulb_f": c["cool_drybulb_f"], "wetbulb_f": c["cool_wetbulb_f"]}
        out["heating_peak"] = {"kbtuh": h["heat_max_kbtuh"], "when": f"{h['month']} {h['heat_day']:.0f} {h['heat_hour']:.0f}h",
                               "drybulb_f": h["heat_drybulb_f"], "wetbulb_f": h["heat_wetbulb_f"]}
        out["elec_peak"] = {"kw": e["elec_max_kw"], "month": e["month"]}
    return out


def check_monthly(rep: Dict) -> List[str]:
    """Monthly values must add up to TOTAL and peak at MAX."""
    msgs = []
    ms, tot, mx = rep["months"], rep["total"], rep["max"]
    if len(ms) != 12:
        msgs.append(f"{len(ms)} month rows (expected 12)")
    for k in ("cool_mbtu", "heat_mbtu", "elec_kwh"):
        if tot.get(k) is not None:
            s = sum((m[k] or 0.0) for m in ms)
            if abs(s - tot[k]) > max(0.02, 0.001 * abs(tot[k])) + (6.0 if k == "elec_kwh" else 0.0):
                msgs.append(f"{k}: months sum {s:.3f} vs TOTAL {tot[k]:.3f}")
    if mx and ms:
        if abs(max(m["cool_max_kbtuh"] or 0 for m in ms) - (mx["cool_kbtuh"] or 0)) > 0.01:
            msgs.append("cooling MAX does not match monthly peaks")
        if abs(min(m["heat_max_kbtuh"] or 0 for m in ms) - (mx["heat_kbtuh"] or 0)) > 0.01:
            msgs.append("heating MAX does not match monthly peaks")
    return msgs


def parse(text: str) -> Dict:
    """Orchestrator entry point (SS-D)."""
    rep = parse_monthly_loads(text)
    rep["parsed"] = bool(rep["months"] and rep["total"])
    rep["notes"] = None if rep["parsed"] else "SS-D monthly rows not found in this chunk."
    return rep
