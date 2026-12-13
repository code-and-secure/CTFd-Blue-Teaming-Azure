output "kali_can_reach" {
  description = "Per team: the subnet Kali (172.16.2.4) can now reach."
  value       = { for tk, t in local.teams : tk => "${t.display_name}: ${t.subnet_cidr}" }
}

output "check_peerings" {
  description = "Run this to see the peering state (every line should say Connected)."
  value       = "az network vnet peering list -g ${var.hub_resource_group} --vnet-name ${var.hub_vnet_name} -o table"
}
