# Learnings

What we hit while building this lab, why it happened, and what we do now.
Newest first. Add an entry whenever something surprises you.

## Applications and syncing

### How a sync actually starts
- **What happened:** `make apps-sync` deployed the apps without the UI or the `argocd` CLI.
- **How it works:**
  - A sync is an `operation` field written onto the Application object.
  - The application controller watches Applications. When it sees `operation`, it asks the repo-server to render the source (Helm, Kustomize or plain YAML), applies the result, records it in `status.operationState`, then clears the request.
  - The UI's Sync button and `argocd app sync` both send the same request through the API server. `kubectl patch` writes the field directly:
    ```sh
    kubectl -n argocd patch application wallet --type merge -p \
      '{"operation":{"initiatedBy":{"username":"make"},
                     "sync":{"syncOptions":["CreateNamespace=true"],"syncStrategy":{"hook":{}}}}}'
    ```
- **Where to see it:** the UI shows these syncs in each app's **History and rollback**, initiated by `make`.

### A manual sync ignores the app's saved sync options
- **What happened:** the first sync of `wallet` and `inventory` failed with `namespaces "wallet" not found`, even though both apps set `CreateNamespace=true`. `addons` worked, because its folder creates its own namespace.
- **Why:** a sync started through `operation` uses only the options in the request. The CLI and UI copy the app's `spec.syncPolicy.syncOptions` into the request for you. A raw patch doesn't.
- **Now:** `make apps-sync` reads each app's `syncOptions` and puts them in the request.

### Creating an Application doesn't deploy it
- **What happened:** after `kubectl apply -f argocd/apps/`, all three apps showed **OutOfSync** / **Missing**, and nothing ran.
- **Why:** with no `syncPolicy.automated`, Argo CD only compares Git with the cluster. Something has to start a sync.
- **Now:** auto-sync stays off until the lab reaches feature 8, so the difference is visible.

## Argo CD API

### The session API needs a JSON content type
- **What happened:** `POST /api/v1/session` returned an empty body, and the token parse failed.
- **Why:** the request didn't send `Content-Type: application/json`.
- **Now:** send it every time:
  ```sh
  curl -sk https://localhost:8080/api/v1/session -H 'Content-Type: application/json' \
    -d '{"username":"admin","password":"..."}'
  ```

## GitHub access

### Personal accounts have no organization
- **What happened:** `Nareshcbit` is a personal account with no organizations.
- **Why it doesn't matter:** a GitHub App can be created under a personal account and installed on its repos. The Argo CD credential template matches by URL prefix, so `https://github.com/Nareshcbit` works the same as an org prefix.

### GitHub App instead of a personal token
- **What:** App `argocd-lab-nareshcbit` has Contents: read-only and is installed only on `argocd-lab-gitops`.
- **Why:**
  - Its tokens last 1 hour and renew automatically.
  - It reaches only the repos it is installed on.
  - It acts as the App, not as a person.
- **Creating it with few clicks:** GitHub's manifest flow.
  1. A local page posts the App's settings (name, permissions, no webhook) to `https://github.com/settings/apps/new`.
  2. You click Create.
  3. GitHub redirects back with a one-time code. `POST /app-manifests/{code}/conversions` exchanges it for the App ID and private key.
  4. You click Install on the repo.
- **Finding the installation ID:** sign a short-lived JWT with the App's key (RS256, `openssl dgst -sha256 -sign`) and call `GET /app/installations`.
- **Private key:** `~/.config/argocd-lab/github-app.pem` (mode 600). Never in a repo.

### Credential template plus repository secret
- `github-nareshcbit-creds` (label `repo-creds`, URL prefix `https://github.com/Nareshcbit`) holds the App login.
- `repo-argocd-lab-gitops` (label `repository`) holds only the URL and inherits the login by prefix. It also makes the repo show under **Settings → Repositories** with a connection status.
- To check the connection, call `GET /api/v1/repositories?forceRefresh=true`. It should report `Successful`, and `.../refs` should list `main`.

### GitHub rejects pushes that expose a private email
- **What happened:** the first push to `argocd-lab-gitops` failed with `push declined due to email privacy restrictions`.
- **Why:** the account hides its email, and the commit carried the private address.
- **Now:** that repo's `user.email` is the no-reply address `<id>+Nareshcbit@users.noreply.github.com`.

## Access to the UI

### Argo CD is private on purpose
- **What:** `argocd-server` is `ClusterIP`. Reach it with `make argocd-ui` (port-forward to https://localhost:8080). Expect a self-signed certificate warning.
- **Why:** until SSO (feature 11) and RBAC (feature 12), the only login is `admin` with one password. Whoever reaches the page and has that password can deploy anything.
- **Later:** an internet-facing ALB limited to your IP, plus a domain and certificate. This needs the AWS Load Balancer Controller.

## Install

### Dex is off until SSO
- The base install runs six programs: server, repo-server, application controller, ApplicationSet controller, notifications controller and Redis. Dex is turned off (`dex.enabled: false`) and arrives with the SSO step, which matches the deck.

### Pin the chart version
- Chart `10.20.6` installs Argo CD `v3.6.4`. Beta features (Progressive sync, Impersonation, Source Hydrator) change between minor versions, so the lab steps assume this exact version. `make argocd-verify` checks it.

## Cluster (Terraform)

### Three nodes, three zones
- The cluster module rejects `node_count < 3`, and the network module rejects fewer than three AZs. Argo CD HA (feature 23) spreads Redis and the API server across nodes in different zones.

### The EBS CSI driver needs its own identity
- **What:** the `aws-ebs-csi-driver` add-on gets an IAM role through Pod Identity, set on the add-on itself (`pod_identity_association`) so the role exists before the driver's pods start.
- **Not set up yet:** EKS has no default StorageClass. The first step that needs disks (Git server, registry, Prometheus) must create a gp3 StorageClass and test it.

### Teardown order
- **Order:** `make destroy` first deletes LoadBalancer Services, Ingresses and PVCs, then runs `terraform destroy`, then deletes detached VPC CNI network interfaces.
- **Why:** Kubernetes creates those load balancers and EBS volumes, and Terraform doesn't know about them. Left behind, they block the VPC deletion and keep costing money.
