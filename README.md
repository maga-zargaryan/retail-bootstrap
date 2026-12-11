# retail-bootstrap

> Part of **Retail Store** · [retail-app](https://github.com/maga-zargaryan/retail-app) (source) · **retail-bootstrap** → [retail-platform-infra](https://github.com/maga-zargaryan/retail-platform-infra) → [retail-infra](https://github.com/maga-zargaryan/retail-infra)
>
> See [retail-app](https://github.com/maga-zargaryan/retail-app) for how the layers fit together.

Long-lived foundation for the Retail Store project. Applied **locally by an
administrator**, because it creates the roles every other pipeline uses. Nothing
here is torn down when environments are destroyed, and it costs close to nothing.

```text
retail-bootstrap ─► retail-platform-infra ─► retail-infra
                                   ▲
                    retail-app ────┘ (images into ECR)
```

## How the projects link

Four repositories, applied in this order. Each one hands its outputs to the next through **SSM Parameter Store** (`/retail-store/...`), never through another repo's Terraform state. Images travel through **ECR**; the version that runs is chosen in retail-infra.

```mermaid
flowchart LR
  B["retail-bootstrap<br/>state bucket · CI roles · GitHub settings · DNS zone"]
  P["retail-platform-infra<br/>ECR · VPC · endpoints · KMS · certificate"]
  A["retail-app<br/>5 services · tests · scans · images"]
  I["retail-infra<br/>ECS · databases · queue · ALB · alarms"]
  B -- "SSM: zone, boundary<br/>OIDC roles" --> P
  B -- "OIDC release role" --> A
  P -- "SSM: VPC, subnets, KMS, cert" --> I
  P -- "ECR repositories" --> A
  A -- "image svc:X.Y.Z<br/>(tag svc/vX.Y.Z)" --> I
  style B stroke-width:4px
```

| Repository | Gives | Takes |
|---|---|---|
| [retail-bootstrap](https://github.com/maga-zargaryan/retail-bootstrap) | state bucket, CI roles (OIDC), GitHub environments, `/retail-store/route53_*` | nothing (applied by an admin, locally) |
| [retail-platform-infra](https://github.com/maga-zargaryan/retail-platform-infra) | ECR repos, `/retail-store/<env>/*` (VPC, subnets, KMS, certificate) | bootstrap roles and zone |
| [retail-app](https://github.com/maga-zargaryan/retail-app) | images `retail-store/<svc>:X.Y.Z` in ECR | ECR repos, release role |
| [retail-infra](https://github.com/maga-zargaryan/retail-infra) | the running shop at `dev.shop.margarita.c-loud.am` | everything above, and `service_versions` picks the images |

Full guide with every diagram: [retail-app/docs](https://github.com/maga-zargaryan/retail-app/tree/main/docs) · one-page [cheat sheet](https://github.com/maga-zargaryan/retail-app/blob/main/docs/cheatsheet.md).

## Documentation

| Document | Contents |
|---|---|
| [docs/operations.md](docs/operations.md) | Applying, common tasks, first run in a new account, what must never change, common problems |

Whole-project documentation: [retail-app/docs](https://github.com/maga-zargaryan/retail-app/tree/main/docs).

## What it manages

| Area | Resources |
|---|---|
| Terraform state | `retail-tfstate-<account>-<region>`: versioned, SSE, TLS-only, `prevent_destroy`, native S3 locking |
| Plan store | `retail-tfplans-<account>-<region>`: reviewed production plans between the plan and apply jobs; only the prod plan/apply roles can touch them; expired after 1 day |
| CI identity | One role per repository × GitHub Environment, trusting the account's existing GitHub OIDC provider (looked up, not managed) |
| Guardrails | `retail-permissions-boundary`, required on every IAM role a pipeline creates |
| DNS | Existing public hosted zone, **imported, never created or deleted** (`prevent_destroy`, `ignore_changes = all`) |
| Cost | `retail-store-monthly` budget: email at 50 % actual and 100 % forecast |
| GitHub | The four repositories, their environments, required reviewers, `AWS_ROLE_ARN`/`AWS_REGION` variables, `ALERT_EMAIL` secret, `PRODUCTION_ENABLED` and `TF_PLAN_BUCKET` variables, `main` branch protection (required check `ci`) |

## Contract

Published to SSM Parameter Store for the other layers:

| Parameter | Value |
|---|---|
| `/retail-store/route53_zone_id` | Hosted zone ID |
| `/retail-store/route53_zone_name` | Hosted zone name, without the trailing dot |
| `/retail-store/boundary_arn` | Permissions boundary ARN |

## CI roles

| Repository | Environment | Role | Access |
|---|---|---|---|
| retail-platform-infra | `shared` / `development` / `production` | `retail-github-actions-platform_{shared,dev,prod}` | apply + destroy |
| retail-platform-infra | `*-plan` | `retail-github-actions-platform_*_plan` | read-only |
| retail-infra | `development` / `production` | `retail-github-actions-infra_{dev,prod}` | apply + destroy |
| retail-infra | `*-plan` | `retail-github-actions-infra_*_plan` | read-only |
| retail-app | `release` (tags `<service>/v*` only) | `retail-github-actions-app_release` | push to `retail-store/*` ECR repositories only |

- Trust is pinned to the immutable owner and repository IDs and the GitHub Environment (`StringEquals`).
- Plan roles: `ReadOnlyAccess` + read of their own state + lock file.
- Apply roles: `ReadOnlyAccess` + a per-repository write policy (`retail-github-actions-deploy-*`):
  - IAM only under their own name prefix (`retail-platform-`, `retail-workload-`) and only with the boundary attached;
    `iam:PassRole` only to `vpc-flow-logs` / `ecs-tasks`.
  - KMS keys only with the `Project=retail-store` tag; DNS changes only in the imported zone;
    SSM, log groups, ECR, DynamoDB, SQS and buckets only under `retail-*` names.
- Apply environments accept deployments from `main` only; `production` requires approval.

## Design

| Decision | Why |
|---|---|
| Fully separate from other projects in the account | Own state bucket, roles, boundary, SSM prefix and repositories; nothing reads or writes another project's resources |
| Zone imported with `ignore_changes = all` | The zone can never be deleted from here, and its settings are left to whichever project already owns them |
| OIDC provider looked up | It is a singleton per account; managing it in two states would make one project's destroy break the other's CI |
| No account baseline (CloudTrail, EBS default encryption, S3 account block) | These are account singletons already managed elsewhere in this account |
| Repositories created here | Their immutable IDs feed straight into the trust policies; no manual ID lookup |

## Apply

```bash
cp config/bootstrap.tfvars.example config/bootstrap.tfvars   # then fill it in
export GITHUB_TOKEN=$(gh auth token)
cd terraform
terraform init
terraform plan  -var-file=../config/bootstrap.tfvars -out=tfplan
terraform apply tfplan
```

`config/bootstrap.tfvars` is not committed (it holds the alert email).

### First time in a new account

1. Comment out `backend.tf`, `terraform init`, apply with local state (creates the state bucket and the repositories).
2. Restore `backend.tf` and run `terraform init -migrate-state`.
3. Push `main` to each repository, add them to `protected_repositories`, apply again.

## Workflows

| Workflow | Trigger | What it does |
|---|---|---|
| `ci.yml` | pull request to `main` | fmt, validate, tflint, Trivy config scan. No AWS credentials. |
