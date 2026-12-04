# Kortexa GitOps

Flux reconciles `main` from this repository into two k3s clusters. Test reads `clusters/test` and production reads `clusters/production`.

1. Configure each GitHub environment, its Key Vault references, and the repository runner's SSH access. Follow the [operator setup](docs/operator-setup.md).
2. Dispatch **Set up Flux** on `main` for `ubuntu-4gb-nbg1-1` (test), verify reconciliation, then repeat for `ubuntu-16gb-hel1-2` (production).
3. Release applications by merging image version changes into the selected environment's overlay on `main`. Flux pulls those changes using the existing GitHub App. See the [application handoff](docs/operator-setup.md#application-handoff).

Open this checkout in the `kortexa-gitops-devcontainer` dev container. Run the setup CLI from the repository root with:

```text
uv run --project setup-cli --locked kortexa-gitops-setup --help
```

See the [local runner guide](local-runner/README.md) to register and operate `kortexa-gitops-runner` for `out-dev/kortexa-gitops`.
