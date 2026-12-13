variable "prefix" {
  type = string
}

variable "team_key" {
  type = string
}

variable "display_name" {
  type = string
}

variable "location" {
  type = string
}

variable "vnet_cidr" {
  type = string
}

variable "subnet_cidr" {
  type = string
}

variable "os_disk_type" {
  type    = string
  default = "StandardSSD_LRS"
}

variable "tags" {
  type    = map(string)
  default = {}
}

variable "vms" {
  description = "Map of role => VM definition (built by 1-infra)."
  type = map(object({
    label         = string # e.g. "Windows Server"
    os            = string # "windows" or "linux"
    size          = string
    private_ip    = string
    computer_name = string
    username      = string
    image = object({
      publisher = string
      offer     = string
      sku       = string
      version   = string
    })
  }))
}

variable "public_ip_roles" {
  description = "Machines (role keys) that get a public IP. null = every machine. The others only have their private IP (reach them from inside the subnet or from Kali)."
  type        = list(string)
  default     = null
}

variable "passwords" {
  description = "role => password. Missing roles get a random password."
  type        = map(string)
  default     = {}
  sensitive   = true
}
