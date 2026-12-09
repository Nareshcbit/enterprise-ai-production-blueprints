#!/usr/bin/env bash
# Manual sync of one or more Applications, without the argocd CLI: writes the
# sync `operation` onto each Application and waits for the controller to finish.
# A raw operation ignores the app's saved syncOptions, so they are copied in.
set -euo pipefail

NS=argocd
TIMEOUT_SECONDS=600

sync_one() {
  local app="$1" opts deadline phase
  opts="$(kubectl -n "$NS" get application "$app" -o jsonpath='{.spec.syncPolicy.syncOptions}')"
  kubectl -n "$NS" patch application "$app" --type merge -p \
    "{\"operation\":{\"initiatedBy\":{\"username\":\"make\"},\"sync\":{\"syncOptions\":${opts:-[]},\"syncStrategy\":{\"hook\":{}}}}}" >/dev/null
  echo "sync started: $app"
  deadline=$(( $(date +%s) + TIMEOUT_SECONDS ))
  while kubectl -n "$NS" get application "$app" -o jsonpath='{.operation}' | grep -q .; do
    [ "$(date +%s)" -lt "$deadline" ] || { echo "timeout: $app"; return 1; }
    sleep 3
  done
  phase="$(kubectl -n "$NS" get application "$app" -o jsonpath='{.status.operationState.phase}')"
  echo "sync $phase: $app"
  [ "$phase" = "Succeeded" ] || { kubectl -n "$NS" get application "$app" -o jsonpath='{.status.operationState.message}'; echo; return 1; }
}

[ "$#" -gt 0 ] || { echo "usage: $0 APP [APP...]"; exit 2; }
for app in "$@"; do sync_one "$app"; done
