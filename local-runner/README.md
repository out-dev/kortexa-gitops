# Local GitHub Actions runner

This Ubuntu 26.04 image provides a persistent, repository-scoped GitHub Actions runner for bootstrap and k3s provisioning. It includes Terraform, Azure CLI and `unzip`.

The commands below are for PowerShell on the workstation that runs Docker Desktop. They register a runner named `kortexa-gitops-runner` with the `kortexa-gitops-runner` label in `out-dev/kortexa-gitops`.

## Prerequisites

- Docker Desktop is running with Linux containers enabled.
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

Request a short-lived registration token and start the container. Do not save the token in Git, a Dockerfile, or a committed environment file.

```powershell
# Restrict access to the bootstrap state volume.
docker run --rm --entrypoint chmod `
  --mount 'type=volume,source=kortexa-runner-bootstrap-state,target=/var/lib/kortexa-bootstrap' `
  kortexa-gitops-runner:local 0700 /var/lib/kortexa-bootstrap

# Request a short-lived registration token for this repository.
$runnerToken = gh api --method POST repos/out-dev/kortexa-gitops/actions/runners/registration-token --jq .token
# Start the runner with persistent bootstrap state and SSH access.
docker run --detach --name kortexa-gitops-runner --restart unless-stopped `
  --mount 'type=volume,source=kortexa-runner-bootstrap-state,target=/var/lib/kortexa-bootstrap' `
  --mount 'type=volume,source=kortexa-runner-ssh,target=/root/.ssh,readonly,volume-nocopy' `
  --env 'RUNNER_URL=https://github.com/out-dev/kortexa-gitops' `
  --env "RUNNER_TOKEN=$runnerToken" `
  kortexa-gitops-runner:local
```

The container registers the runner when it starts. Its registration token is short-lived and is only needed for this initial configuration.

Set `BOOTSTRAP_STATE_DIR` to `/var/lib/kortexa-bootstrap` in the GitHub `bootstrap` environment. Reuse the `kortexa-runner-bootstrap-state` volume when replacing the runner. Run `docker volume inspect kortexa-runner-bootstrap-state --format '{{.Mountpoint}}'` to see its path inside Docker Desktop's Linux filesystem.

## Provision SSH access for k3s

The runner reads `github_kortexa_admin` and `known_hosts` from the `kortexa-runner-ssh` volume mounted at `/root/.ssh`. Prepare a separate local folder outside the repository containing only the dedicated runner key and verified host entries.

```powershell
# Select the local folder containing the two SSH files.
$sshSource = Join-Path $env:USERPROFILE '.ssh/kortexa-runner'

# Populate the Docker volume and restrict access to its directory and files.
docker run --rm --entrypoint /bin/bash `
  --mount "type=bind,source=$sshSource,target=/ssh-source,readonly" `
  --mount 'type=volume,source=kortexa-runner-ssh,target=/root/.ssh,volume-nocopy' `
  kortexa-gitops-runner:local -ec '
    # Limit access to the runner SSH directory.
    chmod 0700 /root/.ssh
    # Install the dedicated key and verified host entries with private permissions.
    install -m 0600 /ssh-source/github_kortexa_admin /ssh-source/known_hosts /root/.ssh/
  '
```

Use the `kortexa-gitops-runner` label in `runs-on` to target this runner. Confirm the test firewall allows inbound SSH from the runner's public IP and that the deployment login supports unattended sudo. Reuse the SSH volume when reinstalling the container.

## Reinstall after rebuilding

To replace the container after changing the Dockerfile or runner version, rebuild the image, initialize or reuse the volumes, remove the old container, obtain a new token and run the new image. If the old container predates the bootstrap state volume and already contains bootstrap state, preserve it outside the repository before removing it.

```powershell
# Rebuild the runner image.
docker build --tag kortexa-gitops-runner:local --file local-runner/Dockerfile local-runner
# Restrict access to the bootstrap state volume.
docker run --rm --entrypoint chmod `
  --mount 'type=volume,source=kortexa-runner-bootstrap-state,target=/var/lib/kortexa-bootstrap' `
  kortexa-gitops-runner:local 0700 /var/lib/kortexa-bootstrap

docker rm --force kortexa-gitops-runner

# Request a short-lived registration token for this repository.
$runnerToken = gh api --method POST repos/out-dev/kortexa-gitops/actions/runners/registration-token --jq .token
# Start the runner with persistent bootstrap state and SSH access.
docker run --detach --name kortexa-gitops-runner --restart unless-stopped `
  --mount 'type=volume,source=kortexa-runner-bootstrap-state,target=/var/lib/kortexa-bootstrap' `
  --mount 'type=volume,source=kortexa-runner-ssh,target=/root/.ssh,readonly,volume-nocopy' `
  --env 'RUNNER_URL=https://github.com/out-dev/kortexa-gitops' `
  --env "RUNNER_TOKEN=$runnerToken" `
  kortexa-gitops-runner:local
```

The entrypoint uses `--replace`, so GitHub retains one runner record named `kortexa-gitops-runner`.

## Verify and operate

```powershell
docker ps --filter 'name=^/kortexa-gitops-runner$'
docker logs kortexa-gitops-runner
docker exec kortexa-gitops-runner stat -c '%u %a %n' /var/lib/kortexa-bootstrap
gh api repos/out-dev/kortexa-gitops/actions/runners --jq '.runners[] | select(.name == "kortexa-gitops-runner") | {name, status, busy, labels}'
```

The runner should show as `online` with the `kortexa-gitops-runner` label in the [repository runner settings](https://github.com/out-dev/kortexa-gitops/settings/actions/runners/new). The restart policy starts it after Docker Desktop or host restarts.

To stop or start the installed runner without reinstalling it:

```powershell
docker stop kortexa-gitops-runner
docker start kortexa-gitops-runner
```
