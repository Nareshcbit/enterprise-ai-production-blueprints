# Input and IAM checks for the cluster module. Run: terraform test (from modules/cluster)

mock_provider "aws" {
  override_data {
    target = data.aws_iam_policy_document.ebs_csi_trust
    values = { json = "{}" }
  }
}

# Only this module's own logic is under test, not the upstream EKS module.
override_module {
  target = module.eks
  outputs = {
    cluster_name                       = "argocd-lab-test"
    cluster_arn                        = "arn:aws:eks:us-east-1:111122223333:cluster/argocd-lab-test"
    cluster_endpoint                   = "https://example.eks.amazonaws.com"
    cluster_certificate_authority_data = "Y2E="
  }
}

variables {
  name                = "argocd-lab-test"
  kubernetes_version  = "1.37"
  vpc_id              = "vpc-0123456789abcdef0"
  private_subnet_ids  = ["subnet-0aaaaaaaaaaaaaaaa", "subnet-0bbbbbbbbbbbbbbbb", "subnet-0cccccccccccccccc"]
  public_access_cidrs = ["203.0.113.10/32"]
}

run "workstation_cidr_is_accepted" {
  command = plan
}

run "public_api_open_to_the_internet_is_rejected" {
  command = plan

  variables {
    public_access_cidrs = ["0.0.0.0/0"]
  }

  expect_failures = [var.public_access_cidrs]
}

run "public_api_needs_at_least_one_cidr" {
  command = plan

  variables {
    public_access_cidrs = []
  }

  expect_failures = [var.public_access_cidrs]
}

run "fewer_than_three_nodes_is_rejected" {
  # Argo CD HA (lab step 23) spreads Redis and the API server across three nodes.
  command = plan

  variables {
    node_count = 2
  }

  expect_failures = [var.node_count]
}

run "ebs_csi_driver_gets_the_managed_policy_through_pod_identity" {
  command = plan

  assert {
    condition     = aws_iam_role_policy_attachment.ebs_csi.policy_arn == "arn:aws:iam::aws:policy/service-role/AmazonEBSCSIDriverPolicy"
    error_message = "The EBS CSI role must carry AmazonEBSCSIDriverPolicy."
  }

  assert {
    condition     = local.ebs_csi_service_account == "ebs-csi-controller-sa"
    error_message = "Pod Identity must target the driver's controller service account."
  }
}
