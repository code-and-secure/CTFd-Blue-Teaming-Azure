variable "infra_state_path" {
  type    = string
  default = "../1-infra/terraform.tfstate"
}

variable "setup_roles" {
  description = "Which machines get a setup script. Add \"ubuntu1\"..\"ubuntu4\" to also run scripts/ubuntu.sh."
  type        = list(string)
  default     = ["winsrv", "winsrv2", "win10"]
}

variable "scripts" {
  description = "Setup script per role (paths relative to this folder). Windows roles get common-windows.ps1 first."
  type        = map(string)
  default = {
    winsrv  = "scripts/windows-server.ps1"
    winsrv2 = "scripts/windows-server.ps1"
    win10   = "scripts/windows10.ps1"
    ubuntu1 = "scripts/ubuntu.sh"
    ubuntu2 = "scripts/ubuntu.sh"
    ubuntu3 = "scripts/ubuntu.sh"
    ubuntu4 = "scripts/ubuntu.sh"
  }
}
