# Script 7: connect the shared Kali VM (dpch-2026-kali, 172.16.2.4) to every team VM
# of THIS city by peering each team VNet with the hub VNet (dpch-2026-rg / vnet-eastus-1).
#
#   Kali  <->  all team VMs          allowed (any port, both directions)
#   CTFd / challenges VM  <->  teams blocked on the private network
#   team  <->  other teams           still blocked (spokes are not peered with each other)
#
# Only peerings and NSG rules are created. Nothing in dpch-2026-rg is changed or deleted
# except the peering links this folder adds (removed again by `terraform destroy`).

locals {
  teams    = data.terraform_remote_state.infra.outputs.teams
  hub_cidr = data.azurerm_virtual_network.hub.address_space
}

data "azurerm_virtual_network" "hub" {
  name                = var.hub_vnet_name
  resource_group_name = var.hub_resource_group
}

data "azurerm_virtual_network" "team" {
  for_each            = local.teams
  name                = each.value.vnet_name
  resource_group_name = each.value.resource_group_name
}

# ------------------------------------------------ Peerings (both directions are required)

resource "azurerm_virtual_network_peering" "team_to_hub" {
  for_each                     = local.teams
  name                         = "peer-to-${var.hub_vnet_name}"
  resource_group_name          = each.value.resource_group_name
  virtual_network_name         = each.value.vnet_name
  remote_virtual_network_id    = data.azurerm_virtual_network.hub.id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = false
}

resource "azurerm_virtual_network_peering" "hub_to_team" {
  for_each                     = local.teams
  name                         = "peer-to-${each.value.vnet_name}" # vnet name includes the city prefix, so unique per city
  resource_group_name          = var.hub_resource_group
  virtual_network_name         = var.hub_vnet_name
  remote_virtual_network_id    = data.azurerm_virtual_network.team[each.key].id
  allow_virtual_network_access = true
  allow_forwarded_traffic      = false
}

# ------------------------------------------------ Team NSG rules (priorities 150-160, free in other scripts)

# Kali -> team VMs: everything
resource "azurerm_network_security_rule" "kali_in" {
  for_each                    = local.teams
  name                        = "Allow-Kali-In"
  priority                    = 150
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = var.kali_private_ip
  destination_address_prefix  = each.value.subnet_cidr
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

# Rest of the hub (CTFd, challenges) -> team VMs: blocked
resource "azurerm_network_security_rule" "hub_in_deny" {
  for_each                    = local.teams
  name                        = "Deny-Hub-Other-In"
  priority                    = 160
  direction                   = "Inbound"
  access                      = "Deny"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefixes     = local.hub_cidr
  destination_address_prefix  = each.value.subnet_cidr
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

# Team VMs -> Kali: allowed (e.g. reverse shells back to Kali)
resource "azurerm_network_security_rule" "kali_out" {
  for_each                    = local.teams
  name                        = "Allow-To-Kali-Out"
  priority                    = 150
  direction                   = "Outbound"
  access                      = "Allow"
  protocol                    = "*"
  source_port_range           = "*"
  destination_port_range      = "*"
  source_address_prefix       = each.value.subnet_cidr
  destination_address_prefix  = var.kali_private_ip
  resource_group_name         = each.value.resource_group_name
  network_security_group_name = each.value.nsg_name
}

# Team VMs -> CTFd / challenges over the private network: blocked
resource "azurerm_network_security_rule" "hub_out_deny" {
  for_each                     = local.teams
  name                         = "Deny-To-Hub-Other-Out"
  priority                     = 160
  direction                    = "Outbound"
  access                       = "Deny"
  protocol                     = "*"
  source_port_range            = "*"
  destination_port_range       = "*"
  source_address_prefix        = each.value.subnet_cidr
  destination_address_prefixes = local.hub_cidr
  resource_group_name          = each.value.resource_group_name
  network_security_group_name  = each.value.nsg_name
}
