# Project 8 (Argo CD features lab on EKS): run from this folder (08-argocd-features-lab).
#   make check test apply kubeconfig bootstrap      Teardown: make destroy
# After bootstrap, Argo CD and the apps change only through the platform repo
# (platform-config) and the team repos: commit there, then `make sync APP=...`.
# Each terraform target shows its plan and asks for "yes" before changing anything.

TF_DIR  := terraform/envs/dev
TFVARS  := $(TF_DIR)/terraform.tfvars
MODULES := network cluster

# Values read from terraform.tfvars, so there is one place to change them.
tfvar  = $(shell sed -n 's/^$(1)[[:space:]]*=[[:space:]]*"\(.*\)"/\1/p' $(TFVARS))
REGION := $(call tfvar,region)
NAME   := $(call tfvar,name)

TF := terraform -chdir=$(TF_DIR)

# Argo CD chart for the first install only; after bootstrap the version lives
# in the platform repo (platform-config/apps/argocd.yaml).
ARGOCD_CHART   := 10.20.6
ARGOCD_VERSION := v3.6.4

.PHONY: check test init plan apply kubeconfig bootstrap sync verify argocd-verify gitops-verify apps-verify terminal-verify appset-verify autosync-verify projects-verify sync-verify argocd-password argocd-ui traffic destroy

check: ## Tools installed, AWS identity
	@for t in aws terraform kubectl helm; do \
	  command -v $$t >/dev/null || { echo "missing: $$t"; exit 1; }; done
	@echo "AWS identity: $$(aws sts get-caller-identity --query Arn --output text)"
	@echo "Region: $(REGION)  Name: $(NAME)"

test: ## Plan-only Terraform tests for every module (no AWS calls)
	@for m in $(MODULES); do \
	  echo "== $$m"; \
	  terraform -chdir=terraform/modules/$$m init -backend=false -input=false >/dev/null && \
	  terraform -chdir=terraform/modules/$$m test || exit 1; done

init:
	$(TF) init -input=false -backend-config=backend.hcl

plan: init ## Show what apply would change
	$(TF) plan

apply: init ## VPC across three AZs + EKS cluster with three nodes (~15-20 min)
	$(TF) apply

kubeconfig: ## Point kubectl at the lab cluster
	aws eks update-kubeconfig --region $(REGION) --name $(NAME)
	kubectl get nodes -L topology.kubernetes.io/zone

bootstrap: ## One time: install Argo CD, repo access, root app; then Git drives everything
	ARGOCD_CHART=$(ARGOCD_CHART) scripts/bootstrap.sh
	$(MAKE) verify

sync: ## Manual sync (needed for the argocd app; others auto-sync): make sync APP=argocd
	scripts/sync.sh $(APP)

verify: argocd-verify gitops-verify apps-verify terminal-verify appset-verify autosync-verify projects-verify sync-verify ## Every check below

argocd-verify: ## Six programs ready, no Dex yet, server private, pinned version
	EXPECTED_VERSION=$(ARGOCD_VERSION) scripts/verify-argocd.sh

gitops-verify: ## Root app owns every app; Argo CD manages itself from Git
	scripts/verify-gitops.sh

apps-verify: ## wallet, inventory, addons Synced and Healthy, objects running
	scripts/verify-apps.sh

terminal-verify: ## Feature 30: web terminal on, admin may exec, server may create pods/exec
	scripts/verify-terminal.sh

appset-verify: ## Feature 16: tenants ApplicationSet made one app per platform-config/tenants/ folder
	scripts/verify-appset.sh

autosync-verify: ## Feature 8: auto-sync + self-heal, no prune; argocd manual; a hand scale is reverted
	scripts/verify-autosync.sh

projects-verify: ## Feature 13: one project per team, default emptied, fences refuse cross-team deploys
	scripts/verify-projects.sh

sync-verify: ## Features 17-19: sync options, ignoreDifferences for the HPA, waves and hooks on wallet
	scripts/verify-sync-behaviour.sh

argocd-password: ## Print the initial admin password
	@kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

argocd-ui: ## Open the UI at https://localhost:8080 (user admin); reconnects by itself, Ctrl-C to stop
	@# kubectl 1.30+ port-forwards over WebSockets, which drop; use SPDY and reconnect on any drop.
	@while true; do \
	  KUBECTL_PORT_FORWARD_WEBSOCKETS=false kubectl -n argocd port-forward svc/argocd-server 8080:443 || true; \
	  echo "port-forward dropped, reconnecting..."; sleep 1; done

traffic: ## Send 20 requests to wallet and inventory, so their pod logs show something
	kubectl run traffic --rm -i --restart=Never --quiet --image=curlimages/curl:8.11.1 -- \
	  sh -c 'for i in $$(seq 20); do curl -s wallet.wallet; curl -s inventory.inventory; sleep 0.5; done'

destroy: ## Remove everything, in the right order
	scripts/teardown.sh
