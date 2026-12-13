# Script 5: build the credentials Excel sheet from 1-infra.
#
#   Tab "Teams"        - one block per team: title bar with the team name, then its
#                        7 machines (access, public IP, username, password, ...).
#   Tab "All machines" - the same data as one flat, filterable table (one row per machine).
#
# Usage (from 5-sheet):
#   .\make-sheet.ps1                 -> ctf-credentials.xlsx  (needs Excel installed)
#   .\make-sheet.ps1 -Csv            -> ctf-credentials.csv   (no Excel needed, flat table)
#
# Only reads 1-infra's state, no Azure login needed. Re-run any time after 1-infra changes.
# The file contains every password: don't share or commit it.

param(
  [string]$InfraDir = (Join-Path $PSScriptRoot '..\1-infra'),
  [string]$OutFile  = (Join-Path $PSScriptRoot 'ctf-credentials.xlsx'),
  [switch]$Csv
)

$ErrorActionPreference = 'Stop'
$InfraDir = (Resolve-Path $InfraDir).Path

function Get-InfraOutput([string]$name) {
  $json = & terraform "-chdir=$InfraDir" output -json $name | Out-String
  if ($LASTEXITCODE -ne 0) { throw "terraform output $name failed in $InfraDir. Has 1-infra been applied?" }
  $json | ConvertFrom-Json
}

$teams = Get-InfraOutput 'teams'
$creds = Get-InfraOutput 'credentials'

# Machine order inside each team block (7 per team)
$roles = 'winsrv', 'winsrv2', 'win10', 'ubuntu1', 'ubuntu2', 'ubuntu3', 'ubuntu4'
$perTeam = $roles.Count

# Readable region names (anything not listed is shown as Azure writes it)
$regionNames = @{
  eastus = 'East US'; eastus2 = 'East US 2'; centralus = 'Central US'; westus = 'West US'; westus2 = 'West US 2'
  italynorth = 'Italy North'; polandcentral = 'Poland Central'; germanywestcentral = 'Germany West Central'
  switzerlandnorth = 'Switzerland North'; westeurope = 'West Europe'; northeurope = 'North Europe'
  uksouth = 'UK South'; ukwest = 'UK West'; swedencentral = 'Sweden Central'; norwayeast = 'Norway East'
  francecentral = 'France Central'; spaincentral = 'Spain Central'; austriaeast = 'Austria East'
  belgiumcentral = 'Belgium Central'; denmarkeast = 'Denmark East'
  israelcentral = 'Israel Central'; uaenorth = 'UAE North'; qatarcentral = 'Qatar Central'
  centralindia = 'Central India'; southindia = 'South India'; westindia = 'West India'; indiasouthcentral = 'India South Central'
  southeastasia = 'Southeast Asia'; eastasia = 'East Asia'; japaneast = 'Japan East'; japanwest = 'Japan West'
  koreacentral = 'Korea Central'; koreasouth = 'Korea South'; southafricanorth = 'South Africa North'
}

$rows = foreach ($t in ($teams.PSObject.Properties | Sort-Object Name)) {
  $c = $creds.($t.Name)
  $loc = "$($t.Value.location)".ToLower()
  $region = if ($regionNames[$loc]) { $regionNames[$loc] } else { $loc }
  foreach ($r in $roles) {
    $m = $c.$r
    [pscustomobject][ordered]@{
      'Team ID'        = $t.Name
      'Team Name'      = $t.Value.display_name
      'Machine'        = $m.label
      'Access'         = $m.access
      'Public IP'      = if ($m.public_ip) { $m.public_ip } else { '(none - private only)' }
      'Username'       = $m.username
      'Password'       = $m.password
      'Private IP'     = $m.private_ip
      'Computer Name'  = $m.computer_name
      'Region'         = $region
    }
  }
}
$rows = @($rows)

if ($Csv) {
  $OutFile = [IO.Path]::ChangeExtension($OutFile, '.csv')
  $rows | Export-Csv -Path $OutFile -NoTypeInformation -Encoding UTF8
  Write-Host "Wrote $($rows.Count) machines to $OutFile"
  return
}

# ------------------------------------------------------------------ Excel helpers
# Excel colours are BGR: 0xBBGGRR
$C_DARK   = 0x5E3A1F   # dark blue  (headers / team bars)
$C_WHITE  = 0xFFFFFF
$C_RDP    = 0xF7E3CC   # light blue (RDP rows)
$C_SSH    = 0xDDF2E2   # light green (SSH rows)
$C_GRID   = 0xBFBFBF
$C_PASS   = 0xCCF2FF   # light yellow (password cells)

# The leading comma stops PowerShell from unrolling the Range into single cells
function Get-Rng($ws, $r1, $c1, $r2, $c2) { return , $ws.Range($ws.Cells.Item($r1, $c1), $ws.Cells.Item($r2, $c2)) }

function Write-Grid($ws, [object[][]]$lines, [int]$cols) {
  $n = $lines.Count
  $data = New-Object 'object[,]' $n, $cols
  for ($i = 0; $i -lt $n; $i++) {
    for ($j = 0; $j -lt $cols; $j++) {
      $v = if ($j -lt $lines[$i].Count) { $lines[$i][$j] } else { $null }
      $data[$i, $j] = if ($null -eq $v) { $null } else { [string]$v }
    }
  }
  $rng = Get-Rng $ws 1 1 $n $cols
  $rng.NumberFormat = '@'          # text: keeps passwords like "=..." or "+..." as typed
  $rng.Value2 = $data
}

function Set-Header($rng) {
  $rng.Font.Bold = $true
  $rng.Font.Color = $C_WHITE
  $rng.Interior.Color = $C_DARK
  $rng.RowHeight = 20
  $rng.VerticalAlignment = -4108   # center
}

function Set-Freeze($wb, $ws, [int]$rows) {
  $ws.Activate()
  $win = $wb.Windows.Item(1)
  $win.FreezePanes = $false
  $win.SplitColumn = 0
  $win.SplitRow = $rows
  $win.FreezePanes = $true
  $win.DisplayGridlines = $false
}

function Set-Print($ws, [string]$titleRows) {
  try {
    $ps = $ws.PageSetup
    $ps.Orientation = 2            # landscape
    $ps.Zoom = $false
    $ps.FitToPagesWide = 1
    $ps.FitToPagesTall = $false
    $ps.PrintTitleRows = $titleRows
  } catch { }                      # no printer installed: skip print setup
}

try {
  $xl = New-Object -ComObject Excel.Application
} catch {
  throw "Excel is not installed. Run '.\make-sheet.ps1 -Csv' instead."
}

$OutFile = [IO.Path]::GetFullPath($OutFile)
$xl.Visible = $false
$xl.DisplayAlerts = $false
$xl.ScreenUpdating = $false
$wb = $null
try {
  $wb = $xl.Workbooks.Add()
  while ($wb.Worksheets.Count -lt 2) { $wb.Worksheets.Add([Reflection.Missing]::Value, $wb.Worksheets.Item($wb.Worksheets.Count)) | Out-Null }

  # ============================================================ Tab 1: Teams
  $ws = $wb.Worksheets.Item(1)
  $ws.Name = 'Teams'
  $cols = 'Machine', 'Access', 'Public IP', 'Username', 'Password', 'Private IP', 'Computer Name', 'Region'
  $m = $cols.Count

  $lines = New-Object System.Collections.Generic.List[object[]]
  $lines.Add([object[]]$cols)
  $layout = @()                    # remember where each team block sits
  foreach ($g in ($rows | Group-Object 'Team ID' | Sort-Object Name)) {
    $first = $g.Group[0]
    $titleRow = $lines.Count + 1
    $lines.Add([object[]]@(('{0}   |   {1}' -f $first.'Team ID'.ToUpper(), $first.'Team Name')))
    foreach ($r in $g.Group) { $lines.Add([object[]]@(foreach ($c in $cols) { $r.$c })) }
    $layout += [pscustomobject]@{ Title = $titleRow; First = $titleRow + 1; Last = $titleRow + $g.Count; Rows = $g.Group }
    $lines.Add([object[]]@())      # blank spacer row
  }
  Write-Grid $ws $lines.ToArray() $m

  $ws.Cells.Font.Name = 'Calibri'
  $ws.Cells.Font.Size = 11
  Set-Header (Get-Rng $ws 1 1 1 $m)

  foreach ($b in $layout) {
    # Team title bar
    $bar = Get-Rng $ws $b.Title 1 $b.Title $m
    $bar.Merge()
    $bar.Font.Bold = $true
    $bar.Font.Size = 13
    $bar.Font.Color = $C_WHITE
    $bar.Interior.Color = $C_DARK
    $bar.RowHeight = 24
    $bar.VerticalAlignment = -4108
    $bar.IndentLevel = 1

    # Machine rows
    $body = Get-Rng $ws $b.First 1 $b.Last $m
    $body.Borders.LineStyle = 1
    $body.Borders.Color = $C_GRID
    $body.RowHeight = 19
    $body.VerticalAlignment = -4108
    for ($i = 0; $i -lt $b.Rows.Count; $i++) {
      $row = $b.First + $i
      $ws.Cells.Item($row, 1).Font.Bold = $true                            # Machine
      $acc = $ws.Cells.Item($row, 2)
      $acc.Interior.Color = if ($b.Rows[$i].Access -eq 'RDP') { $C_RDP } else { $C_SSH }
      $acc.HorizontalAlignment = -4108
      $acc.Font.Bold = $true
      $ws.Cells.Item($row, 5).Interior.Color = $C_PASS                     # Password
      $ws.Cells.Item($row, 5).Font.Bold = $true
      $ws.Cells.Item($row, 8).Font.Color = 0x7F7F7F                        # Region
    }
  }
  $ws.Columns.AutoFit() | Out-Null
  $ws.Columns.Item(1).ColumnWidth = [Math]::Max(18, $ws.Columns.Item(1).ColumnWidth)
  Set-Freeze $wb $ws 1
  Set-Print $ws '$1:$1'

  # ============================================================ Tab 2: All machines (flat, filterable)
  $ws2 = $wb.Worksheets.Item(2)
  $ws2.Name = 'All machines'
  $flat = 'Team ID', 'Team Name', 'Machine', 'Access', 'Public IP', 'Username', 'Password', 'Private IP', 'Computer Name', 'Region'
  $fl = New-Object System.Collections.Generic.List[object[]]
  $fl.Add([object[]]$flat)
  foreach ($r in $rows) { $fl.Add([object[]]@(foreach ($c in $flat) { $r.$c })) }
  Write-Grid $ws2 $fl.ToArray() $flat.Count

  $n2 = $fl.Count
  $all = Get-Rng $ws2 1 1 $n2 $flat.Count
  $all.Borders.LineStyle = 1
  $all.Borders.Color = $C_GRID
  Set-Header (Get-Rng $ws2 1 1 1 $flat.Count)
  # shade every other team (each team = $perTeam rows)
  for ($i = 0; $i -lt $rows.Count; $i += $perTeam) {
    if ((($i / $perTeam) % 2) -eq 1) { (Get-Rng $ws2 ($i + 2) 1 ($i + 1 + $perTeam) $flat.Count).Interior.Color = 0xF7EBDD }
  }
  $all.AutoFilter() | Out-Null
  $ws2.Columns.AutoFit() | Out-Null
  Set-Freeze $wb $ws2 1
  Set-Print $ws2 '$1:$1'

  # Open on the Teams tab, top-left
  $ws.Activate()
  $ws.Range('A1').Select() | Out-Null

  if (Test-Path $OutFile) { Remove-Item $OutFile -Force }
  $wb.SaveAs($OutFile, 51)        # 51 = .xlsx
  Write-Host "Wrote $($layout.Count) teams / $($rows.Count) machines to $OutFile"
}
finally {
  if ($wb) { $wb.Close($false) }
  $xl.Quit()
  [Runtime.InteropServices.Marshal]::ReleaseComObject($xl) | Out-Null
}
