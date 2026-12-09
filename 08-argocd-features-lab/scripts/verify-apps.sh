#!/usr/bin/env bash
# Checks the three sample Applications: each one exists, is Synced and Healthy,
# and its objects are running in the cluster.
set -euo pipefail

fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }

for app in wallet inventory addons; do
  if ! kubectl -n argocd get application "$app" >/dev/null 2>&1; then bad "application $app exists"; continue; fi
  sync="$(kubectl -n argocd get application "$app" -o jsonpath='{.status.sync.status}')"
  health="$(kubectl -n argocd get application "$app" -o jsonpath='{.status.health.status}')"
  [ "$sync" = "Synced" ] && ok "$app Synced" || bad "$app Synced (got '$sync')"
  [ "$health" = "Healthy" ] && ok "$app Healthy" || bad "$app Healthy (got '$health')"
done

ready() { kubectl -n "$1" get deploy "$2" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true; }
[ "$(ready wallet wallet)" = "1" ] && ok "wallet: 1 pod ready (values-dev.yaml)" || bad "wallet: 1 pod ready (values-dev.yaml)"
[ "$(ready inventory inventory)" = "1" ] && ok "inventory: 1 pod ready (dev overlay)" || bad "inventory: 1 pod ready (dev overlay)"
kubectl -n platform get configmap platform-settings >/dev/null 2>&1 && ok "addons: platform-settings ConfigMap" || bad "addons: platform-settings ConfigMap"

exit "$fail"
