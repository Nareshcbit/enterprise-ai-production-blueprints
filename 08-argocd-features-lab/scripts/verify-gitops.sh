#!/usr/bin/env bash
# Checks the enterprise layout: one root Application (applied at bootstrap) owns
# every other Application, and Argo CD manages its own install from Git.
set -euo pipefail

NS=argocd
GITOPS_REPO=https://github.com/Nareshcbit/argocd-lab-gitops
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
field() { kubectl -n "$NS" get application "$1" -o jsonpath="$2" 2>/dev/null || true; }

[ "$(field root '{.spec.source.repoURL}')" = "$GITOPS_REPO" ] && ok "root app reads $GITOPS_REPO" || bad "root app reads $GITOPS_REPO"
[ "$(field root '{.spec.source.path}')" = "apps" ] && ok "root app syncs apps/" || bad "root app syncs apps/"

for app in argocd wallet inventory addons; do
  tracking="$(field "$app" '{.metadata.annotations.argocd\.argoproj\.io/tracking-id}')"
  [ "${tracking%%:*}" = "root" ] && ok "$app is created by the root app (from Git)" || bad "$app is created by the root app (got '$tracking')"
done

[ "$(field argocd '{.spec.sources[0].chart}')" = "argo-cd" ] && ok "argocd app installs the argo-cd chart" || bad "argocd app installs the argo-cd chart"
[ "$(field argocd '{.status.sync.status}')" = "Synced" ] && ok "argocd app Synced (Argo CD matches Git)" || bad "argocd app Synced (got '$(field argocd '{.status.sync.status}')')"
[ "$(field argocd '{.status.health.status}')" = "Healthy" ] && ok "argocd app Healthy" || bad "argocd app Healthy"

server_tracking="$(kubectl -n "$NS" get deploy argocd-server -o jsonpath='{.metadata.annotations.argocd\.argoproj\.io/tracking-id}' 2>/dev/null || true)"
[ "${server_tracking%%:*}" = "argocd" ] && ok "argocd-server is managed by the argocd app" || bad "argocd-server is managed by the argocd app (got '$server_tracking')"

exit "$fail"
