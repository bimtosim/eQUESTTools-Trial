# eQUEST Tools - free trial

**Ask Claude about your eQUEST results in plain English, and get tables you can open in Excel.**

> **You:** Show energy by end use from this SIM file.
>
> **Claude:** 1,022 MBtu a year, 40.7 kBtu/ft2. Space heating is the largest use, at 46%.
>
> | End use | Electricity (MBtu) | Natural gas (MBtu) | Share |
> |---|---:|---:|---:|
> | Space heating | - | 466.8 | 46% |
> | Misc equipment | 165.5 | - | 16% |
> | Lights | 165.1 | - | 16% |
> | Space cooling | 87.3 | - | 9% |
> | Vent fans | 84.6 | - | 8% |
> | Domestic hot water | - | 31.6 | 3% |
> | Pumps and auxiliary | 21.4 | - | 2% |

*Values from the BEPS report of a sample office model in Chicago. Claude's wording and layout vary.*

## Install

You need Windows 10 or 11, eQUEST 3.65 and a Claude plan that includes Claude Code. No Git and no
administrator rights needed.

1. Open **Windows PowerShell** (Start menu, type PowerShell, press Enter), paste this line and press Enter:

   ```powershell
   [Net.ServicePointManager]::SecurityProtocol='Tls12'; iwr -UseBasicParsing https://raw.githubusercontent.com/bimtosim/eQUESTTools-Trial/main/Install-eQuestToolsTrial.ps1 -OutFile "$env:TEMP\Install-eQuestToolsTrial.ps1"; powershell -NoProfile -ExecutionPolicy Bypass -File "$env:TEMP\Install-eQuestToolsTrial.ps1"
   ```

2. Restart Claude and open the **Code** tab (or run `claude`).
3. Ask: *"check my eQUEST tools setup"*.

The line downloads this page's files, adds them to Claude and checks that eQUEST can be found. You can
[read the installer](Install-eQuestToolsTrial.ps1) first. Run the same line again to update.

<details>
<summary>Already have Git? Install from inside Claude Code instead</summary>

```
/plugin marketplace add bimtosim/eQUESTTools-Trial
/plugin install equest-tools-trial@equest-tools-trial
```

</details>

<details>
<summary>Uninstall</summary>

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\eQUESTTools\eQUESTTools-Trial\Install-eQuestToolsTrial.ps1" -Uninstall
```

</details>

## Try these

Start the session in your eQUEST project folder, then ask:

- *"Show energy by end use from this SIM file."*
- *"Compare these two runs and export the summary to Excel."*
- *"Export the lighting and equipment loads for every space."*
- *"Pull the SS-D report as text."* (this one needs Python 3.9 or later)

## Good to know

- **It's free** for your own energy modelling work. See the [licence](plugins/equest-tools-trial/LICENSE.txt).
- **Your model isn't changed.** The trial's tools read your files and write exports to separate files.
- **Privacy.** The tools don't send anything over the network. Claude does see the results it reads, as
  with anything you share in a Claude session.
- **Check the results.** You remain responsible for the numbers you use.

More detail is in the [user guide](plugins/equest-tools-trial/README.md).

## Want Claude to run eQUEST too?

The full version adds batch simulation, calibration to utility bills, ASHRAE 90.1 and Appendix G envelope libraries, COMNET schedules and zone renaming.

**[See the full version](https://energy-models.com/content/equest-ai-toolkit-claude-plugin?utm_source=github&utm_medium=readme&utm_campaign=trial)**

---

Version 1.0.3. To share the trial, send people the link to this page rather than a copy of the files.
eQUEST and DOE-2 are products of their respective owners; this toolkit is independent of them.