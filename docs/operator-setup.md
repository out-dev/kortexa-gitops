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

## Verify test Key Vault sync

Flux installs External Secrets Operator in the test cluster. Its namespaced SecretStore uses the federated account `default/azure-reader` and the test node's user-assigned managed identity. The identity needs list and get access to secrets in `kv-kortexa-test-a70f7e40`. Every 15 minutes the operator collects vault secrets into the Kubernetes Secret `default/test-key-vault`, with one key per vault secret name. Access to this aggregate Secret grants access to all its values.

On the test context, check `kubectl -n default get secretstore,externalsecret` for Ready conditions. Check `kubectl -n default describe externalsecret test-key-vault` for reconciliation events. Flux retries the vault manifests while Helm installs the operator CRDs.
