#!/usr/bin/env bash
# Install selected, pinned Linux binaries for the dev container and Actions.
set -euo pipefail
dest=${INSTALL_BIN_DIR:-/usr/local/bin}
mkdir -p "$dest"
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
case $(uname -m) in
  x86_64) arch=amd64; uv_arch=x86_64
    uv_hash=745765a3b6e360ad76743599ae5c42e9278c7edf8bbff9fc76d05bf2623a04dd ;;
  aarch64|arm64) arch=arm64; uv_arch=aarch64
    uv_hash=2eaa5d94f5db7b3a1a092156b9420459e42ab0217d917fe74a876309cef9b5e9 ;;
  *) echo "Unsupported architecture: $(uname -m)" >&2; exit 1 ;;
esac
download() { curl -fsSL --retry 3 "$1" -o "$2"; }
verify() { printf '%s  %s\n' "$1" "$2" | sha256sum -c -; }

for tool in "$@"; do
  case "$tool" in
    terraform)
      base=https://releases.hashicorp.com/terraform/1.13.5
      file="terraform_1.13.5_linux_${arch}.zip"
      download "$base/$file" "$file"
      download "$base/terraform_1.13.5_SHA256SUMS" sums
      grep -F "  $file" sums | sha256sum -c -
      unzip -qo "$file" terraform
      ;;
    kubectl)
      url="https://dl.k8s.io/release/v1.37.0/bin/linux/$arch/kubectl"
      download "$url" kubectl
      download "$url.sha256" sum
      verify "$(cat sum)" kubectl
      ;;
    uv)
      file="uv-${uv_arch}-unknown-linux-gnu"
      download "https://github.com/astral-sh/uv/releases/download/0.12.13/$file.tar.gz" uv.tgz
      verify "$uv_hash" uv.tgz
      tar -xzf uv.tgz --strip-components=1 "$file/uv"
      ;;
    *) echo "Unknown tool: $tool" >&2; exit 1 ;;
  esac
  install -m 0755 "$tool" "$dest/$tool"
done
