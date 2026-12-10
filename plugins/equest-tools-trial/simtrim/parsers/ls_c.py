"""LS-C (Building Peak Load Components) and LS-B (Space Peak Load Components).

Both reports share one layout: peak conditions for the cooling and heating peak, then one row per
load component with cooling sensible / latent and heating sensible (kBtu/h and kW), then totals.
Each is printed twice: once for the DESIGN DAY run and once for the weather-file run.
Heating values keep DOE-2's sign (negative = heat loss).
"""
from __future__ import annotations

import re
from typing import Dict, List

from .common import NUM, is_design_day, lines_of, num

_COMP_RE = re.compile(rf"^\s{{3,}}([A-Z][A-Z0-9 +/&().-]*?[A-Z)])\s+({NUM})\s+({NUM})\s+({NUM})\s+({NUM})\s+({NUM})\s+({NUM})\s*$")
_TIME_RE = re.compile(r"^\s+TIME\s+(.*)$")
_STAMP_RE = re.compile(r"([A-Z]{3}\s+\d{1,2}\s+\d{1,2}\s*[AP]M)")


def parse_peak_components(text: str) -> Dict:
    """Parse one LS-C or LS-B report text into a dict."""
    out: Dict = {
        "design_day": is_design_day(lines_of(text)[0] if text else ""),
        "space": None, "multiplier": None, "floor_multiplier": None,
        "floor_area_sqft": None, "volume_cuft": None,
        "cooling": {}, "heating": {},
        "components": [],  # {component, cool_sens_kbtuh, cool_lat_kbtuh, heat_sens_kbtuh}
        "total": None,
    }
    for ln in lines_of(text):
        s = ln.strip()
        if m := re.match(r"^SPACE\s{2,}(\S.*?)\s*$", s):
            out["space"] = m.group(1)
        elif m := re.match(rf"^MULTIPLIER\s+({NUM})\s+FLOOR MULTIPLIER\s+({NUM})", s):
            out["multiplier"], out["floor_multiplier"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^FLOOR\s+AREA\s+({NUM})\s+SQFT", s):
            out["floor_area_sqft"] = num(m.group(1))
        elif m := re.match(rf"^VOLUME\s+({NUM})\s+CUFT", s):
            out["volume_cuft"] = num(m.group(1))
        elif m := _TIME_RE.match(ln):
            stamps = [" ".join(x.split()) for x in _STAMP_RE.findall(m.group(1))]
            if stamps:
                out["cooling"]["time"] = stamps[0]
            if len(stamps) > 1:
                out["heating"]["time"] = stamps[1]
        elif m := re.match(rf"^DRY-BULB TEMP\s+({NUM}) F\s+{NUM} C\s+({NUM}) F", s):
            out["cooling"]["drybulb_f"], out["heating"]["drybulb_f"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^WET-BULB TEMP\s+({NUM}) F\s+{NUM} C\s+({NUM}) F", s):
            out["cooling"]["wetbulb_f"], out["heating"]["wetbulb_f"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^TOT HORIZONTAL SOLAR RAD\s+({NUM}) BTU/H\.SQFT\s+{NUM} W/M2\s+({NUM}) BTU", s):
            out["cooling"]["solar_btuh_sqft"], out["heating"]["solar_btuh_sqft"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^WINDSPEED AT SPACE\s+({NUM}) KTS\s+{NUM} M/S\s+({NUM}) KTS", s):
            out["cooling"]["wind_kts"], out["heating"]["wind_kts"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(r"^CLOUD AMOUNT 0\(CLEAR\)-10\s+(\d+)\s+(\d+)", s):
            out["cooling"]["cloud_0_10"], out["heating"]["cloud_0_10"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^TOTAL LOAD\s+({NUM}) KBTU/H\s+{NUM}\s+KW\s+({NUM}) KBTU/H", s):
            out["cooling"]["total_kbtuh"], out["heating"]["total_kbtuh"] = num(m.group(1)), num(m.group(2))
        elif m := re.match(rf"^TOTAL LOAD / AREA\s+({NUM})\s+BTU/H\.SQFT\s+{NUM}\s+W/M2\s+({NUM})\s+BTU/H\.SQFT", s):
            out["cooling"]["btuh_per_sqft"], out["heating"]["btuh_per_sqft"] = num(m.group(1)), num(m.group(2))
        elif m := _COMP_RE.match(ln):
            name = " ".join(m.group(1).split())
            row = {"component": name, "cool_sens_kbtuh": num(m.group(2)), "cool_lat_kbtuh": num(m.group(4)),
                   "heat_sens_kbtuh": num(m.group(6))}
            if name == "TOTAL":
                out["total"] = row
            elif name != "TOTAL / AREA":
                out["components"].append(row)
    return out


def check_components(rep: Dict, tol: float = 0.05) -> List[str]:
    """Components must add up to TOTAL (values are printed to 3 decimals)."""
    msgs = []
    t = rep.get("total")
    if not t:
        return ["no TOTAL row"]
    for key in ("cool_sens_kbtuh", "cool_lat_kbtuh", "heat_sens_kbtuh"):
        s = sum((c[key] or 0.0) for c in rep["components"])
        if t[key] is not None and abs(s - t[key]) > max(tol, 0.0005 * abs(t[key]) + 0.002 * len(rep["components"])):
            msgs.append(f"{key}: components sum {s:.3f} vs TOTAL {t[key]:.3f}")
    return msgs


def parse(text: str) -> Dict:
    """Orchestrator entry point (LS-C)."""
    rep = parse_peak_components(text)
    rep["parsed"] = bool(rep["components"] and rep["total"])
    rep["notes"] = None if rep["parsed"] else "LS-C component rows not found in this chunk."
    return rep
