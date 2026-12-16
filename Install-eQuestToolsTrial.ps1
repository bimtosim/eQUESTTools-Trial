<#
.SYNOPSIS
  Install, update or remove the free trial of eQUEST Tools for Claude Code. Git is not needed.

.DESCRIPTION
  No switches (install or update): downloads the trial from its public GitHub page into
  %LOCALAPPDATA%\eQUESTTools\<repo>, replacing any earlier copy there, then registers it with Claude:
    - with the claude command line: adds the folder as a plugin marketplace and installs (or updates)
      equest-tools-trial@equest-tools-trial;
    - without it: copies the skill into %USERPROFILE%\.claude\skills\equest-tools-trial, pointing at
      the scripts in the folder. The Claude desktop app reads skills from there.
  Then runs the setup check (finds eQUEST, its projects folders and Python).

  -Uninstall: removes the trial from Claude. The downloaded folder is left in place; delete it
  yourself if you want it gone.

  Nothing else on the computer is changed, and administrator rights are not needed.
#>
[CmdletBinding()]
param([switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$Repo = 'bimtosim/eQUESTTools-Trial'
$plugin = 'equest-tools-trial'      # also the marketplace name
$dest = Join-Path $env:LOCALAPPDATA ('eQUESTTools\' + $Repo.Split('/')[1])
$pluginDir = Join-Path $dest "plugins\$plugin"
$skillHome = Join-Path $HOME ".claude\skills\$plugin"
$skillMarker = Join-Path $skillHome '.installed-by-equest-tools'

function Find-Claude {
  $c = Get-Command claude -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  foreach ($p in @("$HOME\.local\bin\claude.exe", "$env:APPDATA\npm\claude.cmd")) { if (Test-Path -LiteralPath $p) { return $p } }
  $null
}
function Invoke-Claude([string[]]$a) {
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  try { $out = & $script:claude @a 2>&1 | Out-String } finally { $ErrorActionPreference = $eap }
  [pscustomobject]@{ Ok = ($LASTEXITCODE -eq 0); Text = $out.Trim() }
}
function Remove-Skill {
  if (-not (Test-Path -LiteralPath $skillMarker)) { return }
  Add-Type -AssemblyName Microsoft.VisualBasic
  [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($skillHome, 'OnlyErrorDialogs', 'SendToRecycleBin')
  Write-Host "Moved $skillHome to the Recycle Bin."
}
function Install-AsSkill {
  if ((Test-Path -LiteralPath $skillHome) -and -not (Test-Path -LiteralPath $skillMarker)) {
    throw "$skillHome already exists and was not made by this installer. Rename or remove it, then run again."
  }
  New-Item -ItemType Directory -Force -Path $skillHome | Out-Null
  $text = [IO.File]::ReadAllText((Join-Path $pluginDir "skills\$plugin\SKILL.md")).Replace('${CLAUDE_PLUGIN_ROOT}', $pluginDir.Replace('\', '/'))
  [IO.File]::WriteAllText((Join-Path $skillHome 'SKILL.md'), $text, (New-Object Text.UTF8Encoding($false)))
  [IO.File]::WriteAllText($skillMarker, "eQUEST Tools trial skill, installed from $dest`n")
  Write-Host "Installed the skill in $skillHome"
}
# Download GitHub's zip of the public repo and put it in $dest.
function Get-Trial {
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('eqt-' + [guid]::NewGuid().ToString('N').Substring(0, 8))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = 'SilentlyContinue'
    $zip = Join-Path $tmp 'trial.zip'
    Write-Host "Downloading the trial from https://github.com/$Repo ..."
    try { Invoke-WebRequest -UseBasicParsing -Uri "https://github.com/$Repo/archive/refs/heads/main.zip" -OutFile $zip }
    catch { throw "Download failed: check your internet connection, or whether your company blocks github.com. ($($_.Exception.Message))" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $x = Join-Path $tmp 'x'
    [IO.Compression.ZipFile]::ExtractToDirectory($zip, $x)
    $top = @(Get-ChildItem -LiteralPath $x -Directory)
    if ($top.Count -ne 1 -or -not (Test-Path -LiteralPath (Join-Path $top[0].FullName "plugins\$plugin\.claude-plugin\plugin.json"))) {
      throw 'The download is not the eQUEST Tools trial.'
    }
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Get-ChildItem -LiteralPath $dest -Force | Remove-Item -Recurse -Force
    Get-ChildItem -LiteralPath $top[0].FullName -Force | Copy-Item -Destination $dest -Recurse -Force
    Write-Host "Saved in $dest"
  } finally { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
}

$claude = Find-Claude

if ($Uninstall) {
  if ($claude) {
    $r = Invoke-Claude @('plugin', 'uninstall', "$plugin@$plugin"); if ($r.Ok) { Write-Host 'Removed the plugin.' }
    $r = Invoke-Claude @('plugin', 'marketplace', 'remove', $plugin); if ($r.Ok) { Write-Host 'Removed the marketplace entry.' }
  }
  Remove-Skill
  Write-Host "Left $dest in place. Restart Claude to finish."
  return
}

Get-Trial
$asPlugin = $false
if ($claude) {
  # whole-line match, so the full version's "equest-tools" entry is not mistaken for this one
  $existed = (Invoke-Claude @('plugin', 'marketplace', 'list')).Text -match ('(?m)(^|\s)' + [regex]::Escape($plugin) + '\s*$')
  if ($existed) { $r = Invoke-Claude @('plugin', 'marketplace', 'update', $plugin) }
  else { $r = Invoke-Claude @('plugin', 'marketplace', 'add', $dest) }
  if ($r.Ok -or $existed) { $r = Invoke-Claude @('plugin', 'install', "$plugin@$plugin") }
  if ($r.Ok) {
    if ($existed) { [void](Invoke-Claude @('plugin', 'update', "$plugin@$plugin")) }
    $asPlugin = $true
    Write-Host "Installed the plugin $plugin."
    Remove-Skill      # an earlier install without the claude command
  } else { Write-Warning "The claude command could not install the plugin, so it is being added as a skill instead. ($($r.Text))" }
}
if (-not $asPlugin) { Install-AsSkill }

Write-Host ''
Write-Host 'Setup check:'
& (Join-Path $pluginDir 'scripts\Test-eQuestSetup.ps1') | Format-List
Write-Host 'Done. Restart Claude, open the Code tab and ask: "check my eQUEST tools setup".'
