# 08 · Argo CD features lab

A hands-on lab that turns on Argo CD's 50 features one at a time, most used
first, on one Amazon EKS cluster. It follows the deck
[Argo CD Features, Most Used to Least](https://nmadiraju.com/posts/argo-cd-features/).

This first part builds the cluster only. Argo CD and the sample apps are
installed by the lab steps, so each feature's change is visible on its own.

## What Terraform builds

| Part | Detail |
|---|---|
| VPC | 3 Availability Zones, public and private subnets tagged for load balancers, one NAT gateway |
| EKS | Kubernetes 1.37, public API limited to your IP, access entries listed explicitly |
| Nodes | 3 × t3.large (one per AZ), managed node group |
| Add-ons | VPC CNI, kube-proxy, CoreDNS, Pod Identity agent, EBS CSI driver (via Pod Identity) |

Approximate cost while running in us-east-1: about $0.45 an hour (control plane,
three nodes, NAT gateway). Run `make destroy` when you stop.

## Run it

```sh
cp terraform/envs/dev/backend.hcl.example terraform/envs/dev/backend.hcl
cp terraform/envs/dev/terraform.tfvars.example terraform/envs/dev/terraform.tfvars
# fill in the <...> values in both files
make check test     # tools, identity, plan-only module tests
make apply          # shows the plan, asks for yes
make kubeconfig     # three nodes, one per zone
make destroy        # deletes load balancers and volumes first, then everything else
```
