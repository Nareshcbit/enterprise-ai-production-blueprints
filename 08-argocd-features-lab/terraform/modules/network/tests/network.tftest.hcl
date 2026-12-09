# Plan-only checks of the lab VPC. Run: terraform test (from modules/network)

mock_provider "aws" {}

variables {
  name            = "argocd-lab-test"
  cidr            = "10.40.0.0/16"
  azs             = ["us-east-1a", "us-east-1b", "us-east-1c"]
  public_subnets  = ["10.40.101.0/24", "10.40.102.0/24", "10.40.103.0/24"]
  private_subnets = ["10.40.1.0/24", "10.40.2.0/24", "10.40.3.0/24"]
}

run "three_availability_zones_are_accepted" {
  command = plan
}

run "fewer_than_three_zones_is_rejected" {
  command = plan

  variables {
    azs             = ["us-east-1a", "us-east-1b"]
    public_subnets  = ["10.40.101.0/24", "10.40.102.0/24"]
    private_subnets = ["10.40.1.0/24", "10.40.2.0/24"]
  }

  expect_failures = [var.azs]
}

run "one_subnet_per_zone_is_required" {
  command = plan

  variables {
    private_subnets = ["10.40.1.0/24", "10.40.2.0/24"]
  }

  expect_failures = [var.private_subnets]
}

run "subnets_are_tagged_for_load_balancers" {
  command = plan

  assert {
    condition     = local.public_subnet_tags["kubernetes.io/role/elb"] == "1"
    error_message = "Public subnets must carry the internet-facing load balancer tag."
  }

  assert {
    condition     = local.private_subnet_tags["kubernetes.io/role/internal-elb"] == "1"
    error_message = "Private subnets must carry the internal load balancer tag."
  }
}
