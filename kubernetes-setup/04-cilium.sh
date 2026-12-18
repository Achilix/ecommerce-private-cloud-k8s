#!/usr/bin/env bash
# 04-cilium.sh — run on the MASTER node only, as user 'ubuntu' with sudo.
# Installs the Cilium CNI via Helm (pinned chart) with Hubble enabled.
set -euo pipefail

CILIUM_CHART_VERSION="1.16.6"   # keep in sync with 01-prereqs.sh
POD_CIDR="10.244.0.0/16"

command -v helm >/dev/null 2>&1 || {
  echo "ERROR: helm is not installed. Install it first (Phase 0)." >&2
  exit 1
}

helm repo add cilium https://helm.cilium.io/ 2>/dev/null || true
helm repo update cilium

helm upgrade --install cilium cilium/cilium \
  --version "$CILIUM_CHART_VERSION" \
  --namespace kube-system \
  --set ipam.mode=kubernetes \
  --set kubeProxyReplacement=false \
  --set hubble.relay.enabled=true \
  --set hubble.ui.enabled=true \
  --set hubble.metrics.enableOpenMetrics=true \
  --wait --timeout 10m

echo ">> Cilium installed. Waiting for agent rollout..."
kubectl -n kube-system rollout status ds/cilium --timeout=5m

echo ">> Checking status:"
cilium status --wait 2>/dev/null || kubectl -n kube-system get pods -l k8s-app=cilium -o wide

echo ">> Nodes should now be Ready: kubectl get nodes"
