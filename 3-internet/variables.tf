variable "infra_state_path" {
  type    = string
  default = "../1-infra/terraform.tfstate"
}

variable "lock_teams" {
  description = "Team ids whose internet is blocked, e.g. [\"team51\",\"team52\"]. null = every team. Set by internet.ps1, which always keeps the teams that are already locked."
  type        = list(string)
  default     = null
}

variable "kms_ips" {
  description = "Azure Windows activation (KMS) endpoints, still allowed after lockdown so Windows stays activated."
  type        = list(string)
  default     = ["20.118.99.224/32", "40.83.235.53/32", "23.102.135.246/32"]
}
