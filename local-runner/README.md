# Local GitHub Actions runner

This Ubuntu 26.04 image provides a persistent, repository-scoped GitHub Actions runner for Flux bootstrap on both k3s servers. It includes Azure CLI, OpenSSH, OpenSSL, jq, Helm, kubectl and the Flux CLI.

The commands below are for PowerShell on the workstation that runs Docker Desktop. They register a runner named `kortexa-gitops-runner` with the `kortexa-gitops-runner` label in `out-dev/kortexa-gitops`.

## Prerequisites

- Docker Desktop is running with Linux containers enabled.
- Prepare `kortexa-test.yaml` and `kortexa-production.yaml` outside the repository. The examples mount them from `$env:USERPROFILE\.kube`. Embed any certificate files they use, and use Kubernetes API endpoints reachable from the container.
- GitHub CLI is authenticated to `out-dev` and has repository access:

  ```powershell
  gh auth status --hostname github.com
  ```

## Build and install

Build the image from the repository root:

```powershell
# Build the runner image.
docker build --tag kortexa-gitops-runner:local --file local-runner/Dockerfile local-runner
```

Provision the SSH volume as described below before starting the runner. Request a short-lived registration token and start the container. Do not save the token in Git, a Dockerfile, or a committed environment file.

```powershell
# Locate the environment kubeconfigs on the Docker host.
$kubeDir = Join-Path $env:USERPROFILE '.kube'
# Request a short-lived registration token for this repository.
$runnerToken = gh api --method POST repos/out-dev/kortexa-gitops/actions/runners/registration-token --jq .token
# Start the runner with SSH access and the read-only kubeconfig.
docker run --detach --name kortexa-gitops-runner --restart unless-stopped `
  --mount 'type=volume,source=kortexa-gitops-runner-ssh,target=/root/.ssh' `
  --mount "type=bind,source=$kubeDir/kortexa-test.yaml,target=/root/.kube/kortexa-test.yaml" `
  --mount "type=bind,source=$kubeDir/kortexa-production.yaml,target=/root/.kube/kortexa-production.yaml,readonly" `
  --env 'RUNNER_URL=https://github.com/out-dev/kortexa-gitops' `
  --env "RUNNER_TOKEN=$runnerToken" `
  kortexa-gitops-runner:local
```

The container registers the runner when it starts. Its registration token is short-lived and is only needed for this initial configuration. Bootstrap sets `KUBECONFIG` to the selected environment’s file and verifies its cluster identity over SSH.


## Provision SSH access for k3s

The runner reads `github_kortexa_admin` and `known_hosts` from the `kortexa-gitops-runner-ssh` volume mounted at `/root/.ssh`. Prepare a separate local folder outside the repository containing only the dedicated runner key and verified host entries.

```powershell
# Select the local folder containing the two SSH files.
$sshSource = Join-Path $env:USERPROFILE '.ssh/kortexa-gitops-runner'

# Populate the Docker volume and restrict access to its directory and files.
docker run --rm --entrypoint /bin/bash `
  --mount "type=bind,source=$sshSource,target=/ssh-source,readonly" `
  --mount 'type=volume,source=kortexa-gitops-runner-ssh,target=/root/.ssh,volume-nocopy' `
  kortexa-gitops-runner:local -ec '
    # Limit access to the runner SSH directory.
    chmod 0700 /root/.ssh
    # Install the dedicated key and verified host entries with private permissions.
    install -m 0600 /ssh-source/github_kortexa_admin /ssh-source/known_hosts /root/.ssh/
  '
```

Use the `kortexa-gitops-runner` label in `runs-on` to target this runner. Confirm each target firewall allows inbound SSH from the runner's public IP and that the deployment login supports unattended sudo. Reuse the SSH volume when reinstalling the container.

## Reinstall after rebuilding

To replace the container after changing the Dockerfile or runner version, rebuild the image, initialize or reuse the SSH volume, remove the old container, obtain a new token and run the new image.

```powershell
# Rebuild the runner image.
docker build --tag kortexa-gitops-runner:local --file local-runner/Dockerfile local-runner
# Remove the old runner container.
docker rm --force kortexa-gitops-runner

# Locate the environment kubeconfigs on the Docker host.
$kubeDir = Join-Path $env:USERPROFILE '.kube'
# Request a short-lived registration token for this repository.
$runnerToken = gh api --method POST repos/out-dev/kortexa-gitops/actions/runners/registration-token --jq .token
# Start the runner with read-only SSH and kubeconfig mounts.
docker run --detach --name kortexa-gitops-runner --restart unless-stopped `
  --mount 'type=volume,source=kortexa-gitops-runner-ssh,target=/root/.ssh,readonly,volume-nocopy' `
  --mount "type=bind,source=$kubeDir/kortexa-test.yaml,target=/root/.kube/kortexa-test.yaml,readonly" `
  --mount "type=bind,source=$kubeDir/kortexa-production.yaml,target=/root/.kube/kortexa-production.yaml,readonly" `
  --env 'RUNNER_URL=https://github.com/out-dev/kortexa-gitops' `
  --env "RUNNER_TOKEN=$runnerToken" `
  kortexa-gitops-runner:local
```

The entrypoint uses `--replace`, so GitHub retains one runner record named `kortexa-gitops-runner`.

## Verify and operate

```powershell
docker ps --filter 'name=^/kortexa-gitops-runner$'
docker logs kortexa-gitops-runner
gh api repos/out-dev/kortexa-gitops/actions/runners --jq '.runners[] | select(.name == "kortexa-gitops-runner") | {name, status, busy, labels}'
```

The runner should show as `online` with the `kortexa-gitops-runner` label in the [repository runner settings](https://github.com/out-dev/kortexa-gitops/settings/actions/runners/new). The restart policy starts it after Docker Desktop or host restarts.

```powershell
# List the test contexts without contacting the cluster.
docker exec kortexa-gitops-runner kubectl --kubeconfig=/root/.kube/kortexa-test.yaml config get-contexts
# List the production contexts without contacting the cluster.
docker exec kortexa-gitops-runner kubectl --kubeconfig=/root/.kube/kortexa-production.yaml config get-contexts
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
