#!/usr/bin/env bash
# 02-kubeadm-init.sh — run on the MASTER node only, as user 'ubuntu' with sudo.
# Initializes the control plane, installs the admin kubeconfig, and writes
# ~/join.sh containing the command workers need.
set -euo pipefail

POD_CIDR="10.244.0.0/16"
SERVICE_CIDR="10.96.0.0/12"

# Advertise address = this node's private IP on the OpenStack tenant network.
ADVERTISE_IP="$(ip -4 route get 8.8.8.8 | awk '{print $7; exit}')"
if [ -z "$ADVERTISE_IP" ]; then
  ADVERTISE_IP="$(hostname -I | awk '{print $1}')"
fi
echo ">> kubeadm init on $ADVERTISE_IP"

# kube-proxy is kept (simplest reliable option with Cilium in tunnel mode).
kubeadm init \
  --pod-network-cidr="$POD_CIDR" \
  --service-cidr="$SERVICE_CIDR" \
  --apiserver-advertise-address="$ADVERTISE_IP" \
  --node-name="$(hostname)"

# Admin kubeconfig for the ubuntu user.
mkdir -p "$HOME/.kube"
cp /etc/kubernetes/admin.conf "$HOME/.kube/config"
chown "$(id -u):$(id -g)" "$HOME/.kube/config"
chmod 600 "$HOME/.kube/config"

# kubeadm prints the join command with a token valid for 24h.
# Save it so 03-join-workers.sh can run it on each worker.
kubeadm token create --print-join-command > "$HOME/join.sh"
chmod 700 "$HOME/join.sh"

echo ">> Control plane initialized. Next steps:"
echo "   1. Copy ~/join.sh to each worker (scp)"
echo "   2. Run 03-join-workers.sh on each worker"
echo "   3. Back on master: kubectl get nodes   (workers will be NotReady until Cilium)"
