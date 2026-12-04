# Repository guidance


## Change and deployment rules

- Use reusable GitHub Actions workflows (`workflow_call`) for pipeline logic. For the initial rollout, trigger main workflows manually with `workflow_dispatch`.
- Start reusable workflows with checkout, Azure login, then preparation and validation of stage-specific variables and required secrets. Run pipeline-specific tasks after preparation. Use the Azure login action directly in each reusable workflow.
- Use Bash for shell scripts in the dev container, CI and on Linux servers. Use PowerShell for scripts that must run on the Windows host.
- When creating any script or adding a script section, including inline scripts in workflows and actions, add short English comments that explain each statement. Place one comment above each multiline statement and explain it as a unit.
- Maintain the deployment sequence in README.md and the operator steps in docs/operator-setup.md. Write guidance in English.
- Bootstrap one exact server per manual run through the repository runner and its verified SSH host entries.
- Keep environment differences in the environment settings and cluster roots. Flux reads main with the existing GitHub App. Keep private keys, kubeconfigs and generated Kubernetes Secrets outside Git.
- Render both cluster roots, validate workflows and check Bash scripts. Verify live reconciliation on each server before declaring its deployment healthy.
