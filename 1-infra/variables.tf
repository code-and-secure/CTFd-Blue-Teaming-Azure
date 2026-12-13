variable "prefix" {
  description = "Prefix for all resource names."
  type        = string
  default     = "ctf"
}

variable "location" {
  description = "Default Azure region for all teams."
  type        = string
  default     = "eastus"
}

variable "extra_team_regions" {
  description = "One region per team, starting at team extra_from_team: element 0 = that team, element 1 = the next team, ... Used to spread teams over many regions when one region is out of quota. Only ever APPEND to this list: changing or removing an entry moves (= recreates) that team."
  type        = list(string)
  default     = []
}

variable "extra_from_team" {
  description = "First team number that uses extra_team_regions and extra_vm_sizes. Teams below it keep var.location and default_vm_sizes."
  type        = number
  default     = 1
}

variable "extra_public_ip_roles" {
  description = "Machines that get a public IP in the teams of extra_team_regions (e.g. [\"winsrv\"]). null = every machine. New regions only allow 20 public IPs, so with several teams per region only the Windows Server gets one."
  type        = list(string)
  default     = null
}

variable "extra_size_profiles" {
  description = "Named VM size sets for the teams in extra_team_regions: profile => { role => size }. An entry \"region/profile\" picks one; plain \"region\" uses \"small\". Each profile uses its own VM family, so several teams fit in one region (each family has its own vCPU quota)."
  type        = map(map(string))
  default     = {}
}

variable "usernames" {
  description = "Login username per machine (same for every team)."
  type        = map(string)
  default = {
    winsrv  = "ctfadmin"
    win10   = "ctfadmin"
    ubuntu1 = "ctfadmin"
    ubuntu2 = "ctfadmin"
  }
}

variable "passwords" {
  description = "Password per machine, used for EVERY team. Leave a machine out to give it a random password per team."
  type        = map(string)
  default     = {}
  sensitive   = true

  validation {
    condition = alltrue([
      for p in values(var.passwords) :
      length(p) >= 12 && length(p) <= 72 &&
      length(regexall("[A-Z]", p)) > 0 && length(regexall("[a-z]", p)) > 0 &&
      length(regexall("[0-9]", p)) > 0 && length(regexall("[^A-Za-z0-9]", p)) > 0
    ])
    error_message = "Each password needs 12-72 chars with upper, lower, digit and a special character (Azure rule)."
  }
}

variable "team_passwords" {
  description = "Optional per-team passwords, overrides var.passwords. e.g. { team01 = { winsrv = \"...\", win10 = \"...\" } }"
  type        = map(map(string))
  default     = {}
  sensitive   = true
}

variable "base_cidr" {
  description = "Supernet split into one /16 VNet per team: team N gets VNet 10.N.0.0/16 and subnet 10.N.1.0/24 (team01 = 10.1.1.x, team15 = 10.15.1.x)."
  type        = string
  default     = "10.0.0.0/8"
}

variable "team_cidr_offset" {
  description = "Shifts the team ranges so cities don't overlap (all cities peer with the same hub VNet). 0 = team01 is 10.1.x (Quetta), 20 = team01 is 10.21.x (Karachi)."
  type        = number
  default     = 0

  validation {
    condition     = var.team_cidr_offset >= 0 && var.team_cidr_offset <= 200
    error_message = "team_cidr_offset must be between 0 and 200."
  }
}

variable "default_vm_sizes" {
  type = map(string)
  default = {
    winsrv  = "Standard_B2s"
    win10   = "Standard_B2s"
    ubuntu1 = "Standard_B1ms"
    ubuntu2 = "Standard_B1ms"
  }
}

variable "default_vm_images" {
  type = map(object({
    publisher = string
    offer     = string
    sku       = string
    version   = string
  }))
  default = {
    winsrv = {
      publisher = "MicrosoftWindowsServer"
      offer     = "WindowsServer"
      sku       = "2022-datacenter-g2"
      version   = "latest"
    }
    winsrv2 = {
      publisher = "MicrosoftWindowsServer"
      offer     = "WindowsServer"
      sku       = "2022-datacenter-g2"
      version   = "latest"
    }
    win10 = {
      publisher = "MicrosoftWindowsDesktop"
      offer     = "Windows-10"
      sku       = "win10-22h2-pro-g2"
      version   = "latest"
    }
    ubuntu1 = {
      publisher = "Canonical"
      offer     = "ubuntu-24_04-lts"
      sku       = "server"
      version   = "latest"
    }
    ubuntu2 = {
      publisher = "Canonical"
      offer     = "ubuntu-24_04-lts"
      sku       = "server"
      version   = "latest"
    }
    ubuntu3 = {
      publisher = "Canonical"
      offer     = "ubuntu-24_04-lts"
      sku       = "server"
      version   = "latest"
    }
    ubuntu4 = {
      publisher = "Canonical"
      offer     = "ubuntu-24_04-lts"
      sku       = "server"
      version   = "latest"
    }
  }
}

variable "team_count" {
  description = "How many teams to create (team01, team02, ...). Each team gets 4 VMs."
  type        = number
  default     = 15

  validation {
    condition     = var.team_count >= 1 && var.team_count <= 99 && floor(var.team_count) == var.team_count
    error_message = "team_count must be a whole number between 1 and 99."
  }
}

variable "deploy_up_to" {
  description = "Deploy in parts: only team01..teamNN exist (NN = this number). null = all team_count teams. Used by deploy-in-batches.ps1. WARNING: LOWERING it destroys the teams above it."
  type        = number
  default     = null

  validation {
    condition     = var.deploy_up_to == null ? true : (var.deploy_up_to >= 1 && floor(var.deploy_up_to) == var.deploy_up_to)
    error_message = "deploy_up_to must be a whole number >= 1 (or null for all teams)."
  }
}

variable "team_names" {
  description = "Team names. Assigned to team01, team02, ... in order. Fewer names than team_count = the rest are called 'Team NN'."
  type        = list(string)
  default     = []
}

variable "sort_team_names" {
  description = "true = sort team_names in ascending (A-Z) order before assigning them to team01, team02, ..."
  type        = bool
  default     = true
}

variable "team_overrides" {
  description = "Optional per-team settings, keyed by team id (team01, team02, ...)."
  type = map(object({
    location    = optional(string)
    vnet_cidr   = optional(string)
    subnet_cidr = optional(string)
    vm_sizes    = optional(map(string), {}) # e.g. { winsrv = "Standard_B2ms" }
    vm_images = optional(map(object({
      publisher = string
      offer     = string
      sku       = string
      version   = string
    })), {})
  }))
  default = {}
}

variable "tags" {
  type = map(string)
  default = {
    project = "ctf"
  }
}
