#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
bash collect-results.sh
# Check normal traffic before fault injection; fallback is intentionally last.
for name in check-istio check-canary check-feature-flag check-fallback; do
  bash "$name.sh" 2>&1 | tee "results/$name.log"
done
echo "[PASS] All four checks succeeded; evidence in tasks/task5/results/"
