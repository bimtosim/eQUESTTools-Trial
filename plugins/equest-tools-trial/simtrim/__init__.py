__version__="0.1.6"

# v1.6 exports
try:
    from .indexer import build_report_index, write_report_index
except Exception:
    pass
try:
    from .orchestrator import parse_reports
except Exception:
    pass

# Report extraction: pull any report out of a .SIM as clean text (python -m simtrim extract ...)
from .extract import extract_reports, extract_text, find_reports, list_reports
