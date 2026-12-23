# Kortexa GitOps

Flux reconciles `main` from this repository into two k3s clusters. The shared Flux instance enables helm-controller to reconcile HelmRelease resources in both clusters. Test reads `clusters/test` and production reads `clusters/production`.

1. Provision the existing Flux App credentials through **Repository environments** in `out-dev/kortexa-config`. Prepare the repository runner and complete the migration checkpoints for existing installations before merging the new roots. Follow the [operator setup](docs/operator-setup.md).
2. Dispatch **Set up Flux** on `main` twice for test, then twice for production. Each run verifies one server, installs Flux Operator with Helm and checks the fetched and applied revisions.
3. Merge the hello-world release configuration to `main`. Flux installs the chart in both clusters, with ingress at `hw-test.kortexa.eu` in test and `hw.kortexa.eu` in production. Follow the [application walkthrough](docs/operator-setup.md#application-handoff) to verify each release.
4. Publish each cluster's k3s OIDC documents through its HTTPS load balancer. Follow the [OIDC publishing steps](docs/operator-setup.md#publish-the-oidc-documents) after exporting discovery and JWKS to the local runner.

5. Flux installs External Secrets Operator in both clusters. Each cluster synchronizes its own Key Vault after the federated credential and vault access are configured. [Operator checks](docs/operator-setup.md#verify-external-secrets-operator)
6. On test, Flux installs CloudNativePG and syncs credentials for PostgreSQL and pgAdmin. Verify the database and HTTPS login using the [PostgreSQL and pgAdmin handoff](docs/operator-setup.md#test-postgresql-and-pgadmin). Production deploys CloudNativePG with its own vault credentials. See the [production PostgreSQL handoff](docs/operator-setup.md#production-postgresql).

Sign in to GHCR with package read access, then open this checkout in the `kortexa-gitops-devcontainer` dev container. Run the setup CLI from the repository root with:

```text
uv run --project setup-cli --locked kortexa-gitops-setup --help
```

See the [local runner guide](local-runner/README.md) to register and operate `kortexa-gitops-runner` for `out-dev/kortexa-gitops`.

## Keycloak

After PostgreSQL is ready, verify the vault entries, DNS and TLS for [test](docs/operator-setup.md#test-keycloak) or [production](docs/operator-setup.md#production-keycloak) before merging the rollout. Flux synchronizes the database password, configures the dedicated PostgreSQL login, then reconciles the Keycloak database and application. Keycloak runs in the keycloak namespace and applies its own schema migrations to its database in the existing PostgreSQL cluster.

For the [Kortexa login theme](docs/operator-setup.md#kortexa-login-theme), publish the image to GHCR and verify the pull secret before deploying. Release the pinned digest to test first, then promote the same digest to production.

To [enable the theme](docs/operator-setup.md#enable-the-kortexa-login-theme), select the `kortexa` realm in the [test](https://iam-test.kortexa.eu/admin/) or [production](https://iam.kortexa.eu/admin/) Admin Console. Choose **Realm settings → Themes → Login theme → kortexa** and click **Save**. Each environment has its own setting.

## Kortexa CMS

Both sites use the Blank recipe. Sign in to [test](https://cms-test.kortexa.eu/Admin) or [production](https://cms.kortexa.eu/Admin). After PostgreSQL and External Secrets are ready, sync the CMS credentials, enable the database components, deploy the verified private image and complete [private setup](docs/operator-setup.md#kortexa-cms). Enable Traefik only after verification. Release test before production.

The test CMS also provisions the [Orchard training database](docs/operator-setup.md#orchard-training-database) `orchard-tentant-training`. Verify it after Flux reconciles the test CMS.

## Outline

Outline runs only in [production](https://know.kortexa.eu). After production Keycloak and PostgreSQL are ready, [configure Outline](docs/operator-setup.md#outline) and sync the production vault before enabling the app in Flux. One Outline pod runs with a private Redis sidecar, persistent local storage and a dedicated database in the existing PostgreSQL cluster.

## Cognee

Sign in to [Cognee test](https://knowledge-test.kortexa.eu/local-login) or [Cognee production](https://knowledge.kortexa.eu/local-login) with a Cognee account. [Configure the initial administrator through Key Vault](docs/operator-setup.md#cognee-administrator) separately in each environment. [Regular account registration](docs/operator-setup.md#cognee) requires a private tunnel.

Each cluster stores files and embedded databases on a separate local volume and uses the stage's [Foundry account and models](https://github.com/out-dev/kortexa-cluster/blob/main/docs/operator-setup.md#microsoft-foundry-for-cognee). After both models, External Secrets and the vault store are ready, [sync all four settings](https://github.com/out-dev/kortexa-config/blob/main/README.md#cognee-credentials) and verify test before production.

## Monitoring

After Keycloak and the [Grafana vault mappings](https://github.com/out-dev/kortexa-config/blob/main/README.md#grafana-credentials) are ready, review [test](docs/operator-setup.md#test-monitoring) and [production](docs/operator-setup.md#production-monitoring) independently before merging to `main`. Flux reconciles each cluster's namespace, policies and credentials before the five releases. Only Grafana has a public route in [test](https://monitoring-test.kortexa.eu) and [production](https://monitoring.kortexa.eu). The [runbook](docs/monitoring.md) covers verification, alerts, upgrades and recovery.
