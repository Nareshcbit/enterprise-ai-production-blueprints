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
# Inventory's HPA owns its replica count (feature 18), so expect the HPA's minimum.
inv_min="$(kubectl -n inventory get hpa inventory -o jsonpath='{.spec.minReplicas}' 2>/dev/null || echo 1)"
[ "$(ready inventory inventory)" = "$inv_min" ] && ok "inventory: $inv_min pod(s) ready (HPA minimum)" || bad "inventory: $inv_min pod(s) ready (HPA minimum)"
kubectl -n platform get configmap platform-settings >/dev/null 2>&1 && ok "addons: platform-settings ConfigMap" || bad "addons: platform-settings ConfigMap"

exit "$fail"
