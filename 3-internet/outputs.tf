output "internet_allowed_only_for" {
  description = "Per team: the Windows Server private IP that still has internet."
  value       = { for tk, t in local.teams : tk => t.vms.winsrv.private_ip }
}
