# The GitHub OIDC provider is a singleton per account and URL. Other projects in
# this account already use it, so it is only looked up here, never managed.
data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  # One role per repository and GitHub Environment. "plan" roles are read-only
  # and used on pull requests; "apply" roles are bound to protected environments
  # and are also used by destroy.yml.
  ci_roles = {
    platform_shared      = { repo = "platform", environment = "shared", access = "apply", state_key = "platform/shared" }
    platform_shared_plan = { repo = "platform", environment = "shared-plan", access = "plan", state_key = "platform/shared" }
    platform_dev         = { repo = "platform", environment = "development", access = "apply", state_key = "platform/dev" }
    platform_dev_plan    = { repo = "platform", environment = "development-plan", access = "plan", state_key = "platform/dev" }
    platform_prod        = { repo = "platform", environment = "production", access = "apply", state_key = "platform/prod" }
    platform_prod_plan   = { repo = "platform", environment = "production-plan", access = "plan", state_key = "platform/prod" }
    infra_dev            = { repo = "infra", environment = "development", access = "apply", state_key = "infra/dev" }
    infra_dev_plan       = { repo = "infra", environment = "development-plan", access = "plan", state_key = "infra/dev" }
    infra_prod           = { repo = "infra", environment = "production", access = "apply", state_key = "infra/prod" }
    infra_prod_plan      = { repo = "infra", environment = "production-plan", access = "plan", state_key = "infra/prod" }
  }

  apply_roles = { for k, v in local.ci_roles : k => v if v.access == "apply" }

  # Immutable owner and repository IDs prevent takeover through a renamed or recreated repository.
  oidc_subject_prefix = { for k, r in github_repository.this : k => "repo:${var.github_owner}@${data.github_user.owner.id}/${r.name}@${r.repo_id}" }
}

data "aws_iam_policy_document" "ci_trust" {
  for_each = local.ci_roles

  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]

    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${local.oidc_subject_prefix[each.value.repo]}:environment:${each.value.environment}"]
    }
  }
}

resource "aws_iam_role" "github" {
  for_each = local.ci_roles

  name                 = "retail-github-actions-${each.key}"
  description          = "GitHub Actions ${each.value.access} role for ${var.repositories[each.value.repo].name} (${each.value.environment})"
  assume_role_policy   = data.aws_iam_policy_document.ci_trust[each.key].json
  max_session_duration = 3600

  tags = {
    Repository  = var.repositories[each.value.repo].name
    Environment = each.value.environment
    Access      = each.value.access
  }
}

# Every role reads everything; writes are granted per repository in iam_deploy_policies.tf.
resource "aws_iam_role_policy_attachment" "read_only" {
  for_each = local.ci_roles

  role       = aws_iam_role.github[each.key].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "state_access" {
  for_each = local.ci_roles

  statement {
    sid       = "ListStateBucket"
    actions   = ["s3:ListBucket"]
    resources = [module.state_bucket.arn]
  }

  statement {
    sid       = "ReadState"
    actions   = ["s3:GetObject"]
    resources = ["${module.state_bucket.arn}/${each.value.state_key}/terraform.tfstate"]
  }

  # Plan roles still take the lock so a plan never races an apply.
  statement {
    sid       = "ManageLock"
    actions   = ["s3:PutObject", "s3:DeleteObject"]
    resources = ["${module.state_bucket.arn}/${each.value.state_key}/terraform.tfstate.tflock"]
  }

  dynamic "statement" {
    for_each = each.value.access == "apply" ? [1] : []

    content {
      sid       = "WriteState"
      actions   = ["s3:PutObject"]
      resources = ["${module.state_bucket.arn}/${each.value.state_key}/terraform.tfstate"]
    }
  }
}

resource "aws_iam_role_policy" "state_access" {
  for_each = local.ci_roles

  name   = "terraform-state"
  role   = aws_iam_role.github[each.key].id
  policy = data.aws_iam_policy_document.state_access[each.key].json
}

resource "aws_iam_role_policy_attachment" "deploy" {
  for_each = local.apply_roles

  role       = aws_iam_role.github[each.key].name
  policy_arn = aws_iam_policy.deploy[each.value.repo].arn
}
