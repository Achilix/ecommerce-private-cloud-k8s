variable "location" {
  description = "Azure region. Pick one where the VM size is available and that is closest to you."
  type        = string
  default     = "westeurope"
}

variable "vm_size" {
  description = "Azure VM size. Must support nested virtualization (Dv3/Dv4/Dv5/Ev3/Ev4/Ev5 families)."
  type        = string
  default     = "Standard_D8s_v5" # 8 vCPU / 32 GB — required for 3 nested k8s VMs
}

variable "admin_username" {
  description = "Admin user created on the VM (used for SSH)."
  type        = string
  default     = "azureuser"
}

variable "allowed_ssh_cidr" {
  description = "CIDR allowed to reach SSH (port 22). NEVER use 0.0.0.0/0. Find yours with: curl ifconfig.me"
  type        = string
}

variable "expose_web" {
  description = "Open NSG rules for HTTP/HTTPS on the VM. Keep false; use SSH tunnels instead."
  type        = bool
  default     = false
}

variable "ssh_public_key_path" {
  description = "Path to your SSH public key (e.g. ~/.ssh/id_rsa.pub)."
  type        = string
  default     = "~/.ssh/id_rsa.pub"
}

variable "os_disk_type" {
  description = "OS disk SKU. Premium_LRS is faster; StandardSSD_LRS is ~half the price and still fine for DevStack — prefer it on a student budget."
  type        = string
  default     = "StandardSSD_LRS"
}

variable "auto_shutdown_time" {
  description = "Daily auto-shutdown time in HHMM (UTC). Protects the student credit."
  type        = string
  default     = "2300"
}
