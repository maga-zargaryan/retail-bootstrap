# Operations

This layer is applied **locally by an administrator** (it creates the roles every
pipeline uses, so no pipeline can change it). It is never destroyed.

## Routine apply

```bash
export GITHUB_TOKEN=$(gh auth token)
cd terraform
terraform init
terraform plan  -var-file=../config/bootstrap.tfvars -out=tfplan
terraform apply tfplan
```

Open a pull request for the change first (`ci.yml` runs fmt, validate, tflint and
Trivy), apply from the branch after review, then merge.

## Common tasks

| Task | Change in `config/bootstrap.tfvars` (not committed) | Effect |
|---|---|---|
| Enable production stages | `production_enabled = true` | Sets `PRODUCTION_ENABLED` in retail-platform-infra and retail-infra |
| Change the alert address | `alert_email = "…"` | Updates the `ALERT_EMAIL` secret in every retail-infra environment and the budget email |
| Add a production approver | `github_reviewer_ids = [<id>, …]` (`gh api users/<login> --jq .id`) | Required reviewers on the `production` environments |
| Protect a repository's `main` | add its key to `protected_repositories` | Requires the `ci` check and a PR; no force pushes |
| Change the budget | `budget_limit_usd = "…"` | Monthly budget and its alerts |

| Task | Change in code |
|---|---|
| Give a pipeline a new AWS permission | `terraform/iam_deploy_policies.tf`: add the narrowest action/resource to that repository's policy |
| Allow a new AWS service-linked role | `local.service_linked_roles` in `iam_deploy_policies.tf` |
| Add a CI role / environment | `local.ci_roles` in `github_oidc.tf` (environments, variables and trust follow automatically) |

## First time in a new account

1. Copy `config/bootstrap.tfvars.example` to `config/bootstrap.tfvars` and fill it in
   (existing zone name and ID, alert email, reviewer IDs).
2. Comment out the backend in `terraform/backend.tf`, `terraform init`, apply: this creates
   the state bucket, roles and the four repositories with local state.
3. Restore the backend and `terraform init -migrate-state` (answer `yes`), then delete the
   local `terraform.tfstate`.
4. Push `main` to each repository, list them in `protected_repositories`, apply again.

## What must never happen

| Never | Why |
|---|---|
| Remove `prevent_destroy` / `ignore_changes` from the Route53 zone | The zone is shared with other projects in the account and must never be deleted or modified from here |
| Manage the GitHub OIDC provider here | It is one per account; it is looked up so no project's destroy can break another's CI |
| Commit `config/bootstrap.tfvars` | It holds the alert email |

## Common problems

| Symptom | Fix |
|---|---|
| `terraform init` fails: state bucket does not exist | First run in an account: follow "First time" above |
| A pipeline gets `AccessDenied` | The deploy policy lacks that action/resource: add the narrowest statement, apply |
| `AssumeRoleWithWebIdentity` denied | The job's GitHub environment does not match the role's trust (check `environment:` in the workflow) or the repository was recreated (new ID): apply again |
| GitHub provider errors | `GITHUB_TOKEN` not exported, or the token lacks `repo`/`admin` scopes |
