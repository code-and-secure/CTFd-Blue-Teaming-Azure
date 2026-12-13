# Script 9: power ON every team VM of THIS city, in groups of 10 teams.
#
#   .\poweron.ps1                          all teams: team01-10, wait until running, then 11-20, 21-30 ...
#   .\poweron.ps1 -From 71 -To 80          only team71..team80
#   .\poweron.ps1 -From 41                 team41 up to the last team (41-50, 51-60, ...)
#   .\poweron.ps1 -Team team01,team05      only these teams
#   .\poweron.ps1 -TeamsPerBatch 5         5 teams per group instead of 10
#   .\poweron.ps1 -Pause                   ask before each next group
#   .\poweron.ps1 -NoWait                  send all groups one after another without waiting
#
# Groups follow the team numbers (01-10, 11-20, ...), so -From 75 starts with 75-80, then 81-90.
# Each group is started, then the script waits until all its VMs are running before the next.
# VMs that are already running are skipped, so it is safe to run again and again.
#
# Same public IPs, private IPs and passwords as before (all are static).
# Never touches dpch-2026-rg (CTFd, challenges, Kali).

param(
  [string[]]$Team,
  [int]$From          = 0,    # first team number (0 = from the first team)
  [int]$To            = 0,    # last team number  (0 = up to the last team)
  [int]$TeamsPerBatch = 10,   # teams per group
  [switch]$Pause,             # ask before each next group
  [switch]$NoWait,            # don't wait for a group to be running before the next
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
    $file = Join-Path $env:TEMP "poweron-rg-query.json"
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

$alreadyOn = @($vms | Where-Object { $_.State -in 'running', 'starting' })
$missing   = @($vms | Where-Object { $_.State -eq 'not found' })
$toStart   = @($vms | Where-Object { $_.State -notin 'running', 'starting', 'not found' })

Write-Host ("  Already on (skipped):  {0}" -f $alreadyOn.Count) -ForegroundColor DarkGray
if ($missing.Count) {
  Write-Host ("  Not found in Azure:    {0}  ({1})" -f $missing.Count, (($missing.Key | Select-Object -First 8) -join ', ')) -ForegroundColor Yellow
}
Write-Host ("  Off, to start:         {0}" -f $toStart.Count) -ForegroundColor Green

if ($toStart.Count -eq 0) {
  Write-Host "`nNothing to do: every matched VM is already running." -ForegroundColor Green
  return
}

# Groups of teams (01-10, 11-20, ...) with at least one VM still off
$groups = @($toStart | Group-Object Group | Sort-Object { [int]$_.Name })
Write-Host ("`nPower ON in {0} group(s) of up to {1} teams:" -f $groups.Count, $TeamsPerBatch)
foreach ($g in $groups) {
  $nums = @($g.Group.Num | Sort-Object -Unique)
  Write-Host ("  Group team{0:D2}-team{1:D2}: {2} VMs in {3} team(s)" -f $nums[0], $nums[-1], $g.Count, $nums.Count)
  $g.Group | Group-Object Team | ForEach-Object {
    $roles = ($_.Group | ForEach-Object { "$($_.Key.Split('.')[1])($($_.State))" }) -join ' '
    Write-Host ("      {0}  {1,-22} {2}" -f $_.Name, $_.Group[0].Name, $roles) -ForegroundColor DarkGray
  }
}
Write-Host "$protectedRg (CTFd, challenges, Kali) is NOT touched." -ForegroundColor Cyan

# ---- One group at a time: send start, wait until the group is running, then the next group
$notRunning = @()
for ($gi = 0; $gi -lt $groups.Count; $gi++) {
  $g    = $groups[$gi]
  $nums = @($g.Group.Num | Sort-Object -Unique)
  $ids  = @($g.Group.Id)
  Write-Host ("`n===== Group {0}/{1}: team{2:D2}-team{3:D2} ({4} VMs)  {5:HH:mm:ss} =====" -f ($gi + 1), $groups.Count, $nums[0], $nums[-1], $ids.Count, (Get-Date)) -ForegroundColor Yellow

  for ($i = 0; $i -lt $ids.Count; $i += $batchSize) {
    $batch = @($ids[$i..([Math]::Min($i + $batchSize - 1, $ids.Count - 1))])
    & az vm start --no-wait --ids @batch
    if ($LASTEXITCODE -ne 0) { throw "az vm start failed (MFA expired? run az login again). Re-run the same command: VMs already on are skipped." }
  }
  Write-Host "  Power-on sent to $($ids.Count) VMs."

  if (-not $NoWait) {
    $deadline = (Get-Date).AddMinutes(15)
    do {
      Start-Sleep -Seconds 20
      $states = Get-PowerStates $ids
      $left = @($g.Group | Where-Object { $states[$_.Id.ToLower()] -ne 'running' })
      Write-Host ("  {0} of {1} running..." -f ($ids.Count - $left.Count), $ids.Count)
    } while ($left.Count -gt 0 -and (Get-Date) -lt $deadline)
    if ($left.Count -eq 0) {
      Write-Host ("  Group team{0:D2}-team{1:D2} is ON (Windows needs ~2-4 more minutes before RDP works)." -f $nums[0], $nums[-1]) -ForegroundColor Green
    } else {
      Write-Host "  $($left.Count) VM(s) not running after 15 min, moving on:" -ForegroundColor Yellow
      $left | ForEach-Object { "    {0,-16} {1}" -f $_.Key, $states[$_.Id.ToLower()] } | Write-Host
      $notRunning += $left
    }
  }

  if ($Pause -and $gi -lt $groups.Count - 1) {
    $next = @($groups[$gi + 1].Group.Num | Sort-Object -Unique)
    $a = Read-Host ("Continue with team{0:D2}-team{1:D2}? (y/n)" -f $next[0], $next[-1])
    if ($a -ne 'y') { Write-Host ("Stopped. Continue later with:  .\poweron.ps1 -From {0}" -f $next[0]); return }
  }
}

Write-Host ""
if ($NoWait) {
  Write-Host "Power-on sent to all $($toStart.Count) VMs ($($alreadyOn.Count) were already on). Windows needs ~2-4 minutes before RDP works." -ForegroundColor Green
  Write-Host "Run the same command again any time: it only starts VMs that are still off."
} elseif ($notRunning.Count -eq 0) {
  Write-Host "Done: all $($toStart.Count) VMs are running ($($alreadyOn.Count) were already on)." -ForegroundColor Green
} else {
  Write-Host "$($notRunning.Count) VM(s) still not running. Run the same command again to retry only those." -ForegroundColor Yellow
}
