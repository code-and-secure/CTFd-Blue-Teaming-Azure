# Script 1 in parts: creates the teams 10 at a time instead of all at once.
#
#   .\deploy-in-batches.ps1                      # team01-10, then 11-20, 21-30 ... up to team_count
#   .\deploy-in-batches.ps1 -BatchSize 5         # 5 teams per part
#   .\deploy-in-batches.ps1 -From 21             # resume: starts with team21-30 (teams 1-20 already exist)
#   .\deploy-in-batches.ps1 -Pause               # ask before every next part
#   .\deploy-in-batches.ps1 -Only 30             # just one apply: make sure team01-30 exist, then stop
#   .\deploy-in-batches.ps1 -From 11 -To 61      # team11-20, 21-30 ... 51-60, 61, then stop
#   .\deploy-in-batches.ps1 -From 61 -Parallelism 10 -Retries 3   # gentler on Azure, auto-retry failed parts
#
# Each part is a normal `terraform apply -var deploy_up_to=N`. Teams already created are left as they are,
# so re-running is safe. It stops at the first failed part (e.g. quota) - fix it and resume with -From.
#
# WARNING: never run apply with a SMALLER deploy_up_to than what exists - Terraform destroys the teams above it.
# A plain `terraform apply` (no -var) means ALL teams.

param(
  [int]$BatchSize   = 10,
  [int]$From        = 1,     # first team number of the first part
  [int]$Only        = 0,     # >0: single apply with deploy_up_to = this
  [int]$To          = 0,     # >0: stop at this team instead of team_count (e.g. -To 61 = last team with a region)
  [int]$Parallelism = 30,    # how many Azure resources Terraform creates at the same time
  [int]$Retries     = 3,     # re-run a failed part this many times (fixes "connection may have been reset")
  [switch]$Pause
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

if (-not (Test-Path .terraform)) { terraform init; if ($LASTEXITCODE) { exit 1 } }

$teamCount = [int]('var.team_count' | terraform console)
if ($LASTEXITCODE -or -not $teamCount) { Write-Error 'Could not read team_count from terraform.tfvars'; exit 1 }
if ($To -gt 0) { $teamCount = [Math]::Min($To, $teamCount) }

if ($Only -gt 0) { $targets = @([Math]::Min($Only, $teamCount)) }
else {
  $targets = @()
  for ($n = $From + $BatchSize - 1; $n -lt $teamCount + $BatchSize; $n += $BatchSize) {
    $targets += [Math]::Min($n, $teamCount)
  }
  $targets = $targets | Select-Object -Unique
}

Write-Host "team_count = $teamCount  ->  parts up to: $($targets -join ', ')" -ForegroundColor Cyan

$prev = $From - 1
foreach ($upTo in $targets) {
  $first = if ($Only -gt 0) { 1 } else { $prev + 1 }
  Write-Host ("`n===== Part: team{0:D2} .. team{1:D2}  ({2:HH:mm:ss}) =====" -f $first, $upTo, (Get-Date)) -ForegroundColor Yellow

  # Build args as plain strings (Windows PowerShell 5.1 does not expand $vars inside -flag=$var)
  $tfArgs = @('apply', '-auto-approve', "-parallelism=$Parallelism", '-var', "deploy_up_to=$upTo")
  & terraform @tfArgs
  for ($try = 1; $LASTEXITCODE -and $try -le $Retries; $try++) {
    Write-Host ("`nPart up to team{0:D2} failed, retry {1} of {2} in 30s (already created resources are kept)..." -f $upTo, $try, $Retries) -ForegroundColor DarkYellow
    Start-Sleep -Seconds 30
    & terraform @tfArgs
  }
  if ($LASTEXITCODE) {
    Write-Host ("`nPart up to team{0:D2} FAILED. Fix the error, then resume with:  .\deploy-in-batches.ps1 -From {1}" -f $upTo, $first) -ForegroundColor Red
    exit 1
  }
  Write-Host ("Done: team01 .. team{0:D2} exist." -f $upTo) -ForegroundColor Green
  $prev = $upTo

  if ($Pause -and $upTo -lt $teamCount) {
    $a = Read-Host 'Continue with the next part? (y/n)'
    if ($a -ne 'y') { Write-Host ("Stopped. Resume later with:  .\deploy-in-batches.ps1 -From {0}" -f ($upTo + 1)); exit 0 }
  }
}

Write-Host "`nAll parts done." -ForegroundColor Green
terraform output team_names
