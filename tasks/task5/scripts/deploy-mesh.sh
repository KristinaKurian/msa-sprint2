#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
PROFILE="${MINIKUBE_PROFILE:-minikube}"
k=(kubectl --context "$PROFILE")
"${k[@]}" get nodes
"${k[@]}" -n istio-system rollout status deployment/istiod --timeout=300s
"${k[@]}" -n istio-system rollout status deployment/istio-ingressgateway --timeout=300s
"${k[@]}" label namespace default istio-injection=enabled --overwrite
for v in v1 v2; do
  minikube -p "$PROFILE" image load --overwrite=true "booking-service:task5-$v"
done
chart=helm/booking-service
helm lint "$chart" -f "$chart/values-v1.yaml" -f "$chart/values-v2.yaml"
# Upgrade Task4's stateless Helm release in place. Its old deployment is
# replaced by two new injected deployments; source/evidence of Task4 stay intact.
helm upgrade --install booking-service "$chart" --reset-values \
  --kube-context "$PROFILE" -n default \
  -f "$chart/values-v1.yaml" -f "$chart/values-v2.yaml" \
  --set-string rolloutToken="$(date -u +%Y%m%dT%H%M%SZ)-$$" \
  --wait --atomic --timeout 5m
"${k[@]}" apply -f istio/gateway.yaml -f istio/destination-rule.yaml \
  -f istio/virtual-service.yaml -f istio/envoy-filter.yaml
istioctl --context "$PROFILE" analyze -n default --failure-threshold Error
"${k[@]}" -n default rollout status deployment/booking-service-v1 --timeout=180s
"${k[@]}" -n default rollout status deployment/booking-service-v2 --timeout=180s
"${k[@]}" -n default get pods -l app=booking-service -L version,task
"${k[@]}" -n default get svc booking-service
