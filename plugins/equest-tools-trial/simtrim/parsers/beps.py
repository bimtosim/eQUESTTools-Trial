from __future__ import annotations
import re
from typing import Dict, Optional

NUM = r"[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d*)?"  # DOE-2 prints integers with a trailing dot: "1738131."
def _f(x: Optional[str]) -> Optional[float]:
    if not x: return None
    try: return float(x.replace(",", ""))
    except: return None

def parse(text: str) -> Dict:
    t = text
    # Patterns as observed in your SIM:
    #   TOTAL SITE ENERGY   <MBTU> MBTU   <KBTU> KBTU /SQFT-YR
    #   TOTAL SOURCE ENERGY <MBTU> MBTU   <KBTU> KBTU /SQFT-YR
    m_site = re.search(r"TOTAL\s+SITE\s+ENERGY\s+(" + NUM + r")\s*MBTU\s+(" + NUM + r")\s*KBTU\s*/\s*SQFT-YR", t, re.I)
    m_src  = re.search(r"TOTAL\s+SOURCE\s+ENERGY\s+(" + NUM + r")\s*MBTU\s+(" + NUM + r")\s*KBTU\s*/\s*SQFT-YR", t, re.I)

    site_mmbtu = _f(m_site.group(1)) if m_site else None
    site_eui   = _f(m_site.group(2)) if m_site else None
    src_mmbtu  = _f(m_src.group(1))  if m_src  else None
    src_eui    = _f(m_src.group(2))  if m_src  else None

    parsed_any = any(v is not None for v in [site_mmbtu, site_eui, src_mmbtu, src_eui])
    return {
        "parsed": bool(parsed_any),
        "site_energy_mmbtu": site_mmbtu,
        "site_eui_kbtu_ft2_yr": site_eui,
        "source_energy_mmbtu": src_mmbtu,
        "source_eui_kbtu_ft2_yr": src_eui,
        "notes": None if parsed_any else "BEPS: TOTAL SITE/SOURCE ENERGY lines not found in this chunk."
    }