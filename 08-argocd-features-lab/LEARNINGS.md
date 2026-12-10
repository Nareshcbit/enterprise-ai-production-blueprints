# Learnings

What we hit while building this lab, why it happened, and what we do now.
Newest first. Add an entry whenever something surprises you.

## Switching the lab off

### Delete ApplicationSets before Applications
- **What:** `teardown.sh` deleted every Application, but the `tenants` ApplicationSet would have re-created the `tenant-*` apps straight away, and the script would have waited out its 5-minute timeout.
- **Now:** it deletes ApplicationSets first, then Applications. On 2026-12-09 that removed `tenants` and all 13 apps in one pass. The `tenant-*` apps carry the resources finalizer, so their namespaces went with them. `argocd` has no finalizer, so Argo CD stayed up while the others were cleaned.
- **Result:** `Destroy complete! Resources: 63 destroyed.` Afterwards there was no cluster, VPC, NAT gateway, Elastic IP, EBS volume, load balancer, EKS log group, KMS alias or IAM role left for `argocd-lab`.

### Boot-up is documented but not re-tested
- **What:** `make bootstrap` predates projects and tenants. It force-syncs `wallet` and `inventory` right after `root`, before `tenant-wallet` and `tenant-inventory` have created their namespaces, so it can stop with "namespace not found".
- **Now:** the README gives the workaround: wait for the tenants, then `make sync APP=argocd` and `make verify`. The fix is to sync only `root` and `argocd` and then wait for every app to be Synced and Healthy. It's left for the next boot, where it can be tested.

## How a sync behaves (features 17–19)

### Sync waves and hooks: a failed migration leaves the running app alone
- **The order on every Wallet sync**, from `wallet-deploy`:
  1. `wallet-migrate` Job, a **PreSync** hook;
  2. `wallet-config` ConfigMap, **wave −1**;
  3. the Deployment and Service, wave 0;
  4. `wallet-smoke-test` Job, a **PostSync** hook. It runs only once everything is Healthy and checks that the Service answers with the new version.
- **Status messages follow the order:** `waiting for completion of hook …wallet-migrate`, then `waiting for healthy state of /ConfigMap/wallet-config`, then `waiting for completion of hook …wallet-smoke-test`, then `successfully synced`.
- **Failure test:** we pushed version 1.5 with `migrate.fail: true`. The migration exited 1, the sync stopped, and Wallet kept serving `wallet 1.4`. The ConfigMap stayed at 1.4 because wave −1 never ran. With `migrate.fail: false`, 1.5 rolled out and the smoke test logged `wallet 1.5 answers`.
- **Config changes need a restart trigger:** the version moved from the Deployment into the ConfigMap. A ConfigMap change doesn't restart pods by itself, so the pod template carries a `checksum/config` annotation (the standard Helm pattern).
- **Hook clean-up:** `hook-delete-policy: BeforeHookCreation` keeps the last run's Job and logs for reading, and replaces it on the next sync.

### A failed auto-sync retries, and holds up the fix
- **What:** the failing migration was retried 5 times with growing back-off (`Retrying attempt #1 … #4`). The live operation shows `retry: {limit: 5}`, although `wallet.yaml` sets no `retry`.
- **Effect:** the fixing commit was pushed during the retries and waited about 4 minutes, until they ran out. Only then did auto-sync pick up the new revision.
- **Now:** to apply a fix sooner, terminate the running operation (UI: **Terminate**). Or set an explicit `syncPolicy.retry` with a lower limit for apps whose hooks can fail.

### Self-heal is a selective sync, and skips hooks
- **What:** after `make autosync-verify` hand-scaled wallet, self-heal synced only the Deployment. The operation listed the Deployment and the two hook Jobs, but no hook ran.
- **Why it matters:** fixing drift doesn't re-run migrations or smoke tests. That's good for drift. But a check that reads "the last sync ran the hooks" depends on what ran before it, so `verify-sync-behaviour.sh` starts with a full sync of wallet.

### ignoreDifferences: let the HPA own replicas
- **Without it:** we pushed an HPA (min 2, max 3) while `overlays/dev` still said `replicas: 1`.
  - Self-heal set the Deployment back to 1 (a partial sync of only the Deployment), and the HPA set 2 again about a second later: `New size: 2; reason: Current number of replicas below Spec.MinReplicas`, 5 times in 3 minutes.
  - Each round removed a pod and started a new one, and the app sat OutOfSync in between.
- **With it:** the change is in `platform-config/apps/inventory.yaml`:
  - `ignoreDifferences` on Deployment `/spec/replicas` stops the diff;
  - `RespectIgnoreDifferences=true` makes a sync leave the field alone too. Without it, every sync would still write `1`.
  - Since then inventory stays Synced/Healthy at 2.
- **The HPA needs metrics-server:** with no metrics, the HPA can't compute a size, and Argo CD shows it as Degraded. metrics-server is a platform add-on (`apps/metrics-server.yaml`, chart 3.14.0, in kube-system). The `platform` project had to allow its chart repo, in `projects/platform.yaml` and the bootstrap copy.
- **Rule:** ignore only fields that a controller owns, like replicas under an HPA. Ignoring more hides real drift.

### Sync options (feature 17)
- **`ApplyOutOfSyncOnly=true` on the tenants:** a full sync of an in-sync tenant now applies nothing. Without the option it re-applied all three objects (`namespace/payments unchanged`, …).
  - Self-heal already applies only the drifted objects, so the option only changes full syncs. On three objects it saves little; on apps with hundreds of objects it cuts API calls and sync time.
- **`FailOnSharedResource=true` on wallet and inventory:** an app refuses to take over an object another app already tracks.
  - Test: a throwaway Application pointed at `tenants/inventory` failed with a "shared resource" error, and `tenant-inventory` kept its quota.
  - It guards a team repo that copies an object the platform owns (and similar mistakes).
- **`CreateNamespace` and `ServerSideApply`** were already in use: `CreateNamespace` until the projects step, `ServerSideApply` on `argocd`.

## Projects (feature 13)

### One fence per team, and the platform owns the namespace
- **Projects:**
  - `wallet` and `inventory` may read only their own repo, deploy only to their own namespace, create no cluster-wide objects, and may not create ResourceQuota or LimitRange.
  - `platform` holds root, Argo CD, add-ons, ApplicationSets, projects and tenants, and may do all of that.
- **Namespaces:** the team namespaces and their quotas moved to tenant folders (`tenants/wallet`, `tenants/inventory`), so a team can't raise its own quota.
- **`CreateNamespace=true`:** removed from wallet and inventory. A team project with no cluster-wide objects shouldn't create namespaces.
- **Fences tested:** `make projects-verify` creates throwaway Applications in project wallet and checks they are refused:
  - wallet into namespace `inventory`: `application destination server '…' and namespace 'inventory' do not match any of the allowed destinations in project 'wallet'`;
  - wallet reading `inventory-deploy`: `… not permitted in project 'wallet'`.

### Empty the default project, last
- **What:** `projects/default.yaml` sets no repos, no destinations and no cluster objects, so an Application that forgets `project:` can't deploy anything.
- **Order matters:**
  1. Create the projects. Commit 1 left the apps on `default`.
  2. Move root (`bootstrap/root-app.yaml`, by `kubectl apply`).
  3. Commit 2 moves every app and empties `default`.
- **Why:** emptying `default` first would have stopped every app until it moved.

### The platform project is needed before Git can create it
- **What:** `root` and the `projects` app live in project `platform`, so `platform` must exist before they sync. `bootstrap/platform-project.yaml` creates it once; the `projects` app then adopts it from `platform-config/projects/platform.yaml`. Keep the two files in step.

### Reading AppProject fields back
- **Gotcha:** an emptied list reads back as `[]` from `kubectl … -o jsonpath`, not as an empty string. Checks must accept both.

## Auto-sync (feature 8)

### What each part of the policy does
- **`automated`:** a new commit deploys without anyone clicking Sync.
  - Wallet `1.3 → 1.4` (one commit to `wallet-deploy`) was answering `wallet 1.4` 140 s after the push.
  - The app's last operation shows `initiatedBy: {automated: true}`.
- **`selfHeal: true`:** a hand edit is put back.
  - `kubectl scale deploy wallet --replicas=3` went back to 1 in a few seconds.
  - A scale to 3 left over from before auto-sync was fixed as soon as the policy arrived.
  - Without it, `automated` only reacts to new commits, and drift stays until the next one.
- **`prune: false`:** when a file leaves Git, its resource stays and the app shows OutOfSync until a person prunes it.
  - This is the deck's starting setting ("auto-sync without prune"). A bad merge or a moved folder can't delete running workloads.
  - The same goes for `root`: deleting a file in `apps/` never deletes an app by itself.

### Argo CD's own app stays manual
- **What:** `apps/argocd.yaml` has no `automated`. A commit to `argocd/` (a new feature, a chart upgrade) waits until `make sync APP=argocd`.
- **Why:** a self-syncing Argo CD can break its own UI and API from one bad commit, and then nobody can roll back from the UI. Many enterprises auto-sync it with guardrails (sync windows, a separate project). The lab keeps it manual.

### Auto-sync waits for Git polling
- **What:**
  - After a push, apps change within the repo-server's poll (about 3 minutes; 140 s observed).
  - A Git webhook (feature 21) makes it seconds.
  - `kubectl annotate application <app> argocd.argoproj.io/refresh=normal` forces a re-read now. That is a refresh, not a sync: auto-sync does the rest.
- **How it cascaded:** after `root` got `automated`, one refresh of `root` made it apply the new specs. `appsets` then re-applied the ApplicationSet, which updated every `tenant-*` app, all within 6 s, with no manual sync.

### Where the root's policy lives
- **What:** `root` is not in `platform-config`, so its `automated` block is in `bootstrap/root-app.yaml`. That means one `kubectl apply -f bootstrap/root-app.yaml` (or `make bootstrap`). Every other app's policy is in Git.

## ApplicationSet (feature 16)

### One folder = one tenant: the Git directory generator
- **What:** `platform-config/appsets/tenants.yaml` uses a `git` generator with `directories: [tenants/*]`. Each folder becomes an Application `tenant-<folder>`. It creates the namespace `<folder>` with a ResourceQuota and a LimitRange.
- **How it was tried:**
  - It started with `payments` and `search`.
  - Then one commit added `tenants/reporting`, with no Application file and no `kubectl`, and `tenant-reporting` appeared by itself.
  - A probe pod in `search` with no resources set got the defaults (`requests: 50m / 64Mi`, `limits: 128Mi`).
- **Why it beats hand-written Applications:** onboarding a team is a reviewed folder, not a new Application file. All tenants share one template, so a change to it (for example, a NetworkPolicy for everyone) lands on every tenant at once.

### The generator polls Git; it doesn't watch it
- **What happened:** after pushing `tenants/reporting`, the app appeared after 144 s.
- **Why:**
  - The ApplicationSet controller re-reads the Git generator about every 3 minutes (`requeueAfterSeconds`, default 180).
  - A Git webhook (feature 21) makes it immediate.
  - For a one-off, annotate the ApplicationSet with `argocd.argoproj.io/application-set-refresh=true`.

### Generated apps still wait for a sync
- **What happened:** `tenant-payments` and `tenant-search` appeared as **OutOfSync / Missing**.
- **Why:** the ApplicationSet creates the Application objects, but our template has no `syncPolicy.automated`, so nothing deploys until a sync. That stays true until auto-sync (feature 8).
- **Now:** `make sync APP="tenant-payments tenant-search"`.

### Where the ApplicationSet itself comes from
- **The chain:** `root` → the `appsets` app (`platform-config/apps/appsets.yaml`) → applies `appsets/` → ApplicationSet `tenants` → `tenant-*` apps.
- **Why a separate `appsets` app:** `root` could apply the ApplicationSet directly, but a separate app gives ApplicationSets their own sync, history and later their own project. Changing the template is a platform-team decision.

### Offboarding deletes the namespace: on purpose, and carefully
- **What:** the template adds `resources-finalizer.argocd.argoproj.io` to every generated app. Removing a tenant folder makes the ApplicationSet delete `tenant-<folder>`, and the finalizer deletes everything that app created, the namespace included.
- **Guard:** a mistaken folder delete in `platform-config` removes a team's namespace. Review deletions in `tenants/` like a production change. To keep resources when an app is deleted, set `syncPolicy.preserveResourcesOnDeletion: true` on the ApplicationSet.

## Layout: three repos, like the deck

### One repo per owner
- **What:** `argocd-lab-gitops` was renamed to `platform-config` (the platform team's repo: `argocd/`, `apps/`, `addons/`). `wallet/` and `inventory/` moved to `wallet-deploy` and `inventory-deploy`.
- **Why:** each team owns its repo. The wallet team can't edit Argo CD's settings, and a change to Argo CD's settings is reviewed by the platform team. AppProjects (feature 13) fence each team to its own repo.
- **How:**
  - `git subtree split -P wallet` kept each folder's history in its new repo.
  - Renaming kept `platform-config`'s history and the GitHub App installation, and GitHub redirects the old URL.
  - The apps then point at `repoURL: …/wallet-deploy`, `path: .` and `…/inventory-deploy`, `path: overlays/dev`.

### New repos must be added to the GitHub App by hand
- **What happened:** `PUT /user/installations/{id}/repositories/{repo_id}` with the `gh` login returned `403 You do not have permission to modify this app`.
- **Why:** adding a repo to an installation needs the owner's browser session (or a user token from the App's own OAuth flow), not a `gh` CLI token.
- **Now:**
  - Add each new repo at **GitHub → Settings → Applications → argocd-lab-nareshcbit → Configure → Repository access**, then sync.
  - The credential template (`https://github.com/Nareshcbit` prefix) needs no change.
  - `bootstrap/github-app.env` lists every repo in `REPO_URLS`.

## Layout: the enterprise way

### Settings applied from a laptop don't follow Git
- **What happened:** Argo CD's values and the three Application files lived in this repo and went in with `make argocd` / `make apps`. Argo CD never read them, so a change here did nothing until someone ran `make`, and nothing showed who changed Argo CD or when.
- **Now:** three layers.
  - Terraform builds the cluster.
  - `make bootstrap` runs once: it installs Argo CD, creates the repo secrets and the `root` app.
  - `argocd-lab-gitops` holds everything else. `apps/` has one Application each, including `argocd` itself. `argocd/` has Argo CD's values.
  - A feature step is now a commit there, then `make sync`.

### Handing a Helm install over to Argo CD
- **The `argocd` app installs the chart:** the argo-cd chart plus `$values/argocd/*.yaml` (multiple sources: the chart repo, plus a `ref: values` source for this Git repo). `releaseName: argocd` keeps every object name the same as the Helm install.
- **Check first:**
  - Before the first sync, `helm template … | kubectl diff --server-side` against the live install showed one difference: the `argocd-redis-secret-init` hook Job. Argo CD runs Helm hooks as sync hooks.
  - The Job only creates the Redis password if it's missing, so the handover changed nothing that was running.
- **`ServerSideApply=true`:** Argo CD's own CRDs are bigger than the annotation size limit that client-side apply needs.
- **Then:** `make bootstrap` deletes Helm's release record (`sh.helm.release.v1.argocd.*` secrets). The objects stay, and `helm list` stops showing a release someone could `helm upgrade` by mistake.

### The bootstrap must not undo Git's settings
- **Risk:** re-running `helm upgrade` with the small bootstrap values on a running cluster would turn the terminal back off until the next sync of `argocd`.
- **Now:** `scripts/bootstrap.sh` skips the install when `argocd-server` already exists. `bootstrap/values-bootstrap.yaml` repeats only the two base settings (Dex off, `ClusterIP`), so a fresh first sync leaves nothing behind.

### Waiting for a sync: watch `operation`, not health
- `scripts/sync.sh` waits until the controller removes `.operation` from the Application, then reads `status.operationState.phase`. Waiting for `Healthy` hung when a sync failed, because the app stayed `Missing`.

## Logs and terminal (feature 30)

### The Logs tab shows only what the app writes
- **What happened:** the Logs tab looked empty.
- **Why:** it streams the container's stdout/stderr, the same as `kubectl logs`. The echo server logs once at start-up and then once per request, and nothing was calling it.
- **Now:** `make traffic` sends 20 requests to wallet and inventory from a temporary curl pod, so the logs show `"GET / HTTP/1.1" 200` lines.
- **Where:** in the app's tree, click the **pod** (not the Deployment), then open the Logs tab. `role:admin` can read logs; other roles need `logs, get`.

### The web terminal is off by default, and one chart value turns on both halves
- **What it is:** a shell inside a running container, opened from the pod's Terminal tab: the same as `kubectl exec -it <pod> -- sh`, but through Argo CD's login and RBAC.
- **Off by default:** anyone allowed `exec, create` can run commands inside that pod, including production pods.
- **Turning it on:**
  - `configs.cm.exec.enabled: true` (`argocd-lab-gitops/argocd/values-terminal.yaml`).
  - With the Helm chart, that same value also adds `create pods/exec` to the argocd-server ClusterRole. Without it, the setting is on but the server isn't allowed to open the shell.
  - `role:admin` already includes `exec, create`. Other roles need `p, <role>, exec, create, <project>/<app>, allow`.
- **Check:** `make terminal-verify`.

### The terminal needs a shell inside the container
- **What happened:** with exec on, opening a shell in the wallet pod failed with `exec: "sh": executable file not found in $PATH`.
- **Why:** `hashicorp/http-echo` is a single binary with no shell. Argo CD tries `bash`, then `sh`, and finds neither. Distroless and scratch images behave the same way, which is a security plus in production.
- **Now:** wallet and inventory run `busybox:1.37` with `httpd -f -vv` (in `wallet-deploy` and `inventory-deploy`). It returns the same text, logs each request (`url:/`, `response:200`), and has `sh`. `make terminal-verify` checks that a shell opens in both.
- **Other options:**
  - use an image that has a shell;
  - add a shell-capable sidecar;
  - use `kubectl debug` with an ephemeral container (not available from the Argo CD UI).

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
- **Now:** `scripts/sync.sh` (`make sync APP=...`) reads each app's `syncOptions` and puts them in the request.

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

### A Helm upgrade breaks the port-forward
- **What happened:** after a Helm upgrade turned on the terminal, https://localhost:8080 stopped answering, and the port-forward log said `lost connection to pod`.
- **Why:** `kubectl port-forward svc/...` picks one pod when it starts. The upgrade replaced the argocd-server pod, so the tunnel pointed at a pod that no longer existed.
- **Now:** `make argocd-ui` reconnects by itself (a loop around `kubectl port-forward`).

### The port-forward also drops when nothing restarted
- **What happened:** https://localhost:8080 stopped answering twice more, with `lost connection to pod`, while the argocd-server pod had been running for 88 minutes with no restarts.
- **Why:** kubectl 1.30+ (we run 1.37) port-forwards over WebSockets by default, and those connections close when idle or under load.
- **Now:** `make argocd-ui` sets `KUBECTL_PORT_FORWARD_WEBSOCKETS=false` (the older SPDY transport) and reconnects in a loop. An ALB with SSO (a later step) removes the need for a port-forward.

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
