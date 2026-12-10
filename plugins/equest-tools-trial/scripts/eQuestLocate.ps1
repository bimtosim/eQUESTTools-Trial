<#
.SYNOPSIS
  Find eQUEST on this computer. Dot-source it: . "$PSScriptRoot\eQuestLocate.ps1"; Find-eQuest

.DESCRIPTION
  Order of precedence for eQUEST.exe:
    1. the -EQuestExe argument of the calling script
    2. the EQUEST_EXE environment variable
    3. "EQuestExe" in %APPDATA%\eQUESTTools\config.json (written by Test-eQuestSetup.ps1 -Save)
    4. every eQUEST*\eQUEST.exe under Program Files (x86) and Program Files, and the install folders
       of "eQUEST*" entries in the Windows uninstall list; the highest version/build wins

  Projects folders: the ProjPath of every eQUEST*.ini in the install folder (eQUEST.ini for DOE-2.2,
  eQUESTD23.ini for DOE-2.3). eQUEST saves batch runs and blank "Project N" folders there.
#>

$script:eQuestTestedBuilds = @(7175)

# Wizard or detailed mode of a project, from InterfaceMode in its .pd2 (0 = wizard, 1 = detailed).
# Path: the .pd2, the .inp, or the project path without extension (as in a batch directive).
# In wizard mode the wizard data in the .pd2 is the master: batch runs (regenerate = 0) use the .inp
# as it is, but working in the wizard in eQUEST rebuilds the .inp and loses edits made to it.
function Get-eQuestProjectMode([string]$Path) {
  $stem = $Path -replace '\.(inp|pd2)$', ''
  $pd2 = "$stem.pd2"
  $mode = 'Unknown'; $wizType = $null; $note = $null
  if (-not (Test-Path -LiteralPath $pd2)) {
    $note = "No .pd2 next to the model ($pd2): wizard or detailed mode can't be checked."
  } else {
    $t = [IO.File]::ReadAllText($pd2)
    $m = [regex]::Match($t, '(?m)^\s*InterfaceMode\s*=\s*(\d+)')
    $w = [regex]::Match($t, '(?m)^\s*WizardType\s*=\s*"([^"]*)"')
    if ($w.Success) { $wizType = $w.Groups[1].Value }
    if (-not $m.Success) { $note = "InterfaceMode not found in $pd2." }
    elseif ($m.Groups[1].Value -eq '0') {
      $mode = 'Wizard'
      $note = "$(Split-Path $pd2 -Leaf) is in wizard mode$(if ($wizType) { " ($wizType)" }). Batch runs use its .inp as it is, " +
              'but if it is opened in eQUEST and the wizard rebuilds the model, edits made to the .inp are lost. ' +
              'Switch the copy to detailed mode (Detailed Data Edit) in eQUEST before editing its .inp.'
    }
    elseif ($m.Groups[1].Value -eq '1') { $mode = 'Detailed' }
    else { $note = "Unrecognised InterfaceMode $($m.Groups[1].Value) in $pd2." }
  }
  [pscustomobject]@{ Pd2 = $pd2; Mode = $mode; WizardType = $wizType; Note = $note }
}

# After an .inp edit: re-read the mode from the .pd2 and say whether it is the same as before.
# The scripts only write the .inp, so the mode stays as it was; this reports it from the file.
function Get-eQuestModeAfterEdit($Before, [string]$Path) {
  $after = Get-eQuestProjectMode $Path
  if ($after.Mode -ne $Before.Mode) {
    Write-Warning "Project mode changed from $($Before.Mode) to $($after.Mode) during the edit ($($after.Pd2)); check whether eQUEST has the project open."
    "$($after.Mode) (was $($Before.Mode))"
  } else { "$($after.Mode) (unchanged; only the .inp was edited)" }
}

function Get-eQuestConfigPath {
  $base = if ($env:APPDATA) { $env:APPDATA } else { Join-Path $HOME 'AppData\Roaming' }
  Join-Path $base 'eQUESTTools\config.json'
}

function Read-eQuestConfig {
  $p = Get-eQuestConfigPath
  if (Test-Path -LiteralPath $p) {
    try { return (Get-Content -LiteralPath $p -Raw | ConvertFrom-Json) } catch { Write-Warning "Ignoring unreadable $p" }
  }
  $null
}

function Get-eQuestExeInfo([string]$exe) {
  $vi = (Get-Item -LiteralPath $exe).VersionInfo
  $ver = $null; $build = $null
  if ("$($vi.FileVersion)" -match '(\d+)\.(\d+)') { $ver = [version]"$($Matches[1]).$($Matches[2])" }
  if ("$($vi.FileVersion)" -match 'build\s*(\d+)') { $build = [int]$Matches[1] }
  elseif ($vi.FileBuildPart) { $build = [int]$vi.FileBuildPart }
  [pscustomobject]@{ Exe = $exe; InstallDir = (Split-Path -Parent $exe); Version = $ver; Build = $build; VersionText = "$($vi.FileVersion)" }
}

function Get-eQuestProjectsRoots([string]$installDir) {
  $roots = New-Object System.Collections.Generic.List[object]
  foreach ($ini in @(Get-ChildItem -LiteralPath $installDir -Filter 'eQUEST*.ini' -File -ErrorAction SilentlyContinue)) {
    $inPaths = $false
    foreach ($line in [IO.File]::ReadAllLines($ini.FullName)) {
      if ($line -match '^\s*\[(.+?)\]') { $inPaths = ($Matches[1] -eq 'paths'); continue }
      if ($inPaths -and $line -match '^\s*ProjPath\s*=\s*"?([^"]+?)"?\s*$') {
        $path = $Matches[1].TrimEnd('\')
        $roots.Add([pscustomobject]@{ Ini = $ini.Name; Path = $path; Exists = (Test-Path -LiteralPath $path) })
      }
    }
  }
  $roots.ToArray()
}

function Find-eQuest {
  [CmdletBinding()]
  param([string]$EQuestExe)
  $source = $null
  if ($EQuestExe) { $source = 'parameter' }
  elseif ($env:EQUEST_EXE) { $EQuestExe = $env:EQUEST_EXE; $source = 'EQUEST_EXE environment variable' }
  else {
    $cfg = Read-eQuestConfig
    if ($cfg -and $cfg.PSObject.Properties['EQuestExe'] -and $cfg.EQuestExe) { $EQuestExe = $cfg.EQuestExe; $source = Get-eQuestConfigPath }
  }
  if ($EQuestExe) {
    if (-not (Test-Path -LiteralPath $EQuestExe -PathType Leaf)) { throw "eQUEST.exe not found at '$EQuestExe' (from $source)." }
    $pick = Get-eQuestExeInfo (Resolve-Path -LiteralPath $EQuestExe).ProviderPath
    $pick | Add-Member Source $source
    $pick | Add-Member OtherInstalls @()
  } else {
    $cands = New-Object System.Collections.Generic.List[string]
    foreach ($pf in @(${env:ProgramFiles(x86)}, $env:ProgramFiles, $env:ProgramW6432) | Where-Object { $_ } | Select-Object -Unique) {
      foreach ($d in @(Get-ChildItem -LiteralPath $pf -Directory -Filter 'eQUEST*' -ErrorAction SilentlyContinue)) {
        $exe = Join-Path $d.FullName 'eQUEST.exe'
        if (Test-Path -LiteralPath $exe) { $cands.Add($exe) }
      }
    }
    $keys = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
            'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($k in @(Get-ItemProperty $keys -ErrorAction SilentlyContinue)) {
      if (-not ($k.PSObject.Properties['DisplayName'] -and $k.DisplayName -match '^eQUEST')) { continue }
      if ($k.PSObject.Properties['InstallLocation'] -and $k.InstallLocation) {
        $exe = Join-Path $k.InstallLocation 'eQUEST.exe'
        if (Test-Path -LiteralPath $exe) { $cands.Add($exe) }
      }
    }
    $all = @($cands | Select-Object -Unique | ForEach-Object { Get-eQuestExeInfo $_ })
    if ($all.Count -eq 0) {
      throw ("eQUEST was not found under Program Files. Install eQUEST 3.65, or point the tools at it: " +
             "Test-eQuestSetup.ps1 -EQuestExe 'D:\path\eQUEST.exe' -Save")
    }
    $pick = $all | Sort-Object @{ e = { $_.Version } ; Descending = $true }, @{ e = { $_.Build }; Descending = $true } | Select-Object -First 1
    $pick | Add-Member Source 'Program Files search'
    $pick | Add-Member OtherInstalls @($all | Where-Object { $_.Exe -ne $pick.Exe } | ForEach-Object Exe)
  }
  $pick | Add-Member ProjectsRoots @(Get-eQuestProjectsRoots $pick.InstallDir)
  $pick | Add-Member Tested ($script:eQuestTestedBuilds -contains $pick.Build)
  $pick
}
