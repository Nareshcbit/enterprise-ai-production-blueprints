# Project 8 (Argo CD features lab on EKS): run from this folder (08-argocd-features-lab).
#   make check test apply kubeconfig      Teardown: make destroy
# Each terraform target shows its plan and asks for "yes" before changing anything.

TF_DIR  := terraform/envs/dev
TFVARS  := $(TF_DIR)/terraform.tfvars
MODULES := network cluster

# Values read from terraform.tfvars, so there is one place to change them.
tfvar  = $(shell sed -n 's/^$(1)[[:space:]]*=[[:space:]]*"\(.*\)"/\1/p' $(TFVARS))
REGION := $(call tfvar,region)
NAME   := $(call tfvar,name)

TF := terraform -chdir=$(TF_DIR)

# Argo CD chart pinned to one release; the lab steps assume this version.
ARGOCD_CHART   := 10.20.6
ARGOCD_VERSION := v3.6.4

.PHONY: check test init plan apply kubeconfig argocd argocd-verify argocd-password argocd-ui apps apps-sync apps-verify destroy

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

argocd: ## Install the base Argo CD (Helm, namespace argocd)
	helm repo add argo https://argoproj.github.io/argo-helm >/dev/null 2>&1 || true
	helm repo update argo >/dev/null
	helm upgrade --install argocd argo/argo-cd --version $(ARGOCD_CHART) \
	  --namespace argocd --create-namespace -f argocd/values-base.yaml --wait --timeout 10m
	$(MAKE) argocd-verify

argocd-verify: ## Six programs ready, no Dex yet, server private, pinned version
	EXPECTED_VERSION=$(ARGOCD_VERSION) scripts/verify-argocd.sh

argocd-password: ## Print the initial admin password
	@kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo

argocd-ui: ## Open the UI at https://localhost:8080 (user admin)
	kubectl -n argocd port-forward svc/argocd-server 8080:443

apps: ## Create the wallet, inventory and addons Applications, then sync them once
	kubectl apply -f argocd/apps/
	$(MAKE) apps-sync
	$(MAKE) apps-verify

apps-sync: ## Manual sync of all three apps (no auto-sync yet: that is feature 8)
	@# A sync started this way must carry the app's syncOptions (e.g. CreateNamespace) itself.
	@for app in wallet inventory addons; do \
	  opts=$$(kubectl -n argocd get application $$app -o jsonpath='{.spec.syncPolicy.syncOptions}'); \
	  kubectl -n argocd patch application $$app --type merge \
	    -p "{\"operation\":{\"initiatedBy\":{\"username\":\"make\"},\"sync\":{\"syncOptions\":$${opts:-[]},\"syncStrategy\":{\"hook\":{}}}}}" >/dev/null; \
	  echo "sync started: $$app"; done
	@for app in wallet inventory addons; do \
	  kubectl -n argocd wait application $$app --for=jsonpath='{.status.health.status}'=Healthy --timeout=5m >/dev/null; done

apps-verify: ## Each app Synced and Healthy, its objects running
	scripts/verify-apps.sh

destroy: ## Remove everything, in the right order
	scripts/teardown.sh
