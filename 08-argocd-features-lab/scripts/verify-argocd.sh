#!/usr/bin/env bash
# Checks the base Argo CD install (lab starting point): six programs ready, no
# Dex yet (it arrives with SSO), the API server private (ClusterIP), the pinned version.
set -euo pipefail

NS=argocd
EXPECTED_VERSION="${EXPECTED_VERSION:?set EXPECTED_VERSION, e.g. v3.6.4}"
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }

kubectl get ns "$NS" >/dev/null 2>&1 || { bad "namespace $NS exists"; exit 1; }

for d in argocd-server argocd-repo-server argocd-applicationset-controller argocd-notifications-controller argocd-redis; do
  ready="$(kubectl -n "$NS" get deploy "$d" -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
  [ "${ready:-0}" -ge 1 ] && ok "deployment $d ready" || bad "deployment $d ready"
done

ready="$(kubectl -n "$NS" get statefulset argocd-application-controller -o jsonpath='{.status.readyReplicas}' 2>/dev/null || true)"
[ "${ready:-0}" -ge 1 ] && ok "statefulset argocd-application-controller ready" || bad "statefulset argocd-application-controller ready"

kubectl -n "$NS" get deploy argocd-dex-server >/dev/null 2>&1 && bad "no Dex before the SSO step" || ok "no Dex before the SSO step"

type="$(kubectl -n "$NS" get svc argocd-server -o jsonpath='{.spec.type}' 2>/dev/null || true)"
[ "$type" = "ClusterIP" ] && ok "argocd-server is ClusterIP (reach it with make argocd-ui)" || bad "argocd-server is ClusterIP (got '$type')"

image="$(kubectl -n "$NS" get deploy argocd-server -o jsonpath='{.spec.template.spec.containers[0].image}' 2>/dev/null || true)"
[ "${image##*:}" = "$EXPECTED_VERSION" ] && ok "Argo CD $EXPECTED_VERSION" || bad "Argo CD $EXPECTED_VERSION (got '${image##*:}')"

exit "$fail"
