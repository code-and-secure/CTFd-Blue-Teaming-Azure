output "setup_results" {
  description = "Exit code of the setup script on each VM (0 = success)."
  value = {
    for k, rc in azurerm_virtual_machine_run_command.setup :
    k => try(rc.instance_view[0].exit_code, null)
  }
}

output "setup_errors" {
  description = "Error output from any VM whose script failed."
  value = {
    for k, rc in azurerm_virtual_machine_run_command.setup :
    k => try(rc.instance_view[0].error_message, "")
    if try(rc.instance_view[0].exit_code, 0) != 0
  }
}
