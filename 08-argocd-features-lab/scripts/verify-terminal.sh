#!/usr/bin/env bash
# Checks the web terminal (feature 30): turned on in argocd-cm, the admin role
# may exec, the Argo CD server's service account may create pods/exec, and the
# app containers have a shell for the terminal to open.
set -euo pipefail

NS=argocd
fail=0
ok()  { printf '  ok    %s\n' "$1"; }
bad() { printf '  FAIL  %s\n' "$1"; fail=1; }

enabled="$(kubectl -n "$NS" get cm argocd-cm -o jsonpath='{.data.exec\.enabled}')"
[ "$enabled" = "true" ] && ok "exec.enabled is true" || bad "exec.enabled is true (got '$enabled')"

can="$(kubectl -n "$NS" exec deploy/argocd-server -- argocd admin settings rbac can role:admin create exec 'default/*' --namespace "$NS" 2>/dev/null | tail -1 || true)"
[ "$can" = "Yes" ] && ok "role:admin may exec into pods" || bad "role:admin may exec into pods (got '$can')"

sa_can="$(kubectl auth can-i create pods --subresource=exec -n wallet --as="system:serviceaccount:$NS:argocd-server" || true)"
[ "$sa_can" = "yes" ] && ok "argocd-server service account may create pods/exec" || bad "argocd-server service account may create pods/exec (got '$sa_can')"

for app in wallet inventory; do
  kubectl -n "$app" exec "deploy/$app" -- sh -c true >/dev/null 2>&1 && ok "$app container has a shell (sh)" || bad "$app container has a shell (sh)"
done

exit "$fail"
