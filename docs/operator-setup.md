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

2. Point `keycloak-test.kortexa.eu` at the test HTTPS load balancer and confirm its certificate covers the hostname. Use the existing TLS termination and Traefik routing configuration.
3. After Flux reads the change from main, check `flux get kustomizations` on the test server. Confirm `test-keycloak` is Ready and `kubectl -n keycloak rollout status deployment/keycloak` succeeds.
4. Fetch `https://keycloak-test.kortexa.eu/realms/master/.well-known/openid-configuration` over trusted HTTPS. Verify its issuer is exactly `https://keycloak-test.kortexa.eu/realms/master`. Sign in at `https://keycloak-test.kortexa.eu/admin/`, create and verify a permanent administrator, then remove the temporary account. Changing the bootstrap password in the vault does not rotate an existing account.
5. After a namespace move, confirm the previous Keycloak Deployment, Service, Ingress and admin ExternalSecret have been pruned from cloud-native-pg. Verify an existing account can still sign in. The CloudNativePG Database resource and the role password Secret stay in cloud-native-pg. The application reads its own copy of the credentials in the keycloak namespace.
6. For database password rotation, update the vault entry, wait for the ExternalSecret to refresh and the CloudNativePG role to reconcile, then restart the Keycloak deployment and repeat the discovery and sign-in checks.

## Production Keycloak

1. Confirm production PostgreSQL is Ready. Use the production mapping in `kortexa-config` to provision `keycloak-db-password`, `keycloak-bootstrap-admin-username` and `keycloak-bootstrap-admin-password` in `kv-kortexa-prod-55d4dc4b`. Use independent production credentials.
2. Verify that `keycloak.kortexa.eu` points to the production HTTPS load balancer and its certificate covers the hostname. Schedule downtime for upgrades because the single replica uses Recreate. Verify a recoverable database backup before schema upgrades.
3. After merging to main, run `flux get kustomizations` on production. Check that `production-pg-postgres-auth`, `production-pg-database` and `production-keycloak` are Ready at the new revision. Confirm `kubectl -n keycloak rollout status deployment/keycloak` succeeds.
4. Verify that `https://keycloak.kortexa.eu/realms/master/.well-known/openid-configuration` returns the issuer `https://keycloak.kortexa.eu/realms/master`. Sign in at `https://keycloak.kortexa.eu/admin/`, create and verify a permanent administrator, then delete the temporary account. Bootstrap credentials only initialize the account.
5. For database password rotation, wait for both `keycloak-db` ExternalSecrets in `cloud-native-pg` and `keycloak` to sync and the PostgreSQL role to reconcile before restarting Keycloak. Repeat the issuer and login checks.

## Bella Gil homepage (test)

1. Check the node architecture with `kubectl get nodes -L kubernetes.io/arch`. Select the Linux ARM64 manifest digest from the published private GHCR image. Set that digest in `workloads/apps/bellagil-homepage/test/deployment.yaml`. The current release comes from Bellagil commit `c1d3601febeb69e3247720f31a2a8c1fcd78dd72`.
2. The single test node relies on a preloaded image. Before each release, after cache eviction or when replacing the node, pull the pinned manifest on a GHCR-authenticated workstation. Tag the Linux ARM64 image locally and export it with `docker save --platform=linux/arm64` and import it through the verified test SSH connection using `sudo -n k3s ctr images import --digests -`. Use `sudo -n k3s ctr images tag <imported-tag> <image>@<digest>` to register the exact digest reference if missing. Confirm `sudo -n k3s crictl inspecti` resolves the full image name with its digest. Keep registry credentials off the node.
3. Keep the Bellagil wildcard certificate alongside the Kortexa certificate on the test HTTPS listener. Check both after load balancer changes. Traefik routes HTTP from the listener to the service on port 80 and Nginx on 8080.
4. After merge, check `kubectl -n flux-system get kustomization test-bellagil-homepage` and `kubectl -n bellagil-homepage rollout status deployment/bellagil-homepage` on test. Verify TLS and routing before DNS cutover with `curl --fail --resolve home-test.bellagil.eu:443:157.90.253.252 https://home-test.bellagil.eu/`. Point only the home-test record at the test load balancer and repeat without the override.
