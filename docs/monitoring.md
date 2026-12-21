# Monitoring runbook

## Scope and dependencies

Flux reads `clusters/test` and `clusters/production` from `main`. Each cluster has its own monitoring stack and local storage. K3s owns Traefik and local-path. Traefik keeps its existing `externalTrafficPolicy: Cluster`. The Hetzner HTTPS listener terminates TLS and forwards to Traefik on port 80. Only Grafana has an ingress. The firewall restricts node HTTP access to the load balancer.

The store component permits `monitoring` in the existing stage-specific ClusterSecretStore. Restrict permission to author ExternalSecrets in this namespace to trusted operators. That store can access other vault keys. The prerequisites for each cluster wait for Keycloak and its database chain. Flux waits for the ExternalSecret, repositories and policies before reconciling the corresponding release overlay. The five releases run concurrently. All stateful services have one replica.

| Release | Pinned upstream chart values | Data and dependency |
| --- | --- | --- |
| Prometheus | [31.3.1](https://github.com/prometheus-community/helm-charts/blob/prometheus-31.3.1/charts/prometheus/values.yaml) | 10Gi TSDB. Scrapes every 60s. Expires the oldest blocks at 7d or 8GB, whichever comes first. |
| Alertmanager | [2.6.0](https://github.com/prometheus-community/helm-charts/blob/alertmanager-2.6.0/charts/alertmanager/values.yaml) | Bundled with Prometheus. 1Gi for silences and notification state. Internal receiver only. No outbound notification. |
| Node Exporter | [6.0.1](https://github.com/prometheus-community/helm-charts/blob/prometheus-node-exporter-6.0.1/charts/prometheus-node-exporter/values.yaml) | Bundled DaemonSet with read-only host metrics and a local claim sampler. |
| kube-state-metrics | [9.2.0](https://github.com/prometheus-community/helm-charts/blob/kube-state-metrics-9.2.0/charts/kube-state-metrics/values.yaml) | Bundled. Only selected resource collectors and metric families. |
| Loki | [22.6.0](https://github.com/grafana-community/helm-charts/blob/loki-22.6.0/charts/loki/values.yaml) | Monolithic. 10Gi filesystem TSDB, 24h index periods, compactor retention 48h with delayed deletion. Ingestion budget 0.04 MB/s with a 2 MB burst. |
| Tempo | [3.2.2](https://github.com/grafana-community/helm-charts/blob/tempo-3.2.2/charts/tempo/values.yaml) | Single binary. 5Gi local traces and WAL, 24h retention, 40,000 bytes/s with a 2 MB burst. |
| Alloy | [1.17.0](https://github.com/grafana/alloy/blob/v1.23.0/operations/helm/charts/alloy/values.yaml) | One API-based reader for application logs and one OTLP trace pipeline. No metrics scraping. |
| Grafana | [15.5.0](https://github.com/grafana-community/helm-charts/blob/grafana-15.5.0/charts/grafana/values.yaml) | 1Gi SQLite. Uses the four keys in `grafana-credentials`, three internal data sources and eight file-provisioned dashboards. |

[Resource settings](../workloads/infrastructure/monitoring/base) total 815m CPU requests, 1,928Mi memory requests and 4,800Mi memory limits for steady-state containers. Override values with targeted HelmRelease patches in the environment overlay. The five claims request a combined 27Gi. K3s local-path uses the node filesystem without individual quotas. Prometheus measures `8GB` in binary units. [Block retention](https://prometheus.io/docs/prometheus/latest/storage/) and [Loki compaction](https://grafana.com/docs/loki/latest/operations/storage/retention/) are asynchronous. Leave room for WAL, compaction, other applications and backup operations. Tune ingestion at source before raising budgets.

The sampler in [volume-usage.yaml](../workloads/infrastructure/monitoring/base/volume-usage.yaml) measures allocated blocks every five minutes. It has read-only mounts for exactly five claims and uses `DAC_READ_SEARCH` to traverse different owners' directories. It has no Kubernetes token. The kubelet reports the whole disk for these local volumes. This design assumes a single node and stable claim names. Node Exporter waits for all five claims to exist.

## Installation and verification

Follow the [test](operator-setup.md#test-monitoring) or [production](operator-setup.md#production-monitoring) prerequisites. Select the corresponding kubeconfig. Use the same `stage` in all commands below. Run from the repository root in Bash. Local validation needs kubectl with Kustomize, Helm, Mike Farah yq v4, kubeconform and the matching component tools (promtool 3.17.0, amtool 0.35.1, Alloy 1.23.0, Loki 3.7.11 and Tempo 3.1.2). None are added to the cluster by validation.

```bash
# Choose test or production to match the active kubeconfig.
stage=test
# Resolve the expected node and endpoints for this stage.
case "$stage" in
  # Select the test node and Grafana host.
  test) expected=ubuntu-16gb-nbg1-0; grafana=monitoring-test.kortexa.eu; address=157.90.237.186 ;;
  # Select the production node and Grafana host.
  production) expected=ubuntu-16gb-nbg1-1; grafana=monitoring.kortexa.eu; address=2.31.150.189 ;;
  # Reject an unknown stage.
  *) exit 2 ;;
esac
# Stop if the active cluster differs from the intended single node.
[[ $(kubectl get nodes -o name) == "node/$expected" ]] || exit 1
# Inspect the node version and addresses.
kubectl get nodes -o wide
# Check installed prerequisites and the current shared ingress policy.
kubectl -n flux-system get kustomization "$stage-keycloak" "$stage-pg-store"
# Verify the existing K3s ingress configuration.
kubectl -n kube-system get helmchartconfig,svc
# Inspect the selected cluster root, without reading Secret values.
kubectl kustomize "clusters/$stage"
# Render both roots and validate chart values, generated resources and component configurations.
bash scripts/validate-monitoring.sh test
# Validate the production overlay against the same chart versions.
bash scripts/validate-monitoring.sh production
```

Only **merge after review**. A merge triggers installation. Avoid a manual Helm install. Flux will pick up the revision automatically. To accelerate and verify it after approval, use the selected cluster context.

```bash
# Request the latest reviewed main revision.
flux reconcile kustomization flux-system --with-source
# Verify that the existing policy remains Cluster.
kubectl -n kube-system get svc traefik -o jsonpath='{.spec.externalTrafficPolicy}'
# Confirm the store revision includes monitoring.
flux reconcile kustomization "$stage-pg-store"
# Wait for the secret and policies to become ready.
flux reconcile kustomization "$stage-monitoring-prerequisites"
# Confirm the ExternalSecret is synced without printing credential values.
kubectl -n monitoring wait --for=condition=Ready externalsecret/grafana-credentials --timeout=5m
# Reconcile the five chart releases.
flux reconcile kustomization "$stage-monitoring" --timeout=15m
# Confirm the selected versions and Ready conditions.
flux get helmreleases -n flux-system
# Expect eight workload pods, five Bound claims and only the Grafana ingress.
kubectl -n monitoring get pods,pvc,svc,ingress,networkpolicy
```

## Publish Grafana separately

The [test](../workloads/infrastructure/monitoring/test) and [production](../workloads/infrastructure/monitoring/production) overlays each reference their own `public` directory after firewall verification. The HTTPS listener is the only trusted entry point. Before any firewall rollback or migration that could allow direct HTTP, remove the `public` reference and reconcile to withdraw access. Restore it only after confirming the firewall blocks direct requests even with a forged scheme.

```bash
# Verify the HTTPS endpoint with certificate validation enabled.
curl -fsS "https://$grafana/api/health"
# Confirm a forged scheme cannot bypass the balancer from an external workstation.
curl --max-time 10 -sS -o /dev/null -w '%{http_code}\n' -H "Host: $grafana" -H 'X-Forwarded-Proto: https' "http://$address/api/health"
```

Expect a denial or blocked connection on the direct test. Verify public HTTP is redirected or blocked. Verify all existing routes after any firewall change.

Sign in to Grafana on [test](https://monitoring-test.kortexa.eu) or [production](https://monitoring.kortexa.eu) as a viewer and confirm editing is denied. Check an authorized organization admin and a user without a Grafana role. Confirm the latter cannot sign in. Local and anonymous login are disabled. Verify **Dashboards → Kortexa** for cluster overview, node CPU and memory, disk, namespaces, pod health, logs, PostgreSQL and monitoring health. Check all three data sources in Explore. Confirm an unauthenticated request cannot read dashboards.

## Telemetry and alert checks

Prometheus scrapes node and workload metrics, the kubelet's authenticated cAdvisor endpoint, the other backends and CloudNativePG pods on the named metrics port 9187. It needs no database login. Inspect the targets and internal Alertmanager with separate loopback-only forwards, each in its own terminal.

```bash
# Inspect targets, rules and retention flags locally.
kubectl -n monitoring port-forward svc/prometheus-server 9090:80
# Review active alerts and silences locally.
kubectl -n monitoring port-forward svc/prometheus-alertmanager 9093:9093
```

```bash
# Inspect failures and check that cAdvisor and PostgreSQL are present.
curl -fsS http://127.0.0.1:9090/api/v1/targets | jq '.data.activeTargets[] | [.labels.job,.health,.lastError]'
# Check both active retention settings.
curl -fsS http://127.0.0.1:9090/api/v1/status/flags | jq '.data | with_entries(select(.key | contains("retention")))'
# Inspect rule health and currently firing alerts.
curl -fsS http://127.0.0.1:9090/api/v1/rules | jq '.data.groups[].rules[] | [.name,.health,.state]'
# Verify Alertmanager accepts API requests.
curl -fsS http://127.0.0.1:9093/api/v2/alerts | jq 'map(.labels.alertname)'
```

For an approved test of end-to-end routing, temporarily add a rule with `expr: vector(1)` in a reviewed test patch. Verify it appears in both UIs, revert the patch and verify resolution. CPU and memory alerts use 85%, free disk 15%, free inodes 10% and monitored claim usage 80%. Inspect [all rules](../workloads/infrastructure/monitoring/base/alerts.yaml) for durations and collection failures. A node outage also stops its local alerts.

Alloy reads pod logs from `default`, `cloud-native-pg`, `keycloak` and `kortexa-cms`. Production also includes `outline` through `LOG_NAMESPACES` and a namespace-specific RoleBinding. It filters probes, debug and trace verbosity and oversize lines. Never log credentials. Instrumented pods in these namespaces must opt into OTLP with pod label `monitoring.kortexa.eu/otlp: "true"`. Send traces via gRPC to `alloy.monitoring.svc:4317` or HTTP to `http://alloy.monitoring.svc:4318/v1/traces`. Include resource attributes `k8s.namespace.name`, `k8s.pod.name` and `k8s.container.name`. Emit a matching 32-hex-digit `trace_id` in application logs. Avoid simultaneous direct exports to Tempo. Existing applications need instrumentation to produce real spans.

When a reader starts, Alloy drops lines older than 30 minutes to prevent replaying days of pod history into Loki. After longer collection outages, recover older lines from the source if available. Previously ingested logs still have 48-hour retention. Pod names remain searchable as structured metadata. The per-container instance label is removed to keep stream counts low.

For a trace smoke test, forward the Alloy HTTP port in another terminal. Use a disposable trace with a current timestamp.

```bash
# Open a local tunnel to the internal OTLP receiver.
kubectl -n monitoring port-forward svc/alloy 4318:4318
```

```bash
# Generate a distinct trace identifier for this test.
trace=$(openssl rand -hex 16)
# Record the start timestamp in nanoseconds.
start=$(date +%s%N)
# Submit a 10 ms smoke span through Alloy.
curl -fsS -H 'Content-Type: application/json' http://127.0.0.1:4318/v1/traces --data-binary @- <<EOF
{"resourceSpans":[{"resource":{"attributes":[{"key":"service.name","value":{"stringValue":"monitoring-smoke"}}]},"scopeSpans":[{"spans":[{"traceId":"$trace","spanId":"1234567890abcdef","name":"smoke","startTimeUnixNano":"$start","endTimeUnixNano":"$((start+10000000))"}]}]}]}
EOF
# Look up this ID in Tempo Explore after the five-second batch interval.
printf '%s\n' "$trace"
```

A port-forward bypasses normal network policy. Also test from one labeled application and one unlabeled pod. Confirm the latter cannot export, then open a real log entry in Grafana and follow the trace link back to its namespace logs and metrics.

## Resources and troubleshooting

```bash
# Compare actual CPU and memory usage with requests.
kubectl top pods -n monitoring --containers
# Inspect capacity requests and volume bindings.
kubectl get pvc -n monitoring -o wide
# Check allocated bytes, using the Prometheus forward above.
curl -fsSG http://127.0.0.1:9090/api/v1/query --data-urlencode 'query=kortexa_pvc_used_bytes' | jq '.data.result'
# Inspect controller messages, deployment failures and scheduling constraints.
kubectl -n flux-system get helmreleases,kustomizations
# List recent namespace events.
kubectl -n monitoring get events --sort-by=.lastTimestamp
# Review the collector locally without publishing potentially sensitive logs.
kubectl -n monitoring logs deploy/alloy -c alloy --tail=80
```

If Node Exporter is pending, check all five claims first. A new claim waits for its first consumer. Verify names against the sampler after a chart upgrade. For a failed scrape inspect the target error, RBAC, network policy and TLS chain. If Grafana sign-in fails, check realm client roles, the exact HTTPS callback, reachability of the issuer and the ExternalSecret status. After OIDC secret rotation, confirm a fresh successful sync and run `kubectl -n monitoring rollout restart deployment/grafana`. Keep the encryption key stable. Watch for dropped telemetry, disk growth and OOM restarts over the first 48 hours.

## Upgrade and rollback

Change one chart version and its associated values at a time. Review upstream breaking changes, ARM64 support and rendered claims. Test backups first. Validate both stages with the commands above, review the diff, then merge and repeat the checks above. For an upgrade rollback, revert the upgrade commit on a branch and merge it after validation. If a data format was migrated, restore a compatible backup before starting the previous version. Never roll back by deleting the namespace or its claims.

```bash
# Inspect the currently deployed release history.
helm history grafana -n monitoring
# Revert only the reviewed upgrade on a new branch.
git revert "$upgrade_commit"
# Check the restored pins before opening the rollback pull request.
bash scripts/validate-monitoring.sh test
# Validate the production overlay against the same chart versions.
bash scripts/validate-monitoring.sh production
```

## Backup and recovery

Back up the five volumes off-node before upgrades. Retain the matching Git revision, Azure vault versions and Grafana secret key in protected storage. Local-path uses reclaim policy Delete. For a consistent cold backup schedule downtime, stop writes and keep external telemetry producers paused. Use a private, encrypted backup destination outside the checkout. Select the verified SSH endpoint for the selected stage in `node`.

```bash
# Suspend Flux reconciliation during the maintenance window.
flux suspend kustomization "$stage-monitoring"
# Pause automatic Helm operations for the five releases.
for component in alloy prometheus grafana loki tempo; do
  # Suspend this release in flux-system.
  flux suspend helmrelease "monitoring-$component"
done
# Stop the collectors and stateful deployments.
kubectl -n monitoring scale deployment/alloy deployment/prometheus-server deployment/grafana --replicas=0
# Stop the remaining stateful writers.
kubectl -n monitoring scale statefulset/loki statefulset/tempo statefulset/prometheus-alertmanager --replicas=0
# Confirm only kube-state-metrics and the read-only Node Exporter collector remain.
kubectl -n monitoring get pods
# Map each claim to its exact local directory on the selected server.
kubectl get pv -o 'custom-columns=NS:.spec.claimRef.namespace,CLAIM:.spec.claimRef.name,DIR:.spec.local.path'
```

For each stopped claim, set `claim` and `volume` from the mapping above. Use a new backup directory for each run. Restrict paths to verified K3s local volumes. Verify the archive exits successfully before accepting it.

```bash
# Restrict backup file access.
umask 077
# Stream the selected directory including SQLite journals, WAL and compactor markers.
ssh -o StrictHostKeyChecking=yes "$node" "sudo -n tar --numeric-owner -C '$volume' -cpf - ." > "$backup/$claim.tar"
# Check archive readability.
tar -tf "$backup/$claim.tar" >/dev/null
```

For a restore drill, use an isolated node with matching chart versions and fresh claims. Stop writers as above. Resolve the new local paths again. Only extract into an empty, verified replacement volume. Preserve the previous data until recovery has been tested.

```bash
# Restore one archive with the original numeric ownership.
ssh -o StrictHostKeyChecking=yes "$node" "sudo -n tar --numeric-owner -C '$volume' -xpf -" < "$backup/$claim.tar"
# Restore the desired replica counts after all claims and credentials are ready.
kubectl -n monitoring scale statefulset/loki statefulset/tempo statefulset/prometheus-alertmanager --replicas=1
# Start Grafana, Prometheus and Alloy again.
kubectl -n monitoring scale deployment/grafana deployment/prometheus-server deployment/alloy --replicas=1
# Resume Helm reconciliation.
for component in loki tempo prometheus grafana alloy; do
  # Resume the selected release.
  flux resume helmrelease "monitoring-$component"
done
# Return the stack to Git reconciliation.
flux resume kustomization "$stage-monitoring"
```

Repeat the smoke checks. Verify historical data within retention, new writes, Grafana login and alert state. For multiple nodes, migrate the filesystem backends and SQLite before scaling, replace the five-claim sampler with storage-provider metrics, discover Node Exporter per node, and shard log collection to avoid duplicates.
