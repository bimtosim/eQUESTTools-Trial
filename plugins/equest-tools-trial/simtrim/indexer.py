from __future__ import annotations
import os, re
from pathlib import Path
from typing import List, Dict, Tuple

# Recognize both classic and "EXTRACTED REPORT" headers.
# Examples:
#   REPORT: LV-A  <title>
#   EXTRACTED REPORT: ANNUAL BUILDING UTILITY PERFORMANCE SUMMARY (BEPS)
#   EXTRACTED REPORT: ANNUAL END-USE ENERGY CONSUMPTION (BEPU)
HDR_RE = re.compile(
    r"^\s*(?:EXTRACTED\s+)?REPORT\s*[:\-].*?\(\s*([A-Z]{2,4}(?:-[A-Z])?)\s*\)\s*$"
    r"|^\s*REPORT\s*[:\-]\s*([A-Z]{2,4}(?:-[A-Z])?)\b.*$",
    re.I
)

def _find_headers(lines: List[str]) -> List[Tuple[int, str]]:
    found: List[Tuple[int, str]] = []
    for i, ln in enumerate(lines):
        m = HDR_RE.match(ln.rstrip("\n"))
        if m:
            code = (m.group(1) or m.group(2) or "").upper()
            if code:
                found.append((i, code))
    return found

def build_report_index(sim_path: str) -> List[Dict]:
    text = Path(sim_path).read_text(errors="ignore")
    lines = text.splitlines(True)
    headers = _find_headers(lines)
    rows: List[Dict] = []
    for idx, (start, code) in enumerate(headers):
        end = headers[idx + 1][0] if idx + 1 < len(headers) else len(lines)
        # `lines` came from splitlines(True), so each element carries its own line ending and
        # "".join(lines[:n]).splitlines() has exactly n parts. Using n directly gives the same
        # numbers without re-joining the whole file for every header (which was quadratic).
        rows.append({
            "filename": os.path.basename(sim_path),
            "report_code": code,
            "start_line": start + 1,
            "end_line": end,
            "line_count": max(0, end - start),
            "pages": 0,
            "bytes": len("".join(lines[start:end]).encode('latin-1', errors='replace')),
        })
    return rows