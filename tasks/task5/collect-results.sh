#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p results
cp helm/booking-service/values-v{1,2}.yaml results/
cp istio/{virtual-service,destination-rule,envoy-filter}.yaml results/
echo "[INFO] Configuration evidence updated"
