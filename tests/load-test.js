// k6 load test for the autoscaling demo.
// Run from your PC or the Azure VM:
//   k6 run -e BASE_URL=https://<ingress-ip> --resolve shop.local:443:<ingress-ip> tests/load-test.js
// (or set BASE_URL to https://shop.local if DNS resolves)
import http from 'k6/http';
import { check, sleep } from 'k6';

export const options = {
  // Ramp to 100 VUs, hold, ramp down — watch `kubectl get hpa -w` meanwhile.
  stages: [
    { duration: '30s', target: 25 },
    { duration: '30s', target: 100 },
    { duration: '1m',  target: 100 },
    { duration: '30s', target: 0 },
  ],
  thresholds: {
    http_req_failed: ['rate<0.05'],
  },
};

const BASE_URL = __ENV.BASE_URL || 'https://shop.local';

export default function () {
  // /api/stress burns ~2s of CPU per request -> drives HPA scale-up.
  const res = http.get(`${BASE_URL}/api/stress`, {
    headers: { Host: 'shop.local' },
    insecureSkipTLSVerify: true,
    timeout: '30s',
  });
  check(res, { 'status is 200': (r) => r.status === 200 });
  sleep(1);
}
