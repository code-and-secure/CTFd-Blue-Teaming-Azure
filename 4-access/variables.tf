variable "infra_state_path" {
  type    = string
  default = "../1-infra/terraform.tfstate"
}

variable "team_source_ips" {
  description = "Team key => public IP(s)/CIDR(s) allowed to RDP into that team's Windows Server. All other sources are denied."
  type        = map(list(string))
  default     = {}

  validation {
    condition     = alltrue(flatten([for ips in values(var.team_source_ips) : [for ip in ips : can(cidrhost(ip, 0))]]))
    error_message = "Every source IP must be in CIDR form, e.g. 203.0.113.10/32."
  }
}

variable "admin_source_ips" {
  description = "Organizer IPs that keep RDP + SSH access to all VMs of locked teams. Empty = none."
  type        = list(string)
  default     = []
}

variable "close_other_vms" {
  description = "true = also close public RDP/SSH on Windows 10 and both Ubuntu VMs (teams then reach them only from inside, via the Windows Server)."
  type        = bool
  default     = false
}
