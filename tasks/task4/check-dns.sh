#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
KUBE_NAMESPACE="${KUBE_NAMESPACE:-default}"
MINIKUBE_PROFILE="${MINIKUBE_PROFILE:-minikube}"
k=(kubectl --context "$MINIKUBE_PROFILE" -n "$KUBE_NAMESPACE")
pod="dns-test-$(date +%s)-$$"
cleanup() { "${k[@]}" delete pod "$pod" --ignore-not-found --wait=false >/dev/null 2>&1 || true; }
trap cleanup EXIT
echo "[INFO] Running in-cluster DNS test..."
"${k[@]}" run "$pod" --image=busybox:1.37 --restart=Never --command -- \
  wget -T 10 -qO- http://booking-service/ping
phase=""
for ((i=0; i<120; i++)); do
  phase="$("${k[@]}" get pod "$pod" -o jsonpath='{.status.phase}')"
  [[ "$phase" == Succeeded || "$phase" == Failed ]] && break
  sleep 1
done
if [[ "$phase" != Succeeded ]]; then
  "${k[@]}" describe pod "$pod" >&2 || true
  "${k[@]}" logs "$pod" >&2 || true
  echo "[FAIL] DNS test pod: $phase" >&2
  exit 1
fi
response="$("${k[@]}" logs "$pod")"
echo "[INFO] DNS Response: $response"
[[ "$response" == pong ]] || { echo "[FAIL] Unexpected response" >&2; exit 1; }
echo "[PASS] DNS test succeeded"
