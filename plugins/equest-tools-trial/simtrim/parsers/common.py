"""Shared helpers for parsing DOE-2 .SIM report text."""
from __future__ import annotations

import re
from typing import List, Optional

# A DOE-2 number: optional sign, digits with optional trailing dot ("1738131."), or decimals.
NUM = r"-?(?:\d+\.?\d*|\.\d+)"
MONTHS = ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]


def num(token: Optional[str]) -> Optional[float]:
    """Parse a report number; tolerates trailing dots, unit suffixes like '27.F' and unmet-hour '*'."""
    if token is None:
        return None
    t = token.strip().rstrip("*")
    if t.endswith(".F"):
        t = t[:-2]
    elif t.endswith("F") and re.fullmatch(r"-?\d+F", t):
        t = t[:-1]
    if not t or set(t) <= {"*", "-", "."}:
        return None
    try:
        return float(t)
    except ValueError:
        return None


def lines_of(text: str) -> List[str]:
    return text.replace("\r\n", "\n").split("\n")


def is_design_day(title_or_header: str) -> bool:
    return "DESIGN DAY" in title_or_header.upper()
