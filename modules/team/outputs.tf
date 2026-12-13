output "team" {
  description = "Non-secret team details, consumed by 2-config, 3-internet and 4-access."
  value = {
    display_name        = var.display_name
    resource_group_name = azurerm_resource_group.this.name
    location            = azurerm_resource_group.this.location
    vnet_name           = azurerm_virtual_network.this.name
    subnet_cidr         = var.subnet_cidr
    nsg_name            = azurerm_network_security_group.this.name
    vms = {
      for k, v in var.vms : k => {
        label         = v.label
        os            = v.os
        computer_name = v.computer_name
        private_ip    = v.private_ip
        public_ip     = try(azurerm_public_ip.vm[k].ip_address, null) # null = private IP only
        vm_id         = local.vm_ids[k]
      }
    }
  }
}

output "credentials" {
  sensitive = true
  value = {
    for k, v in var.vms : k => {
      label         = v.label
      computer_name = v.computer_name
      public_ip     = try(azurerm_public_ip.vm[k].ip_address, null) # null = private IP only
      private_ip    = v.private_ip
      access        = v.os == "windows" ? "RDP" : "SSH"
      username      = v.username
      password      = local.passwords[k]
    }
  }
}
