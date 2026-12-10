# eQUEST Tools - free trial (1.0.2)

Reads eQUEST / DOE-2.3 results in Claude Code (the Claude desktop app's Code tab, or the `claude`
command line): energy by end use and meter, monthly use and peaks, run summaries and comparisons
exported to Excel, space lighting and equipment loads, and any SIM report as clean text.
Nothing in it contacts the network.

Free for your own use (see `plugins/equest-tools-trial/LICENSE.txt`). To share it, send people the link to this repository
rather than a copy of the files.

## Get the full version

- **Batch simulation** - Claude runs eQUEST for you, no clicking: parametric variants of a model, each saved as a normal eQUEST project, with errors read back from the logs.
- **Calibration to utility bills** - Adjust a model copy, re-run it and score each run against ASHRAE Guideline 14 (CV(RMSE), NMBE) until it passes.
- **ASHRAE 90.1 envelope libraries** - Any edition 2004-2025 and climate zone, from the Section 5.5 tables or the Appendix G baseline, ready for File > Import BDL, with the SIM values to check.
- **COMNET schedules** - COMNET Appendix C schedules converted to DOE-2.3 day, week and annual schedules, and added to a model (backup first).
- **Zone renaming** - Zones and plenums renamed after the spaces they serve, with every reference updated.
- **Bundled data** - 90.1 envelope requirements (PNNL), the 90.1-2007 baseline template libraries and the COMNET schedule workbook.

Full version licences: https://energy-models.com/content/equest-ai-toolkit-claude-plugin

## Requirements

Windows 10 or 11, eQUEST 3.65, Claude Code. Optional: Python 3.9+ for `Get-SimReport.ps1`.

## Install

In Claude Code:

```
/plugin marketplace add bimtosim/eQUESTTools-Trial
/plugin install equest-tools-trial@equest-tools-trial
```

or from a terminal:

```powershell
claude plugin marketplace add bimtosim/eQUESTTools-Trial
claude plugin install equest-tools-trial@equest-tools-trial
```

Restart Claude Code and ask: *"check my eQUEST tools setup"*.

The user guide is `plugins/equest-tools-trial/README.md`.