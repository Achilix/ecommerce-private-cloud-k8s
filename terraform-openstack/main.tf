terraform {
  required_version = ">= 1.5.0"

  required_providers {
    openstack = {
      source  = "terraform-provider-openstack/openstack"
      version = "~> 1.53"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.5"
    }
  }
}

# Auth comes entirely from OS_* environment variables — i.e. run this after:
#   source ~/ecommerce-openrc.sh        (on the Azure VM, as user 'stack')
# Credentials are never stored in tfvars or committed files.
provider "openstack" {}

locals {
  prefix        = "k8s"
  worker_count  = var.worker_count
  node_count    = 1 + local.worker_count
  all_node_names = concat(["${local.prefix}-master"], [for i in range(local.worker_count) : "${local.prefix}-worker-${i}"])
}

# ---------------------------------------------------------------------------
# Network: private tenant network + router to the DevStack "public" network
# ---------------------------------------------------------------------------

resource "openstack_networking_network_v2" "k8s_net" {
  name           = "${local.prefix}-net"
  admin_state_up = true
}

resource "openstack_networking_subnet_v2" "k8s_subnet" {
  name            = "${local.prefix}-subnet"
  network_id      = openstack_networking_network_v2.k8s_net.id
  cidr            = var.network_cidr
  ip_version      = 4
  dns_nameservers = ["8.8.8.8"]
}

data "openstack_networking_network_v2" "external" {
  name = var.external_network_name # DevStack creates "public"
}

resource "openstack_networking_router_v2" "k8s_router" {
  name                = "${local.prefix}-router"
  external_network_id = data.openstack_networking_network_v2.external.id
  enable_snat         = true
}

resource "openstack_networking_router_interface_v2" "k8s_router_iface" {
  router_id = openstack_networking_router_v2.k8s_router.id
  subnet_id = openstack_networking_subnet_v2.k8s_subnet.id
}

# ---------------------------------------------------------------------------
# Security group: lab-internal rules only — nothing is exposed to the internet
# except via DevStack floating IPs (reachable from the host only).
# ---------------------------------------------------------------------------

resource "openstack_networking_secgroup_v2" "k8s_sg" {
  name        = "${local.prefix}-sg"
  description = "Kubernetes node security group (lab-internal)"
}

locals {
  # SSH is allowed only from the tenant subnet and the DevStack lab ranges
  # (fixed + floating ranges defined in devstack/local.conf).
  ssh_sources = concat([var.network_cidr], var.lab_cidrs)
}

resource "openstack_networking_secgroup_rule_v2" "ssh" {
  for_each = toset(local.ssh_sources)

  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 22
  port_range_max    = 22
  remote_ip_prefix  = each.value
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
  description       = "SSH from lab networks only"
}

resource "openstack_networking_secgroup_rule_v2" "self_all" {
  direction                 = "ingress"
  ethertype                 = "IPv4"
  remote_group_id           = openstack_networking_secgroup_v2.k8s_sg.id
  security_group_id         = openstack_networking_secgroup_v2.k8s_sg.id
  description               = "All traffic between cluster members (required by the CNI)"
}

resource "openstack_networking_secgroup_rule_v2" "api_server" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 6443
  port_range_max    = 6443
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "etcd" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 2379
  port_range_max    = 2380
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "kubelet" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 10250
  port_range_max    = 10250
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "apiserver_secure" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 10257
  port_range_max    = 10259
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
}

resource "openstack_networking_secgroup_rule_v2" "nodeport" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = 30000
  port_range_max    = 32767
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
  description       = "NodePort range (MetalLB / ingress)"
}

resource "openstack_networking_secgroup_rule_v2" "web" {
  for_each = toset(["80", "443"])

  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "tcp"
  port_range_min    = each.value
  port_range_max    = each.value
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
  description       = "HTTP/S via MetalLB"
}

resource "openstack_networking_secgroup_rule_v2" "icmp" {
  direction         = "ingress"
  ethertype         = "IPv4"
  protocol          = "icmp"
  remote_ip_prefix  = var.network_cidr
  security_group_id = openstack_networking_secgroup_v2.k8s_sg.id
}

# ---------------------------------------------------------------------------
# Keypair, image, flavor lookups
# ---------------------------------------------------------------------------

data "openstack_images_image_v2" "ubuntu" {
  name = var.image_name # created by devstack/post-install.sh
}

data "openstack_compute_flavor_v2" "k8s" {
  name = var.flavor_name # k8s.medium
}

data "openstack_compute_keypair_v2" "k8s" {
  name = var.keypair_name # k8s-key
}

# ---------------------------------------------------------------------------
# Ports (explicit so floating IPs can be associated)
# ---------------------------------------------------------------------------

resource "openstack_networking_port_v2" "master" {
  name                    = "${local.prefix}-master-port"
  network_id              = openstack_networking_network_v2.k8s_net.id
  security_group_ids      = [openstack_networking_secgroup_v2.k8s_sg.id]
}

resource "openstack_networking_port_v2" "worker" {
  count = local.worker_count

  name                    = "${local.prefix}-worker-${count.index}-port"
  network_id              = openstack_networking_network_v2.k8s_net.id
  security_group_ids      = [openstack_networking_secgroup_v2.k8s_sg.id]
}

# ---------------------------------------------------------------------------
# Instances
# ---------------------------------------------------------------------------

resource "openstack_compute_instance_v2" "master" {
  name            = "${local.prefix}-master"
  image_id        = data.openstack_images_image_v2.ubuntu.id
  flavor_id       = data.openstack_compute_flavor_v2.k8s.id
  key_pair        = data.openstack_compute_keypair_v2.k8s.name
  user_data       = templatefile("${path.module}/user_data.tftpl", { node_name = "${local.prefix}-master" })
  security_groups = [openstack_networking_secgroup_v2.k8s_sg.name]

  network {
    port = openstack_networking_port_v2.master.id
  }
}

resource "openstack_compute_instance_v2" "worker" {
  count = local.worker_count

  name            = "${local.prefix}-worker-${count.index}"
  image_id        = data.openstack_images_image_v2.ubuntu.id
  flavor_id       = data.openstack_compute_flavor_v2.k8s.id
  key_pair        = data.openstack_compute_keypair_v2.k8s.name
  user_data       = templatefile("${path.module}/user_data.tftpl", { node_name = "${local.prefix}-worker-${count.index}" })
  security_groups = [openstack_networking_secgroup_v2.k8s_sg.name]

  network {
    port = openstack_networking_port_v2.worker[count.index].id
  }
}

# ---------------------------------------------------------------------------
# Floating IPs (reachable from the DevStack host / via SSH tunnel)
# ---------------------------------------------------------------------------

resource "openstack_networking_floatingip_v2" "master" {
  pool = var.external_network_name
}

resource "openstack_networking_floatingip_associate_v2" "master" {
  floating_ip = openstack_networking_floatingip_v2.master.address
  port_id     = openstack_networking_port_v2.master.id
}

resource "openstack_networking_floatingip_v2" "worker" {
  count = local.worker_count
  pool  = var.external_network_name
}

resource "openstack_networking_floatingip_associate_v2" "worker" {
  count = local.worker_count

  floating_ip = openstack_networking_floatingip_v2.worker[count.index].address
  port_id     = openstack_networking_port_v2.worker[count.index].id
}

# ---------------------------------------------------------------------------
# Inventory file for the kubernetes-setup scripts
# ---------------------------------------------------------------------------

resource "local_file" "inventory" {
  filename = "${path.module}/inventory.ini"
  content  = <<-EOF
    [master]
    ${openstack_compute_instance_v2.master.name} ansible_host=${openstack_networking_port_v2.master.allocation[0].ip_address} ansible_user=ubuntu

    [workers]
    %{ for i, w in openstack_compute_instance_v2.worker : }
    ${w.name} ansible_host=${openstack_networking_port_v2.worker[i].allocation[0].ip_address} ansible_user=ubuntu
    %{ endfor }
    EOF
}

# ---------------------------------------------------------------------------
# Outputs
# ---------------------------------------------------------------------------

output "master_private_ip" {
  value = openstack_networking_port_v2.master.allocation[0].ip_address
}

output "master_floating_ip" {
  value = openstack_networking_floatingip_v2.master.address
}

output "worker_private_ips" {
  value = { for i, p in openstack_networking_port_v2.worker : "worker-${i}" => p.allocation[0].ip_address }
}

output "worker_floating_ips" {
  value = { for i, f in openstack_networking_floatingip_v2.worker : "worker-${i}" => f.address }
}

output "inventory_file" {
  value = local_file.inventory.filename
}
