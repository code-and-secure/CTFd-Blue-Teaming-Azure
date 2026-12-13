# Script 4 - run when the line manager asks.
#
# Before:  Windows Server RDP (3389) is open from ANYWHERE (rule from Script 1, priority 1000)
# After:   Windows Server RDP is allowed ONLY from the team's source IP(s)
#
# How: we don't touch Script 1's rule. We add higher-priority rules in front of it:
#   300  Allow  team IP(s)    -> Windows Server :3389
#   305  Allow  organizer IPs -> all team VMs  :22,3389   (optional)
#   310  Deny   Internet      -> Windows Server :3389     <- blocks everyone else
#   320  Deny   Internet      -> other VMs :22,3389       (optional, close_other_vms = true)
# Traffic inside the team subnet is not affected (that comes from the VNet, not "Internet").
# `terraform destroy` in this folder reopens RDP from anywhere.

locals {
  teams         = data.terraform_remote_state.infra.outputs.teams
  unknown_teams = setsubtract(keys(var.team_source_ips), keys(local.teams))
  active_teams  = { for k, ips in var.team_source_ips : k => ips if length(ips) > 0 && contains(keys(local.teams), k) }
}

# Fail early on typos like "tem01" in terraform.tfvars
resource "terraform_data" "check_team_keys" {
  input = keys(var.team_source_ips)

  lifecycle {
    precondition {
      condition     = length(local.unknown_teams) == 0
      error_message = "Unknown team key(s) in team_source_ips: ${join(", ", local.unknown_teams)}"
    }
  }
}

resource "azurerm_network_security_rule" "team_rdp" {
  for_each                    = local.active_teams
  name                        = "Allow-Team-SourceIP-RDP-WinServer"
  priority                    = 300
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "3389"
  source_address_prefixes     = each.value
  destination_address_prefix  = local.teams[each.key].vms.winsrv.private_ip
  resource_group_name         = local.teams[each.key].resource_group_name
  network_security_group_name = local.teams[each.key].nsg_name

  depends_on = [terraform_data.check_team_keys]
}

resource "azurerm_network_security_rule" "admin" {
  for_each                    = length(var.admin_source_ips) > 0 ? local.active_teams : {}
  name                        = "Allow-Organizers-RDP-SSH"
  priority                    = 305
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_ranges     = ["22", "3389"]
  source_address_prefixes     = var.admin_source_ips
  destination_address_prefix  = local.teams[each.key].subnet_cidr
  resource_group_name         = local.teams[each.key].resource_group_name
  network_security_group_name = local.teams[each.key].nsg_name
}

# Created only after the team's allow rule exists, so the team is never locked out.
resource "azurerm_network_security_rule" "deny_rdp_others" {
  for_each                    = local.active_teams
  name                        = "Deny-RDP-WinServer-From-Anywhere-Else"
  priority                    = 310
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = "3389"
  source_address_prefix       = "Internet"
  destination_address_prefix  = local.teams[each.key].vms.winsrv.private_ip
  resource_group_name         = local.teams[each.key].resource_group_name
  network_security_group_name = local.teams[each.key].nsg_name

  depends_on = [azurerm_network_security_rule.team_rdp, azurerm_network_security_rule.admin]
}

resource "azurerm_network_security_rule" "close_others" {
  for_each                     = var.close_other_vms ? local.active_teams : {}
  name                         = "Deny-Public-RDP-SSH-Other-VMs"
  priority                     = 320
  direction                    = "Inbound"
  access                       = "Deny"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_ranges      = ["22", "3389"]
  source_address_prefix        = "Internet"
  destination_address_prefixes = [for r, vm in local.teams[each.key].vms : vm.private_ip if r != "winsrv"]
  resource_group_name          = local.teams[each.key].resource_group_name
  network_security_group_name  = local.teams[each.key].nsg_name

  depends_on                   = [azurerm_network_security_rule.admin]
}
