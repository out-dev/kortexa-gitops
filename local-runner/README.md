# Local GitHub Actions runner

Both repository runners use the Docker named volume `kortexa-secrets` at `/root/.kortexa`. The examples copy files from C:\kortexa\secrets on the workstation. Use this directory layout. Embed certificate data in the kubeconfigs and use API endpoints reachable from Docker.

```text
ssh/github_kortexa_admin
ssh/github_kortexa_admin.pub
ssh/known_hosts
kube/kortexa-test.yaml
kube/kortexa-production.yaml
tls/<server-name>/fullchain.pem
tls/<server-name>/tls.key
bootstrap/
```

Verify the SSH host fingerprints against each server console. For an existing installation, pause runner jobs, inspect the old cluster runner's mounts with `docker inspect kortexa-cluster-runner --format '{{json .Mounts}}'`, and copy its complete bootstrap state tree into `bootstrap/`, preserving subscription and account subdirectories. Retain the old volumes and a private backup until the existing state is verified. Collect the existing SSH, kubeconfig and TLS files under their paths above.

## Build and start

Run these PowerShell commands from the repository root with Docker Desktop in Linux container mode. Authenticate GitHub CLI for repository runner registration. Use a GHCR account with package read access and enter its token at the Docker password prompt.

```powershell
# Authenticate to the private base image registry.
docker login ghcr.io -u YOUR_GITHUB_LOGIN
# Build the repository-specific Actions runner.
docker build --pull --tag kortexa-gitops-runner:local --file local-runner/Dockerfile local-runner
```

For replacement, stop and remove the old container after verifying its persistent files. Reuse the populated volume and request a fresh token each time you create a runner container.

```powershell
# Request a short-lived repository registration token.
$runnerToken = gh api --method POST repos/out-dev/kortexa-gitops/actions/runners/registration-token --jq .token
# Register this runner with the common volume.
docker run --detach --name kortexa-gitops-runner --restart unless-stopped `
  --mount 'type=volume,source=kortexa-secrets,target=/root/.kortexa,readonly' `
  --env 'RUNNER_URL=https://github.com/out-dev/kortexa-gitops' `
  --env "RUNNER_TOKEN=$runnerToken" `
  kortexa-gitops-runner:local
```

Populate the volume through the writable cluster runner using the [copy and permission commands](https://github.com/out-dev/kortexa-cluster/blob/main/local-runner/README.md#copy-credentials-into-the-shared-volume). The GitOps runner reads those same files.

## Verify and operate

```powershell
docker ps --filter 'name=^/kortexa-gitops-runner$'
docker logs kortexa-gitops-runner
gh api repos/out-dev/kortexa-gitops/actions/runners --jq '.runners[] | select(.name == "kortexa-gitops-runner") | {name, status, busy, labels}'
```

The runner should show as `online` with the `kortexa-gitops-runner` label in the [repository runner settings](https://github.com/out-dev/kortexa-gitops/settings/actions/runners/new). The restart policy starts it after Docker Desktop or host restarts.

```powershell
# List the test contexts without contacting the cluster.
docker exec kortexa-gitops-runner kubectl --kubeconfig=/root/.kortexa/kube/kortexa-test.yaml config get-contexts
# List the production contexts without contacting the cluster.
docker exec kortexa-gitops-runner kubectl --kubeconfig=/root/.kortexa/kube/kortexa-production.yaml config get-contexts
# Check the kubectl client version.
docker exec kortexa-gitops-runner kubectl version --client
# Check the Helm client version.
docker exec kortexa-gitops-runner helm version --short
# Check the Flux client version.
docker exec kortexa-gitops-runner flux version --client
```

To stop or start the installed runner without reinstalling it:

```powershell
docker stop kortexa-gitops-runner
docker start kortexa-gitops-runner
```
