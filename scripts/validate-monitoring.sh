#!/usr/bin/env bash
# Stop on invalid input, render errors and failed validation commands.
set -euo pipefail

# Keep all renders and chart downloads private and outside the checkout.
umask 077
# Allocate a separate workspace for this check.
work=$(mktemp -d)
# Remove only the temporary directory created by this invocation.
trap 'rm -rf -- "$work"' EXIT
# Select one of the two cluster overlays tracked by Flux.
stage=${1:-test}
# Reject unknown names before resolving repository paths.
if [[ "$stage" != test && "$stage" != production ]]; then
  # Report the supported invocation.
  echo "Usage: $0 [test|production]" >&2
  # Stop before rendering the wrong environment.
  exit 2
fi
# Locate the shared chart configurations.
base=workloads/infrastructure/monitoring
# Check both roots and the selected cluster's nested reconcilers.
for path in clusters/test clusters/production "workloads/infrastructure/postgres/$stage/store" "$base/$stage/public"; do
  # Ensure shared edits preserve all existing resources.
  kubectl kustomize "$path" >/dev/null
done
# Read repository URLs from the prerequisites applied by Flux.
kubectl kustomize "$base/$stage/prerequisites" > "$work/pre.yaml"
# Include all patches before extracting Helm values.
kubectl kustomize "$base/$stage" > "$work/releases.yaml"
# Ensure the credentials come from the selected cluster.
STAGE="$stage" yq -Ne 'select(.kind == "ExternalSecret" and .metadata.name == "grafana-credentials") | .spec.secretStoreRef.name == (strenv(STAGE) + "-postgres-vault")' "$work/pre.yaml" >/dev/null
# Fail if dashboards cannot be parsed or the expected set is incomplete.
yq -Ne 'select(.metadata.name == "monitoring-dashboards").data' "$work/releases.yaml" |
  yq -e '[.[] | from_json | .uid] | unique | length == 8' - >/dev/null
# Extract the exact Alloy program supplied by Kustomize.
yq -Ne 'select(.kind == "ConfigMap" and .metadata.name == "monitoring-alloy").data."config.alloy"' "$work/releases.yaml" > "$work/config.alloy"
# Honor any environment-specific log namespace list.
namespaces=$(yq -Nr 'select(.kind == "HelmRelease" and .spec.releaseName == "alloy").spec.values.alloy.extraEnv[]? | select(.name == "LOG_NAMESPACES").value' "$work/releases.yaml")
# Validate the program with the selected environment.
LOG_NAMESPACES="$namespaces" alloy validate "$work/config.alloy"

# Verify each pinned release against its published templates and schema.
for release in prometheus grafana loki tempo alloy; do
  # Select the release by its stable Helm name.
  RELEASE="$release" yq -Ne 'select(.kind == "HelmRelease" and .spec.releaseName == strenv(RELEASE)) | .spec' "$work/releases.yaml" > "$work/spec.yaml"
  # Resolve the source name from the selected chart.
  source=$(yq -e '.chart.spec.sourceRef.name' "$work/spec.yaml")
  # Resolve the source URL without changing the operator's Helm repositories.
  SOURCE="$source" yq -Ne 'select(.kind == "HelmRepository" and .metadata.name == strenv(SOURCE)) | .spec.url' "$work/pre.yaml" > "$work/url"
  # Require an exact chart version.
  version=$(yq -e '.chart.spec.version' "$work/spec.yaml")
  # Read the effective release values.
  yq -e '.values' "$work/spec.yaml" > "$work/values.yaml"
  # Fetch the same package and bundled dependencies that Flux will use.
  helm pull "$release" --version "$version" --repo "$(<"$work/url")" --untar --untardir "$work"
  # Target the installed K3s release in both checks.
  flags=(--namespace monitoring --kube-version v1.37.4-rc3+k3s1 -f "$work/values.yaml")
  # Check chart templates and values.
  helm lint "$work/$release" "${flags[@]}"
  # Render without installing or contacting a cluster.
  helm template "$release" "$work/$release" "${flags[@]}" --skip-tests > "$work/$release.yaml"
  # Reject invalid resources, unsupported API versions and unknown fields.
  kubeconform -strict -summary -kubernetes-version 1.37.0 "$work/$release.yaml"
done

# Extract the generated Prometheus server configuration.
yq -Ne 'select(.metadata.name == "prometheus-server" and .kind == "ConfigMap").data."prometheus.yml"' "$work/prometheus.yaml" > "$work/prometheus.yml"
# Ignore only the runtime paths mounted by Kubernetes.
promtool check config --syntax-only "$work/prometheus.yml"
# Extract the actual alert groups from the chart ConfigMap.
yq -Ne 'select(.metadata.name == "prometheus-server" and .kind == "ConfigMap").data."alerting_rules.yml"' "$work/prometheus.yaml" > "$work/alerts.yml"
# Validate expressions, alert labels and annotation templates.
promtool check rules "$work/alerts.yml"
# Run the synthetic tests next to the rendered rules they reference.
cp "$base/tests/alerts.test.yaml" "$work/"
# Verify thresholds, joins and pending durations against synthetic metrics.
promtool test rules "$work/alerts.test.yaml"
# Read the Alertmanager configuration without creating a Secret.
yq -Ne 'select(.metadata.name == "prometheus-alertmanager" and .kind == "ConfigMap").data."alertmanager.yml"' "$work/prometheus.yaml" > "$work/alertmanager.yml"
# Check the internal route and receiver.
amtool check-config "$work/alertmanager.yml"
# Validate the inline volume sampler as Bash.
yq -Ne 'select(.kind == "DaemonSet").spec.template.spec.containers[] | select(.name == "claim-usage").args[0]' "$work/prometheus.yaml" | bash -n
# Validate Loki's actual generated configuration.
yq -Ne 'select(.metadata.name == "loki" and .kind == "ConfigMap").data."config.yaml"' "$work/loki.yaml" > "$work/loki-config.yml"
# Verify storage, schema and compactor settings offline.
loki -config.file="$work/loki-config.yml" -verify-config=true
# Extract Tempo's generated monolithic configuration.
yq -Ne 'select(.metadata.name == "tempo" and .kind == "ConfigMap").data."tempo.yaml"' "$work/tempo.yaml" > "$work/tempo-config.yml"
# Parse the backend worker, storage and receiver settings offline.
tempo -config.file="$work/tempo-config.yml" -config.verify=true
