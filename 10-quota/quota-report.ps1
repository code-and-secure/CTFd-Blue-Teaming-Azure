# Script 10: quota report - which regions / VM sizes can still hold teams.
#
#   .\quota-report.ps1                               all regions -> quota-report.xlsx (needs Excel)
#   .\quota-report.ps1 -Csv                          3 CSV files instead (no Excel needed)
#   .\quota-report.ps1 -Region italynorth,uaenorth   only these regions (faster)
#   .\quota-report.ps1 -Vcpus 2,4,8 -MaxRamGB 32     other size filter
#
# Tabs / files:
#   Regions   per region: Total Regional vCPUs (limit/used/free), public IPs (limit/used/free),
#             number of usable sizes, and how many teams would fit
#   Sizes     every VM size with 2 or 4 vCPUs and 2-16 GiB RAM that this subscription may use
#             in that region: family, family quota free, Gen1/Gen2, how many of that VM fit
#   Families  vCPU quota per VM family per region (limit/used/free)
#
# Things this report CANNOT see (learned the hard way):
#   - "region is not accepting new customers" (e.g. West Europe): only shows when creating
#     something there. Test a region by creating an empty VNet before planning teams in it.
#   - Quota requests that are still pending.
#
# Read-only: changes nothing in Azure. Needs: az login.

param(
  [string[]]$Region,                 # default: all physical regions
  [int[]]$Vcpus        = @(2, 4),    # sizes with exactly these vCPU counts
  [double]$MinRamGB    = 2,
  [double]$MaxRamGB    = 16,
  [int]$TeamVcpus      = 14,         # vCPUs one team needs (7 VMs x 2 vCPU), for "teams that fit"
  [int]$TeamPublicIps  = 1,          # public IPs one team needs (1 = only Windows Server 1)
  [int]$Parallel       = 15,         # regions queried at the same time
  [string]$OutFile     = (Join-Path $PSScriptRoot 'quota-report.xlsx'),
  [switch]$Csv
)

$ErrorActionPreference = 'Stop'
$t0 = Get-Date

# ---- Regions
Write-Host "Reading regions..." -ForegroundColor Cyan
$locs = az account list-locations --query "[?metadata.regionType=='Physical'].{n:name,d:displayName,g:metadata.geographyGroup}" -o json | Out-String | ConvertFrom-Json
if ($LASTEXITCODE) { throw "az account list-locations failed (run az login)." }
if ($Region) { $locs = @($locs | Where-Object { $Region -contains $_.n }) }
if (-not $locs) { throw "No regions matched." }
$locName = @{}; $locGeo = @{}; foreach ($l in $locs) { $locName[$l.n] = $l.d; $locGeo[$l.n] = $l.g }

# ---- Per region (several at a time): VM sizes, compute quotas, network quotas
# (keep the spaces around || : without them Windows' az.cmd treats | as a pipe)
$skuQuery = "[].{n:name, f:family, r:length(restrictions[?type=='Location']), c:capabilities[?name=='vCPUs' || name=='MemoryGB' || name=='HyperVGenerations']}"
Write-Host "Reading sizes and quotas of $($locs.Count) regions, $Parallel at a time (~1-3 min)..." -ForegroundColor Cyan
$job = {
  param($r, $skuQuery)
  $sku = az vm list-skus -l $r --all --resource-type virtualMachines --query $skuQuery -o json 2>$null | Out-String
  $vm  = az vm list-usage -l $r -o json 2>$null | Out-String
  $net = az network list-usages -l $r -o json 2>$null | Out-String
  [pscustomobject]@{ Region = $r; Sku = $sku; Vm = $vm; Net = $net }
}
$jobs = @()
foreach ($l in $locs) {
  while (@($jobs | Where-Object State -eq 'Running').Count -ge $Parallel) { Start-Sleep -Milliseconds 300 }
  $jobs += Start-Job -ScriptBlock $job -ArgumentList $l.n, $skuQuery
}
$raw = $jobs | Wait-Job | Receive-Job
$jobs | Remove-Job -Force

$sizes = foreach ($q in $raw) {
  if (-not "$($q.Sku)".Trim()) { continue }
  foreach ($s in (($q.Sku | ConvertFrom-Json) | ForEach-Object { $_ })) {
    if ($s.r -gt 0) { continue }                                # not allowed for this subscription in this region
    $cap = @{}; foreach ($c in $s.c) { $cap[$c.name] = $c.value }
    $cpu = [int]$cap['vCPUs']; $ram = [double]$cap['MemoryGB']
    if ($Vcpus -notcontains $cpu -or $ram -lt $MinRamGB -or $ram -gt $MaxRamGB) { continue }
    [pscustomobject]@{ Region = $q.Region; Size = $s.n; vCPUs = $cpu; RamGB = $ram; Family = "$($s.f)"; Gen = "$($cap['HyperVGenerations'])" }
  }
}
$sizes = @($sizes)
Write-Host ("  {0} usable sizes with {1} vCPUs and {2}-{3} GiB RAM" -f $sizes.Count, ($Vcpus -join '/'), $MinRamGB, $MaxRamGB)

$regionRows = @(); $familyRows = @(); $famFree = @{}
foreach ($q in ($raw | Sort-Object Region)) {
  $r = $q.Region
  # (pipe through ForEach-Object so a JSON list always becomes separate items in PowerShell 5.1)
  $vm  = if ($q.Vm.Trim())  { @(($q.Vm  | ConvertFrom-Json) | ForEach-Object { $_ }) } else { @() }
  $net = if ($q.Net.Trim()) { @(($q.Net | ConvertFrom-Json) | ForEach-Object { $_ }) } else { @() }
  if (-not $vm) { Write-Host "  $r : no quota data (region not enabled for this subscription?)" -ForegroundColor DarkGray; continue }

  $cores = $vm  | Where-Object { $_.name.value -eq 'cores' } | Select-Object -First 1
  $pip   = $net | Where-Object { $_.name.value -eq 'PublicIPAddresses' } | Select-Object -First 1
  $coreFree = [int]$cores.limit - [int]$cores.currentValue
  $pipFree  = if ($pip) { [int]$pip.limit - [int]$pip.currentValue } else { $null }

  foreach ($u in $vm) {
    $n = "$($u.name.value)"
    if ($n -notmatch 'Family$' -or [int]$u.limit -le 0) { continue }
    $free = [int]$u.limit - [int]$u.currentValue
    $famFree["$r|$($n.ToLower())"] = $free
    $familyRows += [pscustomobject][ordered]@{
      'Region' = $locName[$r]; 'Region code' = $r; 'Family' = $u.localName
      'Limit' = [int]$u.limit; 'Used' = [int]$u.currentValue; 'Free' = $free
    }
  }

  $here = @($sizes | Where-Object Region -eq $r)
  $gen2 = @($here | Where-Object { $_.Gen -match 'V2' })
  $byVcpu = [Math]::Floor($coreFree / $TeamVcpus)
  $byPip  = if ($null -ne $pipFree) { [Math]::Floor($pipFree / $TeamPublicIps) } else { $null }
  $regionRows += [pscustomobject][ordered]@{
    'Region'                 = $locName[$r]
    'Region code'            = $r
    'Geography'              = $locGeo[$r]
    'Regional vCPU limit'    = [int]$cores.limit
    'Regional vCPU used'     = [int]$cores.currentValue
    'Regional vCPU free'     = $coreFree
    'Public IP limit'        = if ($pip) { [int]$pip.limit } else { '' }
    'Public IP used'         = if ($pip) { [int]$pip.currentValue } else { '' }
    'Public IP free'         = if ($pip) { $pipFree } else { '' }
    'Usable sizes'           = $here.Count
    'Gen2 sizes'             = $gen2.Count
    "Teams by vCPU ($TeamVcpus each)"    = $byVcpu
    "Teams by public IP ($TeamPublicIps each)" = if ($null -ne $byPip) { $byPip } else { '' }
    'Teams that fit (min)'   = if ($null -ne $byPip) { [Math]::Min($byVcpu, $byPip) } else { $byVcpu }
  }
}

# Sizes with their family quota and how many VMs of that size fit (family free AND regional free)
$regionFree = @{}; foreach ($x in $regionRows) { $regionFree[$x.'Region code'] = $x.'Regional vCPU free' }
$sizeRows = foreach ($s in ($sizes | Sort-Object Region, vCPUs, RamGB, Size)) {
  if (-not $regionFree.ContainsKey($s.Region)) { continue }
  $ff = $famFree["$($s.Region)|$($s.Family.ToLower())"]
  $ffv = if ($null -ne $ff) { $ff } else { 0 }
  [pscustomobject][ordered]@{
    'Region'           = $locName[$s.Region]
    'Region code'      = $s.Region
    'Size'             = $s.Size
    'vCPUs'            = $s.vCPUs
    'RAM GiB'          = $s.RamGB
    'Family'           = $s.Family
    'Family vCPU free' = $ffv
    'Gen2 (needed for our images)' = if ($s.Gen -match 'V2') { 'yes' } else { 'NO (Gen1 only)' }
    'VMs of this size that fit' = [Math]::Floor([Math]::Min($ffv, $regionFree[$s.Region]) / $s.vCPUs)
  }
}
$sizeRows   = @($sizeRows)
$regionRows = @($regionRows | Sort-Object { -$_.'Teams that fit (min)' }, 'Region')
$familyRows = @($familyRows | Sort-Object 'Region', 'Family')

Write-Host ("  {0} regions, {1} size rows, {2} family rows" -f $regionRows.Count, $sizeRows.Count, $familyRows.Count)

# ---- Output
if ($Csv) {
  $base = [IO.Path]::Combine([IO.Path]::GetDirectoryName($OutFile), [IO.Path]::GetFileNameWithoutExtension($OutFile))
  $regionRows | Export-Csv "$base-regions.csv"  -NoTypeInformation -Encoding UTF8
  $sizeRows   | Export-Csv "$base-sizes.csv"    -NoTypeInformation -Encoding UTF8
  $familyRows | Export-Csv "$base-families.csv" -NoTypeInformation -Encoding UTF8
  Write-Host "Wrote $base-regions.csv, -sizes.csv, -families.csv  ($([int]((Get-Date) - $t0).TotalSeconds)s)" -ForegroundColor Green
  return
}

try { $xl = New-Object -ComObject Excel.Application } catch { throw "Excel is not installed. Run '.\quota-report.ps1 -Csv' instead." }
$OutFile = [IO.Path]::GetFullPath($OutFile)
$xl.Visible = $false; $xl.DisplayAlerts = $false; $xl.ScreenUpdating = $false
$wb = $null
try {
  $wb = $xl.Workbooks.Add()
  while ($wb.Worksheets.Count -lt 3) { $wb.Worksheets.Add([Reflection.Missing]::Value, $wb.Worksheets.Item($wb.Worksheets.Count)) | Out-Null }

  function Write-Tab($ws, [string]$name, $rows) {
    $ws.Name = $name
    if (-not $rows -or $rows.Count -eq 0) { $ws.Cells.Item(1, 1).Value2 = '(no data)'; return }
    $cols = @($rows[0].PSObject.Properties.Name)
    $data = New-Object 'object[,]' ($rows.Count + 1), $cols.Count
    for ($j = 0; $j -lt $cols.Count; $j++) { $data[0, $j] = $cols[$j] }
    for ($i = 0; $i -lt $rows.Count; $i++) { for ($j = 0; $j -lt $cols.Count; $j++) { $data[($i + 1), $j] = $rows[$i].($cols[$j]) } }
    $rng = $ws.Range($ws.Cells.Item(1, 1), $ws.Cells.Item($rows.Count + 1, $cols.Count))
    $rng.Value2 = $data
    $rng.Borders.LineStyle = 1; $rng.Borders.Color = 0xBFBFBF
    $hdr = $ws.Range($ws.Cells.Item(1, 1), $ws.Cells.Item(1, $cols.Count))
    $hdr.Font.Bold = $true; $hdr.Font.Color = 0xFFFFFF; $hdr.Interior.Color = 0x5E3A1F; $hdr.WrapText = $true; $hdr.RowHeight = 32
    $rng.AutoFilter() | Out-Null
    $ws.Columns.AutoFit() | Out-Null
    for ($j = 1; $j -le $cols.Count; $j++) { if ($ws.Columns.Item($j).ColumnWidth -gt 28) { $ws.Columns.Item($j).ColumnWidth = 28 } }
    $ws.Activate(); $win = $xl.ActiveWindow
    $win.FreezePanes = $false; $win.SplitColumn = 0; $win.SplitRow = 1; $win.FreezePanes = $true
  }

  Write-Tab $wb.Worksheets.Item(1) 'Regions'  $regionRows
  Write-Tab $wb.Worksheets.Item(2) 'Sizes'    $sizeRows
  Write-Tab $wb.Worksheets.Item(3) 'Families' $familyRows

  # Regions: green = room for teams, grey = no room
  $ws = $wb.Worksheets.Item(1)
  $fitCol = if ($regionRows.Count) { @($regionRows[0].PSObject.Properties.Name).IndexOf('Teams that fit (min)') + 1 } else { 0 }
  for ($i = 0; $i -lt $regionRows.Count; $i++) {
    $cell = $ws.Cells.Item($i + 2, $fitCol)
    $cell.Interior.Color = if ($regionRows[$i].'Teams that fit (min)' -gt 0) { 0xCEEFC6 } else { 0xE0E0E0 }
    $cell.Font.Bold = $true
  }
  # Sizes: red = Gen1 only (cannot boot our Gen2 images)
  if ($sizeRows.Count) {
    $ws2 = $wb.Worksheets.Item(2)
    $genCol = @($sizeRows[0].PSObject.Properties.Name).IndexOf('Gen2 (needed for our images)') + 1
    for ($i = 0; $i -lt $sizeRows.Count; $i++) {
      if ($sizeRows[$i].'Gen2 (needed for our images)' -ne 'yes') { $ws2.Cells.Item($i + 2, $genCol).Font.Color = 0x0000C0 }
    }
  }

  $ws.Activate(); $ws.Range('A1').Select() | Out-Null
  if (Test-Path $OutFile) { Remove-Item $OutFile -Force }
  $wb.SaveAs($OutFile, 51)
  Write-Host "Wrote $OutFile  ($($regionRows.Count) regions, $($sizeRows.Count) sizes, $([int]((Get-Date) - $t0).TotalSeconds)s)" -ForegroundColor Green
}
finally {
  if ($wb) { $wb.Close($false) }
  $xl.Quit()
  [Runtime.InteropServices.Marshal]::ReleaseComObject($xl) | Out-Null
}
