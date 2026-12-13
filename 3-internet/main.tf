# Script 3: stop internet on every VM except the Windows Server.
# Run this AFTER 2-config has finished. Undo with `terraform destroy` here
# (internet comes back on all VMs).
#
# Use internet.ps1 to choose teams (it keeps teams that are already locked):
#   .\internet.ps1 -From 51 -To 91          block internet for team51..team91
#   .\internet.ps1 -From 1 -To 10           + team01..team10 (51-91 stay blocked)
#   .\internet.ps1                          all teams
#   .\internet.ps1 -From 5 -To 5 -Unblock   give team05 its internet back
# A plain `terraform apply` here = all teams.
#
# The rules are NSG rules: VMs don't need to be running.

locals {
  all_teams = data.terraform_remote_state.infra.outputs.teams
  teams = var.lock_teams == null ? local.all_teams : {
    for k, t in local.all_teams : k => t if contains(var.lock_teams, k)
  }
}

# Machines inside a team's subnet can talk to each other (ping, SMB, SSH, ...)
resource "azurerm_network_security_rule" "subnet_in" {
  for_each                    = local.teams
  name                        = "Allow-Team-Subnet-In"
  priority                    = 100
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = each.value.subnet_cidr
  destination_address_prefix  = each.value.subnet_cidr
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

resource "azurerm_network_security_rule" "subnet_out" {
  for_each                    = local.teams
  name                        = "Allow-Team-Subnet-Out"
  priority                    = 100
  direction                   = "Outbound"
  access                      = "Allow"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = each.value.subnet_cidr
  destination_address_prefix  = each.value.subnet_cidr
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

# Only the Windows Server may reach the internet
resource "azurerm_network_security_rule" "winsrv_internet" {
  for_each                    = local.teams
  name                        = "Allow-WinServer-Internet-Out"
  priority                    = 110
  direction                   = "Outbound"
  access                      = "Allow"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = each.value.vms.winsrv.private_ip
  destination_address_prefix  = "Internet"
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

# Keep Windows activation working for the Win10 box
resource "azurerm_network_security_rule" "kms" {
  for_each                     = local.teams
  name                         = "Allow-Windows-KMS-Out"
  priority                     = 120
  direction                    = "Outbound"
  access                       = "Allow"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "1688"
  source_address_prefix        = each.value.subnet_cidr
  destination_address_prefixes = var.kms_ips
  resource_group_name          = each.value.resource_group_name
  network_security_group_name  = each.value.nsg_name
}

# Everyone else: no internet
resource "azurerm_network_security_rule" "deny_internet" {
  for_each                    = local.teams
  name                        = "Deny-Internet-Out"
  priority                    = 4000
  direction                   = "Outbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = "*"
  destination_address_prefix  = "Internet"
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name

  # Add the deny last, after the allow rules exist
  depends_on = [
    azurerm_network_security_rule.subnet_out,
    azurerm_network_security_rule.winsrv_internet,
    azurerm_network_security_rule.kms,
  ]
}
