from __future__ import annotations
import re
from typing import Dict, Optional

NUM = r"[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d*)?"  # DOE-2 prints integers with a trailing dot: "1738131."
UNIT_MBTU = r"M{1,2}BTU"   # matches MBTU or MMBTU (not plain BTU, e.g. "BTU/THERM")

def _f(x: Optional[str]) -> Optional[float]:
    if not x: return None
    try: return float(x.replace(",", ""))
    except: return None

def _find_val(label_re: str, unit_re: str, text: str) -> Optional[float]:
    # Examples:
    #   TOTAL ELECTRICITY    390644. KWH        21.999 KWH /SQFT-YR ...
    #   TOTAL STEAM            1092. MBTU        0.062 MBTU /SQFT-YR ...
    #   TOTAL CHILLED-WATE      530.  MBTU       0.030 MBTU /SQFT-YR ...
    m = re.search(rf"TOTAL\s+{label_re}\s+({NUM})\s*{unit_re}\b", text, re.I)
    return _f(m.group(1)) if m else None

def find_gas_mmbtu(text: str) -> Optional[float]:
    """TOTAL NATURAL-GAS <num> THERM (eQUEST default) or <num> MBTU/MMBTU, returned in MMBtu."""
    m = re.search(rf"TOTAL\s+NATURAL[-\s]?GAS\s+({NUM})\s*(THERMS?|{UNIT_MBTU})\b", text, re.I)
    if not m:
        return None
    v = _f(m.group(1))
    if v is None:
        return None
    return round(v / 10.0, 6) if m.group(2).upper().startswith("THERM") else v  # 1 therm = 0.1 MMBtu


def parse(text: str) -> Dict:
    t = text
    total_electric_kwh = _find_val(r"ELECTRICITY", r"KWH", t)
    total_gas_mmbtu    = find_gas_mmbtu(t)
    total_steam_mmbtu  = _find_val(r"STEAM", UNIT_MBTU, t)
    total_chw_mmbtu    = _find_val(r"CHILLED-?WATE?R?", UNIT_MBTU, t)

    parsed_any = any(v is not None for v in [total_electric_kwh, total_gas_mmbtu, total_steam_mmbtu, total_chw_mmbtu])

    return {
        "parsed": bool(parsed_any),
        "total_electric_kwh": total_electric_kwh,
        "total_gas_mmbtu": total_gas_mmbtu,
        "total_steam_mmbtu": total_steam_mmbtu,
        "total_chilled_water_mmbtu": total_chw_mmbtu,
        "notes": None if parsed_any else "BEPU totals not found in this block."
    }