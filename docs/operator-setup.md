# Flux operator setup

## Provision access

1. Install the existing Flux GitHub App on `out-dev/kortexa-gitops` with read-only Contents access. Save its Client ID and full multiline PEM as Actions source secrets `FLUX_APP_CLIENT_ID` and `FLUX_APP_PRIVATE_KEY` in `out-dev/kortexa-config`. [GitHub App authentication](https://fluxcd.io/flux/installation/bootstrap/github/)
2. Give the environment-management App in `kortexa-config` access to the target repository. Review `repositories/kortexa-gitops.yaml` against the existing target settings before deploying. The config workflow applies all configured targets and removes undeclared variables and secrets in each managed environment.
3. Merge the config change, run **Repository environments** on its default branch, and verify both target environments contain `SERVER_NAME`, `SERVER_IPV4`, `SSH_USER`, `SSH_PORT` and the secrets `AZURE_CRED`, `FLUX_APP_CLIENT_ID`, `FLUX_APP_PRIVATE_KEY`. Restrict both environments to deployments from `main`.
4. Build the updated repository runner image and mount its dedicated SSH identity, verified host entries and read-only kubeconfigs at `/root/.kube/kortexa-test.yaml` and `/root/.kube/kortexa-production.yaml`. Provide one reachable context per cluster and check the Helm, Flux and kubectl clients in the container. The selected host must allow noninteractive `sudo -n k3s kubectl`. [Runner setup](../local-runner/README.md)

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

1. On **Set up Flux**, select `main` and dispatch to `ubuntu-4gb-nbg1-1` (test). The workflow checks SSH identity and matches the cluster UID to one runner context. Helm installs Flux Operator, and the instance installs Flux 2.10.1 and syncs the selected cluster root. On the verified server, run `sudo -n k3s kubectl -n flux-system rollout status deployment/helm-controller --timeout=5m` to confirm the Helm controller is available.
2. Verify the final log records the selected server and the workflow commit on main (normally `refs/heads/main@sha1:<workflow commit>`). Repeat on test, then dispatch twice to `ubuntu-16gb-hel1-2` (production). If main advances, dispatch from the new commit.
3. For diagnosis inspect the selected cluster's FluxInstance, GitRepository and Kustomization Ready conditions. A failed fetch calls for checking App installation access and the PEM. A failed apply calls for inspecting the selected cluster root.
4. To rotate the PEM, update the source secret in `kortexa-config`, redeploy its environments, then bootstrap and verify both servers before revoking the old key. For upgrades, change the Helm chart pin in the bootstrap script and the Flux distribution pin in the shared instance as appropriate, check Kubernetes compatibility, and verify test before production.

## Application handoff

The initial roots reconcile Flux itself. To onboard an application, put its Deployment and associated resources in a Kustomize base under `apps/<application>/base`. Add one Kustomize overlay per environment under `apps/<application>/overlays/`. Each overlay references `../../base`. Reference only the matching overlay from each cluster root's resources.

For example, the test overlay's `kustomization.yaml` can contain the following once the application's base exists. Set `name` to the image name used by its Deployment.

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
resources:
  - ../../base
images:
  - name: ghcr.io/out-dev/example
    newTag: "1.2.3"
```

The application build publishes the image first. Its handoff is a commit to the GitOps repository changing the selected overlay's `images[].newTag` on `main`. Use immutable release tags, or specify an image digest with `images[].digest`. Flux polls Git every minute. Verify the root's applied revision and the application's Deployment rollout on test, then promote by changing the production overlay to the same image. Roll back by reverting the affected environment's image pin on `main`.
