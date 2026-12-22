#!/usr/bin/env bash
set -euo pipefail
IMAGE="${IMAGE_NAME:-booking-service}:${IMAGE_TAG:-task4-local}"
container=""
cleanup() {
  if [[ -n "$container" ]]; then docker rm -f "$container" >/dev/null 2>&1 || true; fi
}
trap cleanup EXIT
for flag in false true; do
  container="task4-smoke-$$-$flag"
  docker run -d --name "$container" -e "ENABLE_FEATURE_X=$flag" -p 127.0.0.1::8080 "$IMAGE"
  binding="$(docker port "$container" 8080/tcp)"
  url="http://$binding"
  pong=""
  for ((i=0; i<30; i++)); do
    pong="$(curl -fsS --max-time 2 "$url/ping" 2>/dev/null || true)"
    [[ "$pong" == pong ]] && break
    sleep 1
  done
  [[ "$pong" == pong ]]
  [[ "$(curl -fsS "$url/health")" == ok ]]
  [[ "$(curl -fsS "$url/ready")" == ready ]]
  feature_status="$(curl -sS -o /dev/null -w '%{http_code}' "$url/feature")"
  if [[ "$flag" == true ]]; then
    [[ "$feature_status" == 200 ]]
  else
    [[ "$feature_status" == 404 ]]
  fi
  echo "[PASS] ENABLE_FEATURE_X=$flag /ping=$pong /health=ok /ready=ready /feature HTTP=$feature_status"
  echo "Quote:"
  curl -fsS "$url/bookings/quote?check_in=2027-01-10&check_out=2027-01-12&rooms=2"
  docker rm -f "$container"
  container=""
done
