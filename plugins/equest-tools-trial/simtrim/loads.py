"""Load / system-details extractor for eQUEST / DOE-2 .SIM files (replaces the old Loads.php tool).

Tables (one CSV each):
  building_loads   LS-C load components, design day and weather file side by side (kBtu/h)
  building_peaks   LS-C peak conditions (time, dry/wet bulb, solar, wind, cloud, total, Btu/h-sqft)
  space_loads      LS-B peak loads per space, design day and weather file (plenums flagged)
  system_loads     per system: SV-A sizing + fans, SS-J peaks (design day, weather file), SS-A annual
  zone_loads       SV-A zone table: airflows, OA, capacities per zone, with the serving system
  doas_oa          DOAS "OA attached to" table (only when the model has a DOAS)

Everything is matched by name, never by position. Heating loads keep DOE-2's sign (negative).
"""
from __future__ import annotations

import csv
import os
import re
from collections import defaultdict
from typing import Dict, List, Optional, Tuple

from .extract import find_reports
from .parsers import ls_c as _ls_c, ss_d as _ss_d, sv_a as _sv_a, ss_j as _ss_j
from .parsers.common import is_design_day

RUNS = (("dd", "design day"), ("wf", "weather file"))
_PLENUM_RE = re.compile(r"plen|plnm|plenum", re.I)


def _run(title: str) -> str:
    return "dd" if is_design_day(title) else "wf"


def _strip(title: str, prefix: str) -> str:
    t = re.sub(r"\s+DESIGN DAY\s*$", "", title)
    return t[len(prefix):].strip() if t.startswith(prefix) else t.strip()


def _r(v, nd=3):
    return None if v is None else round(v, nd)


def build_tables(sim_path: str) -> Tuple[Dict[str, List[dict]], List[str]]:
    reps = find_reports(sim_path)
    by_code = defaultdict(list)
    for r in reps:
        by_code[r.code].append(r)
    tables: Dict[str, List[dict]] = {}
    checks: List[str] = []

    # ---------------- building: LS-C
    lsc = {}
    for r in by_code.get("LS-C", []):
        p = _ls_c.parse_peak_components(r.text())
        run = _run(r.title)
        if run in lsc:
            checks.append(f"WARN LS-C: more than one {run} report; using the last")
        lsc[run] = p
        for msg in _ls_c.check_components(p):
            checks.append(f"WARN LS-C {run}: {msg}")
    comp_names: List[str] = []
    for run in ("dd", "wf"):
        for c in (lsc.get(run) or {}).get("components", []):
            if c["component"] not in comp_names:
                comp_names.append(c["component"])
    rows = []
    for name in comp_names + ["TOTAL"]:
        row = {"component": name}
        for run, _ in RUNS:
            p = lsc.get(run)
            c = None
            if p:
                c = p["total"] if name == "TOTAL" else next((x for x in p["components"] if x["component"] == name), None)
            cs, cl, hs = (c or {}).get("cool_sens_kbtuh"), (c or {}).get("cool_lat_kbtuh"), (c or {}).get("heat_sens_kbtuh")
            row.update({f"{run}_cool_sens_kbtuh": cs, f"{run}_cool_lat_kbtuh": cl,
                        f"{run}_cool_total_kbtuh": _r((cs or 0) + (cl or 0)) if c else None, f"{run}_heat_kbtuh": hs})
        rows.append(row)
    tables["building_loads"] = rows
    peaks = []
    for run, label in RUNS:
        p = lsc.get(run)
        if not p:
            continue
        for load in ("cooling", "heating"):
            d = p[load]
            peaks.append({"run": label, "load": load, "time": d.get("time"), "drybulb_f": d.get("drybulb_f"),
                          "wetbulb_f": d.get("wetbulb_f"), "solar_btuh_sqft": d.get("solar_btuh_sqft"),
                          "wind_kts": d.get("wind_kts"), "cloud_0_10": d.get("cloud_0_10"),
                          "total_kbtuh": d.get("total_kbtuh"), "btuh_per_sqft": d.get("btuh_per_sqft"),
                          "floor_area_sqft": p.get("floor_area_sqft"), "volume_cuft": p.get("volume_cuft")})
    tables["building_peaks"] = peaks
    if not lsc:
        checks.append("WARN LS-C: not found in this SIM")

    # ---------------- spaces: LS-B
    spaces: Dict[str, dict] = {}
    order: List[str] = []
    bad_sum = 0
    for r in by_code.get("LS-B", []):
        p = _ls_c.parse_peak_components(r.text())
        name = p["space"] or _strip(r.title, "Space Peak Load Components")
        run = _run(r.title)
        if name not in spaces:
            spaces[name] = {"space": name, "plenum": bool(_PLENUM_RE.search(name)), "multiplier": p["multiplier"],
                            "floor_multiplier": p["floor_multiplier"], "floor_area_sqft": p["floor_area_sqft"]}
            order.append(name)
        row = spaces[name]
        if f"{run}_cool_sens_kbtuh" in row:
            checks.append(f"WARN LS-B: space '{name}' has more than one {run} report")
        t = p["total"] or {}
        cs, cl = t.get("cool_sens_kbtuh"), t.get("cool_lat_kbtuh")
        row.update({f"{run}_cool_sens_kbtuh": cs, f"{run}_cool_lat_kbtuh": cl,
                    f"{run}_cool_total_kbtuh": p["cooling"].get("total_kbtuh", _r((cs or 0) + (cl or 0))),
                    f"{run}_cool_time": p["cooling"].get("time"), f"{run}_cool_btuh_sqft": p["cooling"].get("btuh_per_sqft"),
                    f"{run}_heat_kbtuh": t.get("heat_sens_kbtuh"), f"{run}_heat_time": p["heating"].get("time"),
                    f"{run}_heat_btuh_sqft": p["heating"].get("btuh_per_sqft")})
        if _ls_c.check_components(p):
            bad_sum += 1
    tables["space_loads"] = [spaces[n] for n in order]
    missing_runs = [n for n in order if not all(f"{run}_cool_sens_kbtuh" in spaces[n] for run, _ in RUNS)]
    if missing_runs:
        checks.append(f"WARN LS-B: {len(missing_runs)} spaces lack a design-day or weather-file report, e.g. {missing_runs[:3]}")
    if bad_sum:
        checks.append(f"WARN LS-B: {bad_sum} reports whose components do not add up to TOTAL")

    # ---------------- systems: SV-A + SS-J + SS-A
    sva = {_strip(r.title, "System Design Parameters for"): _sv_a.parse(r.text()) for r in by_code.get("SV-A", [])}
    ssj: Dict[str, dict] = defaultdict(dict)
    for r in by_code.get("SS-J", []):
        ssj[_strip(r.title, "Peak Heating and Cooling for")][_run(r.title)] = _ss_j.parse(r.text())
    ssa = {}
    for r in by_code.get("SS-A", []):
        name = _strip(r.title, "System Loads Summary for")
        ssa[name] = _ss_d.parse_monthly_loads(r.text())
        for msg in _ss_d.check_monthly(ssa[name]):
            checks.append(f"WARN SS-A '{name}': {msg}")

    fan_types: List[str] = []
    for s in sva.values():
        for f in s["fans"]:
            if f["fan"] not in fan_types:
                fan_types.append(f["fan"])
    sys_rows, zone_rows, doas_rows = [], [], []
    zone_system = {z["zone"]: n for n, s in sva.items() for z in s["zones"]}
    for name, s in sva.items():
        served = [z["zone"] for z in s["zones"] if (z["supply_cfm"] or 0) > 0 or (z["cool_cap_kbtuh"] or 0) or (z["heat_cap_kbtuh"] or 0)]
        if s["doas_attached"]:
            served = [d["zone"] for d in s["doas_attached"]]
        row = {"system": name, "type": s["system_type"], "air_handlers": s["air_handlers"],
               "zones_served": len(served), "zones": "; ".join(served)}
        for k in _sv_a.SYSTEM_FIELDS:
            row[k] = s.get(k)
        fans = {f["fan"]: f for f in s["fans"]}
        for ft in fan_types:
            f = fans.get(ft, {})
            row[f"{ft.lower()}_cfm"], row[f"{ft.lower()}_kw"], row[f"{ft.lower()}_static_inwg"] = f.get("cfm"), f.get("kw"), f.get("static_inwg")
        for run, _ in RUNS:
            j = ssj.get(name, {}).get(run)
            cp, hp = (j or {}).get("cooling_peak", {}), (j or {}).get("heating_peak", {})
            row.update({f"{run}_peak_cool_kbtuh": cp.get("kbtuh"),
                        f"{run}_peak_cool_when": f"{cp['day']} {cp['hour']}h" if cp.get("day") else None,
                        f"{run}_peak_cool_drybulb_f": cp.get("drybulb_f"), f"{run}_peak_cool_wetbulb_f": cp.get("wetbulb_f"),
                        f"{run}_peak_heat_kbtuh": hp.get("kbtuh"),
                        f"{run}_peak_heat_when": f"{hp['day']} {hp['hour']}h" if hp.get("day") else None,
                        f"{run}_peak_heat_drybulb_f": hp.get("drybulb_f")})
        wf = ssj.get(name, {}).get("wf") or {}
        row["sqft_per_ton"] = wf.get("summary", {}).get("sqft_per_ton")
        a = ssa.get(name)
        if a:
            row.update({"annual_cool_mbtu": a["total"].get("cool_mbtu"), "annual_heat_mbtu": a["total"].get("heat_mbtu"),
                        "annual_elec_kwh": a["total"].get("elec_kwh"), "max_elec_kw": a["max"].get("elec_kw")})
        sys_rows.append(row)
        for z in s["zones"]:
            zone_rows.append({"system": name, **z})
        for d in s["doas_attached"]:
            doas_rows.append({"doas_system": name, "zone": d["zone"], "zone_system": zone_system.get(d["zone"]),
                              "mixed_air_oa_cfm": d["mixed_air_oa_cfm"], "zone_oa_cfm": d["zone_oa_cfm"],
                              "zone_mult": d["zone_mult"],
                              "zone_oa_cfm_x_mult": _r((d["zone_oa_cfm"] or 0) * (d["zone_mult"] or 1))})
        if s.get("doas_total"):
            tot = sum((d["zone_oa_cfm"] or 0) * (d["zone_mult"] or 1) for d in s["doas_attached"])
            ok = abs(tot - (s["doas_total"]["zone_oa_cfm"] or 0)) <= 1.0 + 0.5 * len(s["doas_attached"])
            checks.append(f"{'OK  ' if ok else 'WARN'} DOAS '{name}': {len(s['doas_attached'])} zones, "
                          f"sum(zone OA cfm x mult) = {tot:.0f} vs report TOTAL {s['doas_total']['zone_oa_cfm']:.0f}")
            unknown = [d["zone"] for d in s["doas_attached"] if d["zone"] not in zone_system]
            if unknown:
                checks.append(f"WARN DOAS '{name}': {len(unknown)} zones not found in any system zone table, e.g. {unknown[:3]}")
    tables["system_loads"] = sys_rows
    tables["zone_loads"] = zone_rows
    if doas_rows:
        tables["doas_oa"] = doas_rows

    # ---------------- consistency checks
    no_j = [n for n in sva if set(ssj.get(n, {})) != {"dd", "wf"}]
    no_a = [n for n in sva if n not in ssa]
    orphan = sorted((set(ssj) | set(ssa)) - set(sva))
    checks.append(f"{'OK  ' if not (no_j or no_a or orphan) else 'WARN'} systems: {len(sva)} SV-A; "
                  f"missing SS-J dd/wf: {len(no_j)}; missing SS-A: {len(no_a)}; SS-J/SS-A without SV-A: {len(orphan)}"
                  + (f" e.g. {(no_j + no_a + orphan)[:3]}" if (no_j or no_a or orphan) else ""))
    ssd_list = by_code.get("SS-D", [])
    if ssd_list and ssa:
        d = _ss_d.parse_monthly_loads(ssd_list[-1].text())
        for k, label in (("cool_mbtu", "cooling MBtu"), ("heat_mbtu", "heating MBtu")):
            s = sum((a["total"].get(k) or 0.0) for a in ssa.values())
            tgt = d["total"].get(k)
            ok = tgt is not None and abs(s - tgt) <= max(0.01, 0.0005 * abs(tgt)) + 0.0005 * len(ssa)
            checks.append(f"{'OK  ' if ok else 'WARN'} sum of SS-A {label} = {s:.3f} vs SS-D TOTAL {tgt}")
    n_spaces = len(tables["space_loads"])
    checks.append(f"{'OK  ' if not missing_runs and not bad_sum else 'WARN'} spaces: {n_spaces} "
                  f"({sum(1 for r in tables['space_loads'] if r['plenum'])} plenums), each with design-day and weather-file LS-B")
    checks.append(f"{'OK  ' if lsc and not any(c.startswith('WARN LS-C') for c in checks) else 'WARN'} building LS-C: "
                  f"{', '.join(lbl for run, lbl in RUNS if run in lsc) or 'none'}; components add up to TOTAL")
    return tables, checks


def _fmt(v):
    if v is None:
        return ""
    if isinstance(v, bool):
        return "yes" if v else ""
    if isinstance(v, float):
        return f"{v:.6g}" if abs(v) < 1e6 else f"{v:.0f}"
    return v


def write_tables(tables: Dict[str, List[dict]], out_dir: str, xlsx: bool = False) -> List[str]:
    os.makedirs(out_dir, exist_ok=True)
    written = []
    for name, rows in tables.items():
        if not rows:
            continue
        cols: List[str] = []
        for r in rows:
            for k in r:
                if k not in cols:
                    cols.append(k)
        path = os.path.join(out_dir, f"{name}.csv")
        with open(path, "w", newline="", encoding="utf-8-sig") as f:
            w = csv.writer(f)
            w.writerow(cols)
            for r in rows:
                w.writerow([_fmt(r.get(c)) for c in cols])
        written.append(path)
    if xlsx:
        try:
            from openpyxl import Workbook  # type: ignore
        except ImportError:
            written.append("(Excel skipped: openpyxl is not installed in this environment)")
            return written
        wb = Workbook()
        wb.remove(wb.active)
        for name, rows in tables.items():
            if not rows:
                continue
            ws = wb.create_sheet(name[:31])
            cols = list(dict.fromkeys(k for r in rows for k in r))
            ws.append(cols)
            for r in rows:
                ws.append([r.get(c) for c in cols])
        path = os.path.join(out_dir, "loads.xlsx")
        wb.save(path)
        written.append(path)
    return written


def default_out_dir(sim_path: str) -> str:
    stem = os.path.splitext(os.path.basename(sim_path))[0]
    return os.path.join(os.path.dirname(os.path.abspath(sim_path)), f"{stem} loads")
