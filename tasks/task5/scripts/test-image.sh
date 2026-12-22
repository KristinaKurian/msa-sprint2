#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
docker build --target build -t booking-service-unit:task5 booking-service
docker run --rm booking-service-unit:task5 go test -v ./...
container=""
cleanup() { [[ -z "$container" ]] || docker rm -f "$container" >/dev/null 2>&1 || true; }
trap cleanup EXIT
for v in v1 v2; do
  flag=false
  expected=404
  if [[ "$v" == v2 ]]; then flag=true; expected=200; fi
  container="task5-smoke-$$-$v"
  docker run -d --name "$container" -e "ENABLE_FEATURE_X=$flag" -p 127.0.0.1::8080 "booking-service:task5-$v"
  binding="$(docker port "$container" 8080/tcp)"
  url="http://$binding"
  pong=""
  for ((i=0;i<30;i++)); do
    pong="$(curl -fsS --max-time 2 "$url/ping" 2>/dev/null || true)"
    [[ "$pong" == pong ]] && break
    sleep 1
  done
  [[ "$pong" == pong ]]
  version="$(curl -fsSI "$url/ping" | awk 'tolower($1)=="x-booking-version:" {gsub(/\r/,"",$2);print $2}')"
  [[ "$version" == "$v" ]]
  [[ "$(curl -fsS "$url/health")" == ok ]]
  [[ "$(curl -fsS "$url/ready")" == ready ]]
  [[ "$(curl -sS -o /dev/null -w '%{http_code}' "$url/feature")" == "$expected" ]]
  echo "[PASS] $v /ping=pong /health=ok /ready=ready /feature HTTP=$expected"
  docker rm -f "$container"
  container=""
done
