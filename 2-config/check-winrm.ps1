# Checks WinRM on every Windows Server + Windows 10 VM (runs a small read-only
# script inside each VM through Azure Run Command; changes nothing).
#
# Usage (from 2-config, after az login):
#   .\check-winrm.ps1                         # all teams, 20 VMs at a time
#   .\check-winrm.ps1 -Team team11,team12     # only some teams
#   .\check-winrm.ps1 -Parallel 30            # more at once
#
# Expected line per VM:
#   team01.winsrv  team01-ws  WinRM=Running  Startup=Automatic  Listeners=HTTP,HTTPS  Port5986=Open
# Takes ~20-40 s per VM; 20 in parallel -> about 10 min for all 91 teams (273 VMs).

param(
  [string[]]$Team,
  [int]$Parallel = 20
)

$ErrorActionPreference = 'Stop'
$infra = Join-Path $PSScriptRoot '..\1-infra'

$teams = & terraform "-chdir=$infra" output -json teams | Out-String | ConvertFrom-Json
if ($LASTEXITCODE -ne 0) { throw "Could not read 1-infra outputs." }

# Script that runs INSIDE each VM
$inside = @'
$svc = Get-Service WinRM
$l = (Get-ChildItem WSMan:\localhost\Listener | ForEach-Object {
        ($_.Keys | Where-Object { $_ -like 'Transport=*' }) -replace 'Transport=', '' }) -join ','
$fw = if (Get-NetFirewallRule -Name WinRM-HTTPS-In -ErrorAction SilentlyContinue) { 'Open' } else { 'MISSING' }
"$env:COMPUTERNAME  WinRM=$($svc.Status)  Startup=$($svc.StartType)  Listeners=$l  Port5986=$fw"
'@
$tmp = Join-Path $env:TEMP 'ctf-check-winrm-inside.ps1'
Set-Content -Path $tmp -Value $inside -Encoding ASCII

# All Windows VMs (optionally only some teams: .\check-winrm.ps1 -Team team11,team12)
$targets = foreach ($t in ($teams.PSObject.Properties | Sort-Object Name)) {
  if ($Team -and $Team -notcontains $t.Name) { continue }
  foreach ($r in 'winsrv', 'winsrv2', 'win10') { [pscustomobject]@{ Key = "$($t.Name).$r"; Id = $t.Value.vms.$r.vm_id } }
}
Write-Host "Checking $(@($targets).Count) Windows VMs, $Parallel at a time..." -ForegroundColor Cyan

$check = {
  param($key, $id, $tmp)
  $msg = az vm run-command invoke --ids $id --command-id RunPowerShellScript --scripts "@$tmp" --query "value[0].message" -o tsv 2>&1 | Out-String
  $msg = ($msg -split "`n" | Where-Object { $_ -match 'WinRM=' } | Select-Object -First 1)
  if (-not $msg) { $msg = 'NO ANSWER (VM off or run command failed)' }
  [pscustomobject]@{ Key = $key; Msg = $msg.Trim() }
}

$results = @(); $jobs = @()
foreach ($v in $targets) {
  while (@($jobs | Where-Object State -eq 'Running').Count -ge $Parallel) { Start-Sleep -Milliseconds 500 }
  $jobs += Start-Job -ScriptBlock $check -ArgumentList $v.Key, $v.Id, $tmp
}
$results = $jobs | Wait-Job | Receive-Job
$jobs | Remove-Job -Force

$bad = 0
foreach ($res in ($results | Sort-Object Key)) {
  $ok = $res.Msg -match 'WinRM=Running' -and $res.Msg -match 'HTTPS' -and $res.Msg -match 'Port5986=Open'
  if (-not $ok) { $bad++ }
  $color = if ($ok) { 'Green' } else { 'Red' }
  Write-Host ("{0,-14} {1}" -f $res.Key, $res.Msg) -ForegroundColor $color
}

Remove-Item $tmp -ErrorAction SilentlyContinue
Write-Host ""
if ($bad -eq 0) { Write-Host "All Windows VMs have WinRM running with HTTPS (5986)." -ForegroundColor Green }
else { Write-Host "$bad VM(s) need attention (red lines above)." -ForegroundColor Red }
