# eQUEST Tools (free trial) - user guide

Windows only. Run `Test-eQuestSetup.ps1` first. Included: `Test-eQuestSetup.ps1`, `Get-DoeSimResults.ps1`,
`Export-SimSummary.ps1`, `Export-SpaceLoads.ps1` and `Get-SimReport.ps1` (needs Python 3.9+).

### Which folder to open in Claude Code

Claude Code reads files in the folder a session starts in, and in folders added to the session,
without asking; edits and commands there follow your permission mode (in the default mode, Claude
asks before each one). A model anywhere else still works: the scripts take full paths, and Claude
also asks before reading files outside those folders.

- Start the session in the eQUEST project folder, or in the folder that holds all your projects (one
  folder then covers every model in it). From the command line, run `claude` in that folder.
- To add another folder to a running session, type `/add-dir "C:\eQ\Office Building"`, or start with
  `claude --add-dir "<folder>"`.
- Close the model in eQUEST before Claude edits its `.inp`: eQUEST overwrites the file the next time
  it saves. Folder access doesn't change this.
- Whatever the folder, Claude works on a copy of the model, backs up before any in-place edit and asks
  before deleting anything.

### Wizard mode and detailed mode

eQUEST records each project's mode in its `.pd2` (`InterfaceMode`: 0 = wizard, 1 = detailed).
Check a model with `Test-eQuestSetup.ps1 -Project "<model>.pd2"` (`ProjectMode`).

- **Edits keep the current mode.** Claude edits only the `.inp`, never the mode in the `.pd2`, so a
  detailed-mode model stays in detailed mode. Claude re-checks the mode from the `.pd2` before each
  edit (you may have switched it in eQUEST in between) and reports it afterwards.
- **Reading results** (`.SIM` reports, summaries, space loads) works the same in either mode.
- **Edits to the `.inp`** of a wizard-mode project are not safe: the wizard data in the `.pd2` is the
  master, and if the project is opened in eQUEST and the wizard rebuilds the model, the edits are lost.
  Switch the copy to detailed mode (Detailed Data Edit) in eQUEST before Claude edits it.

### What eQUEST Tools does not do

Its limits, so you know what to expect before you start:

- **Other programs and platforms.** Windows only, tested with eQUEST 3.65 (build 7175, DOE-2.3). It
  doesn't work with EnergyPlus, OpenStudio, IES VE, TRACE or other programs, or on Mac or Linux. It
  runs inside Claude Code; it is not a standalone program.
- **New models and geometry.** It works on existing eQUEST projects. It doesn't draw buildings or
  create a model from scratch: build the model in eQUEST first.
- **The eQUEST screens.** It reads and edits copies of the project files (`.inp`, `.pd2`) rather than
  clicking through eQUEST. Open the model in eQUEST to review changes visually.
- **Wizard-mode or open models.** Edits need a detailed-mode copy (see *Wizard mode and detailed mode*)
  that is closed in eQUEST.
- **HVAC design.** There is no tested script to create or swap HVAC systems. Claude can still edit
  HVAC inputs in the `.inp` like any other keyword; review those edits in eQUEST.
- **Output other than the `.SIM` file.** Results come from the `.SIM` reports, including any hourly
  reports the model asks eQUEST to print. eQUEST's graphical reports are not read or produced.
- **Outside data.** It doesn't download weather files or utility bills: you supply them. A copy can be
  switched to any weather file in eQUEST's `Weather` folder.
- **Compliance forms and sign-off.** It doesn't produce code-compliance, LEED or permit forms, or
  certify anything. You remain responsible for checking every input and result.

### Export simulation summaries to a spreadsheet

```powershell
.\Export-SimSummary.ps1 -SimPath "C:\...\OB2Base_run\OB2Base_run - Baseline Design.SIM" -Xlsx
.\Export-SimSummary.ps1 -SimPath $baseline, $proposed -RunName Baseline, Proposed -OutDir .\out -Name Compare -Xlsx
Get-ChildItem "C:\...\Project\*.SIM" | .\Export-SimSummary.ps1 -Name Parametric -Xlsx   # first file = reference
```

Writes `<Name>_<table>.csv` (and `<Name>.xlsx` with `-Xlsx`, one tab per table) to `-OutDir`, default the folder
of the first `.SIM`. `<Name>` defaults to the run name for one file, `SimSummary` for several.

| Table | Rows | Columns |
|---|---|---|
| Summary | one per run | building, run date, weather, conditioned and total area (LV-B), total of each fuel in its own unit (BEPU), annual peak kW and date (PS-E), site/source MBtu and EUI (BEPS), hours under-cooled / under-heated and % hours outside throttling / plant not met, number of parser warnings, SIM path |
| EndUses | run × end use, plus Total | one column per meter in its own unit (kWh, therm, ...), site MBtu and % of site; end uses that are zero on every meter are left out |
| Monthly | run × Jan–Dec, plus Annual | for every PS-F meter: energy, peak demand and peak time (`Jan 2 hr 9`; annual `Jul 13`) — the layout to compare with bills |
| Compare | each total, EUI, unmet-hour and end-use figure | one column per run, then the difference and % change of each run from the **first** run (only with 2+ runs) |

- Uses `Get-DoeSimResults.ps1` (must sit in the same folder), so its checks apply: end uses must add up to the
  totals, and every warning is printed with the run name.
- Peak times are written as text so Excel does not turn `2/11` into a date. The `.xlsx` is written directly
  (no Excel needed): bold frozen header row, thousands separators, sized columns.
- Re-running with the same `-Name` replaces that name's output files; close the workbook in Excel first.
- Verified on OB2_pre / OB2_post / OB2Base and on five parametric runs of a two-meter project: area, fuel totals, EUI,
  end-use and monthly values match LV-B, BEPS, BEPU and PS-F in the SIM; Excel opens the workbook with numbers
  as numbers.

### Export space LPD and misc equipment loads

```powershell
.\Export-SpaceLoads.ps1 -InpPath "C:\...\Office Building2\Office Building2.inp"                         # conditioned spaces
.\Export-SpaceLoads.ps1 -InpPath "C:\...\Office Building2\Office Building2.inp" -IncludeUnconditioned   # plenums too
.\Export-SpaceLoads.ps1 -InpPath "..." -PassThru | Format-Table Space, 'LPD (W/ft2)', 'Misc Equip (W/ft2)'
```

- Default output: `<inp name> - Space LPD and Misc Loads.csv` next to the `.inp` (or `-OutCsv`).
- Columns: Space, Zone, Floor, Activity, Area (ft2), Multiplier, LPD (W/ft2), Misc Equip (W/ft2), Lighting (kW),
  Misc Equip (kW), and `LIGHTING-W/AREA` / `EQUIPMENT-W/AREA` exactly as entered.
- `LIGHTING-W/AREA` and `EQUIPMENT-W/AREA` can be lists, one value per type, e.g. `( 0.307, 0, 0, 0, 0.014 )`;
  the W/ft2 columns are the sum. `LIGHTING-KW` / `EQUIPMENT-KW` absolute loads are added to the kW columns.
- Area: the space `POLYGON`, `WIDTH` × `DEPTH` for `SHAPE = BOX`, `AREA` for `NO-SHAPE`. Multiplier: space
  `MULTIPLIER` × the `FLOOR`'s `MULTIPLIER` if it has one, else the space's `FLOOR-MULTIPLIER`. That is what LV-B
  prints: a floor ×3 wins even over a space `FLOOR-MULTIPLIER = 1`, and the two are never multiplied together.
- Never writes the `.inp`. Values inherited through `LIKE` / `SET-DEFAULT`, and parametric expressions, are not
  resolved; the script warns when the file uses them.
- Verified against the SIM's LV-B report on every space of Office Building2 (44) and a 125-space hotel model (
  including ×3/×4/×6 floors): area, multiplier, LPD and misc W/ft2 all match.

## In the full version

Get it at https://energy-models.com/content/equest-ai-toolkit-claude-plugin

- **Batch simulation** - Claude runs eQUEST for you, no clicking: parametric variants of a model, each saved as a normal eQUEST project, with errors read back from the logs.
- **Calibration to utility bills** - Adjust a model copy, re-run it and score each run against ASHRAE Guideline 14 (CV(RMSE), NMBE) until it passes.
- **ASHRAE 90.1 envelope libraries** - Any edition 2004-2025 and climate zone, from the Section 5.5 tables or the Appendix G baseline, ready for File > Import BDL, with the SIM values to check.
- **COMNET schedules** - COMNET Appendix C schedules converted to DOE-2.3 day, week and annual schedules, and added to a model (backup first).
- **Zone renaming** - Zones and plenums renamed after the spaces they serve, with every reference updated.
- **Bundled data** - 90.1 envelope requirements (PNNL), the 90.1-2007 baseline template libraries and the COMNET schedule workbook.
