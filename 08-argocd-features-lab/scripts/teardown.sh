#!/usr/bin/env bash
# Tear down the lab in the order that leaves nothing behind.
# Load balancers and EBS volumes created from inside Kubernetes are unknown to
# Terraform, so they are removed first; then terraform destroys the rest.
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TF_DIR="$PROJECT_DIR/terraform/envs/dev"
TFVARS="$TF_DIR/terraform.tfvars"

tfvar() { sed -n "s/^$1[[:space:]]*=[[:space:]]*\"\(.*\)\"/\1/p" "$TFVARS"; }
REGION="$(tfvar region)"
NAME="$(tfvar name)"

step() { printf '\n==> %s\n' "$1"; }

remove_kubernetes_owned_aws_resources() {
  aws eks describe-cluster --region "$REGION" --name "$NAME" >/dev/null 2>&1 || return 0
  aws eks update-kubeconfig --region "$REGION" --name "$NAME" >/dev/null
  # ApplicationSets first: while one exists it re-creates the apps it generates.
  step "Kubernetes: deleting Argo CD ApplicationSets, then Applications, so nothing re-creates objects"
  kubectl delete applicationsets.argoproj.io --all -A --ignore-not-found --wait=true --timeout=5m 2>/dev/null || true
  kubectl delete applications.argoproj.io --all -A --ignore-not-found --wait=true --timeout=5m 2>/dev/null || true
  step "Kubernetes: deleting LoadBalancer Services and Ingresses (AWS load balancers)"
  kubectl get svc -A -o jsonpath='{range .items[?(@.spec.type=="LoadBalancer")]}{.metadata.namespace} {.metadata.name}{"\n"}{end}' |
    while read -r ns svc; do [ -n "$svc" ] && kubectl delete svc -n "$ns" "$svc" --wait=true --timeout=5m; done
  kubectl delete ingress --all -A --ignore-not-found --wait=true --timeout=5m
  step "Kubernetes: deleting PersistentVolumeClaims (EBS volumes)"
  kubectl delete pvc --all -A --ignore-not-found --wait=true --timeout=5m
}

delete_orphaned_cni_interfaces() {
  # The VPC CNI can leave detached "aws-K8S-<instance>" interfaces behind when a
  # node goes away; terraform destroy then fails with DependencyViolation on the
  # subnet and node security group. Delete only detached ones in this VPC.
  local vpc enis eni
  vpc="$(aws ec2 describe-vpcs --region "$REGION" --filters "Name=tag:Name,Values=$NAME" \
    --query 'Vpcs[0].VpcId' --output text)"
  [ "$vpc" = "None" ] && return 0
  step "VPC: deleting detached VPC CNI interfaces"
  enis="$(aws ec2 describe-network-interfaces --region "$REGION" \
    --filters "Name=vpc-id,Values=$vpc" "Name=status,Values=available" "Name=description,Values=aws-K8S-*" \
    --query 'NetworkInterfaces[].NetworkInterfaceId' --output text)"
  [ -z "$enis" ] && { echo "None found."; return 0; }
  for eni in $enis; do
    aws ec2 delete-network-interface --region "$REGION" --network-interface-id "$eni"
    echo "Deleted $eni"
  done
}

remove_kubernetes_owned_aws_resources
step "Terraform: destroying everything else"
terraform -chdir="$TF_DIR" destroy
delete_orphaned_cni_interfaces
