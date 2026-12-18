#!/usr/bin/env bash
# 06-cert-manager.sh — run on the MASTER node only, as user 'ubuntu' with sudo.
# Installs cert-manager (pinned Helm chart, CRDs enabled). The self-signed
# ClusterIssuer itself is in k8s-manifests/security/cluster-issuer.yaml.
set -euo pipefail

CERT_MANAGER_CHART_VERSION="1.16.2"

command -v helm >/dev/null 2>&1 || { echo "ERROR: helm not installed" >&2; exit 1; }

helm repo add jetstack https://charts.jetstack.io 2>/dev/null || true
helm repo update jetstack

helm upgrade --install cert-manager jetstack/cert-manager \
  --version "$CERT_MANAGER_CHART_VERSION" \
  --namespace cert-manager \
  --create-namespace \
  --set crds.enabled=true \
  --wait --timeout 5m

echo ">> cert-manager installed. Next:"
echo "   kubectl apply -f k8s-manifests/security/cluster-issuer.yaml"
echo "   kubectl apply -f k8s-manifests/        # ingress will get a TLS cert"
