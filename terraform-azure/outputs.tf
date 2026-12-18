output "public_ip" {
  description = "Public IP of the openstack-host VM."
  value       = azurerm_public_ip.main.ip_address
}

output "ssh_command" {
  description = "SSH command to reach the VM."
  value       = "ssh ${var.admin_username}@${azurerm_public_ip.main.ip_address}"
}

output "vm_size" {
  description = "Size of the deployed VM."
  value       = azurerm_linux_virtual_machine.main.vm_size
}

output "resource_group" {
  description = "Resource group name (needed for az vm deallocate / snapshot)."
  value       = azurerm_resource_group.main.name
}
