#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
PROFILE="${MINIKUBE_PROFILE:-minikube}"
k=(kubectl --context "$PROFILE")
echo "[INFO] Istio version"
istioctl --context "$PROFILE" version
echo "[INFO] Control plane and ingress gateway"
"${k[@]}" get pods -n istio-system
"${k[@]}" -n istio-system rollout status deployment/istiod --timeout=180s
"${k[@]}" -n istio-system rollout status deployment/istio-ingressgateway --timeout=180s
label="$("${k[@]}" get namespace default -o jsonpath='{.metadata.labels.istio-injection}')"
echo "[INFO] default namespace istio-injection=$label"
[[ "$label" == enabled ]]
for v in v1 v2; do
  "${k[@]}" -n default rollout status "deployment/booking-service-$v" --timeout=180s
  pods="$("${k[@]}" -n default get pods -l "app=booking-service,task=task5,version=$v" -o name)"
  [[ -n "$pods" ]]
  while IFS= read -r pod; do
    containers="$("${k[@]}" -n default get "$pod" -o jsonpath='{.spec.containers[*].name} {.spec.initContainers[*].name}')"
    echo "[INFO] $pod containers: $containers"
    [[ " $containers " == *" istio-proxy "* && " $containers " == *" booking-service "* ]]
  done <<< "$pods"
done
"${k[@]}" -n default get pods -l app=booking-service,task=task5 -L version
"${k[@]}" -n default get svc booking-service
"${k[@]}" -n default get virtualservices.networking.istio.io,destinationrules.networking.istio.io,gateways.networking.istio.io,envoyfilters.networking.istio.io
"${k[@]}" -n istio-system get envoyfilter booking-feature-flag-ingress
istioctl --context "$PROFILE" proxy-status
echo "[PASS] Istio, auto-injection, two versions and mesh resources"
