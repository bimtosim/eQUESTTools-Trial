<#
.SYNOPSIS
  Check that the eQUEST tools can run on this computer, and optionally save where eQUEST / Python are.

.DESCRIPTION
  Reports: Windows PowerShell version, the eQUEST.exe the tools will use (version, build, whether that
  build is tested for batch runs), eQUEST's projects folders (where batch runs are saved), other eQUEST
  installs, Python for Get-SimReport.ps1 (optional), the bundled data files, and the edition/licensee.
  Changes nothing unless -Save is given; then it writes %APPDATA%\eQUESTTools\config.json.

.PARAMETER EQuestExe
  Use this eQUEST.exe (e.g. an install outside Program Files). With -Save, remember it.
.PARAMETER Python
  Use this python.exe for Get-SimReport.ps1. With -Save, remember it.
.PARAMETER Save
  Write -EQuestExe / -Python to %APPDATA%\eQUESTTools\config.json.
.PARAMETER Project
  A model (.pd2, .inp, or the path without extension): adds ProjectMode (Wizard / Detailed / Unknown,
  from InterfaceMode in the .pd2) and, for wizard mode, a note on what that means for .inp edits.

.EXAMPLE
  .\Test-eQuestSetup.ps1
.EXAMPLE
  .\Test-eQuestSetup.ps1 -Project "C:\eQ\Office Copy\Office Copy.pd2"
.EXAMPLE
  .\Test-eQuestSetup.ps1 -EQuestExe "D:\Apps\eQUEST 3-65-7175\eQUEST.exe" -Save
#>
[CmdletBinding()]
param([string]$EQuestExe, [string]$Python, [switch]$Save, [string]$Project)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'eQuestLocate.ps1')
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
$problems = New-Object System.Collections.Generic.List[string]
$notes = New-Object System.Collections.Generic.List[string]

if ($Save) {
  if (-not $EQuestExe -and -not $Python) { throw '-Save needs -EQuestExe and/or -Python.' }
  $cfgPath = Get-eQuestConfigPath
  $cfg = [ordered]@{}
  $old = Read-eQuestConfig
  if ($old) { foreach ($p in $old.PSObject.Properties) { $cfg[$p.Name] = $p.Value } }
  if ($EQuestExe) {
    if (-not (Test-Path -LiteralPath $EQuestExe -PathType Leaf)) { throw "Not found: $EQuestExe" }
    $cfg.EQuestExe = (Resolve-Path -LiteralPath $EQuestExe).ProviderPath
  }
  if ($Python) {
    if (-not (Test-Path -LiteralPath $Python -PathType Leaf)) { throw "Not found: $Python" }
    $cfg.Python = (Resolve-Path -LiteralPath $Python).ProviderPath
  }
  New-Item -ItemType Directory -Force -Path (Split-Path $cfgPath) | Out-Null
  [IO.File]::WriteAllText($cfgPath, ([pscustomobject]$cfg | ConvertTo-Json), (New-Object Text.UTF8Encoding($false)))
  $notes.Add("Saved settings to $cfgPath")
}

# PowerShell
$psv = $PSVersionTable.PSVersion
if ($psv -lt [version]'5.1') { $problems.Add("Windows PowerShell 5.1 or newer is needed (this is $psv).") }

# eQUEST
$eq = $null
try { $eq = Find-eQuest -EQuestExe $EQuestExe } catch { $problems.Add($_.Exception.Message) }
if ($eq) {
  if (-not $eq.Tested) { $notes.Add("Batch runs were tested with eQUEST 3.65 build 7175; this is '$($eq.VersionText)'. Results tools are not affected.") }
  if (-not @($eq.ProjectsRoots | Where-Object Exists).Count) { $notes.Add("No eQUEST projects folder found in $($eq.InstallDir)\eQUEST*.ini - open eQUEST once to create it.") }
}

# Python (optional)
$py = $null
$pyCands = New-Object System.Collections.Generic.List[object]
if ($Python) { $pyCands.Add(@($Python)) }
if ($env:EQUEST_TOOLS_PYTHON) { $pyCands.Add(@($env:EQUEST_TOOLS_PYTHON)) }
$cfgNow = Read-eQuestConfig
if ($cfgNow -and $cfgNow.PSObject.Properties['Python'] -and $cfgNow.Python) { $pyCands.Add(@($cfgNow.Python)) }
if (Get-Command py -ErrorAction SilentlyContinue) { $pyCands.Add(@('py', '-3')) }
if (Get-Command python -ErrorAction SilentlyContinue) { $pyCands.Add(@('python')) }
foreach ($c in $pyCands) {
  try {
    $v = & $c[0] @($c | Select-Object -Skip 1) -c "import sys; print('%d.%d' % sys.version_info[:2])" 2>$null
    if ($LASTEXITCODE -eq 0 -and "$v" -match '^\d+\.\d+$' -and [version]"$v" -ge [version]'3.9') { $py = "$($c -join ' ') (Python $v)"; break }
  } catch { }
}
if (-not $py) { $notes.Add('Python 3.9+ not found: Get-SimReport.ps1 (any SIM report as text) will not run. Everything else works.') }

# Bundled data and edition
$data = [ordered]@{}
foreach ($rel in 'data\ashrae-90.1\envelope_requirements_90_1.json', 'data\comnet\COMNET Schedules.xlsx') {
  $data[$rel] = Test-Path -LiteralPath (Join-Path $root $rel)
}
$edition = 'Full'
if (-not (Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Invoke-eQuestBatch.ps1'))) { $edition = 'Trial (SIM results, summary export, space loads)' }
$licensee = ''
$licFile = Join-Path $root 'LICENSEE.txt'
if (Test-Path -LiteralPath $licFile) { $licensee = (Get-Content -LiteralPath $licFile -Raw).Trim() }
$upFile = Join-Path $root 'FULL-VERSION.txt'
if ($edition -ne 'Full' -and (Test-Path -LiteralPath $upFile)) { $notes.Add((Get-Content -LiteralPath $upFile -Raw).Trim()) }
foreach ($k in @($data.Keys)) { if ($edition -eq 'Full' -and -not $data[$k]) { $problems.Add("Bundled file missing: $k - reinstall the plugin.") } }

if ($Project) {
  $pm = Get-eQuestProjectMode $Project
  if ($pm.Note) { $notes.Add($pm.Note) }
}
$result = [pscustomobject][ordered]@{
  Ready            = ($problems.Count -eq 0)
  Edition          = $edition
  LicensedTo       = $licensee
  PowerShell       = "$psv"
  EQuestExe        = $(if ($eq) { $eq.Exe } else { $null })
  EQuestVersion    = $(if ($eq) { $eq.VersionText } else { $null })
  EQuestFoundBy    = $(if ($eq) { $eq.Source } else { $null })
  BatchTested      = $(if ($eq) { $eq.Tested } else { $false })
  ProjectsFolders  = $(if ($eq) { @($eq.ProjectsRoots | ForEach-Object { "$($_.Path) [$($_.Ini)]$(if (-not $_.Exists) { ' (missing)' })" }) } else { @() })
  OtherInstalls    = $(if ($eq) { @($eq.OtherInstalls) } else { @() })
  Python           = $py
  PluginFolder     = $root
  Problems         = $problems.ToArray()
  Notes            = $notes.ToArray()
}
if ($Project) {
  $result | Add-Member -NotePropertyName ProjectMode -NotePropertyValue $pm.Mode
  $result | Add-Member -NotePropertyName ProjectPd2 -NotePropertyValue $pm.Pd2
}
$result
