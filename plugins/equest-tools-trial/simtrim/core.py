from __future__ import annotations
import re
from pathlib import Path
from typing import List, Optional, Tuple

DEFAULT_REPORTS = ["BEPS","BEPU","SS-L","SS-D","LS-C","PS-E","ES-D","SV-A","LV-A"]

GENERIC_HEADER_RE = re.compile(r"^\s*REPORT\s*[:\-]\s*([A-Z]{2,4}(?:-[A-Z])?)\b.*$", re.I | re.M)

def _strict_slices(text: str) -> List[Tuple[str,int,int]]:
    matches = [(m.start(), m.group(1).upper()) for m in GENERIC_HEADER_RE.finditer(text)]
    blocks = []
    for idx, (pos, code) in enumerate(matches):
        end = len(text) if idx == len(matches)-1 else matches[idx+1][0]
        blocks.append((code, pos, end))
    return blocks

def trim_text(text: str, requested_reports: List[str], write_debug_log: Optional[str] = None) -> str:
    selected = [r.upper() for r in requested_reports]
    blocks = _strict_slices(text)
    kept = [(c, s, e) for (c, s, e) in blocks if c in selected]
    parts = []
    for code, s, e in kept:
        parts.append("\n" + "="*78 + f"\nEXTRACTED REPORT: {code}\n" + "="*78 + "\n")
        parts.append(text[s:e])
    if write_debug_log:
        with open(write_debug_log, "w", encoding="utf-8") as f:
            for c, s, e in blocks:
                f.write(f"{s:>10} {c}\n")
    return "".join(parts)

def trim_file(in_path: Path, out_path: Path, reports: List[str] = DEFAULT_REPORTS, debug_log: bool = False):
    text = Path(in_path).read_text(errors="ignore")
    dbg = str(in_path.with_suffix(".detected.txt")) if debug_log else None
    trimmed = trim_text(text, reports, write_debug_log=dbg)
    Path(out_path).write_text(trimmed, encoding="utf-8")
    return True, f"OK: {in_path.name} -> {out_path.name}"
