# Dev environment entrypoint for the Argo CD features lab: a VPC across three
# Availability Zones and one EKS cluster. Argo CD and the sample apps are
# installed by the lab steps, not by Terraform.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.28"
    }
  }

  # Bucket, key and region come from backend.hcl (gitignored; copy
  # backend.hcl.example): terraform init -backend-config=backend.hcl
  backend "s3" {
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = var.tags
  }
}

module "network" {
  source = "../../modules/network"

  name            = var.name
  cidr            = var.vpc_cidr
  azs             = var.azs
  public_subnets  = var.public_subnets
  private_subnets = var.private_subnets
}

module "cluster" {
  source = "../../modules/cluster"

  name                = var.name
  kubernetes_version  = var.kubernetes_version
  vpc_id              = module.network.vpc_id
  private_subnet_ids  = module.network.private_subnet_ids
  public_access_cidrs = var.public_access_cidrs
  access_entries      = var.eks_access_entries
  node_instance_types = var.node_instance_types
  node_count          = var.node_count
}
