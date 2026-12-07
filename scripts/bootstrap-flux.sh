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
  ubuntu-16gb-nbg1-0) stage="test" ;;
  ubuntu-16gb-nbg1-1) stage=production ;;
  *) die "Unknown server selection." ;;
esac
# Use the selected environment's runner kubeconfig for kubectl, Helm and Flux.
export KUBECONFIG="/root/.kortexa/kortexa-${stage}.yaml"
# Fail before connecting if the selected mount is missing or unreadable.
[[ -f $KUBECONFIG && -r $KUBECONFIG ]] || die "Cannot read runner kubeconfig $KUBECONFIG."
# Match the environment configuration to the dispatch selection.
[[ ${SERVER_NAME:-} == "$TARGET" ]] || die "SERVER_NAME does not match the selected server."
# Require the main revision represented by this checkout.
[[ ${GITHUB_REF:-} == refs/heads/main && ${GITHUB_SHA:-} =~ ^[0-9a-f]{40}$ ]] || die "A main commit is required."
# Validate all four octets before constructing the SSH destination.
python3 -c 'import ipaddress,sys; ipaddress.IPv4Address(sys.argv[1])' "${SERVER_IPV4:?}"
# Validate SSH options before passing them to OpenSSH.
[[ ${SSH_USER:-} =~ ^[a-z_][a-z0-9_-]*$ && ${SSH_PORT:-} =~ ^[1-9][0-9]{0,4}$ && $SSH_PORT -le 65535 ]] || die "Invalid SSH login or port."
# Use only the enrolled key and verified host entries for this connection.
ssh_args=(-F /dev/null -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=yes
  -o GlobalKnownHostsFile=/dev/null -o UserKnownHostsFile=/root/.kortexa/known_hosts
  -o IdentitiesOnly=yes -i /root/.kortexa/github_kortexa_admin -p "$SSH_PORT" "$SSH_USER@$SERVER_IPV4")
# Read the hostname through the verified SSH connection.
remote_hostname=$(ssh "${ssh_args[@]}" hostname -s) || die "Could not read the remote hostname over SSH."
# Match the reported hostname to the selected server.
[[ $remote_hostname == "$TARGET" ]] || die "Remote hostname does not match the selection."
# Read the stable cluster identity through the verified SSH connection.
uid=$(ssh "${ssh_args[@]}" sudo -n k3s kubectl get namespace kube-system -o jsonpath='{.metadata.uid}')
# Reject an empty identity before comparing contexts.
[[ -n $uid ]] || die "Missing cluster identity."
# Read all contexts from the runner's dedicated kubeconfig.
contexts=$(kubectl config get-contexts -o name)
# Collect contexts that reach the verified server's cluster.
matches=()
# Check each context explicitly without changing the runner's current context.
while IFS= read -r candidate; do
  # Skip empty context names.
  [[ -n $candidate ]] || continue
  # Require each configured context to answer so uniqueness can be verified.
  candidate_uid=$(kubectl --context="$candidate" --request-timeout=10s get namespace kube-system -o jsonpath='{.metadata.uid}')
  # Record contexts with the verified cluster identity.
  if [[ $candidate_uid == "$uid" ]]; then
    # Retain this match for the uniqueness check.
    matches+=("$candidate")
  fi
done <<< "$contexts"
# Abort before writes when the kubeconfig cannot identify exactly one context.
(( ${#matches[@]} == 1 )) || die "Expected exactly one kubeconfig context matching the selected server."
# Bind all clients to the verified context.
context=${matches[0]}
# Scope subsequent Kubernetes commands to the verified cluster.
kube() {
  # Forward the command and its input to the selected API server.
  kubectl --context="$context" "$@"
}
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
# Validate the App identity supplied by the selected environment.
[[ ${FLUX_APP_CLIENT_ID:-} =~ ^[a-zA-Z0-9]+(\.[a-zA-Z0-9]+)?$ ]] || die "Invalid GitHub App Client ID."
# Preserve the multiline PEM in a private file for the Flux CLI.
printf '%s\n' "${FLUX_APP_PRIVATE_KEY:?Missing GitHub App private key}" > "$credentials/key"
# Remove the PEM from the environment inherited by subsequent tools.
unset FLUX_APP_PRIVATE_KEY
# Verify the unencrypted RSA key before installing anything.
openssl rsa -in "$credentials/key" -passin pass: -check -noout >/dev/null
# Install the pinned operator and wait for its deployment.
helm upgrade --install flux-operator oci://ghcr.io/controlplaneio-fluxcd/charts/flux-operator \
  --version 0.64.0 --namespace flux-system --create-namespace --kube-context "$context" --wait --timeout 5m
# Wait for API discovery to serve FluxInstance before applying the cluster root.
kube wait --for=condition=Established crd/fluxinstances.fluxcd.controlplane.io --timeout=90s
# Create or rotate the App Secret without writing the generated manifest to disk.
flux create secret githubapp flux-github-app --context="$context" --namespace=flux-system \
  --app-client-id="$FLUX_APP_CLIENT_ID" --app-installation-owner=out-dev \
  --app-private-key="$credentials/key" --export |
  kube apply --server-side --field-manager=flux-bootstrap -f -
# Bootstrap only the instance, even after application resources join this cluster root.
kube apply --server-side --field-manager=kustomize-controller -k "clusters/$stage/bootstrap"
# Wait for the operator to install the Flux controllers and sync resources.
kube -n flux-system wait --for=condition=Ready fluxinstance/flux --timeout=5m
# Request and wait for a fresh fetch followed by root reconciliation.
flux reconcile kustomization flux-system --context="$context" --namespace=flux-system --with-source --timeout=5m
# Read the revision fetched with the App credentials.
source_revision=$(kube -n flux-system get gitrepository.source.toolkit.fluxcd.io/flux-system -o 'jsonpath={.status.artifact.revision}')
# Read the revision actually applied to k3s.
applied_revision=$(kube -n flux-system get kustomization.kustomize.toolkit.fluxcd.io/flux-system -o 'jsonpath={.status.lastAppliedRevision}')
# Fail visibly if main advanced or the root applied another revision.
[[ ${source_revision#refs/heads/} == "main@sha1:$GITHUB_SHA" && $applied_revision == "$source_revision" ]] || die "Revision mismatch. Check main and rerun from its current commit."
# Record the verified server and revision.
printf '%s reconciled %s\n' "$TARGET" "$applied_revision"
