variable "network_cidr" {
  description = "CIDR of the Kubernetes tenant network in OpenStack."
  type        = string
  default     = "10.10.0.0/24"
}

variable "external_network_name" {
  description = "Name of the OpenStack external network used for router egress and floating IPs (DevStack creates 'public')."
  type        = string
  default     = "public"
}

variable "lab_cidrs" {
  description = "Additional CIDRs allowed to reach the nodes (DevStack public/fixed ranges, e.g. FIXED_RANGE and FLOATING_RANGE from local.conf)."
  type        = list(string)
  default     = ["10.254.0.0/20", "172.24.4.0/24"]
}

variable "worker_count" {
  description = "Number of worker nodes (master is always 1)."
  type        = number
  default     = 2
}

variable "image_name" {
  description = "Glance image name for the nodes (created by devstack/post-install.sh)."
  type        = string
  default     = "ubuntu-22.04"
}

variable "flavor_name" {
  description = "Nova flavor name for the nodes (k8s.medium = 2 vCPU / 4 GB / 30 GB)."
  type        = string
  default     = "k8s.medium"
}

variable "keypair_name" {
  description = "OpenStack keypair name imported by devstack/post-install.sh."
  type        = string
  default     = "k8s-key"
}
