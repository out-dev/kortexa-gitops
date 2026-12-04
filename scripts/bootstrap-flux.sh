#!/usr/bin/env bash
# Stop on unset variables, command failures, and partial pipelines.
set -euo pipefail

# Print validation errors without exposing credential values.
die() {
  # Send a short explanation to the job log.
  echo "$1" >&2
  # Stop before further cluster changes.
  exit 1
}

# Resolve the allowed target to its committed reconciliation root.
case "${TARGET:-}" in
  ubuntu-4gb-nbg1-1) stage="test" ;;
  ubuntu-16gb-hel1-2) stage=production ;;
  *) die "Unknown server selection." ;;
esac
# Match the environment configuration to the dispatch selection.
[[ ${SERVER_NAME:-} == "$TARGET" ]] || die "SERVER_NAME does not match the selected server."
# Require the main revision represented by this checkout.
[[ ${GITHUB_REF:-} == refs/heads/main && ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ]] || die "A main commit is required."
# Validate all four octets before constructing the SSH destination.
python3 -c 'import ipaddress,sys; ipaddress.IPv4Address(sys.argv[1])' "${SERVER_IPV4:?}"
# Validate SSH options before passing them to OpenSSH.
[[ ${SSH_USER:-} =~ ^[a-z_][a-z0-9_-]*$ && ${SSH_PORT:-} =~ ^[1-9][0-9]{0,4}$ && $SSH_PORT -le 65535 ]] || die "Invalid SSH login or port."
# Check the vault and secret names before any cluster writes.
for name in "${AZURE_KEY_VAULT_NAME:?}" "${APP_ID_SECRET:?}" "${INSTALLATION_ID_SECRET:?}" "${PRIVATE_KEY_SECRET:?}"; do
  # Reject empty names or option-like values.
  [[ $name =~ ^[a-zA-Z0-9][a-zA-Z0-9-]*$ ]] || die "Invalid vault or secret name."
done
# Use only the enrolled key and verified host entries for this connection.
ssh_args=(-F /dev/null -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes
  -o GlobalKnownHostsFile=/dev/null -o "UserKnownHostsFile=$HOME/.ssh/known_hosts"
  -o IdentitiesOnly=yes -i "$HOME/.ssh/github_kortexa_admin" -p "$SSH_PORT" "$SSH_USER@$SERVER_IPV4")
# Run kubectl on the selected host so its administrator credentials stay there.
kube() {
  # Forward controlled kubectl arguments and the caller's standard input.
  ssh "${ssh_args[@]}" sudo -n k3s kubectl "$@"
}
# Verify both the SSH host identity and the machine name.
[[ $(ssh "${ssh_args[@]}" hostname -s) == "$TARGET" ]] || die "Remote hostname does not match the selection."
# Verify that this node is Ready before bootstrap.
kube wait --for=condition=Ready "node/$TARGET" --timeout=60s
# Check the API server against the Flux 2.10 supported Kubernetes versions.
kube version -o json | jq -e '.serverVersion.gitVersion | capture("^v1\\.(?<minor>[0-9]+)\\.(?<patch>[0-9]+)") |
  (.minor|tonumber) as $m | (.patch|tonumber) as $p |
  ($m == 35 and $p >= 2) or ($m == 36 and $p >= 1) or ($m == 37)' >/dev/null || die "Unsupported Kubernetes version for Flux 2.10."
# Protect the temporary credential files from other users.
umask 077
# Keep private key material in the Linux runner's memory-backed filesystem.
credentials=$(mktemp -d /dev/shm/flux-app.XXXXXXXX)
# Remove credentials on normal exit or a failed operation.
trap 'rm -rf -- "$credentials"' EXIT
# Fetch a Key Vault value without displaying it or passing it as a process argument.
fetch() {
  # Preserve multiline PEM content and fail on an empty value.
  az keyvault secret show --vault-name "$AZURE_KEY_VAULT_NAME" --name "$1" --only-show-errors -o json |
    jq -erj '.value | select(type == "string" and length > 0)' > "$credentials/$2"
}
# Get the numeric App identifier.
fetch "$APP_ID_SECRET" app
# Get the installation identifier for the repository.
fetch "$INSTALLATION_ID_SECRET" installation
# Get the private key for minting installation tokens.
fetch "$PRIVATE_KEY_SECRET" key
# Validate both numeric identifiers before installing resources.
for id in app installation; do
  # Require the entire value to be a positive decimal integer.
  [[ $(<"$credentials/$id") =~ ^[1-9][0-9]*$ ]] || die "Invalid GitHub App identifier."
done
# Verify the unencrypted RSA private key before modifying the cluster.
openssl rsa -in "$credentials/key" -passin pass: -check -noout >/dev/null
# Install the pinned namespace, CRDs, RBAC, and controllers.
kube apply --server-side --field-manager=kustomize-controller -f - < flux/install.yaml
# Wait for Kubernetes to serve both Flux resource types.
kube wait --for=condition=Established crd/gitrepositories.source.toolkit.fluxcd.io crd/kustomizations.kustomize.toolkit.fluxcd.io --timeout=90s
# Ensure each installed controller has completed its rollout.
for controller in source-controller kustomize-controller; do
  # Wait for the selected controller to become available.
  kube -n flux-system rollout status "deployment/$controller" --timeout=180s
done
# Stream the App credentials over SSH using server-side apply to avoid a last-applied copy.
jq -n --rawfile app "$credentials/app" --rawfile installation "$credentials/installation" --rawfile key "$credentials/key" \
  '{apiVersion:"v1",kind:"Secret",metadata:{name:"flux-github-app",namespace:"flux-system"},type:"Opaque",
    data:{githubAppID:($app|rtrimstr("\n")|@base64),githubAppInstallationID:($installation|rtrimstr("\n")|@base64),githubAppPrivateKey:($key|@base64)}}' |
  kube apply --server-side --field-manager=flux-bootstrap -f -
# Apply the Git source and root reconciliation path for this environment.
kube apply --server-side --field-manager=kustomize-controller -f - < "clusters/$stage/sync.yaml"
# Identify this reconciliation request uniquely across job retries.
request="${GITHUB_RUN_ID:?}-${GITHUB_RUN_ATTEMPT:?}"
# Refresh the source before asking the root to apply the fetched artifact.
for resource in gitrepository.source.toolkit.fluxcd.io kustomization.kustomize.toolkit.fluxcd.io; do
  # Trigger reconciliation even if an earlier run left a Ready condition.
  kube -n flux-system annotate --overwrite "$resource/flux-system" "reconcile.fluxcd.io/requestedAt=$request"
  # Wait for the controller to finish handling this run's request.
  kube -n flux-system wait "--for=jsonpath={.status.lastHandledReconcileAt}=$request" "$resource/flux-system" --timeout=180s
  # Require a successful reconciliation.
  kube -n flux-system wait --for=condition=Ready "$resource/flux-system" --timeout=180s
done
# Read the revision fetched with the App credentials.
source_revision=$(kube -n flux-system get gitrepository.source.toolkit.fluxcd.io/flux-system -o 'jsonpath={.status.artifact.revision}')
# Read the revision actually applied to k3s.
applied_revision=$(kube -n flux-system get kustomization.kustomize.toolkit.fluxcd.io/flux-system -o 'jsonpath={.status.lastAppliedRevision}')
# Fail visibly if main advanced or the root applied another revision.
[[ $source_revision == "main@sha1:$GITHUB_SHA" && $applied_revision == "$source_revision" ]] || die "Revision mismatch. Check main and rerun from its current commit."
# Record the verified server and revision.
printf '%s reconciled %s\n' "$TARGET" "$applied_revision"
