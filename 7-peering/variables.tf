variable "infra_state_path" {
  type    = string
  default = "../1-infra/terraform.tfstate"
}

# ---- Shared (hub) network: CTFd, challenges and Kali. Used by every city, never deleted here.

variable "hub_resource_group" {
  type    = string
  default = "dpch-2026-rg"
}

variable "hub_vnet_name" {
  type    = string
  default = "vnet-eastus-1" # 172.16.0.0/16
}

variable "kali_private_ip" {
  description = "Private IP of dpch-2026-kali (public 20.102.40.10)."
  type        = string
  default     = "172.16.2.4"
}
