# Repository guidance


## Change and deployment rules

- Use reusable GitHub Actions workflows (`workflow_call`) for pipeline logic. For the initial rollout, trigger main workflows manually with `workflow_dispatch`.
- Start reusable workflows with checkout, Azure login, then preparation and validation of stage-specific variables and required secrets. Run pipeline-specific tasks after preparation. Use the Azure login action directly in each reusable workflow.
- Use Bash for shell scripts in the dev container, CI and on Linux servers. Use PowerShell for scripts that must run on the Windows host.
- When creating any script or adding a script section, including inline scripts in workflows and actions, add short English comments that explain each statement. Place one comment above each multiline statement and explain it as a unit.
- Maintain the deployment sequence in [README.md](README.md), the operator steps in [operator setup](docs/operator-setup.md) and the [Terraform runbook](docs/workload-runbook.md) whenever changes affect them. Write repository guidance in English.
- Bootstrap Azure storage once and reuse its existing state. Use the bootstrap container for its state. Separate Terraform roots by state key. Use the exact server name as its state container. Follow the operator setup migration before switching an existing production backend.
- Keep Terraform roots independently runnable. Use explicit node addresses and namespace names as handoffs. Document imports and verify the plan before transferring ownership of an existing resource.
- Reuse the same Terraform roots in both environments. Keep environment differences in server tfvars and bootstrap values. Each server owns its own firewall. Select one server by exact name per operation.
- Keep deployment secret values in the selected environment Key Vault. Keep plaintext credentials, private keys, kubeconfigs, Terraform state and plans outside Git. Treat generated Kubernetes Secrets, Terraform plans and state as sensitive.
- Check Terraform formatting, validate providers, and check host script syntax. Changes affecting connectivity, migrations or recovery also require the matching live smoke test before declaring a deployment healthy.
