#!/usr/bin/env bash
# Checks feature 8 (auto-sync): the right apps sync on their own with self-heal
# and without prune, Argo CD's own app stays manual, and a hand edit is reverted.
# The drift test scales wallet by hand and expects Argo CD to put it back.
set -euo pipefail

NS=argocd
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }
policy() { kubectl -n "$NS" get application "$1" -o jsonpath='{.spec.syncPolicy.automated}' 2>/dev/null || true; }

auto_apps="root appsets wallet inventory addons $(kubectl -n "$NS" get applications -l app.kubernetes.io/part-of=tenants -o jsonpath='{.items[*].metadata.name}')"
for app in $auto_apps; do
  p="$(policy "$app")"
  self_heal="$(printf '%s' "$p" | python3 -c 'import json,sys; d=sys.stdin.read(); print(json.loads(d).get("selfHeal", False) if d else "none")')"
  prune="$(printf '%s' "$p" | python3 -c 'import json,sys; d=sys.stdin.read(); print(json.loads(d).get("prune", False) if d else "none")')"
  [ "$self_heal" = "True" ] && [ "$prune" = "False" ] && ok "$app: auto-sync, self-heal on, prune off" || bad "$app: auto-sync, self-heal on, prune off (got selfHeal=$self_heal prune=$prune)"
done

[ -z "$(policy argocd)" ] && ok "argocd: manual sync (Argo CD changes need a person)" || bad "argocd: manual sync (got '$(policy argocd)')"

want="$(kubectl -n wallet get deploy wallet -o jsonpath='{.spec.replicas}')"
kubectl -n wallet scale deploy wallet --replicas=3 >/dev/null
for _ in $(seq 30); do
  [ "$(kubectl -n wallet get deploy wallet -o jsonpath='{.spec.replicas}')" = "$want" ] && break
  sleep 2
done
[ "$(kubectl -n wallet get deploy wallet -o jsonpath='{.spec.replicas}')" = "$want" ] \
  && ok "self-heal: a hand-scaled wallet went back to $want replica(s) from Git" \
  || bad "self-heal: a hand-scaled wallet went back to $want replica(s) from Git"

exit "$fail"
