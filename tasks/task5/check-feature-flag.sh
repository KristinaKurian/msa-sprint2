#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
source scripts/common.sh
start_gateway
wait_gateway
echo "[INFO] X-Feature-Enabled: true -> v2"
for ((i=1;i<=20;i++)); do
  request /ping -H "X-Feature-Enabled: true"
  expect_pong
  [[ "$version" == v2 ]] || { echo "[FAIL] request $i routed to $version" >&2; exit 1; }
done
request /feature -H "X-Feature-Enabled: true"
echo "HTTP=$http_status X-Booking-Version=$version body=$body"
[[ "$http_status" == 200 && "$version" == v2 && "$body" == 'Feature X is enabled!' ]]
request '/bookings/quote?check_in=2027-01-10&check_out=2027-01-12&rooms=2' -H "X-Feature-Enabled: true"
echo "HTTP=$http_status X-Booking-Version=$version body=$body"
[[ "$http_status" == 200 && "$version" == v2 && "$body" == *'"featureX":true'* && "$body" == *'"total":18000'* ]]
# A forged internal header must not bypass Lua. Normal 90/10 routing returns
# at least one v1 in a 20-request sample, with overwhelming probability.
seen_v1=false
for ((i=1;i<=20;i++)); do
  request /ping -H "X-Hotelio-Feature-Route: true"
  expect_pong
  if [[ "$version" == v1 ]]; then seen_v1=true; fi
done
[[ "$seen_v1" == true ]] || { echo "[FAIL] internal header bypassed feature filter or all requests hit v2" >&2; exit 1; }
echo "[PASS] 20/20 feature requests routed to v2; feature response and quote verified; spoofed marker ignored"
