"""SS-A (System Loads Summary): same monthly layout as SS-D, one report per system."""
from __future__ import annotations

from typing import Dict

from .ss_d import parse_monthly_loads


def parse(text: str) -> Dict:
    rep = parse_monthly_loads(text)
    rep["parsed"] = bool(rep["months"] and rep["total"])
    rep["notes"] = None if rep["parsed"] else "SS-A monthly rows not found in this chunk."
    return rep
