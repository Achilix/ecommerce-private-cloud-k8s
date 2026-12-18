#!/usr/bin/env bash
# 05-ingress-metallb.sh — run on the MASTER node only, as user 'ubuntu' with sudo.
# Installs: local-path-provisioner (PVCs), MetalLB (L2), ingress-nginx,
# and metrics-server (required by the HPAs).
set -euo pipefail

METALLB_VERSION="v0.14.8"
INGRESS_NGINX_CHART_VERSION="4.11.3"
METRICS_SERVER_VERSION="v0.7.2"
METALLB_IP_POOL="10.10.0.200-10.10.0.220"

# 0. local-path-provisioner — gives pods a default StorageClass on a single-node
#    friendly lab (no Cinder CSI configured).
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.30/deploy/local-path-storage.yaml
kubectl -n local-path-storage rollout status ds/local-path-provisioner --timeout=3m || true

# 1. MetalLB — L2 mode announces IPs from our pool on the tenant network.
kubectl apply -f "https://raw.githubusercontent.com/metallb/metallb/${METALLB_VERSION}/config/manifests/metallb-native.yaml"
kubectl -n metallb-system rollout status deploy/controller --timeout=3m || true

# NOTE: before applying, make sure the pool does not overlap the subnet's DHCP
# range (Neutron default pool often starts at .2 and can reach .200+ on /24).
# If it does, either shrink the DHCP pool in Horizon or pick another range here.
cat <<EOF | kubectl apply -f -
apiVersion: metallb.io/v1beta1
kind: IPAddressPool
metadata:
  name: k8s-pool
  namespace: metallb-system
spec:
  addresses:
    - ${METALLB_IP_POOL}
---
apiVersion: metallb.io/v1beta1
kind: L2Advertisement
metadata:
  name: k8s-l2
  namespace: metallb-system
spec:
  ipAddressPools:
    - k8s-pool
EOF

# If MetalLB IPs are unreachable, Neutron port security is the likely cause:
# add an allowed address pair on each node port, or disable port security.

# 2. ingress-nginx controller — LoadBalancer type so MetalLB assigns an IP.
helm repo add ingress-nginx https://kubernetes.github.io/ingress-nginx 2>/dev/null || true
helm repo update ingress-nginx

helm upgrade --install ingress-nginx ingress-nginx/ingress-nginx \
  --version "$INGRESS_NGINX_CHART_VERSION" \
  --namespace ingress-nginx \
  --create-namespace \
  --set controller.service.type=LoadBalancer \
  --set controller.service.annotations."metallb\.universe\.tf/allow-shared-ip"="true" \
  --wait --timeout 5m

# 3. metrics-server — required for HPA. --kubelet-insecure-tls because the lab
#    uses self-signed kubelet certs.
kubectl apply -f "https://github.com/kubernetes-sigs/metrics-server/releases/download/${METRICS_SERVER_VERSION}/components.yaml"
kubectl -n kube-system patch deployment metrics-server --type=json \
  -p='[{"op":"add","path":"/spec/template/spec/containers/0/args/-","value":"--kubelet-insecure-tls"}]' || true
kubectl -n kube-system rollout status deploy/metrics-server --timeout=3m || true

echo ">> Done. Check:"
echo "   kubectl -n ingress-nginx get svc   # EXTERNAL-IP should come from ${METALLB_IP_POOL}"
echo "   kubectl top nodes                  # after metrics-server is Ready"
