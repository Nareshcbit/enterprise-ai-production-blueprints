#!/usr/bin/env bash
# Checks features 17-19, how a sync behaves:
#   17 sync options: tenants apply only what drifted (ApplyOutOfSyncOnly);
#      team apps refuse to take over an object another app owns (FailOnSharedResource).
#   18 ignoreDifferences: inventory's HPA owns replicas, Argo CD stops fighting it.
#   19 sync waves and hooks: wallet runs migrate (PreSync) -> config (wave -1)
#      -> Deployment (wave 0) -> smoke test (PostSync).
# The functional tests only touch the cluster (no Git pushes): a full sync of
# the empty payments tenant, a full sync of wallet (same commit, so no change),
# and a throwaway Application that syncs nothing.
set -euo pipefail

NS=argocd
PROBE=shared-resource-probe
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }
app_json() { kubectl -n "$NS" get application "$1" -o json; }
has_option() { app_json "$1" | python3 -c 'import json,sys; o=json.load(sys.stdin)["spec"].get("syncPolicy",{}).get("syncOptions",[]); sys.exit(0 if sys.argv[1] in o else 1)' "$2"; }
wait_for() { # wait_for SECONDS COMMAND
  local deadline=$(( $(date +%s) + $1 ))
  until eval "$2"; do [ "$(date +%s)" -lt "$deadline" ] || return 1; sleep 3; done
}

echo "Feature 17: sync options"
for app in $(kubectl -n "$NS" get applications -l app.kubernetes.io/part-of=tenants -o jsonpath='{.items[*].metadata.name}'); do
  check "$app: ApplyOutOfSyncOnly=true" "has_option $app ApplyOutOfSyncOnly=true"
done
for app in wallet inventory; do
  check "$app: FailOnSharedResource=true" "has_option $app FailOnSharedResource=true"
done

# Self-heal already applies only drifted objects; the option matters for a full
# sync. A full sync of an in-sync tenant should apply nothing (without the
# option it re-applies all three objects as "unchanged").
"$(dirname "$0")/sync.sh" tenant-payments >/dev/null
applied_nothing() {
  app_json tenant-payments | python3 -c '
import json,sys
r=json.load(sys.stdin).get("status",{}).get("operationState",{}).get("syncResult",{}).get("resources") or []
sys.exit(0 if not r else 1)'
}
check "ApplyOutOfSyncOnly: a full sync of an in-sync tenant applied nothing" "applied_nothing"

kubectl -n "$NS" delete application "$PROBE" --ignore-not-found >/dev/null
kubectl apply -f - >/dev/null <<EOF
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata:
  name: $PROBE
  namespace: $NS
spec:
  project: platform
  source:
    repoURL: https://github.com/Nareshcbit/platform-config
    targetRevision: main
    path: tenants/inventory
  destination:
    server: https://kubernetes.default.svc
    namespace: inventory
  syncPolicy:
    syncOptions: [FailOnSharedResource=true]
EOF
kubectl -n "$NS" patch application "$PROBE" --type merge -p \
  '{"operation":{"initiatedBy":{"username":"verify"},"sync":{"syncOptions":["FailOnSharedResource=true"]}}}' >/dev/null
probe_refused() {
  local phase msg
  phase="$(kubectl -n "$NS" get application "$PROBE" -o jsonpath='{.status.operationState.phase}')"
  msg="$(kubectl -n "$NS" get application "$PROBE" -o jsonpath='{.status.operationState.message}')"
  { [ "$phase" = "Failed" ] || [ "$phase" = "Error" ]; } && printf '%s' "$msg" | grep -qi 'shared'
}
check "FailOnSharedResource: a second app may not take over tenant-inventory's objects" "wait_for 90 probe_refused"
kubectl -n "$NS" delete application "$PROBE" --ignore-not-found >/dev/null
check "  probe deleted, tenant-inventory still owns its quota" \
  "wait_for 60 '[ \"\$(kubectl -n $NS get application tenant-inventory -o jsonpath={.status.sync.status})\" = Synced ]'"

echo "Feature 18: ignoreDifferences"
check "metrics-server answers (HPA needs it)" \
  "[ \"\$(kubectl get apiservice v1beta1.metrics.k8s.io -o jsonpath='{.status.conditions[?(@.type==\"Available\")].status}' 2>/dev/null)\" = True ]"
check "inventory has an HPA" "kubectl -n inventory get hpa inventory >/dev/null 2>&1"
check "inventory ignores Deployment /spec/replicas" \
  "app_json inventory | python3 -c 'import json,sys; d=json.load(sys.stdin)[\"spec\"].get(\"ignoreDifferences\",[]); sys.exit(0 if any(x.get(\"kind\")==\"Deployment\" and \"/spec/replicas\" in x.get(\"jsonPointers\",[]) for x in d) else 1)'"
check "inventory: RespectIgnoreDifferences=true (sync leaves replicas alone too)" "has_option inventory RespectIgnoreDifferences=true"
hpa_min="$(kubectl -n inventory get hpa inventory -o jsonpath='{.spec.minReplicas}' 2>/dev/null || echo none)"
stable=true
for _ in $(seq 10); do
  replicas="$(kubectl -n inventory get deploy inventory -o jsonpath='{.spec.replicas}')"
  status="$(kubectl -n "$NS" get application inventory -o jsonpath='{.status.sync.status}/{.status.health.status}')"
  [ "$replicas" = "$hpa_min" ] && [ "$status" = "Synced/Healthy" ] || { stable=false; break; }
  sleep 3
done
check "inventory stays Synced/Healthy for 30s at the HPA's $hpa_min replicas (Git says 1)" "$stable"

echo "Feature 19: sync waves and hooks"
# Self-heal is a selective sync, and selective syncs skip hooks; a full sync
# runs the whole order: PreSync -> wave -1 -> wave 0 -> PostSync.
"$(dirname "$0")/sync.sh" wallet >/dev/null
check "wallet-config ConfigMap is in wave -1 (before the Deployment)" \
  "[ \"\$(kubectl -n wallet get configmap wallet-config -o jsonpath='{.metadata.annotations.argocd\.argoproj\.io/sync-wave}' 2>/dev/null)\" = -1 ]"
for job in wallet-migrate:PreSync wallet-smoke-test:PostSync; do
  name="${job%%:*}"; hook="${job##*:}"
  check "$name is a $hook hook and completed" \
    "[ \"\$(kubectl -n wallet get job $name -o jsonpath='{.metadata.annotations.argocd\.argoproj\.io/hook}/{.status.succeeded}' 2>/dev/null)\" = $hook/1 ]"
done
hook_order_ok() {
  local done_at started_at
  done_at="$(kubectl -n wallet get job wallet-migrate -o jsonpath='{.status.completionTime}')"
  started_at="$(kubectl -n wallet get job wallet-smoke-test -o jsonpath='{.status.startTime}')"
  [ -n "$done_at" ] && [ -n "$started_at" ] && [[ ! "$started_at" < "$done_at" ]]
}
check "smoke test started after the migration finished" "hook_order_ok"
check "last wallet sync ran both hooks and they Succeeded" \
  "app_json wallet | python3 -c '
import json,sys
r=json.load(sys.stdin).get(\"status\",{}).get(\"operationState\",{}).get(\"syncResult\",{}).get(\"resources\",[])
h={x[\"name\"]:x.get(\"hookPhase\") for x in r if x.get(\"hookType\")}
sys.exit(0 if h.get(\"wallet-migrate\")==\"Succeeded\" and h.get(\"wallet-smoke-test\")==\"Succeeded\" else 1)'"
want="$(kubectl -n wallet get configmap wallet-config -o jsonpath='{.data.version}' 2>/dev/null || echo none)"
check "wallet serves the version from its ConfigMap ($want)" \
  "kubectl -n wallet exec deploy/wallet -- wget -qO- http://localhost:8080/ 2>/dev/null | grep -qx \"wallet $want\""

exit "$fail"
