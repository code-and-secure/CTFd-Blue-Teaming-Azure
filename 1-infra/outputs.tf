output "teams" {
  description = "Team layout (no secrets). Read by 2-config, 3-internet, 4-access and 5-sheet."
  value       = { for k, m in module.team : k => m.team }
}

output "credentials" {
  description = "All VM credentials, per team."
  sensitive   = true
  value       = { for k, m in module.team : k => m.credentials }
}

locals {
  role_order = ["winsrv", "winsrv2", "win10", "ubuntu1", "ubuntu2", "ubuntu3", "ubuntu4"]
}

# terraform output -raw credentials_txt > credentials.txt
output "credentials_txt" {
  description = "Readable sheet: per team, Windows Server / Windows 10 / Ubuntu 1 / Ubuntu 2 with their passwords."
  sensitive   = true
  value = join("\n\n", [
    for tk, m in module.team : join("\n", concat(
      ["=== ${local.teams[tk].display_name} (${tk}) ==="],
      [
        for r in local.role_order : format("%-15s %-4s %-16s user: %-12s password: %s",
          m.credentials[r].label, m.credentials[r].access, coalesce(m.credentials[r].public_ip, "private ${m.credentials[r].private_ip}"),
        m.credentials[r].username, m.credentials[r].password)
      ],
    ))
  ])
}

# terraform output -raw credentials_csv > credentials.csv   (opens in Excel)
output "credentials_csv" {
  description = "One row per team: Windows Server, Windows 10, Ubuntu 1, Ubuntu 2 columns."
  sensitive   = true
  value = join("\n", concat(
    [join(",", concat(["team", "team_name"], flatten([
      for r in local.role_order : ["${r}_ip", "${r}_user", "${r}_password"]
    ])))],
    [
      for tk, m in module.team : join(",", concat(
        [tk, "\"${local.teams[tk].display_name}\""],
        flatten([
          for r in local.role_order : [
            m.credentials[r].public_ip == null ? "" : m.credentials[r].public_ip, m.credentials[r].username,
            "\"${replace(m.credentials[r].password, "\"", "\"\"")}\"",
          ]
        ]),
      ))
    ],
  ))
}

output "team_names" {
  description = "Which name went to which team id."
  value       = { for k, t in local.teams : k => t.display_name }
}
