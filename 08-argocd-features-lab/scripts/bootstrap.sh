#!/usr/bin/env bash
# One-time bootstrap, the enterprise way: install Argo CD once, give it read
# access to the platform repo, create the root Application, then hand over.
# After this, Argo CD's settings and Applications change only through Git.
# Safe to re-run: it skips the install when Argo CD is already there.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
NS=argocd
ARGOCD_CHART="${ARGOCD_CHART:?set ARGOCD_CHART}"
ENV_FILE="$PROJECT_DIR/bootstrap/github-app.env"
[ -f "$ENV_FILE" ] || { echo "missing $ENV_FILE (copy github-app.env.example)"; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"

step() { printf '\n==> %s\n' "$1"; }

install_argocd_once() {
  if kubectl -n "$NS" get deploy argocd-server >/dev/null 2>&1; then
    step "Argo CD is already installed: skipping the Helm install"
    return 0
  fi
  step "Installing Argo CD (chart $ARGOCD_CHART), first time only"
  helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
  helm repo update argo >/dev/null
  helm upgrade --install argocd argo/argo-cd --version "$ARGOCD_CHART" \
    --namespace "$NS" --create-namespace -f "$PROJECT_DIR/bootstrap/values-bootstrap.yaml" --wait --timeout 10m
}

give_repo_access() {
  step "Repo access: GitHub App credential template + platform-config, wallet-deploy, inventory-deploy"
  kubectl -n "$NS" create secret generic github-app-creds \
    --from-literal=type=git --from-literal=url="$GITHUB_OWNER_URL" \
    --from-literal=githubAppID="$GITHUB_APP_ID" \
    --from-literal=githubAppInstallationID="$GITHUB_APP_INSTALLATION_ID" \
    --from-file=githubAppPrivateKey="$GITHUB_APP_KEY" \
    --dry-run=client -o yaml |
    kubectl label --local -f - argocd.argoproj.io/secret-type=repo-creds -o yaml | kubectl apply -f -
  # One repository secret per repo: it inherits the App login by URL prefix and
  # makes the repo show under Settings > Repositories with a connection status.
  local url
  for url in $REPO_URLS; do
    kubectl -n "$NS" create secret generic "repo-${url##*/}" \
      --from-literal=type=git --from-literal=url="$url" \
      --dry-run=client -o yaml |
      kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml | kubectl apply -f -
  done
}

create_root_and_sync() {
  step "Platform project, then the root Application (reads apps/ in platform-config)"
  kubectl apply -f "$PROJECT_DIR/bootstrap/platform-project.yaml"
  kubectl apply -f "$PROJECT_DIR/bootstrap/root-app.yaml"
  "$PROJECT_DIR/scripts/sync.sh" root
  step "Argo CD takes over its own install, then the apps deploy"
  "$PROJECT_DIR/scripts/sync.sh" projects argocd wallet inventory addons
}

forget_helm_release() {
  # Argo CD owns these objects now. Removing Helm's release record stops anyone
  # from running `helm upgrade` against them by mistake. Objects are untouched.
  step "Removing Helm's release record (objects stay; Argo CD manages them)"
  kubectl -n "$NS" delete secret -l owner=helm,name=argocd --ignore-not-found
}

install_argocd_once
give_repo_access
create_root_and_sync
forget_helm_release
