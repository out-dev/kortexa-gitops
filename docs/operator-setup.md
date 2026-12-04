# Flux operator setup

## Provision access

1. Install the existing GitHub App on `out-dev/kortexa-gitops` with repository Contents read permission. Record its numeric App ID and the installation ID for `out-dev`. Use the App's original unencrypted RSA PEM with real line breaks.
2. In each environment's existing Azure Key Vault, provide the App ID, installation ID and private key under the names below. Grant the Azure login identity permission to read these secrets. Configure `DEPLOYMENT_SECRET` as a GitOps repository Actions secret containing the Azure login service principal JSON (clientId, clientSecret, subscriptionId and tenantId). Environment-scoped credentials with the same name can override the repository credential.
3. Create GitHub environments `test` and `production` in the GitOps repository. Restrict deployments to `main`. Configure their variables as follows.

| Environment variable | Value |
|---|---|
| `SERVER_NAME` | `ubuntu-4gb-nbg1-1` for test, `ubuntu-16gb-hel1-2` for production |
| `SERVER_IPV4` | Verified SSH IPv4 address for that node |
| `SSH_USER`, `SSH_PORT` | Optional, default to `root` and `22` |
| `AZURE_KEY_VAULT_NAME` | Selected environment's vault |
| `FLUX_APP_ID_SECRET` | Optional vault secret name, default `flux-github-app-id` |
| `FLUX_INSTALLATION_ID_SECRET` | Optional vault secret name, default `flux-github-installation-id` |
| `FLUX_PRIVATE_KEY_SECRET` | Optional vault secret name, default `flux-github-private-key` |

4. Provision the GitOps runner's dedicated SSH volume with the enrolled identity and independently verified host keys for both IPs. For a non-default port, use the OpenSSH `[address]:port` host entry. Confirm that the runner is online, that the login can run `sudo -n k3s kubectl`, and that each node can pull Flux images and reach GitHub over HTTPS. [Runner setup](../local-runner/README.md)

## Roll out and verify

1. Merge the manifests and workflows to `main`. Flux v2.10.1 uses source-controller and kustomize-controller. The bootstrap checks the API server against the Flux 2.10 Kubernetes support matrix before installing anything. [Flux release compatibility](https://github.com/fluxcd/flux2/releases/tag/v2.10.0)
2. In Actions, open **Set up Flux**, select branch `main`, and dispatch to `ubuntu-4gb-nbg1-1`. The final log line must show the selected server and `main@sha1:<workflow commit>`. This checks the controller rollouts, a fresh authenticated fetch, and successful application of the same revision.
3. Dispatch again to test and verify the same result. Repeat the two runs for `ubuntu-16gb-hel1-2`. If main advances during bootstrap, dispatch a fresh run against its current commit.
4. For diagnosis on the selected server, inspect the Ready conditions with `sudo -n k3s kubectl -n flux-system describe gitrepository flux-system` and `sudo -n k3s kubectl -n flux-system describe kustomization flux-system`. Check the App installation and vault values for authentication failures. A successful source fetch with a failing root points to rendering or application of the selected path.
5. For key rotation, load the replacement key in each vault, rerun setup and verify both servers before revoking the old key. For controller upgrades, regenerate `flux/install.yaml` with the selected release's Flux CLI using `flux install --export --components=source-controller,kustomize-controller`, update the version check, and render both roots before merging. Both roots consume this shared controller manifest.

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
