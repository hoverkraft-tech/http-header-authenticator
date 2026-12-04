#!/bin/sh
set -eu

work="$(mktemp -d)"
service_pid=
cleanup() {
  status=$?
  trap - EXIT
  if [ -n "$service_pid" ]; then
    kill "$service_pid" 2>/dev/null || true
    wait "$service_pid" 2>/dev/null || true
  fi
  if [ "$status" -ne 0 ]; then cat "$work/service.log" >&2; fi
  rm -rf "$work"
  exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Goss checks run concurrently, so startup and HTTP assertions share one lifecycle.
HEADER=X-Test-Token VALUE=ci-test-value /entrypoint.sh >"$work/service.log" 2>&1 &
service_pid=$!
/goss-bin -g /goss/http.yaml validate --retry-timeout 15s --sleep 1s --format documentation
# Exercise the same probe used by the image's Docker HEALTHCHECK.
wget -q --spider http://127.0.0.1:8080/health
