# 08 · Argo CD features lab

A hands-on lab that turns on Argo CD's 50 features one at a time, most used
first, on one Amazon EKS cluster. It follows the deck
[Argo CD Features, Most Used to Least](https://nmadiraju.com/posts/argo-cd-features/).

It is laid out the way enterprises run Argo CD, in three layers:

| Layer | Where | Changed by | Applied by |
|---|---|---|---|
| Infra: VPC, EKS, nodes | this folder, `terraform/` | a pull request here | `make apply` (Terraform) |
| Bootstrap: install Argo CD once, repo access, the `platform` project, the `root` app | this folder, `bootstrap/` + `make bootstrap` | rarely | `make bootstrap`, once per cluster |
| Platform: Argo CD's own settings, every Application, add-ons | [`platform-config`](https://github.com/Nareshcbit/platform-config): `argocd/`, `apps/`, `addons/` | the platform team | Argo CD itself (the `root` and `argocd` apps) |
| Apps: one repo per team | [`wallet-deploy`](https://github.com/Nareshcbit/wallet-deploy) (Helm), [`inventory-deploy`](https://github.com/Nareshcbit/inventory-deploy) (Kustomize) | each app team | Argo CD (the `wallet` and `inventory` apps) |

After bootstrap nothing about Argo CD is applied by hand: a lab step that turns
on a feature is a commit to `platform-config`, then a sync. The repo names
match the deck.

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

# Every change after that: commit to platform-config (or a team repo).
# Apps sync on their own within ~3 min (auto-sync). Only Argo CD itself waits:
make sync APP=argocd
make verify                   # all checks
make destroy        # deletes load balancers and volumes first, then everything else
```

## Switch it off and on

Everything that matters lives in Git, so the cluster is disposable.

**Off** (`make destroy`, about 15 minutes, then $0 an hour):
1. Stop `make argocd-ui` (Ctrl-C).
2. `make destroy`:
   1. deletes ApplicationSets, then Applications, so nothing re-creates objects;
   2. deletes LoadBalancer Services, Ingresses and PVCs (AWS resources Terraform doesn't know about);
   3. runs `terraform destroy` (asks for `yes`);
   4. deletes any network interfaces the VPC CNI left behind.

**On** (about 25 minutes):
```sh
make apply        # VPC + EKS + nodes
make kubeconfig
make bootstrap    # Argo CD, repo access, root; Git rebuilds the rest
make argocd-password && make argocd-ui
```

| Survives `make destroy` | Gone |
|---|---|
| `platform-config`, `wallet-deploy`, `inventory-deploy` (the whole desired state) | the cluster, nodes, VPC, NAT gateway |
| the GitHub App and its key (`~/.config/argocd-lab/`) | the admin password (a new one each boot) |
| Terraform state (S3) and your local `terraform.tfvars`, `backend.hcl`, `bootstrap/*.env` | anything changed by hand in the cluster |

If your public IP has changed, update `public_access_cidrs`
in `terraform.tfvars` before `make apply`. The API only accepts your IP.

**Not yet tested on a fresh cluster:** `make bootstrap` was last run before
projects and tenants existed. It force-syncs `wallet` and `inventory` right
after `root`, but their namespaces now come from the `tenant-*` apps, so that
sync can fail with "namespace not found" and stop the script. If it does, wait
until `tenant-wallet` and `tenant-inventory` are Synced, then run
`make sync APP=argocd` and `make verify`. Auto-sync brings up the rest.

## Learnings

What surprised us while building the lab, and what we do now: [LEARNINGS.md](LEARNINGS.md).
