# Script 10: Azure vCPU quota report (Excel, ready to share).
#
#   .\quota-report.ps1                               all regions -> quota-report.xlsx (needs Excel)
#   .\quota-report.ps1 -Csv                          CSV files instead (no Excel needed)
#   .\quota-report.ps1 -Region italynorth,uaenorth   only these regions
#   .\quota-report.ps1 -Vcpus 2,4,8 -MaxRamGB 32     other VM size filter (default 2/4 vCPU, 2-16 GiB)
#   .\quota-report.ps1 -Detailed                     + technical tabs for planning teams
#
# Tabs:
#   Summary     regions available / in use, total vCPU quota, used and free
#   Regions     per region: vCPU quota, used, free, % used, in use yes/no
#   VM sizes    per region: VM family, size, vCPUs, RAM (only families with quota in that region)
# With -Detailed also:
#   Planning    public IPs, Gen2 sizes and how many teams would still fit per region
#   Families    vCPU quota per VM family per region (limit / used / free)
#   Size detail every size with its family's free vCPUs, Gen1/Gen2 and how many fit
#
# Read-only: changes nothing in Azure. Contains no subscription or tenant IDs. Needs: az login.

param(
  [string[]]$Region,                 # default: all physical regions
  [int[]]$Vcpus        = @(2, 4),    # VM sizes with exactly these vCPU counts
  [double]$MinRamGB    = 2,
  [double]$MaxRamGB    = 16,
  [switch]$Detailed,                 # add the technical planning tabs
  [int]$TeamVcpus      = 14,         # -Detailed: vCPUs one team needs (7 VMs x 2 vCPU)
  [int]$TeamPublicIps  = 1,          # -Detailed: public IPs one team needs
  [int]$Parallel       = 15,         # regions queried at the same time
  [string]$OutFile     = (Join-Path $PSScriptRoot 'quota-report.xlsx'),
  [switch]$Csv
)

$ErrorActionPreference = 'Stop'
$t0 = Get-Date

# ================================================================ Collect
Write-Host "Reading regions..." -ForegroundColor Cyan
$locs = az account list-locations --query "[?metadata.regionType=='Physical'].{n:name,d:displayName,g:metadata.geographyGroup}" -o json | Out-String | ConvertFrom-Json
if ($LASTEXITCODE) { throw "az account list-locations failed (run az login)." }
if ($Region) { $locs = @($locs | Where-Object { $Region -contains $_.n }) }
if (-not $locs) { throw "No regions matched." }
$locName = @{}; $locGeo = @{}; foreach ($l in $locs) { $locName[$l.n] = $l.d; $locGeo[$l.n] = $l.g }

# (keep the spaces around || : without them Windows' az.cmd treats | as a pipe)
$skuQuery = "[].{n:name, f:family, r:length(restrictions[?type=='Location']), c:capabilities[?name=='vCPUs' || name=='MemoryGB' || name=='HyperVGenerations']}"
Write-Host "Reading VM sizes and quotas of $($locs.Count) regions, $Parallel at a time (~2-4 min)..." -ForegroundColor Cyan
$job = {
  param($r, $skuQuery, $withNet)
  $sku = az vm list-skus -l $r --all --resource-type virtualMachines --query $skuQuery -o json 2>$null | Out-String
  $vm  = az vm list-usage -l $r -o json 2>$null | Out-String
  $net = if ($withNet) { az network list-usages -l $r -o json 2>$null | Out-String } else { '' }
  [pscustomobject]@{ Region = $r; Sku = $sku; Vm = $vm; Net = $net }
}
$jobs = @()
foreach ($l in $locs) {
  while (@($jobs | Where-Object State -eq 'Running').Count -ge $Parallel) { Start-Sleep -Milliseconds 300 }
  $jobs += Start-Job -ScriptBlock $job -ArgumentList $l.n, $skuQuery, [bool]$Detailed
}
$raw = $jobs | Wait-Job | Receive-Job
$jobs | Remove-Job -Force

# (pipe through ForEach-Object so a JSON list always becomes separate items in PowerShell 5.1)
function ConvertFrom-JsonList([string]$text) { if ("$text".Trim()) { @(($text | ConvertFrom-Json) | ForEach-Object { $_ }) } else { @() } }

$regions  = @()     # one object per region with quota data
$families = @()     # one object per family with quota > 0
$sizes    = @()     # one object per allowed VM size matching the filter
foreach ($q in ($raw | Sort-Object Region)) {
  $r  = $q.Region
  $vm = ConvertFrom-JsonList $q.Vm
  if (-not $vm) { Write-Host "  $r : no quota data (region not enabled for this subscription), skipped" -ForegroundColor DarkGray; continue }

  $cores = $vm | Where-Object { $_.name.value -eq 'cores' } | Select-Object -First 1
  $net   = ConvertFrom-JsonList $q.Net
  $pip   = $net | Where-Object { $_.name.value -eq 'PublicIPAddresses' } | Select-Object -First 1
  $regions += [pscustomobject]@{
    Code = $r; Name = $locName[$r]; Geo = $locGeo[$r]
    Limit = [int]$cores.limit; Used = [int]$cores.currentValue
    PipLimit = if ($pip) { [int]$pip.limit } else { $null }; PipUsed = if ($pip) { [int]$pip.currentValue } else { $null }
  }

  $famQuota = @{}
  foreach ($u in $vm) {
    $n = "$($u.name.value)"
    if ($n -notmatch 'Family$' -or [int]$u.limit -le 0) { continue }
    $f = [pscustomobject]@{ Region = $r; Key = $n.ToLower(); Name = ($u.localName -replace ' vCPUs$', ''); Limit = [int]$u.limit; Used = [int]$u.currentValue }
    $famQuota[$f.Key] = $f
    $families += $f
  }

  foreach ($s in (ConvertFrom-JsonList $q.Sku)) {
    if ($s.r -gt 0) { continue }                                  # not allowed for this subscription here
    $cap = @{}; foreach ($c in $s.c) { $cap[$c.name] = $c.value }
    $cpu = [int]$cap['vCPUs']; $ram = [double]$cap['MemoryGB']
    if ($Vcpus -notcontains $cpu -or $ram -lt $MinRamGB -or $ram -gt $MaxRamGB) { continue }
    $fam = $famQuota["$($s.f)".ToLower()]
    if (-not $fam) { continue }                                   # family has no quota in this region
    $sizes += [pscustomobject]@{ Region = $r; Size = $s.n; vCPUs = $cpu; RamGB = $ram; Family = $fam; Gen = "$($cap['HyperVGenerations'])" }
  }
}
if (-not $regions) { throw "No quota data returned (run az login again)." }

# ================================================================ Tabs
$inUse = @($regions | Where-Object { $_.Used -gt 0 })
$sum   = { param($list, $prop) [int](($list | Measure-Object -Property $prop -Sum).Sum) }
$totL  = & $sum $regions 'Limit'; $totU = & $sum $regions 'Used'
$useL  = & $sum $inUse 'Limit';   $useU = & $sum $inUse 'Used'

$summary = @(
  [pscustomobject][ordered]@{ 'Item' = 'Report date';                          'Value' = (Get-Date -Format 'yyyy-MM-dd HH:mm') }
  [pscustomobject][ordered]@{ 'Item' = 'Regions available';                    'Value' = $regions.Count }
  [pscustomobject][ordered]@{ 'Item' = 'Regions in use';                       'Value' = $inUse.Count }
  [pscustomobject][ordered]@{ 'Item' = 'Regions in use (names)';               'Value' = (($inUse | Sort-Object Name).Name -join ', ') }
  [pscustomobject][ordered]@{ 'Item' = 'Total vCPU quota (all regions)';       'Value' = $totL }
  [pscustomobject][ordered]@{ 'Item' = 'Total vCPU used';                      'Value' = $totU }
  [pscustomobject][ordered]@{ 'Item' = 'Total vCPU free';                      'Value' = $totL - $totU }
  [pscustomobject][ordered]@{ 'Item' = 'vCPU quota in regions in use';         'Value' = $useL }
  [pscustomobject][ordered]@{ 'Item' = 'vCPU used in regions in use';          'Value' = $useU }
  [pscustomobject][ordered]@{ 'Item' = 'vCPU free in regions in use';          'Value' = $useL - $useU }
  [pscustomobject][ordered]@{ 'Item' = 'VM sizes listed';                      'Value' = ("{0} vCPUs, {1}-{2} GiB RAM" -f ($Vcpus -join ' or '), $MinRamGB, $MaxRamGB) }
)

$regionRows = @($regions | Sort-Object @{ e = { $_.Used -gt 0 }; Descending = $true }, @{ e = 'Used'; Descending = $true }, 'Name' | ForEach-Object {
  [pscustomobject][ordered]@{
    'Region'          = $_.Name
    'Geography'       = $_.Geo
    'In use'          = if ($_.Used -gt 0) { 'Yes' } else { 'No' }
    'vCPU quota'      = $_.Limit
    'vCPU used'       = $_.Used
    'vCPU free'       = $_.Limit - $_.Used
    '% used'          = if ($_.Limit -gt 0) { [Math]::Round(100 * $_.Used / $_.Limit) } else { 0 }
  }
})
$regionRows += [pscustomobject][ordered]@{ 'Region' = 'TOTAL'; 'Geography' = ''; 'In use' = "$($inUse.Count) of $($regions.Count)"
  'vCPU quota' = $totL; 'vCPU used' = $totU; 'vCPU free' = $totL - $totU; '% used' = if ($totL) { [Math]::Round(100 * $totU / $totL) } else { 0 } }

$sizeRows = @($sizes | Sort-Object { $locName[$_.Region] }, { $_.Family.Name }, vCPUs, RamGB, Size | ForEach-Object {
  [pscustomobject][ordered]@{
    'Region'    = $locName[$_.Region]
    'VM family' = $_.Family.Name
    'VM size'   = $_.Size -replace '^Standard_', ''
    'vCPUs'     = $_.vCPUs
    'RAM (GiB)' = $_.RamGB
  }
})

$tabs = [ordered]@{ 'Summary' = $summary; 'Regions' = $regionRows; 'VM sizes' = $sizeRows }

if ($Detailed) {
  $tabs['Planning'] = @($regions | Sort-Object Name | ForEach-Object {
    $r = $_; $free = $r.Limit - $r.Used
    $pipFree = if ($null -ne $r.PipLimit) { $r.PipLimit - $r.PipUsed } else { $null }
    $here = @($sizes | Where-Object Region -eq $r.Code)
    $byCpu = [Math]::Floor($free / $TeamVcpus)
    $byPip = if ($null -ne $pipFree) { [Math]::Floor($pipFree / $TeamPublicIps) } else { $byCpu }
    [pscustomobject][ordered]@{
      'Region' = $r.Name; 'Region code' = $r.Code; 'vCPU free' = $free
      'Public IP limit' = $r.PipLimit; 'Public IP used' = $r.PipUsed; 'Public IP free' = $pipFree
      'Gen2 sizes' = @($here | Where-Object { $_.Gen -match 'V2' }).Count
      "Teams that fit ($TeamVcpus vCPU, $TeamPublicIps public IP each)" = [Math]::Min($byCpu, $byPip)
    }
  })
  $tabs['Families'] = @($families | Sort-Object { $locName[$_.Region] }, Name | ForEach-Object {
    [pscustomobject][ordered]@{ 'Region' = $locName[$_.Region]; 'VM family' = $_.Name; 'vCPU quota' = $_.Limit; 'vCPU used' = $_.Used; 'vCPU free' = $_.Limit - $_.Used }
  })
  $regFree = @{}; foreach ($r in $regions) { $regFree[$r.Code] = $r.Limit - $r.Used }
  $tabs['Size detail'] = @($sizes | Sort-Object { $locName[$_.Region] }, vCPUs, RamGB, Size | ForEach-Object {
    $ff = $_.Family.Limit - $_.Family.Used
    [pscustomobject][ordered]@{
      'Region' = $locName[$_.Region]; 'Region code' = $_.Region; 'VM size' = $_.Size; 'vCPUs' = $_.vCPUs; 'RAM (GiB)' = $_.RamGB
      'VM family' = $_.Family.Name; 'Family vCPU free' = $ff
      'Gen2 (needed for our images)' = if ($_.Gen -match 'V2') { 'yes' } else { 'NO (Gen1 only)' }
      'VMs of this size that fit' = [Math]::Floor([Math]::Min($ff, $regFree[$_.Region]) / $_.vCPUs)
    }
  })
}

Write-Host ("  {0} regions ({1} in use), total vCPU quota {2}, used {3}, {4} VM sizes" -f $regions.Count, $inUse.Count, $totL, $totU, $sizeRows.Count)

# ================================================================ Output
if ($Csv) {
  $base = [IO.Path]::Combine([IO.Path]::GetDirectoryName($OutFile), [IO.Path]::GetFileNameWithoutExtension($OutFile))
  foreach ($k in $tabs.Keys) { $tabs[$k] | Export-Csv ("{0}-{1}.csv" -f $base, ($k.ToLower() -replace ' ', '-')) -NoTypeInformation -Encoding UTF8 }
  Write-Host "Wrote $(@($tabs.Keys).Count) CSV files: $base-*.csv  ($([int]((Get-Date) - $t0).TotalSeconds)s)" -ForegroundColor Green
  return
}

try { $xl = New-Object -ComObject Excel.Application } catch { throw "Excel is not installed. Run '.\quota-report.ps1 -Csv' instead." }
$OutFile = [IO.Path]::GetFullPath($OutFile)
$xl.Visible = $false; $xl.DisplayAlerts = $false; $xl.ScreenUpdating = $false
$wb = $null
try {
  $wb = $xl.Workbooks.Add()
  while ($wb.Worksheets.Count -lt @($tabs.Keys).Count) { $wb.Worksheets.Add([Reflection.Missing]::Value, $wb.Worksheets.Item($wb.Worksheets.Count)) | Out-Null }

  # Same look as 5-sheet: dark blue header with white bold text, grey grid, frozen header row
  $C_DARK = 0x5E3A1F; $C_WHITE = 0xFFFFFF; $C_GRID = 0xBFBFBF; $C_BAND = 0xF7EBDD
  function Write-Tab($ws, [string]$name, $rows, [bool]$filter) {
    $ws.Name = $name
    $ws.Cells.Font.Name = 'Calibri'; $ws.Cells.Font.Size = 11
    if (-not $rows -or $rows.Count -eq 0) { $ws.Cells.Item(1, 1).Value2 = '(no data)'; return }
    $cols = @($rows[0].PSObject.Properties.Name)
    $data = New-Object 'object[,]' ($rows.Count + 1), $cols.Count
    for ($j = 0; $j -lt $cols.Count; $j++) { $data[0, $j] = $cols[$j] }
    # Excel's COM interface only takes plain values: unwrap PowerShell objects (numbers stay numbers)
    for ($i = 0; $i -lt $rows.Count; $i++) {
      for ($j = 0; $j -lt $cols.Count; $j++) {
        $v = $rows[$i].($cols[$j])
        if ($null -ne $v) { $v = $v.PSObject.BaseObject }
        $data[($i + 1), $j] = if ($null -eq $v) { $null }
                              elseif ($v -is [int] -or $v -is [long] -or $v -is [double] -or $v -is [decimal]) { [double]$v }
                              else { [string]$v }
      }
    }
    $rng = $ws.Range($ws.Cells.Item(1, 1), $ws.Cells.Item($rows.Count + 1, $cols.Count))
    $rng.Value2 = $data
    $rng.Borders.LineStyle = 1; $rng.Borders.Color = $C_GRID; $rng.VerticalAlignment = -4108
    $hdr = $ws.Range($ws.Cells.Item(1, 1), $ws.Cells.Item(1, $cols.Count))
    $hdr.Font.Bold = $true; $hdr.Font.Color = $C_WHITE; $hdr.Interior.Color = $C_DARK; $hdr.RowHeight = 22
    if ($filter) { $rng.AutoFilter() | Out-Null }
    $ws.Columns.AutoFit() | Out-Null
    for ($j = 1; $j -le $cols.Count; $j++) { if ($ws.Columns.Item($j).ColumnWidth -gt 60) { $ws.Columns.Item($j).ColumnWidth = 60; $ws.Columns.Item($j).WrapText = $true } }
    $ws.Activate(); $win = $xl.ActiveWindow
    $win.FreezePanes = $false; $win.SplitColumn = 0; $win.SplitRow = 1; $win.FreezePanes = $true; $win.DisplayGridlines = $false
  }

  $i = 1
  foreach ($k in $tabs.Keys) { Write-Tab $wb.Worksheets.Item($i) $k @($tabs[$k]) ($k -ne 'Summary'); $i++ }

  # Summary: bold labels, totals highlighted
  $ws = $wb.Worksheets.Item('Summary')
  $ws.Range("A2:A$($summary.Count + 1)").Font.Bold = $true
  $ws.Range("B2:B$($summary.Count + 1)").HorizontalAlignment = -4131   # left
  foreach ($r in 6..8) { $ws.Range("A${r}:B${r}").Interior.Color = $C_BAND }

  # Regions: in-use rows bold, TOTAL row dark
  $ws = $wb.Worksheets.Item('Regions')
  for ($r = 0; $r -lt $regionRows.Count - 1; $r++) { if ($regionRows[$r].'In use' -eq 'Yes') { $ws.Range("A$($r + 2):G$($r + 2)").Font.Bold = $true; $ws.Range("A$($r + 2):G$($r + 2)").Interior.Color = $C_BAND } }
  $last = $regionRows.Count + 1
  $tot = $ws.Range("A${last}:G${last}"); $tot.Font.Bold = $true; $tot.Font.Color = $C_WHITE; $tot.Interior.Color = $C_DARK

  $ws = $wb.Worksheets.Item('Summary'); $ws.Activate(); $ws.Range('A1').Select() | Out-Null
  if (Test-Path $OutFile) { Remove-Item $OutFile -Force }
  $wb.SaveAs($OutFile, 51)
  Write-Host "Wrote $OutFile  ($($regions.Count) regions, $($sizeRows.Count) VM sizes, $([int]((Get-Date) - $t0).TotalSeconds)s)" -ForegroundColor Green
}
finally {
  if ($wb) { $wb.Close($false) }
  $xl.Quit()
  [Runtime.InteropServices.Marshal]::ReleaseComObject($xl) | Out-Null
}
