"""Pull any report out of a DOE-2 / eQUEST .SIM file as clean text.

A .SIM file prints each report as one or more pages. Every page starts with a
form-feed banner line (run title, engine version, date), a blank line, then the
report header, e.g.

    <FF>Office Building            DOE-2.3-50h   10/26/2026    13:45:27  BDL RUN  1
    (blank)
    REPORT- PS-F Energy End-Use Summary for     EM1          WEATHER FILE- ATLANTIC CITY INT NJ
    ---------------------------------------------------------------(CONTINUED)--------

Hourly reports print pages headed "HOURLY REPORT- <name> ... Pg: n - m"; they are
returned under the code HOURLY with the report name as title.

Every form-feed banner ends a page, so pages that belong to no recognised report
are never glued onto the previous one. Consecutive pages with the same code and
title form one report instance (e.g. one PS-F per meter, one SS-A per system).
This module finds every instance in a single pass and returns its text,
optionally cleaned of page banners, repeated headers, repeated column headings
and "(CONTINUED)" rulers.
"""
from __future__ import annotations

import fnmatch
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Iterable, List, Optional, Sequence

from .core import GENERIC_HEADER_RE

_TITLE_TAIL_RE = re.compile(r"\s+WEATHER FILE-.*$", re.I)
_RULER_RE = re.compile(r"^-{10,}(\(CONTINUED\)-*)?\s*$")
_HOURLY_RE = re.compile(r"^\s*HOURLY\s+REPORT\s*[:\-]\s*(.*)$", re.I)
_PAGE_NO_RE = re.compile(r"\s+Pg:\s*\d+\s*-\s*\d+\s*$", re.I)


@dataclass
class ReportInstance:
    code: str
    title: str
    start_line: int  # 1-based line of the first page's REPORT header
    end_line: int  # 1-based last line of the last page's content
    pages: List[List[str]] = field(default_factory=list, repr=False)

    @property
    def page_count(self) -> int:
        return len(self.pages)

    def text(self, raw: bool = False) -> str:
        """Report text. raw=False drops repeated headers, rulers, form feeds and trailing spaces."""
        if raw:
            return "\n".join(line for page in self.pages for line in page)
        out: List[str] = []
        first_body: List[str] = []
        for i, page in enumerate(self.pages):
            lines = [ln.replace("\f", "").rstrip() for ln in page]
            if i == 0:
                body = lines[1:]
                if body and _RULER_RE.match(body[0]):
                    body = body[1:]
                first_body = body
            else:
                # Continuation page: drop its REPORT header and the ruler under it ...
                lines = lines[1:]
                if lines and _RULER_RE.match(lines[0]):
                    lines = lines[1:]
                # ... and any column headings it repeats verbatim from the first page.
                k = 0
                while k < len(lines) and k < len(first_body) and lines[k] == first_body[k]:
                    k += 1
                lines = lines[k:]
                while lines and not lines[0]:
                    lines = lines[1:]
            out.extend(lines)
        while out and not out[-1]:
            out.pop()
        return "\n".join(out)


def _read_lines(sim_path: str | Path) -> List[str]:
    # latin-1 maps every byte, so nothing is silently dropped; split on \n only
    # (str.splitlines would also split on the form feeds that start each page).
    text = Path(sim_path).read_text(encoding="latin-1")
    return text.replace("\r\n", "\n").replace("\r", "\n").split("\n")


def _header(line: str):
    """(code, title) if the line is a report header, else None."""
    head = line[:16].upper()
    if "REPORT" not in head:
        return None
    m = _HOURLY_RE.match(line)
    if m:
        title = _PAGE_NO_RE.sub("", _TITLE_TAIL_RE.sub("", m.group(1)))
        return "HOURLY", " ".join(title.split())
    m = GENERIC_HEADER_RE.match(line)
    if m:
        code = m.group(1).upper()
        after = line.split(m.group(1), 1)[1]
        return code, " ".join(_TITLE_TAIL_RE.sub("", after).split())
    return None


def find_reports(sim_path: str | Path, lines: Optional[List[str]] = None) -> List[ReportInstance]:
    """Every report instance in the file, in file order, continuation pages merged."""
    lines = lines if lines is not None else _read_lines(sim_path)

    # Page boundaries: every form-feed banner line starts a new page.
    starts = [0] + [i for i, ln in enumerate(lines) if ln.startswith("\f") and i > 0] + [len(lines)]

    # Segments: from each report header to the next header on the same page, or the page end.
    segments = []  # (code, title, first_index, end_index_exclusive, page_no, first_on_page)
    for p in range(len(starts) - 1):
        a, b = starts[p], starts[p + 1]
        heads = [(i, h) for i in range(a, b) if (h := _header(lines[i]))]
        for n, (i, (code, title)) in enumerate(heads):
            end = heads[n + 1][0] if n + 1 < len(heads) else b
            while end > i + 1 and not lines[end - 1].strip():
                end -= 1
            segments.append((code, title, i, end, p, n == 0))

    instances: List[ReportInstance] = []
    prev_page = None
    for code, title, i, end, p, first_on_page in segments:
        last = instances[-1] if instances else None
        # A continuation page is the first report on the page right after the previous segment's
        # page, with the same code and title.
        if last and last.code == code and last.title == title and first_on_page and prev_page == p - 1:
            last.pages.append(lines[i:end])
            last.end_line = end
        else:
            instances.append(ReportInstance(code=code, title=title, start_line=i + 1, end_line=end, pages=[lines[i:end]]))
        prev_page = p
    return instances


def select_reports(
    instances: Iterable[ReportInstance],
    codes: Sequence[str],
    match: Optional[str] = None,
) -> List[ReportInstance]:
    """Instances whose code matches any of `codes` (case-insensitive, wildcards allowed: 'SS-*')
    and, if given, whose title contains `match` (case-insensitive). File order is kept."""
    pats = [c.upper() for c in codes]
    needle = match.lower() if match else None
    return [
        r
        for r in instances
        if any(fnmatch.fnmatchcase(r.code, p) for p in pats) and (needle is None or needle in r.title.lower())
    ]


def list_reports(sim_path: str | Path) -> List[dict]:
    """One row per report instance: code, title, pages, start_line, end_line."""
    return [
        {"code": r.code, "title": r.title, "pages": r.page_count, "start_line": r.start_line, "end_line": r.end_line}
        for r in find_reports(sim_path)
    ]


def extract_reports(
    sim_path: str | Path,
    codes: Sequence[str],
    match: Optional[str] = None,
    raw: bool = False,
) -> List[dict]:
    """Selected report instances with their text: [{code, title, pages, start_line, end_line, text}]."""
    return [
        {
            "code": r.code,
            "title": r.title,
            "pages": r.page_count,
            "start_line": r.start_line,
            "end_line": r.end_line,
            "text": r.text(raw=raw),
        }
        for r in select_reports(find_reports(sim_path), codes, match)
    ]


def extract_text(
    sim_path: str | Path,
    codes: Sequence[str],
    match: Optional[str] = None,
    raw: bool = False,
) -> str:
    """Selected reports as one text block, each preceded by a '#### CODE | title | ...' separator line."""
    parts = []
    for r in extract_reports(sim_path, codes, match, raw):
        parts.append(
            f"#### {r['code']} | {r['title']} | {r['pages']} page(s) | lines {r['start_line']}-{r['end_line']}\n{r['text']}"
        )
    return "\n\n".join(parts) + ("\n" if parts else "")
