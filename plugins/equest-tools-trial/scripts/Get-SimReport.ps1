<#
.SYNOPSIS
  Pull any report out of an eQUEST / DOE-2 .SIM file as clean text (SimTrim). Needs Python 3.9+.

.DESCRIPTION
  Continuation pages are merged into one report; page banners, repeated headers, repeated column
  headings and padding are removed. Report codes are case-insensitive and accept wildcards (SS-*).

  Python is found in this order: the EQUEST_TOOLS_PYTHON environment variable, "Python" in
  %APPDATA%\eQUESTTools\config.json, the py launcher (py -3), then python on PATH. SimTrim uses only
  the Python standard library (Loads -Xlsx also needs openpyxl).

.PARAMETER SimPath
  The .SIM file.
.PARAMETER Report
  Report codes to extract, e.g. SV-A, 'SS-*', PS-F.
.PARAMETER Match
  Only report instances whose title contains this text (a system, meter or space name).
.PARAMETER List
  List every report in the file instead of extracting.
.PARAMETER Loads
  Write building / space / system load tables (LS-C, LS-B, SV-A, SS-J, SS-A) as CSV to -OutFile
  (a folder; default '<sim name> loads' next to the SIM).
.PARAMETER OutFile
  Write to this file (or folder with -Loads) instead of the console.
.PARAMETER Json
  JSON output.
.PARAMETER Raw
  Keep pages exactly as printed.

.EXAMPLE
  .\Get-SimReport.ps1 -SimPath "run.SIM" -List
.EXAMPLE
  .\Get-SimReport.ps1 -SimPath "run.SIM" -Report SV-A -Match "AHU-1"
#>
[CmdletBinding(DefaultParameterSetName = 'Extract')]
param(
  [Parameter(Mandatory, Position = 0)][string]$SimPath,
  [Parameter(ParameterSetName = 'Extract', Mandatory, Position = 1)][string[]]$Report,
  [Parameter(ParameterSetName = 'Extract')][string]$Match,
  [Parameter(ParameterSetName = 'List', Mandatory)][switch]$List,
  [Parameter(ParameterSetName = 'Loads', Mandatory)][switch]$Loads,
  [Parameter(ParameterSetName = 'Loads')][switch]$Xlsx,
  [string]$OutFile,
  [switch]$Json,
  [Parameter(ParameterSetName = 'Extract')][switch]$Raw
)
$ErrorActionPreference = 'Stop'

function Find-Python {
  $tries = New-Object System.Collections.Generic.List[object]
  if ($env:EQUEST_TOOLS_PYTHON) { $tries.Add(@($env:EQUEST_TOOLS_PYTHON)) }
  $cfgPath = Join-Path $(if ($env:APPDATA) { $env:APPDATA } else { Join-Path $HOME 'AppData\Roaming' }) 'eQUESTTools\config.json'
  if (Test-Path -LiteralPath $cfgPath) {
    try { $cfg = Get-Content -LiteralPath $cfgPath -Raw | ConvertFrom-Json; if ($cfg.PSObject.Properties['Python'] -and $cfg.Python) { $tries.Add(@($cfg.Python)) } } catch { }
  }
  if (Get-Command py -ErrorAction SilentlyContinue) { $tries.Add(@('py', '-3')) }
  if (Get-Command python -ErrorAction SilentlyContinue) { $tries.Add(@('python')) }
  foreach ($t in $tries) {
    $exe = $t[0]; $pre = @($t | Select-Object -Skip 1)
    try {
      # The Microsoft Store "python" alias prints nothing useful; require a real version answer.
      $v = & $exe @pre -c "import sys; print('%d.%d' % sys.version_info[:2])" 2>$null
      if ($LASTEXITCODE -eq 0 -and "$v" -match '^(\d+)\.(\d+)$' -and ([version]"$v" -ge [version]'3.9')) {
        return [pscustomobject]@{ Exe = $exe; Prefix = $pre; Version = "$v" }
      }
    } catch { }
  }
  $null
}

$py = Find-Python
if (-not $py) {
  throw ("Python 3.9 or newer was not found. Install it from python.org (tick 'Add python.exe to PATH'), " +
         "or set EQUEST_TOOLS_PYTHON to python.exe. The other eQUEST tools work without Python.")
}
$SimPath = (Resolve-Path -LiteralPath $SimPath).ProviderPath
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).ProviderPath
$args2 = New-Object System.Collections.Generic.List[string]
switch ($PSCmdlet.ParameterSetName) {
  'List'    { $args2.Add('list'); $args2.Add($SimPath); if ($Json) { $args2.Add('--json') } }
  'Loads'   { $args2.Add('loads'); $args2.Add($SimPath); if ($OutFile) { $args2.Add('-o'); $args2.Add($OutFile) }; if ($Xlsx) { $args2.Add('--xlsx') } }
  default   {
    $args2.Add('extract'); $args2.Add($SimPath); foreach ($r in $Report) { $args2.Add($r) }
    if ($Match) { $args2.Add('--match'); $args2.Add($Match) }
    if ($Raw) { $args2.Add('--raw') }; if ($Json) { $args2.Add('--json') }
    if ($OutFile) { $args2.Add('-o'); $args2.Add($OutFile) }
  }
}
# Run SimTrim from this plugin, without picking up modules from the current folder.
$boot = "import sys; sys.path.insert(0, sys.argv.pop(1)); from simtrim.__main__ import main; sys.exit(main(sys.argv[1:]))"
& $py.Exe @($py.Prefix) -I -c $boot $root @args2
exit $LASTEXITCODE
