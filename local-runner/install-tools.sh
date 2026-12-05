#!/usr/bin/env bash
# Stop the build if a download, checksum check, or installation fails.
set -euo pipefail
# Keep release artifacts in a temporary directory.
cd "$(mktemp -d)"
# Set the download URL for the pinned Kubernetes client.
kubectl_url="https://dl.k8s.io/release/v${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
# Download the Kubernetes client.
curl -fsSLO "$kubectl_url"
# Download its published checksum.
curl -fsSLO "$kubectl_url.sha256"
# Verify the Kubernetes client against the published checksum.
printf '%s  kubectl\n' "$(cat kubectl.sha256)" | sha256sum -c -
# Select the pinned Helm archive.
helm_archive="helm-v${HELM_VERSION}-linux-amd64.tar.gz"
# Download the Helm archive.
curl -fsSLO "https://get.helm.sh/$helm_archive"
# Download its published checksum.
curl -fsSLO "https://get.helm.sh/$helm_archive.sha256sum"
# Verify the Helm archive against the published checksum.
sha256sum -c "$helm_archive.sha256sum"
# Extract only the Helm binary.
tar -xzf "$helm_archive" linux-amd64/helm
# Set the URL for the pinned Flux release.
flux_release="https://github.com/fluxcd/flux2/releases/download/v${FLUX_VERSION}"
# Select the Flux archive for this runner.
flux_archive="flux_${FLUX_VERSION}_linux_amd64.tar.gz"
# Download the Flux archive.
curl -fsSLO "$flux_release/$flux_archive"
# Download the release checksums.
curl -fsSLO "$flux_release/flux_${FLUX_VERSION}_checksums.txt"
# Verify the Flux archive against its published checksum.
grep -F "  $flux_archive" "flux_${FLUX_VERSION}_checksums.txt" | sha256sum -c -
# Extract only the Flux binary.
tar -xzf "$flux_archive" flux
# Put all three tools on PATH.
install -m 0755 kubectl linux-amd64/helm flux /usr/local/bin/
# Remove the downloads and extracted binaries.
rm -rf -- "$PWD"

