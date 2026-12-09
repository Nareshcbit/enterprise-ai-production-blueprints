# Networking for the Argo CD features lab: one VPC across three Availability
# Zones, public subnets (NAT gateway and internet-facing load balancers) and
# private subnets (EKS nodes, internal load balancers).
# Thin wrapper over terraform-aws-modules/vpc/aws.
# Tags come from the caller's provider default_tags.

terraform {
  required_version = ">= 1.5.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = ">= 6.28"
    }
  }
}

################################################################################
# Inputs
################################################################################

variable "name" {
  description = "Name prefix for the VPC and its resources."
  type        = string
}

variable "cidr" {
  description = "IPv4 CIDR block for the VPC."
  type        = string
}

variable "azs" {
  description = "Availability Zones to spread subnets across. At least three: Argo CD HA spreads across them."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 3
    error_message = "List at least three Availability Zones."
  }
}

variable "public_subnets" {
  description = "Public subnet CIDRs, one per AZ (NAT gateway, internet-facing load balancers)."
  type        = list(string)

  validation {
    condition     = length(var.public_subnets) == length(var.azs)
    error_message = "List one public subnet per Availability Zone."
  }
}

variable "private_subnets" {
  description = "Private subnet CIDRs, one per AZ (EKS nodes, internal load balancers)."
  type        = list(string)

  validation {
    condition     = length(var.private_subnets) == length(var.azs)
    error_message = "List one private subnet per Availability Zone."
  }
}

################################################################################
# VPC
################################################################################

locals {
  # Tags the AWS Load Balancer Controller uses to pick subnets.
  public_subnet_tags  = { "kubernetes.io/role/elb" = "1" }
  private_subnet_tags = { "kubernetes.io/role/internal-elb" = "1" }
}

module "vpc" {
  source  = "terraform-aws-modules/vpc/aws"
  version = "~> 6.7"

  name = var.name
  cidr = var.cidr

  azs             = var.azs
  public_subnets  = var.public_subnets
  private_subnets = var.private_subnets

  public_subnet_tags  = local.public_subnet_tags
  private_subnet_tags = local.private_subnet_tags

  # One NAT gateway keeps the lab cheap; production uses one per AZ.
  enable_nat_gateway = true
  single_nat_gateway = true

  enable_dns_hostnames = true
  enable_dns_support   = true
}

################################################################################
# Outputs
################################################################################

output "vpc_id" {
  description = "VPC ID."
  value       = module.vpc.vpc_id
}

output "private_subnet_ids" {
  description = "Private subnet IDs."
  value       = module.vpc.private_subnets
}
