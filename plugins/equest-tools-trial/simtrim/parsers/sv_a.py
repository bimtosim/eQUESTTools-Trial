"""SV-A (System Design Parameters): system sizing, fans, and the zones each system serves.

Rows are parsed from the right (a fixed number of numeric columns), so zone and fan names may
contain spaces and digits ("1-Vestibule 105 Zn", "103 Office Zn AH1"). DOAS systems print an
"OA ATTACHED TO" table (system -> zones) instead of the usual zone table.
"""
from __future__ import annotations

import re
from typing import Dict

from .common import NUM, lines_of, num

_N = rf"({NUM})"
_SYS_RE = re.compile(rf"^([A-Z][A-Z0-9-]*)\s+" + r"\s+".join([_N] * 10) + r"\s*$")
_FAN_RE = re.compile(r"^\s+([A-Z][A-Z-]+)\s+" + r"\s+".join([_N] * 7) + rf"\s+(.+?)\s+{_N}\s+{_N}\s*$")
_ZONE_RE = re.compile(r"^(\S.*?)\s+" + r"\s+".join([_N] * 11) + r"\s*$")
_DOAS_ZONE_RE = re.compile(rf"^\s{{3}}(\S.*?)\s+{_N}\s+{_N}\s+{_N}\s*$")

SYSTEM_FIELDS = ["altitude_factor", "floor_area_sqft", "max_people", "oa_ratio", "cool_cap_kbtuh", "shr",
                 "heat_cap_kbtuh", "cool_eir", "heat_eir", "hp_supp_heat_kbtuh"]
FAN_FIELDS = ["cfm", "diversity", "kw", "delta_t_f", "static_inwg", "total_eff", "mech_eff"]
ZONE_FIELDS = ["supply_cfm", "exhaust_cfm", "fan_kw", "min_flow_frac", "oa_cfm", "cool_cap_kbtuh", "shr",
               "extraction_kbtuh", "heat_cap_kbtuh", "addition_kbtuh", "zone_mult"]


def parse(text: str) -> Dict:
    out: Dict = {"system_type": None, "air_handlers": None, "fans": [], "zones": [], "doas_attached": []}
    section = "head"
    doas_system = None
    for ln in lines_of(text):
        s = ln.strip()
        if not s:
            continue
        if section == "head" and (m := _SYS_RE.match(ln)):
            out["system_type"] = m.group(1)
            out.update({k: num(m.group(i + 2)) for i, k in enumerate(SYSTEM_FIELDS)})
            continue
        if re.match(r"^FAN\s+CAPACITY", s) or re.match(r"^TYPE\s+\(CFM", s):
            section = "fans"
            continue
        if m := re.search(r"FOR EACH OF:\s+(\d+)\s+AIR HANDLERS", s):
            out["air_handlers"] = int(m.group(1))
            section = "after_fans"
            continue
        if "OA ATTACHED TO" in s:
            section = "doas"
            continue
        if re.match(r"^ZONE\s+FLOW", s) or (s.startswith("NAME") and "(CFM" in s):
            section = "zones"
            continue
        if section == "fans" and (m := _FAN_RE.match(ln)):
            fan = {"fan": m.group(1)}
            fan.update({k: num(m.group(i + 2)) for i, k in enumerate(FAN_FIELDS)})
            pc = re.split(r"\s{2,}", m.group(9).strip())
            fan["placement"] = pc[0] if pc else None
            fan["control"] = pc[1] if len(pc) > 1 else None
            fan["max_fan_ratio"], fan["min_fan_ratio"] = num(m.group(10)), num(m.group(11))
            out["fans"].append(fan)
        elif section == "zones" and (m := _ZONE_RE.match(ln)):
            z = {"zone": m.group(1).strip()}
            z.update({k: num(m.group(i + 2)) for i, k in enumerate(ZONE_FIELDS)})
            out["zones"].append(z)
        elif section == "doas":
            # Only the first group in this table carries a system heading (DOE-2 leaves the others
            # blank), so the heading is kept for reference only; loads.py looks up each zone's real
            # serving system from the other systems' zone tables.
            if m := _DOAS_ZONE_RE.match(ln):
                out["doas_attached"].append({"listed_under": doas_system, "zone": m.group(1).strip(),
                                             "mixed_air_oa_cfm": num(m.group(2)), "zone_oa_cfm": num(m.group(3)),
                                             "zone_mult": num(m.group(4))})
            elif m := re.match(rf"^TOTAL:\s+({NUM})\s+({NUM})", s):
                out["doas_total"] = {"mixed_air_oa_cfm": num(m.group(1)), "zone_oa_cfm": num(m.group(2))}
            elif not ln.startswith(" ") and not re.match(r"^(SYSTEM NAME|-{5,}|ZONE NAME)", s):
                doas_system = s
    out["parsed"] = out["system_type"] is not None
    out["notes"] = None if out["parsed"] else "SV-A system row not found."
    return out
