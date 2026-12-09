# 08 · Argo CD features lab

A hands-on lab that turns on Argo CD's 50 features one at a time, most used
first, on one Amazon EKS cluster. It follows the deck
[Argo CD Features, Most Used to Least](https://nmadiraju.com/posts/argo-cd-features/).

Terraform builds the cluster. Argo CD is installed with Helm (chart 10.20.6,
Argo CD v3.6.4) from `argocd/values-base.yaml`; later lab steps add one values
file each, so every feature's change is visible on its own.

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
make argocd         # base Argo CD: six programs, no Dex yet, server private
make argocd-password && make argocd-ui   # https://localhost:8080, user admin
make destroy        # deletes load balancers and volumes first, then everything else
```

## Learnings

What surprised us while building the lab, and what we do now: [LEARNINGS.md](LEARNINGS.md).
