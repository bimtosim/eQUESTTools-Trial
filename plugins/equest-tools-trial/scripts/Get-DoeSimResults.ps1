<#
.SYNOPSIS
  Extract BEPS, BEPU, PS-E and PS-F results from a DOE-2.2/2.3 .SIM file (eQUEST output).

.DESCRIPTION
  Read-only parser for the fixed-width DOE-2 summary reports:
    BEPS  - annual site energy by meter and end use (MBTU), site/source EUI, unmet hours
    BEPU  - annual utility energy by meter and end use (native units: KWH, THERM, ...)
    PS-E  - monthly energy, peak demand and peak timing for all electric / all fuel meters
    PS-F  - the same monthly table for each individual meter (what you compare to bills)

  Every row is checked: the 12 end-use columns must add up to the TOTAL column
  (within print rounding). Mismatches and overflow fields (*****) become warnings.

.PARAMETER SimPath
  One or more .SIM files.

.PARAMETER OutDir
  Optional. Writes <name>.results.json and <name>.tidy.csv (one value per row) per SIM file.

.PARAMETER AsJson
  Write the result as JSON to stdout instead of PowerShell objects.

.EXAMPLE
  .\Get-DoeSimResults.ps1 -SimPath "..\Office - Baseline Design.SIM" -AsJson

.EXAMPLE
  .\Get-DoeSimResults.ps1 -SimPath (Get-ChildItem ..\*.SIM).FullName -OutDir .\out
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
  [Alias('FullName')]
  [string[]]$SimPath,
  [string]$OutDir,
  [switch]$AsJson
)

begin {
  Set-StrictMode -Version 2.0
  $ErrorActionPreference = 'Stop'
  $Inv = [Globalization.CultureInfo]::InvariantCulture

  $EndUses = @('Lights','TaskLights','MiscEquip','SpaceHeating','SpaceCooling','HeatReject',
               'PumpsAux','VentFans','RefrigDisplay','HtPumpSupplem','DomesticHotWater','ExtUsage')
  $Months  = @('JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC')
  $FuelRx  = 'ELECTRICITY|NATURAL-GAS|LPG|FUEL-OIL|DIESEL-OIL|COAL|METHANOL|OTHER-FUEL|STEAM|CHILLED-WATER'

  # Column layout shared by BEPS/BEPU/PS-E/PS-F: 12-char label, 12 x 9-char end uses, 10-char total.
  function Split-Row([string]$line) {
    $p = $line.PadRight(130)
    $cells = for ($k = 0; $k -lt 12; $k++) { $p.Substring(12 + 9 * $k, 9).Trim() }
    [pscustomobject]@{ Label = $p.Substring(0, 12).Trim(); Cells = @($cells); Total = $p.Substring(120, 10).Trim() }
  }

  function To-Num([string]$s, [string]$ctx, $warn) {
    if ($s -eq '') { return $null }
    $v = 0.0
    if ([double]::TryParse($s, [Globalization.NumberStyles]::Float, $Inv, [ref]$v)) { return $v }
    $warn.Add("Unparseable value '$s' ($ctx)") | Out-Null
    return $null
  }

  # Turn a split row into an ordered end-use map; optionally verify the row sums to its total.
  function Row-Values($row, [bool]$numeric, [bool]$checkSum, [string]$ctx, $warn) {
    $o = [ordered]@{}
    for ($k = 0; $k -lt 12; $k++) {
      if ($numeric) { $o[$EndUses[$k]] = To-Num $row.Cells[$k] $ctx $warn } else { $o[$EndUses[$k]] = $row.Cells[$k] }
    }
    if ($row.Total -ne '') {
      if ($numeric) { $o['Total'] = To-Num $row.Total $ctx $warn } else { $o['Total'] = $row.Total }
    }
    if ($numeric -and $checkSum -and $o.Contains('Total') -and $null -ne $o['Total']) {
      # DOE-2 prints some cells to as few as 3 significant figures (e.g. PS-E fuel MBTU:
      # 10730 -> "10700."), so allow half a unit of the 3rd significant digit per cell.
      # A real column misalignment is off by orders of magnitude, far beyond this.
      $sum = 0.0; $tol = 1.0
      foreach ($v in @($EndUses | ForEach-Object { $o[$_] }) + @($o['Total'])) {
        if ($null -eq $v -or $v -eq 0) { continue }
        $tol += 0.5 * [Math]::Pow(10, [Math]::Max(0, [Math]::Floor([Math]::Log10([Math]::Abs($v))) + 1 - 3))
      }
      foreach ($e in $EndUses) { if ($null -ne $o[$e]) { $sum += $o[$e] } }
      if ([Math]::Abs($sum - $o['Total']) -gt $tol) {
        $warn.Add(("End uses sum to {0:N1} but TOTAL is {1:N1} ({2}) - check column alignment" -f $sum, $o['Total'], $ctx)) | Out-Null
      }
    }
    $o
  }

  # Split the file into report instances. Continued pages (same title, consecutive) are merged.
  function Get-Reports([string[]]$L) {
    $reports = New-Object System.Collections.Generic.List[object]
    $cur = $null
    for ($i = 0; $i -lt $L.Count; $i++) {
      $line = $L[$i]
      if ($line.StartsWith('REPORT- ')) {
        $title = ($line.Substring(8) -replace '\s+WEATHER FILE-.*$', '').Trim()
        $title = $title -replace '\s{2,}', ' '
        if ($null -ne $cur -and $cur.Title -eq $title) { continue }   # continuation page
        $cur = [pscustomobject]@{ Title = $title; Code = ($title -split ' ')[0]; Lines = New-Object System.Collections.Generic.List[string] }
        $reports.Add($cur)
        continue
      }
      if ($null -ne $cur) { $cur.Lines.Add($line) }
    }
    $reports
  }

  function Pick-Last($reports, [string]$code, [string]$titleRx, $warn) {
    $m = @($reports | Where-Object { $_.Code -eq $code -and $_.Title -match $titleRx })
    if ($m.Count -eq 0) { return $null }
    if ($m.Count -gt 1) { $warn.Add("Report '$($m[-1].Title)' appears $($m.Count) times; using the last one") | Out-Null }
    $m[-1]
  }

  function Parse-Unmet($lines) {
    $u = [ordered]@{}
    foreach ($l in $lines) {
      if ($l -match 'PERCENT OF HOURS ANY SYSTEM ZONE OUTSIDE OF THROTTLING RANGE\s*=\s*([\d.]+)') { $u.PctHoursZoneOutsideThrottling = [double]::Parse($Matches[1], $Inv) }
      elseif ($l -match 'PERCENT OF HOURS ANY PLANT LOAD NOT SATISFIED\s*=\s*([\d.]+)') { $u.PctHoursPlantLoadNotSatisfied = [double]::Parse($Matches[1], $Inv) }
      elseif ($l -match 'HOURS ANY ZONE ABOVE COOLING THROTTLING RANGE\s*=\s*(\d+)') { $u.HoursUnderCooled = [int]$Matches[1] }
      elseif ($l -match 'HOURS ANY ZONE BELOW HEATING THROTTLING RANGE\s*=\s*(\d+)') { $u.HoursUnderHeated = [int]$Matches[1] }
    }
    $u
  }

  # BEPS / BEPU: meter header line, then a units row; BEPS adds a building total row after '====='.
  function Parse-Annual($rep, $warn) {
    $meters = New-Object System.Collections.Generic.List[object]
    $total = $null; $pendingMeter = $null; $afterRule = $false
    foreach ($l in $rep.Lines) {
      if ($l -match "^(\S.*?)\s+($FuelRx)\s*$") { $pendingMeter = @{ Meter = $Matches[1].Trim(); Fuel = $Matches[2] }; continue }
      if ($l -match '^\s+=====') { $afterRule = $true; continue }
      if ($l.Length -gt 21 -and $l -match '^\s{2,}[A-Z]+\s+[-\d.*]') {
        $row = Split-Row $l
        if ($null -ne $pendingMeter) {
          $ctx = "$($rep.Code) $($pendingMeter.Meter)"
          $meters.Add([pscustomobject][ordered]@{
            Meter = $pendingMeter.Meter; Fuel = $pendingMeter.Fuel; Unit = $row.Label
            EndUses = (Row-Values $row $true $true $ctx $warn) })
          $pendingMeter = $null
        } elseif ($afterRule -and $null -eq $total) {
          $total = [pscustomobject][ordered]@{ Unit = $row.Label; EndUses = (Row-Values $row $true $true "$($rep.Code) building total" $warn) }
        }
      }
    }
    $r = [ordered]@{ Meters = $meters.ToArray() }
    if ($null -ne $total) { $r.BuildingTotal = $total }
    foreach ($l in $rep.Lines) {
      if ($l -match 'TOTAL SITE ENERGY\s+([\d.]+)\s+MBTU\s+([\d.]+)\s+KBTU/SQFT-YR GROSS-AREA\s+([\d.]+)') {
        $r.SiteEnergyMBtu = [double]::Parse($Matches[1], $Inv); $r.SiteEuiGross = [double]::Parse($Matches[2], $Inv); $r.SiteEuiNet = [double]::Parse($Matches[3], $Inv)
      } elseif ($l -match 'TOTAL SOURCE ENERGY\s+([\d.]+)\s+MBTU\s+([\d.]+)\s+KBTU/SQFT-YR GROSS-AREA\s+([\d.]+)') {
        $r.SourceEnergyMBtu = [double]::Parse($Matches[1], $Inv); $r.SourceEuiGross = [double]::Parse($Matches[2], $Inv); $r.SourceEuiNet = [double]::Parse($Matches[3], $Inv)
      }
    }
    if ($rep.Code -eq 'BEPU') {
      $fuelTotals = New-Object System.Collections.Generic.List[object]
      foreach ($l in $rep.Lines) {
        if ($l -match '^\s+TOTAL\s+(\S+)\s+([\d.]+)\s+(\S+)\s+([\d.]+)\s+\S+\s*/SQFT-YR GROSS-AREA') {
          $fuelTotals.Add([pscustomobject][ordered]@{ Fuel = $Matches[1]; Total = [double]::Parse($Matches[2], $Inv); Unit = $Matches[3]; PerSqftGross = [double]::Parse($Matches[4], $Inv) })
        }
      }
      $r.FuelTotals = $fuelTotals.ToArray()
    }
    $r.Unmet = Parse-Unmet $rep.Lines
    $r
  }

  # PS-E / PS-F: per month: energy row, peak demand row, peak day/hr, peak-coincident end uses, peak pct.
  function Parse-Monthly($rep, $warn) {
    $out = New-Object System.Collections.Generic.List[object]
    $month = $null; $rowIdx = 0
    foreach ($l in $rep.Lines) {
      $t = $l.Trim()
      if ($Months -contains $t) { $month = $t; $rowIdx = 0; continue }
      if ($l -match '^\s+=====') { $month = 'ANNUAL'; $rowIdx = 0; continue }
      if ($null -eq $month -or $t -eq '' -or $l.Length -lt 21) { continue }
      $row = Split-Row $l
      if ($row.Label -eq '' -or $row.Label -match '^-+$') { continue }
      $kind = switch ($rowIdx) { 0 { 'Energy' } 1 { 'PeakDemand' } 2 { 'PeakTime' } 3 { 'PeakCoincidentEndUse' } 4 { 'PeakPct' } default { $null } }
      $rowIdx++
      if ($null -eq $kind) { continue }
      $numeric = ($kind -ne 'PeakTime')
      $check = ($kind -eq 'Energy')
      $out.Add([pscustomobject][ordered]@{
        Month = $month; Row = $kind; Label = $row.Label
        Values = (Row-Values $row $numeric $check "$($rep.Title) $month $kind" $warn) })
    }
    $out.ToArray()
  }

  function Get-RunInfo([string[]]$L) {
    $info = [ordered]@{ Title = $null; Engine = $null; RunDate = $null; RunTime = $null; WeatherFile = $null }
    for ($i = 0; $i -lt [Math]::Min($L.Count, 5000); $i++) {
      if ($null -eq $info.Engine -and $L[$i] -match '^(.*?)\s{2,}(DOE-2\.\S+)\s+(\d+/\s?\d+/\d{4})\s+(\d+:\d+:\d+)') {
        $info.Title = $Matches[1].Trim(); $info.Engine = $Matches[2]; $info.RunDate = ($Matches[3] -replace '\s', ''); $info.RunTime = $Matches[4]
      }
      if ($null -eq $info.WeatherFile -and $L[$i] -match 'WEATHER FILE-\s*(.+?)\s*$') { $info.WeatherFile = $Matches[1] }
      if ($null -ne $info.Engine -and $null -ne $info.WeatherFile) { break }
    }
    $info
  }

  function ConvertTo-Tidy($res) {
    $rows = New-Object System.Collections.Generic.List[object]
    $src = $res.SimFile
    foreach ($rep in @('BEPS','BEPU')) {
      if ($null -eq $res[$rep]) { continue }
      foreach ($m in $res[$rep].Meters) {
        foreach ($k in $m.EndUses.Keys) { $rows.Add([pscustomobject]@{ Sim = $src; Report = $rep; Scope = $m.Meter; Fuel = $m.Fuel; Month = 'ANNUAL'; Row = 'Energy'; EndUse = $k; Value = $m.EndUses[$k]; Unit = $m.Unit }) }
      }
    }
    foreach ($key in @('PSE_Electric','PSE_Fuel')) {
      if ($null -eq $res[$key]) { continue }
      foreach ($r in $res[$key]) { if ($r.Row -eq 'PeakTime') { continue }
        foreach ($k in $r.Values.Keys) { $rows.Add([pscustomobject]@{ Sim = $src; Report = 'PS-E'; Scope = $key; Fuel = ''; Month = $r.Month; Row = $r.Row; EndUse = $k; Value = $r.Values[$k]; Unit = $r.Label }) } }
    }
    foreach ($meter in $res.PSF_ByMeter.Keys) {
      foreach ($r in $res.PSF_ByMeter[$meter]) { if ($r.Row -eq 'PeakTime') { continue }
        foreach ($k in $r.Values.Keys) { $rows.Add([pscustomobject]@{ Sim = $src; Report = 'PS-F'; Scope = $meter; Fuel = ''; Month = $r.Month; Row = $r.Row; EndUse = $k; Value = $r.Values[$k]; Unit = $r.Label }) } }
    }
    $rows
  }

  if ($OutDir) { New-Item -ItemType Directory -Force -Path $OutDir | Out-Null }
  $all = New-Object System.Collections.Generic.List[object]
}

process {
  foreach ($p in $SimPath) {
    $full = (Resolve-Path -LiteralPath $p).ProviderPath
    $warn = New-Object System.Collections.Generic.List[string]
    $L = [IO.File]::ReadAllLines($full)
    $reports = Get-Reports $L

    $res = [ordered]@{ SimFile = $full; Run = (Get-RunInfo $L) }

    $beps = Pick-Last $reports 'BEPS' '.' $warn
    $bepu = Pick-Last $reports 'BEPU' '.' $warn
    $res.BEPS = $(if ($beps) { Parse-Annual $beps $warn } else { $warn.Add('BEPS report not found'); $null })
    $res.BEPU = $(if ($bepu) { Parse-Annual $bepu $warn } else { $warn.Add('BEPU report not found'); $null })

    $pseE = Pick-Last $reports 'PS-E' 'Electric Meters' $warn
    $pseF = Pick-Last $reports 'PS-E' 'Fuel Meters' $warn
    $res.PSE_Electric = $(if ($pseE) { Parse-Monthly $pseE $warn } else { $warn.Add('PS-E (electric) report not found'); $null })
    $res.PSE_Fuel     = $(if ($pseF) { Parse-Monthly $pseF $warn } else { $null })

    $psf = [ordered]@{}
    foreach ($r in $reports) {
      if ($r.Code -eq 'PS-F' -and $r.Title -match 'Summary for\s+(.+)$') {
        $meter = $Matches[1].Trim()
        if ($psf.Contains($meter)) { $warn.Add("PS-F for '$meter' appears more than once; using the last one") }
        $psf[$meter] = Parse-Monthly $r $warn
      }
    }
    $res.PSF_ByMeter = $psf

    # Cross-check: BEPS building total vs sum of PS-E annual totals (both MBTU-convertible).
    if ($res.BEPS -and $res.BEPS.Contains('BuildingTotal') -and $null -ne $res.PSE_Electric) {
      $kwh = @($res.PSE_Electric | Where-Object { $_.Month -eq 'ANNUAL' -and $_.Row -eq 'Energy' })
      $elecMeter = @($res.BEPS.Meters | Where-Object { $_.Fuel -eq 'ELECTRICITY' })
      if ($kwh.Count -eq 1 -and $elecMeter.Count -ge 1) {
        $bepsElec = 0.0; foreach ($m in $elecMeter) { $bepsElec += $m.EndUses['Total'] }
        $pseElecMBtu = $kwh[0].Values['Total'] * 3412.14 / 1e6
        if ([Math]::Abs($pseElecMBtu - $bepsElec) -gt [Math]::Max(1.0, 0.005 * $bepsElec)) {
          $warn.Add(("BEPS electricity {0:N1} MBTU differs from PS-E annual {1:N1} MBTU" -f $bepsElec, $pseElecMBtu))
        }
      }
    }

    $res.ReportsFound = @($reports | ForEach-Object { $_.Code } | Select-Object -Unique)
    $res.Warnings = $warn.ToArray()

    if ($OutDir) {
      $base = Join-Path $OutDir ([IO.Path]::GetFileNameWithoutExtension($full))
      $res | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath "$base.results.json" -Encoding UTF8
      ConvertTo-Tidy $res | Export-Csv -LiteralPath "$base.tidy.csv" -NoTypeInformation -Encoding UTF8
    }
    $all.Add([pscustomobject]$res)
  }
}

end {
  if ($AsJson) { if ($all.Count -eq 1) { $all[0] | ConvertTo-Json -Depth 8 } else { $all.ToArray() | ConvertTo-Json -Depth 8 } }
  else { $all.ToArray() }
}
