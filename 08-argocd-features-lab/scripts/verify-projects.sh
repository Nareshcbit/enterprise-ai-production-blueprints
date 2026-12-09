#!/usr/bin/env bash
# Checks feature 13 (AppProject): one project per team plus `platform`, every
# app in its team's project, the default project emptied, and the fences hold:
# an app in project wallet may not deploy to inventory's namespace or read
# inventory's repo (refusal tests create a throwaway Application, then delete it).
set -euo pipefail

NS=argocd
OWNER=https://github.com/Nareshcbit
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
proj() { kubectl -n "$NS" get appproject "$1" -o jsonpath="$2" 2>/dev/null || true; }
app_project() { kubectl -n "$NS" get application "$1" -o jsonpath='{.spec.project}' 2>/dev/null || true; }

for p in platform wallet inventory; do
  t="$(proj "$p" '{.metadata.annotations.argocd\.argoproj\.io/tracking-id}')"
  [ "${t%%:*}" = "projects" ] && ok "project $p comes from Git (projects app)" || bad "project $p comes from Git (got '$t')"
done

for team in wallet inventory; do
  [ "$(proj "$team" '{.spec.sourceRepos}')" = "[\"$OWNER/$team-deploy\"]" ] && ok "$team project reads only $team-deploy" || bad "$team project reads only $team-deploy (got $(proj "$team" '{.spec.sourceRepos}'))"
  [ "$(proj "$team" '{.spec.destinations[*].namespace}')" = "$team" ] && ok "$team project deploys only to namespace $team" || bad "$team project deploys only to namespace $team"
  [ -z "$(proj "$team" '{.spec.clusterResourceWhitelist}')" ] && ok "$team project may not create cluster-wide objects" || bad "$team project may not create cluster-wide objects"
  [ "$(app_project "$team")" = "$team" ] && ok "app $team is in project $team" || bad "app $team is in project $team (got '$(app_project "$team")')"
done

for app in root argocd addons appsets projects $(kubectl -n "$NS" get applications -l app.kubernetes.io/part-of=tenants -o jsonpath='{.items[*].metadata.name}'); do
  [ "$(app_project "$app")" = "platform" ] && ok "app $app is in project platform" || bad "app $app is in project platform (got '$(app_project "$app")')"
done

empty() { [ -z "$1" ] || [ "$1" = "[]" ]; }
empty "$(proj default '{.spec.sourceRepos}')" && empty "$(proj default '{.spec.destinations}')" \
  && ok "default project is empty (no repos, no destinations)" || bad "default project is empty (repos: $(proj default '{.spec.sourceRepos}'))"

refused() {  # name, repo, path, namespace, expected-message-fragment
  kubectl -n "$NS" apply -f - >/dev/null <<YAML
apiVersion: argoproj.io/v1alpha1
kind: Application
metadata: {name: $1, namespace: $NS}
spec:
  project: wallet
  source: {repoURL: $2, targetRevision: main, path: $3}
  destination: {server: https://kubernetes.default.svc, namespace: $4}
YAML
  local msg=""
  for _ in $(seq 20); do
    msg="$(kubectl -n "$NS" get application "$1" -o jsonpath='{.status.conditions[*].message}')"
    [ -n "$msg" ] && break; sleep 2
  done
  kubectl -n "$NS" delete application "$1" --wait=false >/dev/null
  case "$msg" in *"$5"*) return 0 ;; *) echo "    got: $msg"; return 1 ;; esac
}
refused fence-test-namespace "$OWNER/wallet-deploy" . inventory "do not match any of the allowed destinations" \
  && ok "refused: project wallet deploying to namespace inventory" || bad "refused: project wallet deploying to namespace inventory"
refused fence-test-repo "$OWNER/inventory-deploy" overlays/dev wallet "not permitted" \
  && ok "refused: project wallet reading inventory-deploy" || bad "refused: project wallet reading inventory-deploy"

exit "$fail"
