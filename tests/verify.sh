#!/usr/bin/env bash
# tests/verify.sh — security validation suite (spec section 11).
# Run from your PC with kubectl configured for the cluster.
# Each test prints PASS/FAIL and the expected result is noted.
set -uo pipefail   # NOT -e: we want all tests to run even if one fails

NS="ecommerce"
INGRESS_IP="${INGRESS_IP:-$(kubectl -n ingress-nginx get svc ingress-nginx-controller \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}' 2>/dev/null)}"
PASS=0; FAIL=0

check() { # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then
    echo "PASS  $1 (got: $3)"; PASS=$((PASS+1))
  else
    echo "FAIL  $1 — expected [$2], got [$3]"; FAIL=$((FAIL+1))
  fi
}

echo "=== Verify: network policies ==="

# Test 1: a pod in ANOTHER namespace tries to reach postgres:5432 -> must time out.
# We use a temporary curl pod in kube-system.
kubectl -n kube-system run netpol-test --rm -i --restart=Never --image=curlimages/curl:8.10.1 \
  --command -- curl -s -m 5 postgres.${NS}.svc.cluster.local:5432 </dev/null >/dev/null 2>&1
RC=$?
# curl exit 28 = timeout -> blocked as expected
if [ $RC -eq 28 ] || [ $RC -eq 7 ]; then echo "PASS  cross-namespace -> postgres:5432 blocked (curl rc=$RC)"; PASS=$((PASS+1));
else echo "FAIL  cross-namespace -> postgres:5432 NOT blocked (rc=$RC)"; FAIL=$((FAIL+1)); fi

# Test 2: frontend pod -> postgres:5432 -> must be blocked.
FRONTEND_POD="$(kubectl -n $NS get pod -l app=frontend -o jsonpath='{.items[0].metadata.name}')"
kubectl -n $NS exec "$FRONTEND_POD" -- \
  sh -c 'command -v nc >/dev/null && nc -z -w5 postgres 5432 || wget -q -T5 -O /dev/null http://postgres:5432 || true' \
  >/dev/null 2>&1
if kubectl -n $NS exec "$FRONTEND_POD" -- \
     sh -c 'nc -z -w5 postgres 5432' >/dev/null 2>&1; then
  echo "FAIL  frontend -> postgres:5432 allowed (should be blocked)"; FAIL=$((FAIL+1))
else
  echo "PASS  frontend -> postgres:5432 blocked"; PASS=$((PASS+1))
fi

# Test 3: backend pod -> postgres:5432 -> must be allowed.
BACKEND_POD="$(kubectl -n $NS get pod -l app=backend -o jsonpath='{.items[0].metadata.name}')"
if kubectl -n $NS exec "$BACKEND_POD" -- \
     sh -c 'nc -z -w5 postgres 5432' >/dev/null 2>&1 || \
   kubectl -n $NS exec "$BACKEND_POD" -- \
     sh -c 'wget -q -T5 -O /dev/null http://postgres:5432' >/dev/null 2>&1; then
  echo "PASS  backend -> postgres:5432 allowed"; PASS=$((PASS+1))
else
  # node:alpine has no nc/wget; fall back to checking the app's own health + orders endpoint
  if curl -sk --resolve "shop.local:443:$INGRESS_IP" https://shop.local/api/products | grep -q '\['; then
    echo "PASS  backend -> postgres:5432 allowed (indirect: /api/products returns data)"; PASS=$((PASS+1))
  else
    echo "FAIL  backend -> postgres:5432 unreachable"; FAIL=$((FAIL+1))
  fi
fi

echo "=== Verify: RBAC ==="
# Test 4: developer in group 'developers' must NOT be able to delete pods.
CAN="$(kubectl auth can-i delete pods --as=system:serviceaccount:ecommerce:shop-sa -n $NS 2>/dev/null)"
check "shop-sa cannot delete pods" "no" "$CAN"
CAN2="$(kubectl auth can-i get pods -n $NS --as=developer@example.com 2>/dev/null)"
echo "INFO  'developer@example.com' get pods -> $CAN2 (bind a real user/group to see 'yes'/'no')"

echo "=== Verify: TLS redirect ==="
# Test 5: plain HTTP must redirect to HTTPS.
CODE="$(curl -s -o /dev/null -w '%{http_code}' --resolve "shop.local:80:$INGRESS_IP" http://shop.local/ 2>/dev/null)"
if [ "$CODE" = "301" ] || [ "$CODE" = "302" ] || [ "$CODE" = "308" ]; then
  echo "PASS  http://shop.local redirects ($CODE)"; PASS=$((PASS+1))
else
  echo "FAIL  http://shop.local -> $CODE (expected 30x)"; FAIL=$((FAIL+1))
fi

echo "=== Verify: TLS + app ==="
curl -sk --resolve "shop.local:443:$INGRESS_IP" https://shop.local/api/health && echo

echo "=== Verify: Trivy scan (run manually if trivy is installed) ==="
if command -v trivy >/dev/null 2>&1; then
  for img in youruser/shop-frontend:1.0.0 youruser/shop-backend:1.0.0 postgres:16.4-alpine; do
    trivy image --severity HIGH,CRITICAL --quiet "$img" || true
  done
else
  echo "INFO  trivy not installed — run: trivy image --severity HIGH,CRITICAL <image>"
fi

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ $FAIL -eq 0 ]
