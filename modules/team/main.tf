terraform {
  required_providers {
    azurerm = {
      source = "hashicorp/azurerm"
    }
    random = {
      source = "hashicorp/random"
    }
  }
}

locals {
  name        = "${var.prefix}-${var.team_key}"
  windows_vms = { for k, v in var.vms : k => v if v.os == "windows" }
  linux_vms   = { for k, v in var.vms : k => v if v.os == "linux" }
  tags        = merge(var.tags, { team = var.team_key, team_name = var.display_name })
}

# ---------------------------------------------------------------- Network

resource "azurerm_resource_group" "this" {
  name     = "rg-${local.name}"
  location = var.location
  tags     = local.tags
}

resource "azurerm_virtual_network" "this" {
  name                = "vnet-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  address_space       = [var.vnet_cidr]
  tags                = local.tags
}

resource "azurerm_subnet" "this" {
  name                 = "snet-${local.name}"
  resource_group_name  = azurerm_resource_group.this.name
  virtual_network_name = azurerm_virtual_network.this.name
  address_prefixes     = [var.subnet_cidr]
}

# NOTE: no inline security_rule blocks on purpose. Every rule is a separate
# azurerm_network_security_rule resource, so the 3 scripts never overwrite
# each other's rules.
resource "azurerm_network_security_group" "this" {
  name                = "nsg-${local.name}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags
}

resource "azurerm_subnet_network_security_group_association" "this" {
  subnet_id                 = azurerm_subnet.this.id
  network_security_group_id = azurerm_network_security_group.this.id
}

# Default access: RDP to Windows VMs and SSH to Linux VMs from anywhere.
# Script 4 (4-access) later restricts the Windows Server to the team's source IP
# using higher-priority rules (it does not delete these).
resource "azurerm_network_security_rule" "rdp_any" {
  name                         = "Allow-RDP-Windows-Any"
  priority                     = 1000
  direction                    = "Inbound"
  access                       = "Allow"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "3389"
  source_address_prefix        = "*"
  destination_address_prefixes = [for v in values(local.windows_vms) : v.private_ip]
  resource_group_name          = azurerm_resource_group.this.name
  network_security_group_name  = azurerm_network_security_group.this.name
}

resource "azurerm_network_security_rule" "ssh_any" {
  name                         = "Allow-SSH-Linux-Any"
  priority                     = 1010
  direction                    = "Inbound"
  access                       = "Allow"
  protocol                     = "Tcp"
  source_port_range            = "*"
  destination_port_range       = "22"
  source_address_prefix        = "*"
  destination_address_prefixes = [for v in values(local.linux_vms) : v.private_ip]
  resource_group_name          = azurerm_resource_group.this.name
  network_security_group_name  = azurerm_network_security_group.this.name
}

# ---------------------------------------------------------------- Per-VM

# Used only when you don't set a password for a machine in terraform.tfvars
resource "random_password" "vm" {
  for_each         = var.vms
  length           = 16
  min_lower        = 2
  min_upper        = 2
  min_numeric      = 2
  min_special      = 2
  override_special = "!@#%*-_=+"
}

locals {
  # v6 / v7 sizes (e.g. Standard_D8as_v6) only boot with the NVMe disk controller
  nvme = { for k, v in var.vms : k => can(regex("_v[67]$", lower(v.size))) }

  passwords = {
    for k in keys(var.vms) : k => coalesce(try(var.passwords[k], null), random_password.vm[k].result)
  }
}

locals {
  # Machines that get a public IP (all of them unless public_ip_roles is set)
  public_vms = var.public_ip_roles == null ? var.vms : { for k, v in var.vms : k => v if contains(var.public_ip_roles, k) }
}

resource "azurerm_public_ip" "vm" {
  for_each            = local.public_vms
  name                = "pip-${local.name}-${each.key}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  allocation_method   = "Static"
  sku                 = "Standard"
  tags                = local.tags
}

resource "azurerm_network_interface" "vm" {
  for_each            = var.vms
  name                = "nic-${local.name}-${each.key}"
  location            = azurerm_resource_group.this.location
  resource_group_name = azurerm_resource_group.this.name
  tags                = local.tags

  ip_configuration {
    name                          = "ipconfig1"
    subnet_id                     = azurerm_subnet.this.id
    private_ip_address_allocation = "Static"
    private_ip_address            = each.value.private_ip
    public_ip_address_id          = contains(keys(local.public_vms), each.key) ? azurerm_public_ip.vm[each.key].id : null
  }
}

resource "azurerm_windows_virtual_machine" "vm" {
  for_each              = local.windows_vms
  name                  = "vm-${local.name}-${each.key}"
  computer_name         = each.value.computer_name
  location              = azurerm_resource_group.this.location
  resource_group_name   = azurerm_resource_group.this.name
  size                  = each.value.size
  disk_controller_type  = local.nvme[each.key] ? "NVMe" : null
  admin_username        = each.value.username
  admin_password        = local.passwords[each.key]
  network_interface_ids = [azurerm_network_interface.vm[each.key].id]
  tags                  = merge(local.tags, { role = each.key })

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = var.os_disk_type
  }

  source_image_reference {
    publisher = each.value.image.publisher
    offer     = each.value.image.offer
    sku       = each.value.image.sku
    version   = each.value.image.version
  }
}

resource "azurerm_linux_virtual_machine" "vm" {
  for_each                        = local.linux_vms
  name                            = "vm-${local.name}-${each.key}"
  computer_name                   = each.value.computer_name
  location                        = azurerm_resource_group.this.location
  resource_group_name             = azurerm_resource_group.this.name
  size                            = each.value.size
  disk_controller_type            = local.nvme[each.key] ? "NVMe" : null
  admin_username                  = each.value.username
  admin_password                  = local.passwords[each.key]
  disable_password_authentication = false
  network_interface_ids           = [azurerm_network_interface.vm[each.key].id]
  tags                            = merge(local.tags, { role = each.key })

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = var.os_disk_type
  }

  source_image_reference {
    publisher = each.value.image.publisher
    offer     = each.value.image.offer
    sku       = each.value.image.sku
    version   = each.value.image.version
  }
}

locals {
  vm_ids = merge(
    { for k, v in azurerm_windows_virtual_machine.vm : k => v.id },
    { for k, v in azurerm_linux_virtual_machine.vm : k => v.id },
  )
}
