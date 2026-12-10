<#
.SYNOPSIS
  Export every conditioned SPACE in an eQUEST/DOE-2 .inp to CSV with its lighting power density (LPD)
  and misc equipment load, read-only.

.DESCRIPTION
  One row per SPACE with ZONE-TYPE = CONDITIONED (add -IncludeUnconditioned for plenums and other
  spaces):
      Space, Zone, Floor, Activity, Area (ft2), Multiplier, LPD (W/ft2), Misc Equip (W/ft2),
      Lighting (kW), Misc Equip (kW), LIGHTING-W/AREA (as entered), EQUIPMENT-W/AREA (as entered)

  - LIGHTING-W/AREA and EQUIPMENT-W/AREA can be lists, one value per lighting/equipment type, e.g.
    ( 0.307, 0, 0, 0, 0.014 ). The W/ft2 columns are the sum of the list; the "as entered" columns
    keep it unchanged.
  - Area comes from the space's POLYGON (shoelace), WIDTH x DEPTH for SHAPE = BOX, or AREA for
    SHAPE = NO-SHAPE. Multiplier = space MULTIPLIER x (the FLOOR's MULTIPLIER if the floor has one,
    else the space's FLOOR-MULTIPLIER), as LV-B prints it; the kW columns include it.
  - Absolute loads (LIGHTING-KW / EQUIPMENT-KW) are added to the kW columns and get their own
    columns when any space uses them. They are not part of the W/ft2 columns.
  - Zone is the ZONE whose SPACE = points at the space.

  The script never writes the .inp. Values inherited through LIKE or SET-DEFAULT, and parametric
  expressions, are not resolved: the script warns when the file uses them. Run a simulation and
  compare with the SIM's LV-B report if that matters.

.PARAMETER InpPath
  The project's .inp file.
.PARAMETER OutCsv
  Output CSV. Default: "<inp name> - Space LPD and Misc Loads.csv" next to the .inp.
.PARAMETER IncludeUnconditioned
  Also export UNCONDITIONED / PLENUM spaces (with a ZoneType column filled in for every row).
.PARAMETER PassThru
  Also return the rows as objects.

.EXAMPLE
  .\Export-SpaceLoads.ps1 -InpPath "C:\...\Office Building2\Office Building2.inp"
  .\Export-SpaceLoads.ps1 -InpPath "C:\...\Office Building2\Office Building2.inp" -PassThru | Format-Table Space, 'LPD (W/ft2)', 'Misc Equip (W/ft2)'
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory)][string]$InpPath,
  [string]$OutCsv,
  [switch]$IncludeUnconditioned,
  [switch]$PassThru
)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture
$InpPath = (Resolve-Path -LiteralPath $InpPath).ProviderPath
if (-not $OutCsv) {
  $OutCsv = Join-Path (Split-Path $InpPath) (([IO.Path]::GetFileNameWithoutExtension($InpPath)) + ' - Space LPD and Misc Loads.csv')
}
$text = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($InpPath))
$lines = $text -split "`r?`n"

# ---- parse named commands into keyword maps ("NAME" = COMMAND, KEYWORD = value ..., ..)
$headerRx = '^\s*"([^"]+)"\s*=\s*([A-Za-z][A-Za-z0-9-]*)\s*(.*)$'
$kwRx = '^\s*([A-Z][A-Z0-9/-]*)\s*=\s*(.*)$'
$blocks = New-Object System.Collections.Generic.List[object]
$cur = $null; $kw = $null
foreach ($ln in $lines) {
  if ($ln -match $headerRx) {
    $cur = [pscustomobject]@{ Name = $Matches[1]; Cmd = $Matches[2].ToUpper(); Kw = [ordered]@{}; Like = $null }
    if ($Matches[3] -match '^LIKE\s+"([^"]+)"') { $cur.Like = $Matches[1] }
    $blocks.Add($cur); $kw = $null
    if ($ln -match '\.\.\s*$') { $cur = $null }
    continue
  }
  if ($null -eq $cur) { continue }
  if ($ln.Trim() -eq '..') { $cur = $null; continue }
  if ($ln -match $kwRx) { $kw = $Matches[1]; $cur.Kw[$kw] = $Matches[2].Trim() }
  elseif ($kw -and $ln.Trim()) { $cur.Kw[$kw] = $cur.Kw[$kw] + ' ' + $ln.Trim() }   # list continued on the next line
}
function Get-Nums([string]$v) {
  if (-not $v) { return @() }
  @([regex]::Matches($v, '[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?') | ForEach-Object { [double]::Parse($_.Value, $inv) })
}
function Get-Sum([string]$v) { $s = 0.0; foreach ($n in (Get-Nums $v)) { $s += $n }; $s }
function Get-Name([string]$v) { if ($v -match '"([^"]+)"') { $Matches[1] } else { $null } }
function Get-Mult($b) { $m = @(Get-Nums $b.Kw['MULTIPLIER']); if ($m.Count) { $m[0] } else { 1.0 } }

$polygons = @{}; $zoneOf = @{}
foreach ($b in $blocks) {
  if ($b.Cmd -eq 'POLYGON') { $polygons[$b.Name] = $b }
  if ($b.Cmd -eq 'ZONE') { $s = Get-Name $b.Kw['SPACE']; if ($s) { $zoneOf[$s] = $b.Name } }
}
function Get-PolygonArea([string]$name) {
  $p = $polygons[$name]; if (-not $p) { return $null }
  $pts = @($p.Kw.Keys | Where-Object { $_ -match '^V\d+$' } | Sort-Object { [int]$_.Substring(1) } | ForEach-Object { , @(Get-Nums $p.Kw[$_]) })
  $a = 0.0
  for ($i = 0; $i -lt $pts.Count; $i++) { $j = ($i + 1) % $pts.Count; $a += $pts[$i][0] * $pts[$j][1] - $pts[$j][0] * $pts[$i][1] }
  [math]::Abs($a) / 2
}
function Round-Half([double]$x, [int]$d) { [math]::Round($x, $d, [MidpointRounding]::ToEven) }   # half-to-even, as LV-B prints (1904.25 -> 1904.2)

# ---- warnings about values this script does not resolve
$spaceBlocks = @($blocks | Where-Object Cmd -eq 'SPACE')
if ($text -match '(?im)^\s*SET-DEFAULT\s+FOR\s+SPACE') { Write-Warning 'The file has SET-DEFAULT FOR SPACE: defaults it sets are not applied here.' }
$liked = @($spaceBlocks | Where-Object Like)
if ($liked.Count) { Write-Warning ("{0} space(s) use LIKE; inherited keywords are not resolved: {1}" -f $liked.Count, (($liked | ForEach-Object Name) -join ', ')) }

$absLt = @($spaceBlocks | Where-Object { $_.Kw.Contains('LIGHTING-KW') }).Count -gt 0
$absEq = @($spaceBlocks | Where-Object { $_.Kw.Contains('EQUIPMENT-KW') }).Count -gt 0
$rows = New-Object System.Collections.Generic.List[object]
$floor = $null; $floorMult = 1.0; $floorMultSet = $false
foreach ($b in $blocks) {
  if ($b.Cmd -eq 'FLOOR') { $floor = $b.Name; $floorMult = Get-Mult $b; $floorMultSet = $b.Kw.Contains('MULTIPLIER'); continue }
  if ($b.Cmd -ne 'SPACE') { continue }
  $zt = if ($b.Kw['ZONE-TYPE']) { $b.Kw['ZONE-TYPE'].ToUpper() } else { 'CONDITIONED' }   # DOE-2 default
  if ($zt -ne 'CONDITIONED' -and -not $IncludeUnconditioned) { continue }
  foreach ($k in 'LIGHTING-W/AREA', 'EQUIPMENT-W/AREA', 'LIGHTING-KW', 'EQUIPMENT-KW') {
    if ($b.Kw[$k] -and $b.Kw[$k] -match '[{#]') { Write-Warning "$($b.Name): $k is an expression ($($b.Kw[$k])); its numbers are summed as written." }
  }
  $shape = if ($b.Kw['SHAPE']) { $b.Kw['SHAPE'].ToUpper() } else { 'POLYGON' }
  $area = switch ($shape) {
    'BOX'      { $w = @(Get-Nums $b.Kw['WIDTH']); $d = @(Get-Nums $b.Kw['DEPTH']); if ($w.Count -and $d.Count) { $w[0] * $d[0] } }
    'NO-SHAPE' { $a = @(Get-Nums $b.Kw['AREA']); if ($a.Count) { $a[0] } }
    default    { Get-PolygonArea (Get-Name $b.Kw['POLYGON']) }
  }
  if ($null -eq $area) { Write-Warning "$($b.Name): area not found (SHAPE = $shape)." }
  # Matches LV-B "SPACE*FLOOR MULTIPLIER" (checked on every space of Office Building2 and
  # a hotel model): a MULTIPLIER on the FLOOR wins (floor x3 with space FLOOR-MULTIPLIER 3 -> 3,
  # and with FLOOR-MULTIPLIER 1 -> 3); otherwise the space's FLOOR-MULTIPLIER applies (x4 -> 4).
  $fm = @(Get-Nums $b.Kw['FLOOR-MULTIPLIER'])
  $fmult = if ($floorMultSet) { $floorMult } elseif ($fm.Count) { $fm[0] } else { 1.0 }
  $mult = (Get-Mult $b) * $fmult
  $lpd = Get-Sum $b.Kw['LIGHTING-W/AREA']; $epd = Get-Sum $b.Kw['EQUIPMENT-W/AREA']
  $ltAbs = Get-Sum $b.Kw['LIGHTING-KW']; $eqAbs = Get-Sum $b.Kw['EQUIPMENT-KW']
  $row = [ordered]@{ Space = $b.Name; Zone = [string]$zoneOf[$b.Name]; Floor = $floor }
  if ($IncludeUnconditioned) { $row['ZoneType'] = $zt }
  $row['Activity'] = ([string]$b.Kw['C-ACTIVITY-DESC']).Trim('*')
  $row['Area (ft2)'] = if ($null -ne $area) { Round-Half $area 1 } else { $null }
  $row['Multiplier'] = $mult
  $row['LPD (W/ft2)'] = Round-Half $lpd 5
  $row['Misc Equip (W/ft2)'] = Round-Half $epd 5
  $row['Lighting (kW)'] = if ($null -ne $area) { Round-Half (($lpd * $area / 1000 + $ltAbs) * $mult) 3 } else { $null }
  $row['Misc Equip (kW)'] = if ($null -ne $area) { Round-Half (($epd * $area / 1000 + $eqAbs) * $mult) 3 } else { $null }
  $row['LIGHTING-W/AREA (as entered)'] = [string]$b.Kw['LIGHTING-W/AREA']
  $row['EQUIPMENT-W/AREA (as entered)'] = [string]$b.Kw['EQUIPMENT-W/AREA']
  if ($absLt) { $row['LIGHTING-KW (as entered)'] = [string]$b.Kw['LIGHTING-KW'] }
  if ($absEq) { $row['EQUIPMENT-KW (as entered)'] = [string]$b.Kw['EQUIPMENT-KW'] }
  $rows.Add([pscustomobject]$row)
}
if (-not $rows.Count) { throw "No matching SPACE commands found in $InpPath" }

$rows | Export-Csv -LiteralPath $OutCsv -NoTypeInformation -Encoding UTF8
$tArea = 0.0; $tLt = 0.0; $tEq = 0.0
foreach ($r in $rows) { if ($null -ne $r.'Area (ft2)') { $tArea += $r.'Area (ft2)' * $r.Multiplier; $tLt += $r.'Lighting (kW)'; $tEq += $r.'Misc Equip (kW)' } }
Write-Host ("{0} spaces -> {1}" -f $rows.Count, $OutCsv)
Write-Host ("Area {0:N0} ft2 | lighting {1:N2} kW ({2:N3} W/ft2) | misc equipment {3:N2} kW ({4:N3} W/ft2)" -f $tArea, $tLt, (1000 * $tLt / [math]::Max($tArea, 1)), $tEq, (1000 * $tEq / [math]::Max($tArea, 1)))
$noZone = @($rows | Where-Object { -not $_.Zone })
if ($noZone.Count) { Write-Warning ("Spaces with no zone: " + (($noZone | ForEach-Object Space) -join ', ')) }
if ($PassThru) { $rows }
