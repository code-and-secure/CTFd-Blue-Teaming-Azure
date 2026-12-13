# Script 3: block internet on every VM except Windows Server 1, for the teams you choose.
#
#   .\internet.ps1 -From 51 -To 91          block team51..team91
#   .\internet.ps1 -From 1 -To 10           block team01..team10 (teams already blocked STAY blocked)
#   .\internet.ps1 -Team team05,team33      block only these teams
#   .\internet.ps1                          block all teams
#   .\internet.ps1 -From 5 -To 5 -Unblock   give team05 its internet back (others stay blocked)
#   .\internet.ps1 -Status                  only show which teams are blocked, change nothing
#
# Teams that are already blocked are always kept, so the ranges can be done in any order.
# Shows the Terraform plan and asks "yes" before changing anything.
# Per blocked team: team subnet <-> itself allowed, Windows Server 1 -> internet allowed,
# Windows activation (TCP 1688) allowed, every other VM -> internet denied.
# NSG rules only: the VMs don't need to be running. Kali access from 7-peering is not changed.

param(
  [int]$From = 0,
  [int]$To   = 0,
  [string[]]$Team,
  [switch]$Unblock,
  [switch]$Status,
  [int]$Parallelism = 20
)

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot
if (-not (Test-Path .terraform)) { terraform init; if ($LASTEXITCODE) { exit 1 } }

# ---- All teams (from 1-infra) and the teams that are blocked right now (from this folder's state)
$all = @((& terraform "-chdir=..\1-infra" output -json teams | Out-String | ConvertFrom-Json).PSObject.Properties.Name | Sort-Object)
if (-not $all) { throw "Could not read the teams from 1-infra." }

$state   = @(terraform state list 2>$null)
$blocked = @($state | ForEach-Object { if ($_ -match '^azurerm_network_security_rule\.deny_internet\["(team\d+)"\]$') { $matches[1] } } | Sort-Object -Unique)

function Format-Teams($list) {
  # team01,team02,team03,team07 -> "team01-team03, team07"
  $nums = @($list | ForEach-Object { [int]($_ -replace '\D', '') } | Sort-Object)
  if ($nums.Count -eq 0) { return '(none)' }
  $parts = @(); $s = $nums[0]
  for ($i = 1; $i -le $nums.Count; $i++) {
    if ($i -lt $nums.Count -and $nums[$i] -eq $nums[$i - 1] + 1) { continue }
    $e = $nums[$i - 1]
    $parts += if ($s -eq $e) { 'team{0:D2}' -f $s } else { 'team{0:D2}-team{1:D2}' -f $s, $e }
    if ($i -lt $nums.Count) { $s = $nums[$i] }
  }
  $parts -join ', '
}

Write-Host ("Teams: {0}   internet blocked now: {1}" -f $all.Count, $blocked.Count) -ForegroundColor Cyan
Write-Host ("  blocked: {0}" -f (Format-Teams $blocked))
if ($Status) { return }

# ---- Teams named on the command line
$picked = @($all | Where-Object {
  $n = [int]($_ -replace '\D', '')
  ($Team -and $Team -contains $_) -or
  (-not $Team -and ($From -eq 0 -or $n -ge $From) -and ($To -eq 0 -or $n -le $To))
})
if (-not $picked) { throw "No teams matched. Valid: $(Format-Teams $all)" }

$target = if ($Unblock) { @($blocked | Where-Object { $picked -notcontains $_ }) }
          else          { @(($blocked + $picked) | Sort-Object -Unique) }

$adding   = @($target  | Where-Object { $blocked -notcontains $_ })
$removing = @($blocked | Where-Object { $target  -notcontains $_ })
Write-Host ("  block now:   {0}" -f (Format-Teams $adding)) -ForegroundColor Green
Write-Host ("  unblock now: {0}" -f (Format-Teams $removing)) -ForegroundColor Yellow
Write-Host ("  blocked after this run: {0} teams" -f $target.Count)
if (-not $adding -and -not $removing) { Write-Host "Nothing to change." -ForegroundColor Green; return }

# ---- Apply exactly the target list (written to a var file so the command line stays short)
$varFile = Join-Path $PSScriptRoot 'lock-teams.tfvars.json'
@{ lock_teams = @($target) } | ConvertTo-Json -Compress | Set-Content -Path $varFile -Encoding ascii
& terraform apply "-parallelism=$Parallelism" "-var-file=$varFile"
if ($LASTEXITCODE) {
  Write-Host "`nApply failed. 'connection may have been reset' -> run the same command again. 'already exists' -> needs an import." -ForegroundColor Red
  exit 1
}
Write-Host "`nDone. Internet blocked on $($target.Count) team(s): $(Format-Teams $target)" -ForegroundColor Green
