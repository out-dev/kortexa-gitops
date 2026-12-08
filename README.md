# Kortexa GitOps

Flux reconciles `main` from this repository into two k3s clusters. The shared Flux instance enables helm-controller to reconcile HelmRelease resources in both clusters. Test reads `clusters/test` and production reads `clusters/production`.

1. Provision the existing Flux App credentials through **Repository environments** in `out-dev/kortexa-config`. Prepare the repository runner and complete the migration checkpoints for existing installations before merging the new roots. Follow the [operator setup](docs/operator-setup.md).
2. Dispatch **Set up Flux** on `main` twice for test, then twice for production. Each run verifies one server, installs Flux Operator with Helm and checks the fetched and applied revisions.
3. Merge the hello-world release configuration to `main`. Flux installs the chart in both clusters, with ingress at `hw-test.kortexa.eu` in test and `hw.kortexa.eu` in production. Follow the [application walkthrough](docs/operator-setup.md#application-handoff) to verify each release.
4. Publish the test k3s OIDC documents through the test HTTPS load balancer. Follow the [OIDC publishing steps](docs/operator-setup.md#publish-the-test-oidc-documents) after exporting discovery and JWKS to the local runner.

5. After configuring the test identity's federated credential and vault access, Flux installs External Secrets Operator and synchronizes the test vault. [Operator checks](docs/operator-setup.md#verify-test-key-vault-sync)

Sign in to GHCR with package read access, then open this checkout in the `kortexa-gitops-devcontainer` dev container. Run the setup CLI from the repository root with:

```text
uv run --project setup-cli --locked kortexa-gitops-setup --help
```

See the [local runner guide](local-runner/README.md) to register and operate `kortexa-gitops-runner` for `out-dev/kortexa-gitops`.
