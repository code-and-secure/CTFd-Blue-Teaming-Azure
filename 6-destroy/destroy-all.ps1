# Script 6: destroy EVERYTHING this ctf-azure folder created, in the right order:
#   7-peering -> 4-access -> 3-internet -> 2-config -> 1-infra (resource groups, VNets, VMs, public IPs)
#
# It only touches what is in THIS folder's state files, so a Karachi copy destroys
# only Karachi, and Quetta only Quetta.
#
# The shared resource group (dpch-2026-rg: CTFd, challenges, Kali) is NEVER deleted.
# Only this city's peering links inside it are removed (by 7-peering).
#
# Usage (from 6-destroy):
#   .\destroy-all.ps1
# You'll be shown what will go and asked to type DESTROY. This cannot be undone.

$ErrorActionPreference = 'Stop'
$root  = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$steps = '7-peering', '4-access', '3-internet', '2-config', '1-infra'
$protectedRg = 'dpch-2026-rg'   # shared by all cities: must never be deleted

if (-not $env:ARM_SUBSCRIPTION_ID) {
  $env:ARM_SUBSCRIPTION_ID = (az account show --query id -o tsv)
  if (-not $env:ARM_SUBSCRIPTION_ID) { throw "Not logged in. Run az login first." }
}
$subName = az account show --subscription $env:ARM_SUBSCRIPTION_ID --query name -o tsv

function Get-ManagedCount([string]$dir) {
  $s = Join-Path $dir 'terraform.tfstate'
  if (-not (Test-Path $s)) { return 0 }
  @((Get-Content $s -Raw | ConvertFrom-Json).resources | Where-Object { $_.mode -eq 'managed' }).Count
}

Write-Host ""
Write-Host "Folder:       $root"
Write-Host "Subscription: $subName ($env:ARM_SUBSCRIPTION_ID)"
Write-Host ""
$todo = @()
foreach ($s in $steps) {
  $d = Join-Path $root $s
  $c = Get-ManagedCount $d
  Write-Host ("  {0,-11} {1,4} resources" -f $s, $c)
  if ($c -gt 0) { $todo += $s }
}

if ($todo.Count -eq 0) { Write-Host "`nNothing to destroy."; return }

if ($todo -contains '1-infra') {
  $rgs = & terraform "-chdir=$(Join-Path $root '1-infra')" output -json teams | Out-String | ConvertFrom-Json
  Write-Host "`nResource groups that will be DELETED (with every VM inside):"
  $rgs.PSObject.Properties | Sort-Object Name | ForEach-Object { Write-Host "  $($_.Value.resource_group_name)   $($_.Value.display_name)" }

  # Safety: refuse if the shared resource group is somehow part of this city's state
  $managedRgs = @((Get-Content (Join-Path $root '1-infra\terraform.tfstate') -Raw | ConvertFrom-Json).resources |
    Where-Object { $_.type -eq 'azurerm_resource_group' } | ForEach-Object { $_.instances } | ForEach-Object { $_.attributes.name })
  if ($managedRgs -contains $protectedRg) { throw "$protectedRg is in 1-infra's state. Refusing to destroy. Remove it from state first." }
}

if ($todo -contains '7-peering') {
  Write-Host "`nPeering links between this city's teams and $protectedRg will be removed."
}
Write-Host "`n$protectedRg (CTFd, challenges, Kali) will NOT be touched." -ForegroundColor Cyan

Write-Host ""
$answer = Read-Host "Type DESTROY to delete all of the above"
if ($answer -cne 'DESTROY') { Write-Host "Cancelled, nothing was deleted."; return }

foreach ($s in $todo) {
  $d = Join-Path $root $s
  Write-Host "`n===== $s : terraform destroy =====" -ForegroundColor Yellow
  if (-not (Test-Path (Join-Path $d '.terraform'))) {
    & terraform "-chdir=$d" init -input=false
    if ($LASTEXITCODE -ne 0) { throw "terraform init failed in $s" }
  }
  & terraform "-chdir=$d" destroy -auto-approve -input=false
  if ($LASTEXITCODE -ne 0) {
    throw "Destroy failed in $s. Fix the error above (MFA/401? run az login again) and re-run this script; finished steps are skipped."
  }
}

Write-Host "`nAll done. Everything from $root has been destroyed." -ForegroundColor Green
Write-Host "5-sheet\ctf-credentials.xlsx (if any) is still on disk; delete it if you no longer need it."
