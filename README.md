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

The [Keycloak image](docs/operator-setup.md#kortexa-keycloak-themes) defaults to `kortexa` for sign-in and the Admin Console in every realm, including `master`. Publish it to GHCR, verify the pull secret and deploy the pinned digest to test. Check [both sign-in paths](docs/operator-setup.md#enable-the-kortexa-login-theme) and [each realm's Admin Console](docs/operator-setup.md#verify-the-kortexa-admin-theme) before promoting the same digest to production. Repeat the checks there. Explicit theme choices take precedence.

## Kortexa CMS

Both sites use the Blank recipe. Sign in to [test](https://cms-test.kortexa.eu/Admin) or [production](https://cms.kortexa.eu/Admin). After PostgreSQL and External Secrets are ready, sync the CMS credentials, enable the database components, deploy the verified private image and complete [private setup](docs/operator-setup.md#kortexa-cms). Enable Traefik only after verification. Release test before production.

The CMS provisions a separate PostgreSQL database for the [manually created Kortexa website tenant](docs/operator-setup.md#kortexa-website-database). Verify the database on test before production. The production CMS ingress routes both `cms.kortexa.eu` and `kortexa.eu` to Orchard. Assign `kortexa.eu` to the website tenant in Orchard.

## Outline

Outline runs only in [production](https://know.kortexa.eu). After production Keycloak and PostgreSQL are ready, [configure Outline](docs/operator-setup.md#outline) and sync the production vault before enabling the app in Flux. One Outline pod runs with a private Redis sidecar, persistent local storage and a dedicated database in the existing PostgreSQL cluster.

## Cognee

Sign in to [Cognee test](https://knowledge-test.kortexa.eu/local-login) or [Cognee production](https://knowledge.kortexa.eu/local-login) with a Cognee account. [Configure the initial administrator through Key Vault](docs/operator-setup.md#cognee-administrator) separately in each environment. [Regular account registration](docs/operator-setup.md#cognee) requires a private tunnel.

Each cluster stores files and embedded databases on a separate local volume and uses the stage's [Foundry account and models](https://github.com/out-dev/kortexa-cluster/blob/main/docs/operator-setup.md#microsoft-foundry-for-cognee). After both models, External Secrets and the vault store are ready, [sync all four settings](https://github.com/out-dev/kortexa-config/blob/main/README.md#cognee-credentials) and verify test before production.

## Kagent, Agentgateway and SkillHub

After CloudNativePG, External Secrets and Foundry are ready, sync the [vault mappings](https://github.com/out-dev/kortexa-config/blob/main/README.md#kagent-agentgateway-and-skillhub) for each cluster. Review the [public routes and verification steps](docs/operator-setup.md#kagent-agentgateway-and-skillhub) before merging. Each application has a dedicated PostgreSQL database and a separate local `kortexa_admin` login. Kagent sends model requests through Agentgateway.

## Monitoring

After Keycloak and the [Grafana vault mappings](https://github.com/out-dev/kortexa-config/blob/main/README.md#grafana-credentials) are ready, review [test](docs/operator-setup.md#test-monitoring) and [production](docs/operator-setup.md#production-monitoring) independently before merging to `main`. Flux reconciles each cluster's namespace, policies and credentials before the five releases. Only Grafana has a public route in [test](https://monitoring-test.kortexa.eu) and [production](https://monitoring.kortexa.eu). The [runbook](docs/monitoring.md) covers verification, alerts, upgrades and recovery.
