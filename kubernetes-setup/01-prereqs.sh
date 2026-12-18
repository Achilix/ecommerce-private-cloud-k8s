#!/usr/bin/env bash
# 01-prereqs.sh — run on EVERY node (master + workers) as a sudo-capable user.
# Installs containerd + kubeadm/kubelet/kubectl (pinned) and applies the
# kernel/sysctl settings Kubernetes requires. Idempotent: safe to re-run.
set -euo pipefail

# --- Pinned versions (change deliberately, never use 'latest') ---
KUBERNETES_VERSION="1.31.2"
CONTAINERD_VERSION="1.7.20"
CILIUM_CHART_VERSION="1.16.6"   # used by 04-cilium.sh
INGRESS_NGINX_CHART_VERSION="4.11.3" # used by 05-ingress-metallb.sh
CERT_MANAGER_CHART_VERSION="1.16.2"  # used by 06-cert-manager.sh
METALLB_VERSION="v0.14.8"

# 1. Disable swap (kubelet refuses to start with swap on).
swapoff -a
sed -i '/\sswap\s/s/^/#/' /etc/fstab

# 2. Kernel modules required by the CNI.
cat > /etc/modules-load.d/k8s.conf <<'EOF'
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter

# 3. Sysctls: bridge-nf-call-iptables is needed by kube-proxy/Cilium.
cat > /etc/sysctl.d/99-kubernetes.conf <<'EOF'
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system

# 4. Containerd from Docker's apt repo, pinned version.
if ! command -v containerd >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
    | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu jammy stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update
  apt-get install -y "containerd.io=${CONTAINERD_VERSION}-1"
fi

# Enable systemd cgroup driver (required so kubelet and containerd agree).
mkdir -p /etc/containerd
if [ ! -f /etc/containerd/config.toml ]; then
  containerd config default | sed 's/SystemdCgroup = false/SystemdCgroup = true/' \
    > /etc/containerd/config.toml
fi
systemctl enable --now containerd
systemctl restart containerd

# 5. Kubernetes binaries from pkgs.k8s.io, pinned, then held.
if [ ! -f /etc/apt/sources.list.d/kubernetes.list ]; then
  mkdir -p /etc/apt/keyrings
  curl -fsSL https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_VERSION%.*}/deb/Release.key \
    | gpg --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
  echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_VERSION%.*}/deb/ /" \
    > /etc/apt/sources.list.d/kubernetes.list
  apt-get update
fi

apt-get install -y "kubelet=${KUBERNETES_VERSION}-*" "kubeadm=${KUBERNETES_VERSION}-*" "kubectl=${KUBERNETES_VERSION}-*"
apt-mark hold kubelet kubeadm kubectl

# kubelet must run even before kubeadm init/join configures it.
systemctl enable --now kubelet || true

echo ">> 01-prereqs.sh done on $(hostname). Versions:"
kubectl version --client=true 2>/dev/null | head -1 || true
containerd --version
