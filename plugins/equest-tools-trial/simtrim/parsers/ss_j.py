"""SS-J (Peak Heating and Cooling): hourly profiles of the peak cooling day, peak heating day and
peak-day cooling, plus a summary (sqft/ton, Btu/h-sqft, cfm/sqft, OA fractions).
Printed once for the DESIGN DAY run and once for the weather-file run.
"""
from __future__ import annotations

import re
from typing import Dict

from .common import MONTHS, NUM, lines_of, num

_DATE_RE = re.compile(r"\b(" + "|".join(MONTHS) + r")\s+(\d{1,2})\b")


def parse(text: str) -> Dict:
    out: Dict = {"peak_days": [], "hours": [], "cooling_peak": {}, "heating_peak": {}, "summary": {}}
    for ln in lines_of(text):
        s = ln.strip()
        tok = s.split()
        if not out["peak_days"] and not out["hours"] and len(_DATE_RE.findall(s)) >= 2 and not re.search(r"\d\.\d", s):
            out["peak_days"] = [f"{m} {int(d)}" for m, d in _DATE_RE.findall(s)]
            continue
        if tok and re.fullmatch(r"\d{1,2}", tok[0]) and 1 <= int(tok[0]) <= 24 and len(tok) >= 8:
            v = [num(t) for t in tok]
            hr = {"hour": int(tok[0]), "cool_kbtuh": v[1], "cool_shr": v[2], "cool_drybulb_f": v[3],
                  "cool_wetbulb_f": v[4], "heat_kbtuh": v[5], "heat_drybulb_f": v[6], "heat_wetbulb_f": v[7]}
            if len(v) >= 12:
                hr.update({"daycool_kbtuh": v[8], "daycool_shr": v[9], "daycool_drybulb_f": v[10], "daycool_wetbulb_f": v[11]})
            out["hours"].append(hr)
            continue
        if m := re.search(rf"SQFT/TON\s+({NUM})", s):
            out["summary"]["sqft_per_ton"] = num(m.group(1))
        if m := re.search(rf"COOLING PEAK\s+({NUM})", s):
            out["summary"]["cool_peak_btuh_sqft"] = num(m.group(1))
        if m := re.search(rf"HEATING PEAK\s+({NUM})", s):
            out["summary"]["heat_peak_btuh_sqft"] = num(m.group(1))
        if m := re.search(rf"SUPPLY AIR PEAK FLOW\s+({NUM})", s):
            out["summary"]["supply_cfm_sqft"] = num(m.group(1))
        if m := re.search(rf"MIN-OA/PERSON\s+({NUM})", s):
            out["summary"]["min_oa_cfm_person"] = num(m.group(1))
        if m := re.search(rf"OA FRAC AT CLG PEAK\s+({NUM})", s):
            out["summary"]["oa_frac_clg_peak"] = num(m.group(1))
        if m := re.search(rf"OA FRAC AT HTG PEAK\s+({NUM})", s):
            out["summary"]["oa_frac_htg_peak"] = num(m.group(1))
        if m := re.match(r"^SYSTEM-TYPE\s+(\S+)", s):
            out["summary"]["system_type"] = m.group(1)
    hrs = out["hours"]
    if hrs:
        c = max(hrs, key=lambda h: h["cool_kbtuh"] or 0.0)
        h = min(hrs, key=lambda h: h["heat_kbtuh"] or 0.0)
        days = out["peak_days"] + [None, None]
        out["cooling_peak"] = {"kbtuh": c["cool_kbtuh"], "day": days[0], "hour": c["hour"],
                               "drybulb_f": c["cool_drybulb_f"], "wetbulb_f": c["cool_wetbulb_f"], "shr": c["cool_shr"]}
        out["heating_peak"] = {"kbtuh": h["heat_kbtuh"], "day": days[1], "hour": h["hour"],
                               "drybulb_f": h["heat_drybulb_f"], "wetbulb_f": h["heat_wetbulb_f"]}
    out["parsed"] = len(hrs) == 24
    out["notes"] = None if out["parsed"] else f"SS-J: {len(hrs)} hourly rows found (expected 24)."
    return out
