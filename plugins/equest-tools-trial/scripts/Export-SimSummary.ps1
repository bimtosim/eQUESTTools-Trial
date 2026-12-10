<#
.SYNOPSIS
  Export eQUEST / DOE-2.3 .SIM results as spreadsheet-ready summary tables (CSV and optional .xlsx).

.DESCRIPTION
  Reads one or more .SIM files with Get-DoeSimResults.ps1 (same folder) and writes readable tables:

    <Name>_Summary.csv   one row per run: kWh, peak kW, therms (and any other fuel), site/source
                         energy and EUI, floor area, unmet load hours, parser warnings
    <Name>_EndUses.csv   one row per run and end use, one column per meter in its own unit (BEPU)
                         plus site MBtu (BEPS); a Total row per run
    <Name>_Monthly.csv   one row per run and month (+ ANNUAL): energy, peak demand and peak time
                         for every meter (PS-F) - the layout you compare to utility bills
    <Name>_Compare.csv   only with 2+ runs: every total, end use, EUI and unmet-hour figure side by
                         side, with the difference and % change of each run from the first run

  -Xlsx also writes <Name>.xlsx with one tab per table (no Excel needed). The .SIM files are only read.

.PARAMETER SimPath
  One or more .SIM files (accepts pipeline input from Get-ChildItem).

.PARAMETER OutDir
  Folder for the output files. Default: the folder of the first .SIM file.

.PARAMETER Name
  Base name for the output files (<Name>_Summary.csv ...). Default: the run name for one .SIM,
  otherwise 'SimSummary'. Existing output files with the same name are replaced.

.PARAMETER RunName
  Labels for the runs, in the same order as the .SIM files. Default: the file name without
  ' - Baseline Design'.

.PARAMETER Xlsx
  Also write <Name>.xlsx with the tables as tabs.

.PARAMETER PassThru
  Return the tables as objects.

.EXAMPLE
  .\Export-SimSummary.ps1 -SimPath "..\OB2Base_run\OB2Base_run - Baseline Design.SIM" -Xlsx

.EXAMPLE
  .\Export-SimSummary.ps1 -SimPath $pre, $post -RunName Pre, Post -OutDir .\out -Name Calibration -Xlsx
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
  [Alias('FullName')]
  [string[]]$SimPath,
  [string]$OutDir,
  [string]$Name,
  [string[]]$RunName,
  [switch]$Xlsx,
  [switch]$PassThru
)

begin {
  Set-StrictMode -Version 2.0
  $ErrorActionPreference = 'Stop'
  $Inv = [Globalization.CultureInfo]::InvariantCulture
  $parser = Join-Path $PSScriptRoot 'Get-DoeSimResults.ps1'
  if (-not (Test-Path -LiteralPath $parser)) { throw "Get-DoeSimResults.ps1 not found next to this script ($PSScriptRoot)" }
  $paths = New-Object System.Collections.Generic.List[string]

  $EndUseNames = [ordered]@{
    Lights = 'Lights'; TaskLights = 'Task Lights'; MiscEquip = 'Misc Equip'; SpaceHeating = 'Space Heating'
    SpaceCooling = 'Space Cooling'; HeatReject = 'Heat Reject'; PumpsAux = 'Pumps & Aux'; VentFans = 'Vent Fans'
    RefrigDisplay = 'Refrig Display'; HtPumpSupplem = 'Ht Pump Supplem'; DomesticHotWater = 'Domest Hot Wtr'
    ExtUsage = 'Ext Usage'
  }
  $MonthNames = @('JAN','FEB','MAR','APR','MAY','JUN','JUL','AUG','SEP','OCT','NOV','DEC')
  $MonthTitle = @('Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec')

  function Get-Key($dict, [string]$key) {
    if ($null -eq $dict) { return $null }
    if ($dict -is [Collections.IDictionary]) { if ($dict.Contains($key)) { return $dict[$key] } else { return $null } }
    $p = $dict.PSObject.Properties[$key]; if ($p) { return $p.Value } else { return $null }
  }

  # LV-B floor areas (last occurrence wins, as for the other reports).
  function Get-Areas([string[]]$SimLines) {
    $a = [ordered]@{ Conditioned = $null; Total = $null }
    foreach ($line in $SimLines) {
      if ($line -match '^CONDITIONED FLOOR AREA\s*=\s*([\d.]+)\s*SQFT') { $a.Conditioned = [double]::Parse($Matches[1], $Inv) }
      elseif ($line -match '^BUILDING TOTALS\s.*?([\d.]+)\s+([\d.]+)\s*$') { $a.Total = [double]::Parse($Matches[1], $Inv) }
    }
    $a
  }

  # 'DAY/HR' (monthly) -> 'Jan 2 hr 11'; 'MON/DY' (annual) -> 'Jul 14'. Text, so Excel keeps it as is.
  function Format-PeakTime([string]$s, [string]$month) {
    if ([string]::IsNullOrWhiteSpace($s)) { return '' }
    $p = @($s -split '/' | ForEach-Object { $_.Trim() })
    if ($p.Count -ne 2) { return $s }
    if ($month -eq 'ANNUAL') {
      $mi = 0; if ([int]::TryParse($p[0], [ref]$mi) -and $mi -ge 1 -and $mi -le 12) { return "$($MonthTitle[$mi-1]) $($p[1])" }
      return $s
    }
    "$($MonthTitle[[array]::IndexOf($MonthNames, $month)]) $($p[0]) hr $($p[1])"
  }

  function Get-Unique([string]$base, $used) {
    $n = $base; $k = 2
    while ($used.Contains($n)) { $n = "$base ($k)"; $k++ }
    $used.Add($n) | Out-Null; $n
  }

  # ---- minimal .xlsx writer (inline strings, bold frozen header, column widths) ----
  function ConvertTo-XmlText([string]$s) {
    $s = [regex]::Replace($s, '[\x00-\x08\x0B\x0C\x0E-\x1F]', '')
    [Security.SecurityElement]::Escape($s)
  }
  function Get-ColName([int]$i) {   # 0-based -> A, B, ... AA
    $n = ''; $i++
    while ($i -gt 0) { $m = ($i - 1) % 26; $n = [char](65 + $m) + $n; $i = [int][Math]::Floor(($i - 1) / 26) }
    $n
  }
  function Write-XlsxFile([string]$path, $sheets) {
    Add-Type -AssemblyName System.IO.Compression
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    if (Test-Path -LiteralPath $path) { Remove-Item -LiteralPath $path }   # our own output; fails clearly if open in Excel
    $fs = [IO.File]::Open($path, [IO.FileMode]::CreateNew)
    $zip = New-Object System.IO.Compression.ZipArchive($fs, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
      $add = {
        param($entryName, $text)
        $e = $zip.CreateEntry($entryName)
        $w = New-Object IO.StreamWriter($e.Open(), $utf8)
        try { $w.Write($text) } finally { $w.Dispose() }
      }
      $ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>'
      for ($i = 1; $i -le $sheets.Count; $i++) { $ct += "<Override PartName=`"/xl/worksheets/sheet$i.xml`" ContentType=`"application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml`"/>" }
      & $add '[Content_Types].xml' ($ct + '</Types>')
      & $add '_rels/.rels' '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>'
      $wb = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets>'
      $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      for ($i = 1; $i -le $sheets.Count; $i++) {
        $wb += "<sheet name=`"$(ConvertTo-XmlText $sheets[$i-1].Name)`" sheetId=`"$i`" r:id=`"rId$i`"/>"
        $rels += "<Relationship Id=`"rId$i`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet`" Target=`"worksheets/sheet$i.xml`"/>"
      }
      $n = $sheets.Count + 1
      & $add 'xl/workbook.xml' ($wb + '</sheets></workbook>')
      & $add 'xl/_rels/workbook.xml.rels' ($rels + "<Relationship Id=`"rId$n`" Type=`"http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles`" Target=`"styles.xml`"/></Relationships>")
      # styles: 0 default, 1 bold header, 2 '#,##0', 3 '#,##0.0' (4, 5 spare)
      & $add 'xl/styles.xml' '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><numFmts count="2"><numFmt numFmtId="164" formatCode="#,##0.0"/><numFmt numFmtId="165" formatCode="0.0%"/></numFmts><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="6"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/><xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="2" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/><xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs></styleSheet>'

      for ($si = 0; $si -lt $sheets.Count; $si++) {
        $rows = @($sheets[$si].Rows)
        $cols = @($sheets[$si].Columns)
        $width = @($cols | ForEach-Object { [Math]::Min(45, [Math]::Max(8, $_.Length + 2)) })
        $sb = New-Object Text.StringBuilder
        $hdr = New-Object Text.StringBuilder
        [void]$hdr.Append('<row r="1">')
        for ($c = 0; $c -lt $cols.Count; $c++) { [void]$hdr.Append("<c r=`"$(Get-ColName $c)1`" t=`"inlineStr`" s=`"1`"><is><t>$(ConvertTo-XmlText $cols[$c])</t></is></c>") }
        [void]$hdr.Append('</row>')
        $r = 1
        foreach ($row in $rows) {
          $r++
          [void]$sb.Append("<row r=`"$r`">")
          for ($c = 0; $c -lt $cols.Count; $c++) {
            $v = $row.PSObject.Properties[$cols[$c]].Value
            if ($null -eq $v -or ($v -is [string] -and $v -eq '')) { continue }
            $ref = "$(Get-ColName $c)$r"
            if ($v -is [double] -or $v -is [int] -or $v -is [long] -or $v -is [decimal]) {
              $d = [double]$v
              if ([double]::IsNaN($d) -or [double]::IsInfinity($d)) { continue }
              $st = if ([Math]::Abs($d) -ge 1000) { 2 } elseif ($cols[$c] -match 'EUI|area|%') { 3 } else { 0 }
              [void]$sb.Append("<c r=`"$ref`" s=`"$st`"><v>$($d.ToString('R', $Inv))</v></c>")
              $len = $d.ToString('N1', $Inv).Length
            } else {
              $t = [string]$v
              [void]$sb.Append("<c r=`"$ref`" t=`"inlineStr`"><is><t xml:space=`"preserve`">$(ConvertTo-XmlText $t)</t></is></c>")
              $len = $t.Length
            }
            if ($len + 2 -gt $width[$c]) { $width[$c] = [Math]::Min(45, $len + 2) }
          }
          [void]$sb.Append('</row>')
        }
        $colXml = ''
        for ($c = 0; $c -lt $cols.Count; $c++) { $colXml += "<col min=`"$($c+1)`" max=`"$($c+1)`" width=`"$($width[$c])`" customWidth=`"1`"/>" }
        $xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>' +
               "<cols>$colXml</cols><sheetData>$($hdr.ToString())$($sb.ToString())</sheetData></worksheet>"
        & $add "xl/worksheets/sheet$($si+1).xml" $xml
      }
    } finally { $zip.Dispose(); $fs.Dispose() }
  }

  # Build rows as ordered dictionaries, then give every row of a table the same columns.
  function ConvertTo-Table($dicts, [string[]]$columns) {
    foreach ($d in $dicts) {
      $o = [ordered]@{}
      foreach ($c in $columns) { $o[$c] = $(if ($d.Contains($c)) { $d[$c] } else { $null }) }
      [pscustomobject]$o
    }
  }
}

process { foreach ($p in $SimPath) { $paths.Add((Resolve-Path -LiteralPath $p).ProviderPath) } }

end {
  # powershell.exe -File with redirected (empty) stdin skips the process block; fall back to the parameter.
  if ($paths.Count -eq 0 -and $SimPath) { foreach ($p in $SimPath) { $paths.Add((Resolve-Path -LiteralPath $p).ProviderPath) } }
  if ($paths.Count -eq 0) { throw 'No .SIM files given.' }
  if ($RunName -and $RunName.Count -ne $paths.Count) { throw "-RunName has $($RunName.Count) labels for $($paths.Count) .SIM files." }

  # ---- parse every run ----
  $runs = New-Object System.Collections.Generic.List[object]
  $used = New-Object System.Collections.Generic.HashSet[string]
  for ($i = 0; $i -lt $paths.Count; $i++) {
    $f = $paths[$i]
    $res = & $parser -SimPath $f
    $label = if ($RunName) { $RunName[$i] } else { [IO.Path]::GetFileNameWithoutExtension($f) -replace '\s+-\s+Baseline Design$', '' }
    $label = Get-Unique $label $used
    $areas = Get-Areas ([IO.File]::ReadAllLines($f))
    foreach ($w in @($res.Warnings)) { Write-Warning "${label}: $w" }
    $runs.Add([pscustomobject]@{ Label = $label; File = $f; Res = $res; Areas = $areas })
  }

  # ---- Summary ----
  $sumRows = New-Object System.Collections.Generic.List[object]
  $sumCols = New-Object System.Collections.Generic.List[string]
  foreach ($c in 'Run','Building','Run date','Weather file','Conditioned area (ft2)','Total area (ft2)') { $sumCols.Add($c) }
  $fuelCols = New-Object System.Collections.Generic.List[string]
  foreach ($run in $runs) {
    $bepu = Get-Key $run.Res 'BEPU'
    foreach ($ft in @(Get-Key $bepu 'FuelTotals')) {
      if ($null -eq $ft) { continue }
      $c = "$($ft.Fuel) ($($ft.Unit))"; if (-not $fuelCols.Contains($c)) { $fuelCols.Add($c) }
    }
  }
  foreach ($c in $fuelCols) { $sumCols.Add($c) }
  foreach ($c in 'Peak electric demand (kW)','Peak electric date','Site energy (MBtu)','Site EUI (kBtu/ft2)','Source energy (MBtu)','Source EUI (kBtu/ft2)',
                 'Hours under-cooled','Hours under-heated','Zone outside throttling (% hrs)','Plant load not met (% hrs)','Parser warnings','SIM file') { $sumCols.Add($c) }

  foreach ($run in $runs) {
    $res = $run.Res; $beps = Get-Key $res 'BEPS'; $bepu = Get-Key $res 'BEPU'; $unmet = Get-Key $beps 'Unmet'
    $d = [ordered]@{
      'Run' = $run.Label; 'Building' = $res.Run.Title; 'Run date' = "$($res.Run.RunDate) $($res.Run.RunTime)"
      'Weather file' = $res.Run.WeatherFile
      'Conditioned area (ft2)' = $run.Areas.Conditioned; 'Total area (ft2)' = $run.Areas.Total
    }
    foreach ($ft in @(Get-Key $bepu 'FuelTotals')) { if ($ft) { $d["$($ft.Fuel) ($($ft.Unit))"] = $ft.Total } }
    $pk = @(@(Get-Key $res 'PSE_Electric') | Where-Object { $_ -and $_.Month -eq 'ANNUAL' })
    $pkD = @($pk | Where-Object Row -eq 'PeakDemand'); $pkT = @($pk | Where-Object Row -eq 'PeakTime')
    if ($pkD.Count) { $d['Peak electric demand (kW)'] = $pkD[0].Values['Total'] }
    if ($pkT.Count) { $d['Peak electric date'] = Format-PeakTime $pkT[0].Values['Total'] 'ANNUAL' }
    $d['Site energy (MBtu)'] = Get-Key $beps 'SiteEnergyMBtu'; $d['Site EUI (kBtu/ft2)'] = Get-Key $beps 'SiteEuiGross'
    $d['Source energy (MBtu)'] = Get-Key $beps 'SourceEnergyMBtu'; $d['Source EUI (kBtu/ft2)'] = Get-Key $beps 'SourceEuiGross'
    $d['Hours under-cooled'] = Get-Key $unmet 'HoursUnderCooled'; $d['Hours under-heated'] = Get-Key $unmet 'HoursUnderHeated'
    $d['Zone outside throttling (% hrs)'] = Get-Key $unmet 'PctHoursZoneOutsideThrottling'
    $d['Plant load not met (% hrs)'] = Get-Key $unmet 'PctHoursPlantLoadNotSatisfied'
    $d['Parser warnings'] = @($res.Warnings).Count
    $d['SIM file'] = $run.File
    $sumRows.Add($d)
  }
  $summary = @(ConvertTo-Table $sumRows $sumCols)

  # ---- End uses (BEPU native units per meter + BEPS site MBtu) ----
  $meterCols = New-Object System.Collections.Generic.List[string]
  foreach ($run in $runs) {
    foreach ($m in @(Get-Key (Get-Key $run.Res 'BEPU') 'Meters')) {
      if ($null -eq $m) { continue }
      $c = "$($m.Meter) $($m.Fuel) ($($m.Unit))"; if (-not $meterCols.Contains($c)) { $meterCols.Add($c) }
    }
  }
  $euCols = @('Run','End use') + $meterCols.ToArray() + @('Site total (MBtu)', 'Share of site (%)')
  $euRows = New-Object System.Collections.Generic.List[object]
  foreach ($run in $runs) {
    $bepuM = @(Get-Key (Get-Key $run.Res 'BEPU') 'Meters' | Where-Object { $_ })
    $bepsT = Get-Key (Get-Key $run.Res 'BEPS') 'BuildingTotal'
    $site = if ($bepsT) { $bepsT.EndUses['Total'] } else { $null }
    foreach ($k in @($EndUseNames.Keys) + @('Total')) {
      $d = [ordered]@{ 'Run' = $run.Label; 'End use' = $(if ($k -eq 'Total') { 'Total' } else { $EndUseNames[$k] }) }
      $any = $false
      foreach ($m in $bepuM) {
        $v = $m.EndUses[$k]; $d["$($m.Meter) $($m.Fuel) ($($m.Unit))"] = $v
        if ($v) { $any = $true }
      }
      if ($bepsT) {
        $v = $bepsT.EndUses[$k]; $d['Site total (MBtu)'] = $v
        if ($v) { $any = $true; if ($site) { $d['Share of site (%)'] = [Math]::Round(100.0 * $v / $site, 1) } }
      }
      if ($any -or $k -eq 'Total') { $euRows.Add($d) }   # skip end uses that are zero on every meter
    }
  }
  $endUses = @(ConvertTo-Table $euRows $euCols)

  # ---- Monthly by meter (PS-F) ----
  $monCols = New-Object System.Collections.Generic.List[string]
  $monCols.Add('Run'); $monCols.Add('Month')
  $monRows = New-Object System.Collections.Generic.List[object]
  foreach ($run in $runs) {
    $psf = Get-Key $run.Res 'PSF_ByMeter'
    $byMonth = [ordered]@{}; foreach ($mn in $MonthNames + @('ANNUAL')) { $byMonth[$mn] = [ordered]@{ 'Run' = $run.Label; 'Month' = $(if ($mn -eq 'ANNUAL') { 'Annual' } else { $MonthTitle[[array]::IndexOf($MonthNames, $mn)] }) } }
    if ($psf) {
      foreach ($meter in $psf.Keys) {
        foreach ($r in @($psf[$meter])) {
          if (-not $byMonth.Contains($r.Month)) { continue }
          switch ($r.Row) {
            'Energy'     { $c = "$meter ($($r.Label))" }
            'PeakDemand' { $c = "$meter peak ($($r.Label -replace '^MAX\s+', ''))" }
            'PeakTime'   { $c = "$meter peak time" }
            default      { $c = $null }
          }
          if ($null -eq $c) { continue }
          if (-not $monCols.Contains($c)) { $monCols.Add($c) }
          $byMonth[$r.Month][$c] = $(if ($r.Row -eq 'PeakTime') { Format-PeakTime $r.Values['Total'] $r.Month } else { $r.Values['Total'] })
        }
      }
    }
    foreach ($d in $byMonth.Values) { $monRows.Add($d) }
  }
  $monthly = @(ConvertTo-Table $monRows $monCols)

  # ---- Compare (2+ runs) ----
  $compare = @()
  if ($runs.Count -ge 2) {
    $items = New-Object System.Collections.Generic.List[object]     # Item, Unit, values per run label
    $index = @{}
    function Add-Item([string]$item, [string]$unit, [string]$runLabel, $value) {
      $key = "$item|$unit"
      if (-not $index.ContainsKey($key)) { $o = [ordered]@{ 'Item' = $item; 'Unit' = $unit }; $index[$key] = $o; $items.Add($o) }
      $index[$key][$runLabel] = $value
    }
    foreach ($run in $runs) {
      $s = $summary | Where-Object Run -eq $run.Label
      foreach ($c in $fuelCols) { if ($c -match '^(.*) \((.*)\)$') { Add-Item "Total $($Matches[1].ToLower())" $Matches[2] $run.Label $s.$c } }
      Add-Item 'Peak electric demand' 'kW' $run.Label $s.'Peak electric demand (kW)'
      Add-Item 'Site energy' 'MBtu' $run.Label $s.'Site energy (MBtu)'
      Add-Item 'Site EUI' 'kBtu/ft2' $run.Label $s.'Site EUI (kBtu/ft2)'
      Add-Item 'Source energy' 'MBtu' $run.Label $s.'Source energy (MBtu)'
      Add-Item 'Source EUI' 'kBtu/ft2' $run.Label $s.'Source EUI (kBtu/ft2)'
      Add-Item 'Hours under-cooled' 'hr' $run.Label $s.'Hours under-cooled'
      Add-Item 'Hours under-heated' 'hr' $run.Label $s.'Hours under-heated'
    }
    foreach ($run in $runs) {
      foreach ($m in @(Get-Key (Get-Key $run.Res 'BEPU') 'Meters' | Where-Object { $_ })) {
        foreach ($k in $EndUseNames.Keys) { Add-Item "$($m.Meter) $($EndUseNames[$k])" $m.Unit $run.Label $m.EndUses[$k] }
      }
    }
    $first = $runs[0].Label
    $cmpCols = New-Object System.Collections.Generic.List[string]
    $cmpCols.Add('Item'); $cmpCols.Add('Unit'); foreach ($run in $runs) { $cmpCols.Add($run.Label) }
    for ($i = 1; $i -lt $runs.Count; $i++) { $cmpCols.Add("$($runs[$i].Label) - $first"); $cmpCols.Add("$($runs[$i].Label) vs $first %") }
    $cmpRows = New-Object System.Collections.Generic.List[object]
    foreach ($o in $items) {
      $vals = @($runs | ForEach-Object { $o[$_.Label] })
      if ($o['Item'] -notmatch '^Total|^Peak|^Site|^Source|^Hours' -and -not ($vals | Where-Object { $_ })) { continue }  # end use zero in all runs
      $b = $o[$first]
      for ($i = 1; $i -lt $runs.Count; $i++) {
        $v = $o[$runs[$i].Label]
        if ($null -ne $v -and $null -ne $b) {
          $o["$($runs[$i].Label) - $first"] = [Math]::Round([double]$v - [double]$b, 3)
          if ([double]$b -ne 0) { $o["$($runs[$i].Label) vs $first %"] = [Math]::Round(100.0 * ([double]$v - [double]$b) / [Math]::Abs([double]$b), 1) }
        }
      }
      $cmpRows.Add($o)
    }
    $compare = @(ConvertTo-Table $cmpRows $cmpCols)
  }

  # ---- write ----
  if (-not $OutDir) { $OutDir = Split-Path -Parent $paths[0] }
  if (-not $Name) { $Name = if ($runs.Count -eq 1) { $runs[0].Label } else { 'SimSummary' } }
  New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
  $tables = [ordered]@{ Summary = $summary; EndUses = $endUses; Monthly = $monthly }
  $colsOf = @{ Summary = $sumCols.ToArray(); EndUses = $euCols; Monthly = $monCols.ToArray() }
  if ($compare.Count) { $tables.Compare = $compare; $colsOf.Compare = $cmpCols.ToArray() }

  $written = New-Object System.Collections.Generic.List[string]
  foreach ($t in $tables.Keys) {
    $csv = Join-Path $OutDir "${Name}_$t.csv"
    $tables[$t] | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8
    $written.Add($csv)
  }
  if ($Xlsx) {
    $xl = Join-Path $OutDir "$Name.xlsx"
    $sheets = @(foreach ($t in $tables.Keys) { [pscustomobject]@{ Name = $t; Rows = $tables[$t]; Columns = $colsOf[$t] } })
    Write-XlsxFile $xl $sheets
    $written.Add($xl)
  }
  foreach ($w in $written) { Write-Host "Wrote $w" }
  if ($PassThru) { [pscustomobject]$tables }
}
