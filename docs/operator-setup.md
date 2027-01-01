# Flux operator setup

## Provision access

1. Install the existing Flux GitHub App on `out-dev/kortexa-gitops` with read-only Contents access. Save its Client ID and full multiline PEM as Actions source secrets `FLUX_APP_CLIENT_ID` and `FLUX_APP_PRIVATE_KEY` in `out-dev/kortexa-config`. [GitHub App authentication](https://fluxcd.io/flux/installation/bootstrap/github/)
2. Give the environment-management App in `kortexa-config` access to the target repository. Review `repositories/kortexa-gitops.yaml` against the existing target settings before deploying. The config workflow applies all configured targets and removes undeclared variables and secrets in each managed environment.
3. Merge the config change, run **Repository environments** on its default branch, and verify both target environments contain `SERVER_NAME`, `SERVER_IPV4`, `SSH_USER`, `SSH_PORT` and the secrets `AZURE_CRED`, `FLUX_APP_CLIENT_ID`, `FLUX_APP_PRIVATE_KEY`. For test, set `SERVER_NAME` to `ubuntu-16gb-nbg1-0` and `SERVER_IPV4` to `157.90.237.186`. For production, set `SERVER_NAME` to `ubuntu-16gb-nbg1-1` and `SERVER_IPV4` to `2.31.150.189`. Restrict both environments to deployments from `main`.
4. Build the updated repository runner image and mount its dedicated SSH identity, verified host entries and read-only kubeconfigs at `/root/.kortexa/kortexa-test.yaml` and `/root/.kortexa/kortexa-production.yaml`. Provide one reachable context per cluster and check the Helm, Flux and kubectl clients in the container. The selected host must allow noninteractive `sudo -n k3s kubectl`. [Runner setup](../local-runner/README.md)

## Migrate existing installations before switching the roots

1. As a **separate first change on main**, set `spec.prune: false` on each existing root Flux Kustomization in its `sync.yaml`. Keep the old manifests referenced. Verify the live root on each previously bootstrapped server has applied this commit and reports `spec.prune: false`. Use the verified server's `sudo -n k3s kubectl -n flux-system get kustomization flux-system -o yaml`. A fresh cluster has no previous inventory.
2. For the adoption commit, include the new roots with this temporary entry under `spec` of the shared FluxInstance. It keeps pruning disabled as the operator takes ownership of the generated root.

```yaml
kustomize:
  patches:
    - target:
        kind: Kustomization
        name: flux-system
      patch: |-
        - op: add
          path: /spec/prune
          value: false
```

3. Dispatch the new bootstrap on each existing server. Verify the instance is Ready and the source-controller, kustomize-controller and helm-controller deployments are Available, the namespace and CRDs retain their UIDs, and the root's `status.inventory.entries` contains the instance and intended workloads. Confirm the former namespace, controller and CRD entries have left the root inventory. Then remove the temporary patch on main and verify both roots reconcile with pruning enabled.

## Roll out and verify

1. On **Set up Flux**, select `main` and dispatch to `ubuntu-16gb-nbg1-0` (test). The workflow checks SSH identity and matches the cluster UID to one runner context. Helm installs Flux Operator, and the instance installs Flux 2.10.1 and syncs the selected cluster root. On the verified server, run `sudo -n k3s kubectl -n flux-system rollout status deployment/helm-controller --timeout=5m` to confirm the Helm controller is available.
2. Verify the final log records the selected server and the workflow commit on main (normally `refs/heads/main@sha1:<workflow commit>`). Repeat on test, then dispatch twice to `ubuntu-16gb-nbg1-1` (production). If main advances, dispatch from the new commit.
3. For diagnosis inspect the selected cluster's FluxInstance, GitRepository and Kustomization Ready conditions. A failed fetch calls for checking App installation access and the PEM. A failed apply calls for inspecting the selected cluster root.
4. To rotate the PEM, update the source secret in `kortexa-config`, redeploy its environments, then bootstrap and verify both servers before revoking the old key. For upgrades, change the Helm chart pin in the bootstrap script and the Flux distribution pin in the shared instance as appropriate, check Kubernetes compatibility, and verify test before production.

## Application handoff

The hello-world chart under `charts/hello-world/` serves `Hello world, I'm alive!` at `http://hw-test.kortexa.eu/` in test and `http://hw.kortexa.eu/` in production.

1. Define the Flux HelmRelease in `workloads/apps/hello-world/base/`. It installs the chart into each cluster's `default` namespace. Use `workloads/infrastructure/` for releases of shared cluster services.
2. Set each ingress hostname in `workloads/apps/hello-world/overlays/<environment>/values.yaml`. Each cluster lists its own overlay under `resources` in `clusters/<environment>/kustomization.yaml`.
3. Point each DNS name at its cluster's ingress controller and ensure the controller accepts HTTP on port 80. If the controller requires an explicit IngressClass, set `spec.values.ingress.className` in that cluster's overlay.
4. Merge the chart and release to `main`. Flux polls Git every minute. Run these commands in Bash inside the runner after the root has picked up the merge.

```bash
# Select the test cluster for these checks.
export KUBECONFIG=/root/.kortexa/kortexa-test.yaml
# Check the Ready condition and compare the applied revision with the merged commit.
flux get kustomizations flux-system -n flux-system
# Wait for Helm to finish installing the release.
kubectl -n flux-system wait helmrelease/hello-world --for=condition=Ready --timeout=5m
# Check that the application pod completed its rollout.
kubectl -n default rollout status deployment/hello-world --timeout=5m
# Inspect the hostname and address published for the application.
kubectl -n default get ingress hello-world
```

Repeat the cluster checks with `KUBECONFIG=/root/.kortexa/kortexa-production.yaml`. From a client with access to both ingress endpoints, request each greeting.

```bash
# Read the greeting through the test hostname.
curl --fail --show-error http://hw-test.kortexa.eu/
# Read the greeting through the production hostname.
curl --fail --show-error http://hw.kortexa.eu/
```

For a second release, change `spec.values.message` in the test overlay and merge to `main`. Check the applied revision, rollout and HTTP response again. To roll back the greeting, revert that values change in Git. Chart template edits also trigger a Helm upgrade because the release tracks Git revisions.

## Publish the OIDC documents

Each Flux root deploys nginx in the default namespace to serve its cluster's public discovery document and JWKS. The corresponding Hetzner load balancer terminates HTTPS and forwards requests to Traefik.

| Stage | Issuer host | Load balancer shared with | Deployment |
| --- | --- | --- | --- |
| test | `oidc-test.kortexa.eu` | `hw-test.kortexa.eu` | `test-oidc` |
| production | `oidc.kortexa.eu` | `hw.kortexa.eu` | `production-oidc` |

1. Run the [k3s OIDC export workflow](https://github.com/out-dev/kortexa-cluster/blob/main/docs/operator-setup.md#configure-and-export-k3s-oidc) for the selected stage after initial setup and after each signing key rotation.
2. Copy `openid-configuration-<stage>.json` and `jwks-<stage>.json` from `/root/.kortexa` on the cluster runner to `workloads/infrastructure/oidc/<stage>/`. Merge both public documents together so the generated ConfigMap rolls out the pair.
3. Point the issuer host's DNS A record to that stage's HTTPS load balancer IPv4 address.
4. After Flux reconciles the commit, verify the stage's Deployment is Ready. Request `/.well-known/openid-configuration` and `/openid/v1/jwks` over HTTPS on the issuer host. Verify both return HTTP 200 with `Content-Type: application/json`, discovery names the exact HTTPS issuer and JWKS URL, and the published keys match the stage's export.

## Verify External Secrets Operator

Production scopes External Secrets Operator to the default namespace. Test watches multiple namespaces and enables ClusterSecretStore reconciliation. On the selected cluster context, run `kubectl -n flux-system get helmrelease external-secrets` and verify Ready is True. Run `kubectl -n external-secrets rollout status deployment/external-secrets` to verify the controller rollout.

## Verify Key Vault sync

Each cluster creates its own ServiceAccount named `default/azure-reader`. Configure each managed identity's federated credential with its cluster issuer, subject `system:serviceaccount:default:azure-reader` and audience `api://AzureADTokenExchange`. Each identity needs list and get access to secrets in its own vault.

| Cluster | Issuer | Managed identity | Key Vault | Kubernetes Secret in default |
| --- | --- | --- | --- | --- |
| test | https://oidc-test.kortexa.eu | msi-ubuntu-16gb-nbg1-0 | kv-kortexa-test-a70f7e40 | test-key-vault |
| production | https://oidc.kortexa.eu | msi-ubuntu-16gb-nbg1-1 | kv-kortexa-prod-55d4dc4b | production-key-vault |

On each cluster context, run `kubectl -n default get secretstore,externalsecret` and verify both resources report Ready. The operator syncs every vault secret into the indicated Kubernetes Secret every 15 minutes. Read access to that Secret grants access to all its values.

## Test PostgreSQL and pgAdmin

1. The rollout expects four existing entries in the test vault. `postgres-admin-username` must contain `postgres`, and `postgres-admin-password` supplies its database password. Both the bootstrap database owner and the superuser are `postgres`, so both credential references must point to `kortexa-pg-superuser`. Its `cnpg.io/reload` label lets CloudNativePG observe password rotations. `pgadmin-admin-email` and `pgadmin-admin-password` initialize the separate pgAdmin web account. The deployment reads the entries using the existing federated identity. The aggregate sync described above also includes these entries.
2. Point `pgadmin-test.kortexa.eu` at the same HTTPS load balancer as `hw-test.kortexa.eu`. Check the certificate covers the hostname. PostgreSQL listens inside the cluster at `kortexa-pg-rw.cloud-native-pg.svc:5432`.
3. Check `kubectl -n flux-system get kustomizations` on test. The database waits for its credential sync and CloudNativePG Helm release. pgAdmin waits for its own credential sync. Inspect `kubectl -n cloud-native-pg get externalsecret,clusters.postgresql.cnpg.io,pvc,pods` and verify readiness and bound volumes.
4. Open [test pgAdmin](https://pgadmin-test.kortexa.eu), sign in with the web account, select **Servers → kortexa-pg**, and enter the database password when prompted. Use the Query Tool on the maintenance database to run `SELECT current_user` and `SELECT datname FROM pg_database ORDER BY datname`. Expect `postgres` as the user and exactly `postgres`, `template0`, and `template1` on first install. Application databases and migrations are added by later releases.
5. Before handing over an empty test server, verify a disposable committed table and row survive replacement of the primary pod, then drop the table. Verify pgAdmin retains its login and server registration after restarting its deployment. Each workload uses its own node-local volume. Loss of the server can lose both volumes.
6. External Secrets refreshes the database credentials every 15 minutes. For pgAdmin, the container reads its bootstrap login on first initialization. Rotate an existing web account through pgAdmin and coordinate its vault entry separately.

## Production PostgreSQL

Flux installs the operator and waits for the production vault credential sync before creating `kortexa-pg` in `cloud-native-pg`. Set `postgres-admin-username` to `postgres` in the production vault. Both credential references use `kortexa-pg-superuser` and its synced `postgres-admin-password`.

Verify that the production Flux Kustomizations for the operator, store, credentials and database are ready. Check that the cluster has one ready primary and the 10 GiB local-path claim is bound. From inside production, verify password authentication to `kortexa-pg-rw.cloud-native-pg.svc:5432` and run `SELECT current_user, pg_is_in_recovery()`. Expect `postgres` and `false`. This single-node configuration stores data locally and has no configured backup.

Open [production pgAdmin](https://pgadmin.kortexa.eu) using the production pgAdmin email and password. Select **Servers > kortexa-pg** and enter the production database password.

## Test Keycloak

1. Before merging the rollout, manually create these entries in the test vault `kv-kortexa-test-a70f7e40`. Supply raw values and generate independent passwords.

   | Secret name | Value |
   | --- | --- |
   | `keycloak-db-password` | Password for the dedicated PostgreSQL login `keycloak`. |
   | `keycloak-bootstrap-admin-username` | Username for the temporary first administrator. |
   | `keycloak-bootstrap-admin-password` | Password for that administrator. |

2. Point `iam-test.kortexa.eu` at the test HTTPS load balancer and confirm its certificate covers the hostname. Use the existing TLS termination and Traefik routing configuration.
3. After Flux reads the change from main, check `flux get kustomizations` on the test server. Confirm `test-keycloak` is Ready and `kubectl -n keycloak rollout status deployment/keycloak` succeeds.
4. Fetch `https://iam-test.kortexa.eu/realms/master/.well-known/openid-configuration` over trusted HTTPS. Verify its issuer is exactly `https://iam-test.kortexa.eu/realms/master`. Sign in at `https://iam-test.kortexa.eu/admin/`, create and verify a permanent administrator, then remove the temporary account. Changing the bootstrap password in the vault does not rotate an existing account.
5. After a namespace move, confirm the previous Keycloak Deployment, Service, Ingress and admin ExternalSecret have been pruned from cloud-native-pg. Verify an existing account can still sign in. The CloudNativePG Database resource and the role password Secret stay in cloud-native-pg. The application reads its own copy of the credentials in the keycloak namespace.
6. For database password rotation, update the vault entry, wait for the ExternalSecret to refresh and the CloudNativePG role to reconcile, then restart the Keycloak deployment and repeat the discovery and sign-in checks.

## Production Keycloak

1. Confirm production PostgreSQL is Ready. Use the production mapping in `kortexa-config` to provision `keycloak-db-password`, `keycloak-bootstrap-admin-username` and `keycloak-bootstrap-admin-password` in `kv-kortexa-prod-55d4dc4b`. Use independent production credentials.
2. Verify that `iam.kortexa.eu` points to the production HTTPS load balancer and its certificate covers the hostname. Schedule downtime for upgrades because the single replica uses Recreate. Verify a recoverable database backup before schema upgrades.
3. After merging to main, run `flux get kustomizations` on production. Check that `production-pg-postgres-auth`, `production-pg-database` and `production-keycloak` are Ready at the new revision. Confirm `kubectl -n keycloak rollout status deployment/keycloak` succeeds.
4. Verify that `https://iam.kortexa.eu/realms/master/.well-known/openid-configuration` returns the issuer `https://iam.kortexa.eu/realms/master`. Sign in at `https://iam.kortexa.eu/admin/`, create and verify a permanent administrator, then delete the temporary account. Bootstrap credentials only initialize the account.
5. For database password rotation, wait for both `keycloak-db` ExternalSecrets in `cloud-native-pg` and `keycloak` to sync and the PostgreSQL role to reconcile before restarting Keycloak. Repeat the issuer and login checks.

## Kortexa Keycloak themes

The [Keycloak image](../workloads/apps/keycloak/image/Dockerfile) installs `themes/kortexa/` under `/opt/keycloak/themes/` on Keycloak 26.8.4. The login and admin themes inherit `keycloak.v2`. The build copies the login wordmark and illustration into the admin resources as well. The admin script selects PatternFly's dark styles independently of the browser preference. Keep the existing `start` arguments and production cache defaults. No provider JAR or realm import is needed.

### Publish the image

When changing CSS or JavaScript, increment the file's `?v=` value in the [login](../workloads/apps/keycloak/image/themes/kortexa/login/theme.properties) or [admin](../workloads/apps/keycloak/image/themes/kortexa/admin/theme.properties) theme properties so returning browsers fetch the update.

Merge the theme files to `main` before updating the image pins. From a clean checkout of that revision, use Docker Buildx with GHCR package write access. Run in Bash at the repository root.

```bash
# Authenticate with a package writer and enter the token at the password prompt.
docker login ghcr.io -u YOUR_GITHUB_LOGIN
# Identify the committed theme sources.
revision=$(git rev-parse HEAD)
# Use a commit-specific tag for the private Keycloak package.
image="ghcr.io/out-dev/kortexa-keycloak:sha-$revision"
# Publish both platforms together, including ARM64 for the two k3s servers.
docker buildx build --platform linux/amd64,linux/arm64 --push --tag "$image" \
  --annotation index,manifest:org.opencontainers.image.source=https://github.com/out-dev/kortexa-gitops \
  --label org.opencontainers.image.source=https://github.com/out-dev/kortexa-gitops \
  --label "org.opencontainers.image.revision=$revision" workloads/apps/keycloak/image
# Record the top-level index digest and verify both platforms.
docker buildx imagetools inspect "$image"
```

### Roll out the image

Complete these steps in test before repeating them in production. Promote the same index digest without rebuilding. Schedule a brief login interruption for each single-replica `Recreate` rollout.

1. Verify the private package grants read access to the existing GHCR account. Each stage's vault supplies `ghcr-rw-username` and `ghcr-rw-token`. On first installation, enable the `../registry` component in `workloads/apps/keycloak/<stage>/kustomization.yaml` and merge to `main` first. Wait for `kubectl -n keycloak get externalsecret keycloak-registry` to report Ready. External Secrets creates the namespace-local pull secret. Keep its values out of Git.
2. Set the `images` digest in the same Kustomization to the published `sha256:…` index. The image override maps `quay.io/keycloak/keycloak` to `ghcr.io/out-dev/kortexa-keycloak`. The Deployment must reference `keycloak-registry` under `imagePullSecrets`. Render both cluster roots and both Keycloak directories with `kubectl kustomize`. Confirm only the intended stage changes, then merge to `main`.
3. On the selected runner context, check that `flux get kustomizations` shows `flux-system` and `test-keycloak` or `production-keycloak` Ready at the merged revision. Run `kubectl -n keycloak rollout status deployment/keycloak` and `kubectl -n keycloak get pods -l app=keycloak -o custom-columns=NAME:.metadata.name,READY:.status.containerStatuses[*].ready,IMAGE:.spec.containers[*].image`. Verify every replica is Ready and uses the selected digest. Repeat the issuer check for that stage.

### Verify the Kortexa admin theme

The image sets `KC_SPI_THEME__DEFAULT=kortexa` for existing and new realms. Realm-specific settings take precedence.

1. Sign in at `/admin/master/console/` on the selected host. Open **Manage realms** and check **Realm settings → Themes → Admin theme** for every realm, including `master`.
2. Leave the default or **kortexa** selected. For any other selection, record the realm and previous value, choose **kortexa** and click **Save**. Leave the other theme settings unchanged.
3. Open `/admin/<realm>/console/` directly for each realm with an authorized account. Switching realms inside the master console keeps the original console's theme. Verify the Kortexa wordmark, welcome panel, realm navigation, a table and a settings form. Check that the stylesheet, script and images load without errors.

For rollback, restore any recorded **Admin theme** selections before reverting the image digest. To temporarily use the stock console on the themed image, select **keycloak.v2** and reload the realm's console.

### Enable the Kortexa login theme

The image default covers native administrator sign-in on `master` and every realm without an explicit login theme. The account, email and welcome directories inherit the original Keycloak parents. Check the parent names again on Keycloak upgrades. Verify both the native login and the application login in test before promoting to production.

1. Open the [test Admin Console](https://iam-test.kortexa.eu/admin/) or [production Admin Console](https://iam.kortexa.eu/admin/) in a private window. Check the wordmark, artwork, password toggle and form before signing in. Check that the console scripts and account console still load.
2. Switch to **kortexa**. Leave the **master** login settings unchanged.
3. Check **Realm settings → Themes → Login theme**. Both the default selection and **kortexa** use the branded sign-in. Only change an explicit override when intended. Choose **keycloak.v2** to force stock login on a realm.
4. In a private browser window, sign in to the [test account console](https://iam-test.kortexa.eu/realms/kortexa/account/) on test or [Outline](https://know.kortexa.eu) on production. Confirm the Kortexa logo and styling appear. Complete sign-in, including any configured MFA, and verify the redirect back to the selected application.

If `kortexa` is missing from the list, confirm every Keycloak replica is running the published image digest. If only one application still shows another theme, check its client-level **Login theme** override. Keep production caching enabled.

To undo activation, select the previous **Login theme** in the same realm and click **Save**. Do this before removing the themed image. If an image rollback is also needed, revert the affected stage's image change through `main` and repeat the rollout checks.

## Kortexa CMS

Follow these steps for test first, then production. All changes to the chosen stage go through GitOps main. Leave the other stage untouched. Flux reconciles each cluster independently.

| Stage | Host | Vault |
| --- | --- | --- |
| test | cms-test.kortexa.eu | kv-kortexa-test-a70f7e40 |
| production | cms.kortexa.eu, kortexa.eu | kv-kortexa-prod-55d4dc4b |

### Prepare credentials and storage

1. Publish the [CMS image](https://github.com/out-dev/kortexa-cms/blob/main/docs/deployment.md) and retain the verified index digest. Check node architecture, local-path capacity for the 10 GiB claim, the existing database volume and backups. Verify the trusted Traefik source range for CMS_PROXY_NETWORK. The base assumes the K3s pod network 10.42.0.0/16. Confirm HTTPS forwarding and restrict proxy trust to the ingress path.
2. In kortexa-config, set KORTEXA_CMS_DB_PASSWORD in the selected vault environment. Set GHCR_RW_USERNAME and GHCR_RW_TOKEN once under repository Actions secrets. Avoid same-name environment overrides. Pulls require only read:packages and package read access. Sync each vault separately after rotation. Verify kortexa-cms-db-password, ghcr-rw-username and ghcr-rw-token without printing values.
3. In workloads/infrastructure/postgres/<stage>, uncomment the components blocks in the store, postgres-auth and database kustomizations. Render all three before merge. The patches allow the CMS namespace to use the store, synchronize the login password and append the kortexa_cms role alongside Keycloak. Restrict permission to create ExternalSecrets in this namespace because the store reads the shared vault.
4. After merge check that the stage's pg-store, pg-postgres-auth and pg-database Flux objects are Ready. Confirm the login exists. Resolve any missing secret before continuing.

### Install privately with AutoSetup

1. Set KORTEXA_CMS_ADMIN_USERNAME, KORTEXA_CMS_ADMIN_EMAIL and KORTEXA_CMS_ADMIN_PASSWORD in the chosen vault environment of kortexa-config. Use a strong password with uppercase and lowercase letters, digits and symbols. Run vault sync for that stage before starting. Never commit credentials.
2. In workloads/apps/kortexa-cms/<stage>/kustomization.yaml pin the published index digest and select only the ./bootstrap component for a new Default tenant. Enable the kortexa-cms.yaml entry in the cluster root. Render both paths and confirm there is no CMS Ingress. Merge and wait for Flux.
3. The startup probe requests /Admin to trigger Orchard AutoSetup. The Blank recipe installs Kortexa CMS in PostgreSQL for Default only. Confirm successful provisioning, then check /Admin redirects to login. The root can return 404 until a homepage is published.

```bash
# Confirm the current cluster before accessing the installation.
kubectl config current-context
# Check database provisioning and storage.
kubectl -n cloud-native-pg get database kortexa-cms
# Check readiness without revealing secret values.
kubectl -n kortexa-cms get externalsecret,pvc,pod,service
# Check the tenant state before retiring the temporary credentials.
kubectl -n kortexa-cms exec deployment/kortexa-cms -- cat App_Data/tenants.json
```

If Default is not Running, keep ingress disabled, investigate the deployment and check the vault mappings. Never wipe an existing volume or database to rerun setup. The test bootstrap uses the Kortexa table prefix to preserve partial tables from the original failed installation. Orchard persists this prefix in the tenant settings after setup.

### Publish and upgrade

After setup, verify DNS and HTTPS certificate coverage. Replace ./bootstrap with ./public in a separate release. The public component guards against missing tenant state and enables Traefik. Flux prunes the temporary administrator ExternalSecret and its owned Secret. Verify the replacement pod, absence of cms-bootstrap, HTTPS /Admin login, both health endpoints and media persistence. Configure the canonical HTTPS URL in Orchard. Use Orchard account management for password changes. Keep only ./public for upgrades.

Use the same tested digest in production. For later releases change only the digest. Allow for downtime during Recreate. Back up PostgreSQL and App_Data together before migration. Follow the [recovery guide](https://github.com/out-dev/kortexa-cms/blob/main/docs/operations.md) if rollback requires restoring state. The namespace, database and PVC are protected from Flux pruning. A node failure still requires off-node backups.

### Kortexa website database

Verify test before production. After Flux reconciles the CMS in each cluster, check that `kubectl -n cloud-native-pg get database kortexa-website` reports `APPLIED=true`. Create the website tenant manually in Orchard using PostgreSQL at `kortexa-pg-rw.cloud-native-pg.svc:5432`, database `kortexa_website`, login `kortexa_cms` and the environment's CMS database password from Key Vault. Leave the table prefix empty because the website has its own database.

In production, set the website tenant's host to `kortexa.eu` and leave its URL prefix empty. Both production hosts share the CMS service. Orchard selects the tenant by hostname. Verify that DNS for both names points to the production load balancer and its certificate covers the apex domain as well as `cms.kortexa.eu`. After Flux reconciles, check `/health/ready` over HTTPS on both hosts, verify the website at `https://kortexa.eu/` and confirm that `https://cms.kortexa.eu/Admin` still opens the Default tenant's admin login.

### Orchard tenant removal

After Flux reconciles each CMS deployment, sign in as an administrator on Default and open **Multi-Tenancy → Tenants**. Verify that Remove is available for a disabled or uninitialized tenant. Disable a running tenant before removing it.

## Outline

Only production runs Outline. Prepare the production client and vault before enabling Outline on `main`. A missing database password can block the shared PostgreSQL credentials reconciliation.

| Stage | Site | Keycloak issuer | GitHub environment in kortexa-config |
| --- | --- | --- | --- |
| Production | https://know.kortexa.eu | https://iam.kortexa.eu/realms/kortexa | `kv-kortexa-prod-55d4dc4b` |

1. Point `know.kortexa.eu` to the production HTTPS load balancer. Verify certificates, HTTP redirects and WebSocket forwarding to Traefik. Restrict direct HTTP access to the load balancer because the middleware sets the forwarded protocol to HTTPS.
2. Create or select the `kortexa` realm in production Keycloak. If using another realm, update `OIDC_ISSUER_URL` in the production Outline overlay. Verify discovery at the issuer's `/.well-known/openid-configuration` from the cluster. Add a confidential OpenID Connect client named `outline` with client authentication and standard flow enabled. Allow only the redirect URI `https://know.kortexa.eu/auth/oidc.callback`. Provide profile and verified email claims. Restrict access to the intended administrator until workspace setup is complete.
3. Configure the following GitHub environment secrets for the production vault. Merge the mappings in kortexa-config and run **Run - Sync Azure Key Vault secrets** for the production environment. Verify all four keys exist without printing their values.

| GitHub secret | Azure Key Vault key | Source |
| --- | --- | --- |
| `OUTLINE_DB_PASSWORD` | `outline-db-password` | New random PostgreSQL password |
| `OUTLINE_SECRET_KEY` | `outline-secret-key` | Stable 32-byte encryption key encoded as 64 hex characters |
| `OUTLINE_UTILS_SECRET` | `outline-utils-secret` | Independent random key |
| `OUTLINE_OIDC_CLIENT_SECRET` | `outline-oidc-client-secret` | Client secret from Keycloak |

Run `openssl rand -hex 32` independently for each of the first three values. Preserve the encryption key securely for recovery. Losing or replacing it can make encrypted data unreadable. Redis listens only on pod loopback. No separate Redis password or SMTP credentials are required for this sign-in setup. Email delivery is unconfigured.

### Verify Outline

Check available node capacity for the 10 GiB upload claim, 1 GiB Redis claim and growth in the shared PostgreSQL volume. Render both cluster roots and the production Outline overlay with `kubectl kustomize`. After merging, select the production cluster context.

```bash
# Confirm Flux applied the intended revision and all dependencies are ready.
kubectl -n flux-system get kustomizations production-pg-database production-keycloak production-outline
# Check the role credentials and database reconciliation.
kubectl -n cloud-native-pg get externalsecret/outline-db database/outline
# Confirm secret sync, both bound claims, both ready containers and the ingress.
kubectl -n outline get externalsecret,pvc,pod,service,ingress
```

Check that `/_health` returns HTTP 200 and `OK` over the public HTTPS hostname. Sign in with the intended Keycloak administrator for the workspace, confirm administrator access, then allow the intended users. Verify collaborative editing in two sessions and reopen a document with an attachment after a controlled restart.

Keep one replica with Recreate updates. Plan downtime for upgrades and restart the deployment after credential changes have synchronized. Before migrations, back up PostgreSQL and uploads together off-node, preserve Redis queue data and test recovery with the original keys. Flux prune protection on the namespace, database and claims does not protect against node loss.

### Verify retirement on test

After the merge, select the test cluster context. Confirm `flux-system`, `test-pg-store`, `test-pg-postgres-auth` and `test-pg-database` are Ready at the merged revision. Check that `test-outline` is absent from Flux, that the `outline` namespace has no deployment, pods, service, ingress or ExternalSecret left, and that `externalsecret/outline-db` is absent from `cloud-native-pg`.

Flux leaves the namespace, both storage claims and `database/outline` in place. Removing the managed role declaration does not revoke an existing PostgreSQL login. Keep recovery keys secure. Review the old test login, Keycloak client and DNS record separately.

## Cognee

Each cluster runs the [Cognee REST API](https://docs.cognee.ai/api-reference/introduction) on port 8000. Files, SQLite, LanceDB and the Ladybug graph live under `/cognee-storage` on a 10 GiB local-path claim. Keep one replica with `Recreate` so two pods never write to the same embedded databases. The `pg-store` dependency provides access to Key Vault. Cognee needs no PostgreSQL login.

| Stage | Node | Vault | Flux Kustomization |
| --- | --- | --- | --- |
| test | `ubuntu-16gb-nbg1-0` | `kv-kortexa-test-a70f7e40` | `test-cognee` |
| production | `ubuntu-16gb-nbg1-1` | `kv-kortexa-prod-55d4dc4b` | `production-cognee` |

1. Verify node capacity for the claim, image and up to 4 GiB of pod memory. Check network policy enforcement, cluster DNS and outbound HTTPS to the Azure OpenAI resource and `openaipublic.blob.core.windows.net` for the first tokenizer download. The egress policy allows public IPv4 HTTPS. Private endpoints need a separate network and policy review.
2. [Verify the Foundry deployments](https://github.com/out-dev/kortexa-cluster/blob/main/docs/workload-runbook.md#verify-cognee-models). Match the bootstrap `foundry.openai_endpoint` to the stage's `cognee-foundry` ConfigMap. Cognee uses `text-embedding-3-large` with 3072 dimensions. Reindex any existing data embedded with another model or dimension before cutover. The same account serves `gpt-6.2-sol` for structured extraction and chat within the EU data zone. Both requests use API version `2024-10-21`. Azure receives input for chat and embeddings. Follow the [vault mappings](https://github.com/out-dev/kortexa-config/blob/main/README.md#cognee-credentials) and run **Run - Sync Azure Key Vault secrets** for the selected vault before enabling its Flux entry.
3. Both roots reconcile from `main`. For a staged rollout, merge the shared files, test store and test root first. Merge the production store and root after the test checks pass. Merging both roots together activates both stages together.
4. Select only the intended kubeconfig. Use `stage=production` for the production checks. Verify the node and confirm both Kustomizations are Ready at the intended Git revision.

```bash
# Select the stage matching the current kubeconfig.
stage=test
# Check the node against the table before accessing the application.
kubectl get nodes
# Inspect the shared vault store and Cognee reconciliation status.
kubectl -n flux-system get kustomizations "$stage-pg-store" "$stage-cognee"
# Wait for the selected vault to supply the required settings.
kubectl -n cognee wait --for=condition=Ready externalsecret/cognee --timeout=5m
# Wait for the database migrations and startup probe to finish.
kubectl -n cognee rollout status deployment/cognee --timeout=15m
# Verify a bound claim, one ready pod, a ClusterIP service and the isolation policy.
kubectl -n cognee get pvc,pod,service,networkpolicy
# Keep the tunnel bound to this workstation's loopback interface.
kubectl -n cognee port-forward --address 127.0.0.1 service/cognee 8000:8000
```

In another terminal, confirm `GET http://127.0.0.1:8000/health` returns 200 and anonymous `GET /api/v1/datasets` returns 401. Call `GET /health/detailed` once and check that all components are healthy. This makes billable model requests. Kubernetes probes use the local health check only.

Open [the private API docs](http://127.0.0.1:8000/docs) through the tunnel. Register a regular account with email and a unique password at `POST /api/v1/auth/register`. Use the email as `username` in the login form at `POST /api/v1/auth/login`. Confirm a signed-in dataset request succeeds. For automation, create a named key at `POST /api/v1/auth/api-keys`, store the returned key immediately in a password manager and use the `X-Api-Key` header. Verify a non-sensitive test entry can be remembered and recalled after a pod restart. Reconnect the tunnel after restart.

Restrict Kubernetes port-forward permissions to trusted operators. Register regular accounts through the tunnel separately in each stage. Close the tunnel when finished. Reserve the administrator email for startup.

### Cognee administrator

In [kortexa-config](https://github.com/out-dev/kortexa-config/blob/main/README.md#cognee-credentials), set `COGNEE_DEFAULT_USER_EMAIL` and `COGNEE_DEFAULT_USER_PASSWORD` as environment secrets for the selected vault in the table above. Use an unregistered email and a strong password unique to that environment. Run **Run - Sync Azure Key Vault secrets** for test first. Check that both mappings succeeded before proceeding.

The `cognee` ExternalSecret reads `cognee-default-user-email` and `cognee-default-user-password`. The API alone receives `DEFAULT_USER_EMAIL` and `DEFAULT_USER_PASSWORD` through its existing Secret reference. On first startup Cognee provisions the built-in superuser. For an existing deployment, wait for the next successful refresh after the sync, then restart the API once. The restart briefly interrupts the API.

```bash
# Check the node against the selected environment before restarting anything.
kubectl get nodes
# Confirm the last successful refresh is later than the vault sync and Ready is True.
kubectl -n cognee get externalsecret cognee -o 'custom-columns=REFRESH:.status.refreshTime,READY:.status.conditions[?(@.type=="Ready")].status'
# List only the generated key names and verify both DEFAULT_USER entries are present.
kubectl -n cognee get secret cognee -o go-template='{{range $key, $_ := .data}}{{println $key}}{{end}}'
# Restart the API to load the synchronized environment.
kubectl -n cognee rollout restart deployment/cognee
# Wait for the new pod to pass its readiness check.
kubectl -n cognee rollout status deployment/cognee --timeout=15m
```

Verify sign-in on the test site before repeating the procedure for production. [Cognee initializes the password once](https://docs.cognee.ai/setup-configuration/security#default-user-credentials). A new secret value cannot overwrite an existing password, rename an account or promote a registered user. For password changes, sign in and use `PATCH /api/v1/users/me` through the private API. Update the recovery credentials in the selected vault environment afterwards.

### Cognee web UI

Open [knowledge-test.kortexa.eu](https://knowledge-test.kortexa.eu/local-login) for test or [knowledge.kortexa.eu](https://knowledge.kortexa.eu/local-login) for production. Replace both development examples in the login form with the email and password for the selected environment. Cognee handles login directly. The public registration link cannot create accounts.

The `ui` component uses the same release as the API. The browser sends requests to its own HTTPS origin. Traefik routes selected paths to the API and all other requests to the UI. Keep registration, password recovery, Swagger, OpenAPI and detailed health private. Never route the entire `/api/v1` or `/api/v1/auth` prefix to the backend. Only Traefik may reach either service. The UI can resolve DNS and reach its own balancer on HTTPS for server-side requests. Keep `SITE_HOST` and `BALANCER_CIDR` aligned with DNS and the TLS listener. The API restarts when enabling secure cookies.

Check Flux readiness, HTTP redirection, TLS and the login form after each rollout. Confirm `/api/runtime-config` reports the correct HTTPS origin, `/api/v1/datasets` requires authentication and an empty POST to `/api/v1/auth/register` cannot reach Cognee. Verify `/health/detailed` and `/openapi.json` are unavailable publicly. Verify an unrelated pod cannot reach `cognee.cognee.svc:8000`. To withdraw the site, remove its `../ui` component and `cognee-site` generator together and reconcile the stage. Private access and the data volume remain available.

### Cognee maintenance

After a vault change, check the ExternalSecret refresh time and restart the deployment to pick up the new environment. Before upgrades, stop writes and take a consistent offline backup of the entire claim, preserving the signing secret separately. Flux skips pruning the namespace and PVC. Node loss or PVC deletion can still destroy local data. Verify recovery on isolated storage with the original image and embedding model before changing production. Changing embedding models requires reindexing.

## Kagent, Agentgateway and SkillHub

Both cluster roots follow `main`. Merging the rollout enables both environments. Check the test cluster first, then repeat every check on production with its own kubeconfig and vault.

| Application | Test | Production | Login for `kortexa_admin` |
| --- | --- | --- | --- |
| Kagent | [agents-test](https://agents-test.kortexa.eu/) | [agents](https://agents.kortexa.eu/) | Traefik Basic Auth with `kagent-admin-password` |
| Agentgateway | [agentsgate-test](https://agentsgate-test.kortexa.eu/ui/) | [agentsgate](https://agentsgate.kortexa.eu/ui/) | Gateway Basic Auth with `agentgateway-admin-password` |
| SkillHub | [skills-test](https://skills-test.kortexa.eu/) | [skills](https://skills.kortexa.eu/) | Local account initialized with `skillhub-admin-password` |

### Before merging

1. Confirm the selected node is `ubuntu-16gb-nbg1-0` for test or `ubuntu-16gb-nbg1-1` for production. Verify the three hostnames reach that stage's HTTPS balancer, HTTP redirects to HTTPS, and the [ingress firewall](https://github.com/out-dev/kortexa-cluster/blob/main/docs/workload-runbook.md#verify-the-ingress-firewall) prevents direct node access. Keep the network policy controller enabled.
2. Verify the stage's Foundry deployment `gpt-6.2-sol`, the shared PostgreSQL cluster and available storage. SkillHub requests an additional 10 GiB local file volume and 2 GiB Redis volume. Check free disk and memory on the node before enabling the scanner.
3. Sync the [eleven mappings](https://github.com/out-dev/kortexa-config/blob/main/README.md#kagent-agentgateway-and-skillhub) in each stage. Verify the vault jobs completed and the entries are enabled. Missing database passwords can block the shared PostgreSQL reconciliation. Never paste passwords or API keys into Git, command arguments or logs.

### Reconciliation and login checks

1. Check the applied Flux revision and the stage's `pg-store`, `pg-postgres-auth` and `pg-database` Kustomizations. Verify the ExternalSecrets are Ready, the three managed roles have reconciled and each Database in `cloud-native-pg` reports `status.applied=true`. Each database and owner shares its application name. The applications run their own migrations.
2. Verify the stage's `agentgateway`, `kagent-prerequisites`, `kagent`, `skillhub-prerequisites` and `skillhub` Kustomizations are Ready. Check Helm releases `kagent-crds`, `kagent` and `skillhub` in `flux-system`. Confirm the pods, including `kortexa-chat`, and the SkillHub volumes are ready.
3. Check Kagent and the Agentgateway UI in a fresh browser session. Expect an authentication challenge before any application content. Verify `admin` fails and `kortexa_admin` succeeds with each application's own password. Traefik protects Kagent's UI and strips the Basic header. The UI shares a single application identity, so restrict access to trusted operators. The controller service stays internal. Keycloak is not required.
4. On the Agentgateway host, verify anonymous requests to `/api/config` and `/v1/models` return 401. Use a secure API client with `agentgateway-client-api-key` as a bearer token to list models. This token must not grant UI access. Keep `agentgateway-kagent-api-key` for Kagent. Send a short prompt to `kortexa-chat` in Kagent and confirm a reply from Foundry. This uses billable model capacity.
5. In SkillHub, sign in, confirm administrator access and disabled self-registration, then upload and scan a harmless test skill. Verify the download after a controlled restart in test. The initial local password is applied only on account creation. Change it in SkillHub after first login and set a monitored address on the administrator account before relying on email recovery.

### Maintenance and recovery

Kagent uses the [0.10.7 chart](https://github.com/kagent-dev/kagent/tree/v0.10.7/helm) without bundled PostgreSQL, cluster-wide tools or sample agents. Keep the two chart digests, image tag and version label aligned. Review [Substrate prerequisites](https://github.com/kagent-dev/kagent/blob/v1.1.1/helm/README.md) before moving to 1.x. Agentgateway stores UI changes in PostgreSQL over its Git-managed configuration. Request logging to the database is disabled. Manage credentials through the vault and review UI changes separately when restoring.

After rotation, wait for the applicable ExternalSecrets and database roles to refresh. Recheck both browser logins after a password change. Restart Agentgateway to reload upstream and bearer credentials, and restart Kagent's controller and agent pods after rotating their credentials. Coordinate Redis and SkillHub restarts after Redis rotation. Verify the login and model checks again.

Back up all three databases, SkillHub files and Redis consistently with their corresponding vault versions before upgrades. Restore in isolation before production recovery. Reverting Git does not undo application migrations. Database resources and namespaces are protected against Flux pruning. Preserve SkillHub's local volumes when uninstalling or replacing a node.

## Test monitoring

1. Select `ubuntu-16gb-nbg1-0` and complete the [node checks](https://github.com/out-dev/kortexa-cluster/blob/main/docs/monitoring-readiness.md). Verify DNS and the [egress policies](../workloads/infrastructure/monitoring/test/prerequisites/egress.yaml) against the test node and load balancer.
2. Verify the [four Grafana keys](https://github.com/out-dev/kortexa-config/blob/main/README.md#grafana-credentials) are enabled in the test vault. In the `kortexa` realm of `iam-test.kortexa.eu`, verify the confidential client ID `grafana`, S256 and the exact callback `https://monitoring-test.kortexa.eu/login/generic_oauth`. Grafana uses the Keycloak subject (`sub`) as its login so a username can match the local recovery account without a collision. Check that the ID token contains `sub`, `email` and the assigned client roles in `resource_access.grafana.roles`. Assign one of `viewer`, `editor` or `admin` only to approved groups.
3. Keep the existing Traefik Service on `externalTrafficPolicy: Cluster`. Check [the firewall runbook](https://github.com/out-dev/kortexa-cluster/blob/main/docs/workload-runbook.md#verify-the-ingress-firewall) before enabling the [public route](../workloads/infrastructure/monitoring/test/public). Only the balancer should reach port 80. The node must reject direct access on 443.
4. Follow [installation and verification](monitoring.md#installation-and-verification). A merge into `main` activates Flux. Verify login, backend isolation, telemetry and alerts. Check a test restore before production rollout.

## Production monitoring

1. Select the production kubeconfig and confirm `ubuntu-16gb-nbg1-1` is the only node. Verify local-path capacity, CloudNativePG, Keycloak, Outline and `production-postgres-vault`. Check [production egress](../workloads/infrastructure/monitoring/production/prerequisites/egress.yaml) against the current Kubernetes API, node and HTTPS listener.
2. Verify the four production Grafana keys in `kv-kortexa-prod-55d4dc4b`. Use realm `kortexa` on `iam.kortexa.eu`, client `grafana`, PKCE S256 and the single callback `https://monitoring.kortexa.eu/login/generic_oauth`. Check the role mapper and ID-token fields described above. Keep the two environments' credentials separate.
3. Review the [production firewall plan](https://github.com/out-dev/kortexa-cluster/blob/main/docs/workload-runbook.md#verify-the-ingress-firewall) before enabling the [public route](../workloads/infrastructure/monitoring/production/public). Verify the balancer is healthy, only its address can reach port 80, direct 443 is blocked and existing sites still respond. Keep Traefik on `Cluster`.
4. Run both validations in the [runbook](monitoring.md#installation-and-verification). Verify production Flux, claims, dashboards, an authorized login and the telemetry probes after merge. The production overlay includes Outline logs and the same opt-in trace policy as the other application namespaces.
