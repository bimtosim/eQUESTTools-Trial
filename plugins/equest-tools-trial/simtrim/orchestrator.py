from __future__ import annotations

import json
import os
import re
import time
from pathlib import Path
from typing import Dict

# Local imports
try:
    from .indexer import build_report_index
    from .parsers import beps, bepu, ls_c, ss_d
except Exception:
    # Fallback if relative imports fail (e.g., direct script run)
    from indexer import build_report_index  # type: ignore
    from parsers import beps, bepu, ls_c, ss_d  # type: ignore

PARSER_MAP = {
    "BEPS": beps.parse,
    "BEPU": bepu.parse,
    "LS-C": getattr(ls_c, "parse", None),
    "SS-D": getattr(ss_d, "parse", None),
    # Add more codes here as parsers are implemented
}

def _slice_by_lines(text: str, start_line: int, end_line: int) -> str:
    lines = text.splitlines(True)  # keep EOLs
    s = max(1, start_line) - 1
    e = max(1, end_line)
    return "".join(lines[s:e])

def _fallback_parse_fulltext(sim_path: str, code: str, parser) -> dict:
    """
    If a chunk didn't parse, scan the full file around an EXTRACTED REPORT header
    and try to parse a generous window. Works with your SIM format.
    """
    text = Path(sim_path).read_text(errors="ignore")
    # Find the first "EXTRACTED REPORT: ... (CODE)" and take a window
    pat = re.compile(rf"EXTRACTED\s+REPORT\s*:.*\(\s*{re.escape(code)}\s*\)", re.I)
    m = pat.search(text)
    if not m:
        # As a fallback, try any line with "(CODE)" nearby
        pat2 = re.compile(rf"\(\s*{re.escape(code)}\s*\)", re.I)
        m = pat2.search(text)
        if not m:
            return {"parsed": False, "notes": f"Fallback: no EXTRACTED REPORT header for {code}."}
    s = max(0, m.start())
    e = min(len(text), s + 20000)  # 20k chars window
    chunk = text[s:e]
    try:
        return parser(chunk) if parser else {"parsed": False, "notes": "No parser available."}
    except Exception as ex:
        return {"parsed": False, "notes": f"Fallback parser error: {ex}"}

def _parse_bepu_global(full_text: str) -> dict:
    """
    Finds BEPU-like totals anywhere in the SIM (no header required).
    Matches:
      TOTAL ELECTRICITY   <num> KWH
      TOTAL STEAM         <num> MBTU|MMBTU
      TOTAL CHILLED-WATE[R] <num> MBTU|MMBTU
    """
    def _f(s):
        try: return float(s.replace(",", ""))
        except Exception: return None

    NUM = r"[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d*)?"  # DOE-2 prints integers with a trailing dot: "1738131."
    UNIT_MBTU = r"M{1,2}BTU"  # matches MBTU or MMBTU (not plain BTU, e.g. "BTU/THERM")

    def find_val(label_re, unit_re):
        m = re.search(rf"TOTAL\s+{label_re}\s+({NUM})\s*{unit_re}\b", full_text, re.I)
        return _f(m.group(1)) if m else None

    elec_kwh = find_val(r"ELECTRICITY", r"KWH")
    gas_mmbtu = bepu.find_gas_mmbtu(full_text)
    steam_mbtus = find_val(r"STEAM", UNIT_MBTU)
    chw_mbtus   = find_val(r"CHILLED-?WATE?R?", UNIT_MBTU)

    parsed_any = any(v is not None for v in [elec_kwh, gas_mmbtu, steam_mbtus, chw_mbtus])
    return {
        "parsed": bool(parsed_any),
        "total_electric_kwh": elec_kwh,
        "total_gas_mmbtu": gas_mmbtu,
        "total_steam_mmbtu": steam_mbtus,
        "total_chilled_water_mmbtu": chw_mbtus,
        "notes": None if parsed_any else "Global scan found no BEPU totals."
    }

def _resolve_fuels_global(full_text: str) -> dict:
    """
    Find fuel totals anywhere in the SIM (no specific header required).
    Returns normalized units:
      - electricity_kwh (kWh)
      - gas_mmbtu (MMBtu)
      - steam_mmbtu (MMBtu)
      - chilled_water_mmbtu (MMBtu)
    """
    def _f(s):
        try: return float(s.replace(",", ""))
        except Exception: return None

    NUM = r"[-+]?(?:\d{1,3}(?:,\d{3})+|\d+)(?:\.\d*)?"  # DOE-2 prints integers with a trailing dot: "1738131."
    UNIT_MBTU = r"M{1,2}BTU"  # matches MBTU or MMBTU (not plain BTU, e.g. "BTU/THERM")

    # ELECTRIC (kWh)
    m_e = re.search(rf"TOTAL\s+ELECTRIC(?:ITY)?\s+({NUM})\s*KWH\b", full_text, re.I)
    electricity_kwh = _f(m_e.group(1)) if m_e else None

    # NATURAL GAS: allow 'NATURAL GAS' or just 'GAS'; units can be THERMS or (M)MBTU
    m_g_therms = re.search(rf"\b(?:TOTAL\s+)?(?:NATURAL\s+)?GAS\b.*?({NUM})\s*(?:THERMS?|THM)\b", full_text, re.I)
    m_g_mbtus  = re.search(rf"\b(?:TOTAL\s+)?(?:NATURAL\s+)?GAS\b.*?({NUM})\s*{UNIT_MBTU}\b", full_text, re.I)

    gas_mmbtu = None
    if m_g_mbtus:
        gas_mmbtu = _f(m_g_mbtus.group(1))
    elif m_g_therms:
        v = _f(m_g_therms.group(1))
        gas_mmbtu = v * 0.1 if v is not None else None  # 1 therm = 0.1 MMBtu

    # STEAM (MBTU/MMBTU)
    m_s = re.search(rf"\bTOTAL\s+STEAM\b.*?({NUM})\s*{UNIT_MBTU}\b", full_text, re.I)
    steam_mmbtu = _f(m_s.group(1)) if m_s else None

    # CHILLED WATER (MBTU/MMBTU) — allow truncated CHILLED-WATE
    m_chw = re.search(rf"\bTOTAL\s+CHILLED-?WATE?R?\b.*?({NUM})\s*{UNIT_MBTU}\b", full_text, re.I)
    chilled_water_mmbtu = _f(m_chw.group(1)) if m_chw else None

    return {
        "electricity_kwh": electricity_kwh,
        "gas_mmbtu": gas_mmbtu,
        "steam_mmbtu": steam_mmbtu,
        "chilled_water_mmbtu": chilled_water_mmbtu,
    }

def parse_reports(sim_path: str) -> Dict:
    """
    High-level helper: build index -> slice chunk -> route to parser (with fallback).
    Also performs a global fuel resolution step.
    Returns {"reports": {code: {...}}, "meta": {...}, "fuels": {...}}.
    """
    text = Path(sim_path).read_text(errors="ignore")
    index_rows = build_report_index(sim_path)
    results: Dict = {"reports": {}, "meta": {"file": os.path.basename(sim_path), "count": len(index_rows)}}

    for row in index_rows:
        code = row.get("report_code", "").upper()
        parser = PARSER_MAP.get(code)

        # Always store something for each report, even if no parser
        if not parser:
            results["reports"].setdefault(code, {"parsed": False, "notes": "no parser available"})
            continue

        # Primary attempt: parse only the chunk lines detected by indexer
        try:
            chunk = _slice_by_lines(text, row["start_line"], row["end_line"])
            parsed = parser(chunk)
        except Exception as ex:
            parsed = {"parsed": False, "notes": f"Chunk parse error: {ex}"}

        # Fallback attempt: search the full text around header if still not parsed
        if not parsed.get("parsed"):
            parsed = _fallback_parse_fulltext(sim_path, code, parser)

        # Final BEPU rescue: scan whole file for totals even without a header
        if code == "BEPU" and not parsed.get("parsed"):
            parsed = _parse_bepu_global(text)

        results["reports"][code] = parsed

    # Global fuel resolver (last step): fill any missing fuel totals from anywhere in the file
    fuels = _resolve_fuels_global(text)

    # prefer values from BEPU when present
    bepu_res = results["reports"].get("BEPU", {})
    if bepu_res.get("parsed"):
        if bepu_res.get("total_electric_kwh") is not None:
            fuels["electricity_kwh"] = bepu_res["total_electric_kwh"]
        if bepu_res.get("total_gas_mmbtu") is not None:
            fuels["gas_mmbtu"] = bepu_res["total_gas_mmbtu"]
        if bepu_res.get("total_steam_mmbtu") is not None:
            fuels["steam_mmbtu"] = bepu_res["total_steam_mmbtu"]
        if bepu_res.get("total_chilled_water_mmbtu") is not None:
            fuels["chilled_water_mmbtu"] = bepu_res["total_chilled_water_mmbtu"]

    results["fuels"] = fuels

    return results

# --------------- CLI entry point ---------------
if __name__ == "__main__":
    import argparse

    ap = argparse.ArgumentParser(description="SimTrim Parser Orchestrator (v1.7d)")
    ap.add_argument("sim_files", nargs="+", help=".sim files to parse")
    ap.add_argument("-s", "--save", action="store_true",
                    help="Save JSON to a /parsed folder next to each .sim")
    args = ap.parse_args()

    for sim_path in args.sim_files:
        res = parse_reports(sim_path)

        # Print to stdout
        print(json.dumps({os.path.basename(sim_path): res}, ensure_ascii=False, indent=2))

        # Optional save beside the .sim file
        if args.save:
            out_dir = os.path.join(os.path.dirname(sim_path), "parsed")
            os.makedirs(out_dir, exist_ok=True)
            stem = os.path.splitext(os.path.basename(sim_path))[0]
            ts = time.strftime("%Y%m%d-%H%M%S")
            out_path = os.path.join(out_dir, f"{stem}_parsed_{ts}.json")
            with open(out_path, "w", encoding="utf-8") as f:
                json.dump(res, f, ensure_ascii=False, indent=2)
            print(f"[saved] {out_path}")