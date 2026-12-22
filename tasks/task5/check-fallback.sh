#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/common.sh
original="$("${k[@]}" -n default get deployment booking-service-v1 -o jsonpath='{.spec.replicas}')"
[[ "$original" == 1 ]] || { echo "[FAIL] expected one running v1 replica; deploy Task5 first" >&2; exit 1; }
scaled=false
restore_v1() {
  if [[ "$scaled" == true ]]; then
    echo "[INFO] Restoring v1 replicas=$original"
    "${k[@]}" -n default scale deployment/booking-service-v1 --replicas="$original" || return 1
    "${k[@]}" -n default rollout status deployment/booking-service-v1 --timeout=180s || return 1
    scaled=false
  fi
}
"${k[@]}" -n default rollout status deployment/booking-service-v1 --timeout=180s
"${k[@]}" -n default rollout status deployment/booking-service-v2 --timeout=180s
start_gateway
wait_gateway

echo "[INFO] Case 1: actual HTTP 503 from v1, Envoy retry to v2"
id="task5-$(date +%s)-$$"
request /failover -H "X-Task5-Test-ID: $id"
echo "Client HTTP=$http_status X-Booking-Version=$version body=$body"
expect_pong
[[ "$version" == v2 ]] || { echo "[FAIL] client response not from v2" >&2; exit 1; }
# Same correlation ID proves one client request hit v1 (503) and v2 (200).
"${k[@]}" -n default logs deployment/booking-service-v1 -c booking-service --since=2m | grep -F "TEST_FAILURE id=$id version=v1 status=503"
"${k[@]}" -n default logs deployment/booking-service-v2 -c booking-service --since=2m | grep -F "TEST_FALLBACK id=$id version=v2 status=200"
echo "[PASS] HTTP 503 -> retry/fallback to v2; same request ID in both application logs"

echo "[INFO] Case 2: stop v1 pod by scaling its deployment to zero"
scaled=true
"${k[@]}" -n default scale deployment/booking-service-v1 --replicas=0
for ((i=0;i<120;i++)); do
  pods="$("${k[@]}" -n default get pods -l app=booking-service,task=task5,version=v1 -o name)"
  [[ -z "$pods" ]] && break
  sleep 1
done
[[ -z "$pods" ]] || { echo "[FAIL] v1 pod not removed" >&2; exit 1; }
"${k[@]}" -n default get pods -l app=booking-service,task=task5 -L version
# Give the gateway time to receive updated endpoints.
for ((i=0;i<60;i++)); do
  if request /ping 2>/dev/null && [[ "$http_status" == 200 && "$version" == v2 && "$body" == pong ]]; then break; fi
  sleep 1
done
# No feature flag and no special route: the normal canary path must work.
for ((i=1;i<=30;i++)); do
  request /ping
  expect_pong
  [[ "$version" == v2 ]] || { echo "[FAIL] request $i not handled by v2" >&2; exit 1; }
done
echo "[PASS] 30/30 normal requests HTTP 200/pong from v2 while v1 is down"
restore_v1
"${k[@]}" -n default get pods -l app=booking-service,task=task5 -L version
echo "[PASS] Fallback verified and v1 restored"
