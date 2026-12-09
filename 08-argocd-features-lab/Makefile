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

.PHONY: check test init plan apply kubeconfig destroy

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

destroy: ## Remove everything, in the right order
	scripts/teardown.sh
