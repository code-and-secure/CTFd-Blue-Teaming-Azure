output "team_rdp_access" {
  description = "Teams whose Windows Server RDP is now locked to their source IP(s)."
  value = {
    for k, ips in local.active_teams : k => {
      team_name    = local.teams[k].display_name
      rdp_to       = "${local.teams[k].vms.winsrv.public_ip}:3389"
      allowed_from = ips
    }
  }
}

output "teams_still_open" {
  description = "Teams with no source IP set: their Windows Server RDP is still open from anywhere."
  value       = sort(setsubtract(keys(local.teams), keys(local.active_teams)))
}
