# Script 4: run ONLY when the line manager asks.
# After apply, each listed team can RDP to its Windows Server ONLY from these IPs.
# Teams not listed stay open from anywhere (see output "teams_still_open").
# Edit a line and run `terraform apply` again if an IP changes.

team_source_ips = {
  team01 = ["203.0.113.11/32"]
  team02 = ["203.0.113.12/32"]
  # team03 = ["198.51.100.0/28", "203.0.113.13/32"]   # several IPs/ranges are fine
  # ...
  # team15 = ["203.0.113.25/32"]
}

# Organizers keep RDP + SSH to every VM of locked teams (strongly recommended)
admin_source_ips = [
  # "198.51.100.50/32",
]

# Also close public RDP/SSH on Windows 10 + Ubuntu VMs?
close_other_vms = false
