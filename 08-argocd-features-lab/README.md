# 08 · Argo CD features lab

A hands-on lab that turns on Argo CD's 50 features one at a time, most used
first, on one Amazon EKS cluster. It follows the deck
[Argo CD Features, Most Used to Least](https://nmadiraju.com/posts/argo-cd-features/).

It is laid out the way enterprises run Argo CD, in three layers:

| Layer | Where | Changed by | Applied by |
|---|---|---|---|
| Infra: VPC, EKS, nodes | this folder, `terraform/` | a pull request here | `make apply` (Terraform) |
| Bootstrap: install Argo CD once, repo access, the `root` app | this folder, `bootstrap/` + `make bootstrap` | rarely | `make bootstrap`, once per cluster |
| Platform: Argo CD's own settings, every Application | [`argocd-lab-gitops`](https://github.com/Nareshcbit/argocd-lab-gitops): `argocd/`, `apps/` | a commit there | Argo CD itself (the `root` and `argocd` apps) |
| Apps: wallet, inventory, add-ons | `argocd-lab-gitops`: `wallet/`, `inventory/`, `addons/` | a commit there | Argo CD |

After bootstrap nothing about Argo CD is applied by hand: a lab step that turns
on a feature is a commit to `argocd-lab-gitops`, then a sync.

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
cp bootstrap/github-app.env.example bootstrap/github-app.env   # GitHub App IDs + key path
make bootstrap      # install Argo CD once, repo access, root app, hand over to Git
make argocd-password && make argocd-ui   # https://localhost:8080, user admin

# Every change after that: commit to argocd-lab-gitops, then
make sync APP="root argocd"   # or wallet, inventory, addons
make verify                   # all checks
make destroy        # deletes load balancers and volumes first, then everything else
```

## Learnings

What surprised us while building the lab, and what we do now: [LEARNINGS.md](LEARNINGS.md).
