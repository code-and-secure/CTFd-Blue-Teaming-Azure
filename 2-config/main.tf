# Script 2: run setup scripts on the VMs (internet still open on every VM).
# This step ONLY runs scripts. Blocking the internet is a separate step: 3-internet.

locals {
  teams = data.terraform_remote_state.infra.outputs.teams

  # Flatten to "team01.winsrv" => vm details, only for the roles in var.setup_roles
  vms = merge([
    for tk, t in local.teams : {
      for role, vm in t.vms : "${tk}.${role}" => merge(vm, {
        team     = tk
        role     = role
        location = t.location
      }) if contains(var.setup_roles, role)
    }
  ]...)

  windows_common = file("${path.module}/scripts/common-windows.ps1")
}

# Editing a script and re-applying re-runs it on the affected VMs.
resource "azurerm_virtual_machine_run_command" "setup" {
  for_each           = local.vms
  name               = "ctf-setup"
  location           = each.value.location
  virtual_machine_id = each.value.vm_id

  source {
    script = (
      each.value.os == "windows"
      ? join("\n", [local.windows_common, file("${path.module}/${var.scripts[each.value.role]}")])
      : file("${path.module}/${var.scripts[each.value.role]}")
    )
  }

  timeouts {
    create = "90m"
    update = "90m"
  }
}
