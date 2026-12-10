"""LS-B (Space Peak Load Components): same layout as LS-C, one report per space and run."""
from __future__ import annotations

from typing import Dict

from .ls_c import parse_peak_components


def parse(text: str) -> Dict:
    rep = parse_peak_components(text)
    rep["parsed"] = bool(rep["components"] and rep["total"])
    rep["notes"] = None if rep["parsed"] else "LS-B component rows not found in this chunk."
    return rep
