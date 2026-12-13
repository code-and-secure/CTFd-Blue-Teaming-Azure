# Script 8: power OFF (deallocate) every team VM of THIS city, in groups of 10 teams.
#
#   .\poweroff.ps1                         all teams: team01-10, wait until off, then 11-20, 21-30 ...
#   .\poweroff.ps1 -From 71 -To 80         only team71..team80
#   .\poweroff.ps1 -From 41                team41 up to the last team (41-50, 51-60, ...)
#   .\poweroff.ps1 -Team team01,team05     only these teams
#   .\poweroff.ps1 -TeamsPerBatch 5        5 teams per group instead of 10
#   .\poweroff.ps1 -Pause                  ask before each next group
#   .\poweroff.ps1 -NoWait                 send all groups one after another without waiting
#   .\poweroff.ps1 -Force                  no "type OFF" confirmation
#
# Groups follow the team numbers (01-10, 11-20, ...), so -From 75 starts with 75-80, then 81-90.
# Each group is sent, then the script waits until all its VMs are deallocated before the next.
#
# First checks the power state of every VM (one fast Azure Resource Graph query, works
# for 91+ teams). VMs that are already deallocated are skipped; only VMs that are still
# running / starting / stopped-but-not-deallocated get the power-off command.
# Safe to run again and again: each run only touches the VMs that are still on.
#
# Deallocated = no compute cost. Disks, public IPs, private IPs, passwords, NSG rules
# and peerings are all KEPT. Turn back on with 9-poweron\poweron.ps1.
# Never touches dpch-2026-rg (CTFd, challenges, Kali).

param(
  [string[]]$Team,
  [int]$From          = 0,    # first team number (0 = from the first team)
  [int]$To            = 0,    # last team number  (0 = up to the last team)
  [int]$TeamsPerBatch = 10,   # teams per group
  [switch]$Pause,             # ask before each next group
  [switch]$NoWait,            # don't wait for a group to be off before the next
  [switch]$Force,
  [switch]$Wait               # kept for compatibility (waiting is now the default)
)

$ErrorActionPreference = 'Stop'
$root        = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$protectedRg = 'dpch-2026-rg'
$batchSize   = 20   # ids per az call (keeps the command line short)

# ---- VMs of this city, from 1-infra
$teams = & terraform "-chdir=$(Join-Path $root '1-infra')" output -json teams | Out-String | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or -not $teams) { throw "Could not read 1-infra outputs." }

$vms = foreach ($t in ($teams.PSObject.Properties | Sort-Object Name)) {
  if ($Team -and ($Team -notcontains $t.Name)) { continue }
  $num = [int]($t.Name -replace '\D', '')
  if ($From -gt 0 -and $num -lt $From) { continue }
  if ($To -gt 0 -and $num -gt $To) { continue }
  foreach ($r in ($t.Value.vms.PSObject.Properties.Name | Sort-Object)) {   # every VM of the team (winsrv, winsrv2, win10, ubuntu1-4, ...)
    $id = $t.Value.vms.$r.vm_id
    if (-not $id) { continue }
    if ($id -match "/resourceGroups/$protectedRg/") { continue }   # safety
    [pscustomobject]@{ Key = "$($t.Name).$r"; Team = $t.Name; Num = $num; Name = $t.Value.display_name; Id = $id
                       Group = [Math]::Floor(($num - 1) / $TeamsPerBatch) }
  }
}
$vms = @($vms)
if ($vms.Count -eq 0) { throw "No VMs matched. Valid teams: $(($teams.PSObject.Properties.Name | Sort-Object) -join ', ')" }

# ---- Power state of all VMs: one Azure Resource Graph query (seconds, even for hundreds of VMs).
#      Falls back to az vm get-instance-view in batches if Resource Graph is not available.
function Get-PowerStates([string[]]$ids) {
  $out  = @{}
  $want = @{}; foreach ($i in $ids) { $want[$i.ToLower()] = $true }
  try {
    $q    = "resources | where type =~ 'microsoft.compute/virtualmachines' | project id, ps = tostring(properties.extended.instanceView.powerState.code)"
    $file = Join-Path $env:TEMP "poweroff-rg-query.json"
    $skip = $null
    do {
      $opts = @{ '$top' = 1000 }
      if ($skip) { $opts['$skipToken'] = $skip }
      @{ query = $q; options = $opts } | ConvertTo-Json -Compress | Set-Content -Path $file -Encoding ascii
      $res = & az rest --method post --url "https://management.azure.com/providers/Microsoft.ResourceGraph/resources?api-version=2021-03-01" --body "@$file" -o json | Out-String | ConvertFrom-Json
      if ($LASTEXITCODE -ne 0) { throw "Resource Graph query failed" }
      foreach ($row in @($res.data)) {
        $k = $row.id.ToLower()
        if ($want[$k]) { $out[$k] = if ($row.ps) { $row.ps -replace 'PowerState/', '' } else { 'unknown' } }
      }
      $skip = $res.'$skipToken'
    } while ($skip)
    Remove-Item $file -ErrorAction SilentlyContinue
  } catch {
    Write-Host "Resource Graph not available, checking VMs one batch at a time (slower)..." -ForegroundColor Yellow
    for ($i = 0; $i -lt $ids.Count; $i += $batchSize) {
      $batch = @($ids[$i..([Math]::Min($i + $batchSize - 1, $ids.Count - 1))])
      $res = & az vm get-instance-view --ids @batch -o json | Out-String | ConvertFrom-Json
      if ($LASTEXITCODE -ne 0) { throw "az vm get-instance-view failed (MFA expired? run az login again)." }
      foreach ($v in @($res)) {
        $ps = @($v.instanceView.statuses | Where-Object { $_.code -like 'PowerState/*' })[0]
        $out[$v.id.ToLower()] = if ($ps) { $ps.code -replace 'PowerState/', '' } else { 'unknown' }
      }
    }
  }
  foreach ($k in $want.Keys) { if (-not $out.ContainsKey($k)) { $out[$k] = 'not found' } }
  $out
}

Write-Host "`nChecking power state of $($vms.Count) VMs..."
$states = Get-PowerStates @($vms.Id)
foreach ($v in $vms) { $v | Add-Member -NotePropertyName State -NotePropertyValue $states[$v.Id.ToLower()] }

$alreadyOff = @($vms | Where-Object { $_.State -in 'deallocated', 'deallocating' })
$missing    = @($vms | Where-Object { $_.State -eq 'not found' })
$toStop     = @($vms | Where-Object { $_.State -notin 'deallocated', 'deallocating', 'not found' })

Write-Host ("  Already off (skipped): {0}" -f $alreadyOff.Count) -ForegroundColor DarkGray
if ($missing.Count) {
  Write-Host ("  Not found in Azure:    {0}  ({1})" -f $missing.Count, (($missing.Key | Select-Object -First 8) -join ', ')) -ForegroundColor Yellow
}
Write-Host ("  Still ON, to stop:     {0}" -f $toStop.Count) -ForegroundColor Green

if ($toStop.Count -eq 0) {
  Write-Host "`nNothing to do: every matched VM is already deallocated." -ForegroundColor Green
  return
}

# Groups of teams (01-10, 11-20, ...) with at least one VM still on
$groups = @($toStop | Group-Object Group | Sort-Object { [int]$_.Name })
Write-Host ("`nPower OFF in {0} group(s) of up to {1} teams:" -f $groups.Count, $TeamsPerBatch)
foreach ($g in $groups) {
  $nums = @($g.Group.Num | Sort-Object -Unique)
  Write-Host ("  Group team{0:D2}-team{1:D2}: {2} VMs in {3} team(s)" -f $nums[0], $nums[-1], $g.Count, $nums.Count)
  $g.Group | Group-Object Team | ForEach-Object {
    $roles = ($_.Group | ForEach-Object { "$($_.Key.Split('.')[1])($($_.State))" }) -join ' '
    Write-Host ("      {0}  {1,-22} {2}" -f $_.Name, $_.Group[0].Name, $roles) -ForegroundColor DarkGray
  }
}
Write-Host "$protectedRg (CTFd, challenges, Kali) is NOT touched." -ForegroundColor Cyan

if (-not $Force) {
  $a = Read-Host "`nType OFF to continue"
  if ($a -cne 'OFF') { Write-Host "Cancelled."; return }
}

# ---- One group at a time: send deallocate, wait until the group is off, then the next group
$stillOn = @()
for ($gi = 0; $gi -lt $groups.Count; $gi++) {
  $g    = $groups[$gi]
  $nums = @($g.Group.Num | Sort-Object -Unique)
  $ids  = @($g.Group.Id)
  Write-Host ("`n===== Group {0}/{1}: team{2:D2}-team{3:D2} ({4} VMs)  {5:HH:mm:ss} =====" -f ($gi + 1), $groups.Count, $nums[0], $nums[-1], $ids.Count, (Get-Date)) -ForegroundColor Yellow

  for ($i = 0; $i -lt $ids.Count; $i += $batchSize) {
    $batch = @($ids[$i..([Math]::Min($i + $batchSize - 1, $ids.Count - 1))])
    & az vm deallocate --no-wait --ids @batch
    if ($LASTEXITCODE -ne 0) { throw "az vm deallocate failed (MFA expired? run az login again). Re-run the same command: VMs already off are skipped." }
  }
  Write-Host "  Power-off sent to $($ids.Count) VMs."

  if (-not $NoWait) {
    $deadline = (Get-Date).AddMinutes(15)
    do {
      Start-Sleep -Seconds 20
      $states = Get-PowerStates $ids
      $left = @($g.Group | Where-Object { $states[$_.Id.ToLower()] -ne 'deallocated' })
      Write-Host ("  {0} of {1} off..." -f ($ids.Count - $left.Count), $ids.Count)
    } while ($left.Count -gt 0 -and (Get-Date) -lt $deadline)
    if ($left.Count -eq 0) {
      Write-Host ("  Group team{0:D2}-team{1:D2} is OFF." -f $nums[0], $nums[-1]) -ForegroundColor Green
    } else {
      Write-Host "  $($left.Count) VM(s) not off after 15 min, moving on:" -ForegroundColor Yellow
      $left | ForEach-Object { "    {0,-16} {1}" -f $_.Key, $states[$_.Id.ToLower()] } | Write-Host
      $stillOn += $left
    }
  }

  if ($Pause -and $gi -lt $groups.Count - 1) {
    $next = @($groups[$gi + 1].Group.Num | Sort-Object -Unique)
    $a = Read-Host ("Continue with team{0:D2}-team{1:D2}? (y/n)" -f $next[0], $next[-1])
    if ($a -ne 'y') { Write-Host ("Stopped. Continue later with:  .\poweroff.ps1 -From {0}" -f $next[0]); return }
  }
}

Write-Host ""
if ($NoWait) {
  Write-Host "Power-off sent to all $($toStop.Count) VMs ($($alreadyOff.Count) were already off). They stop in 1-3 minutes." -ForegroundColor Green
  Write-Host "Run the same command again any time: it only stops VMs that are still on."
} elseif ($stillOn.Count -eq 0) {
  Write-Host "Done: all $($toStop.Count) VMs are deallocated ($($alreadyOff.Count) were already off)." -ForegroundColor Green
} else {
  Write-Host "$($stillOn.Count) VM(s) still not off. Run the same command again to retry only those." -ForegroundColor Yellow
}
