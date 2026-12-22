#!/usr/bin/env bash
# Source from the verification scripts. Each check owns its port-forward.
PROFILE="${MINIKUBE_PROFILE:-minikube}"
LOCAL_PORT="${LOCAL_PORT:-19090}"
HOST="booking-service.default.svc.cluster.local"
k=(kubectl --context "$PROFILE")
tmp="$(mktemp -d)"
pf_pid=""
cleanup() {
  rc=$?
  trap - EXIT
  if declare -F restore_v1 >/dev/null; then restore_v1 || rc=1; fi
  if [[ -n "$pf_pid" ]]; then
    kill "$pf_pid" 2>/dev/null || true
    wait "$pf_pid" 2>/dev/null || true
  fi
  rm -rf "$tmp"
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

start_gateway() {
  "${k[@]}" -n istio-system port-forward --address 127.0.0.1 svc/istio-ingressgateway "$LOCAL_PORT:80" >"$tmp/port-forward.log" 2>&1 &
  pf_pid=$!
  for ((i=0;i<30;i++)); do
    if ! kill -0 "$pf_pid" 2>/dev/null; then cat "$tmp/port-forward.log" >&2; return 1; fi
    if grep -Fq "Forwarding from 127.0.0.1:$LOCAL_PORT" "$tmp/port-forward.log"; then
      echo "[INFO] Gateway: http://127.0.0.1:$LOCAL_PORT Host=$HOST"
      return 0
    fi
    sleep 1
  done
  cat "$tmp/port-forward.log" >&2
  return 1
}

request() {
  local path="$1"
  shift
  http_status="$(curl -sS --max-time 12 -D "$tmp/headers" -o "$tmp/body" \
    -w '%{http_code}' -H "Host: $HOST" "$@" "http://127.0.0.1:$LOCAL_PORT$path")" || return 1
  version="$(awk 'tolower($1)=="x-booking-version:" {gsub(/\r/,"",$2);print $2}' "$tmp/headers" | tail -n1)"
  body="$(cat "$tmp/body")"
}
expect_pong() {
  [[ "$http_status" == 200 && "$body" == pong && ( "$version" == v1 || "$version" == v2 ) ]] || {
    echo "[FAIL] HTTP=$http_status version=$version body=$body" >&2
    return 1
  }
}
wait_gateway() {
  for ((i=0;i<60;i++)); do
    if request /ping 2>/dev/null && [[ "$http_status" == 200 && "$body" == pong && ( "$version" == v1 || "$version" == v2 ) ]]; then return 0; fi
    sleep 1
  done
  echo "[FAIL] Gateway or booking-service not ready" >&2
  return 1
}
