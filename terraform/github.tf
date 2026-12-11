# GitHub delivery controls as code: the repositories themselves, their
# environments and AWS role bindings, and main-branch protection. Hand-made
# changes in the GitHub UI are reverted on apply.

data "github_user" "owner" {
  username = var.github_owner
}

resource "github_repository" "this" {
  for_each = var.repositories

  name        = each.value.name
  description = each.value.description
  visibility  = var.repository_visibility

  # Groups the project's repositories: github.com/<owner>?tab=repositories&q=topic:retail-store
  topics = ["retail-store", "aws", "terraform", "ecs-fargate"]

  has_issues             = true
  has_wiki               = false
  has_projects           = false
  allow_merge_commit     = false
  allow_rebase_merge     = false
  allow_squash_merge     = true
  delete_branch_on_merge = true

  # Repositories outlive every environment; destroying this layer archives them instead.
  archive_on_destroy = true

  lifecycle {
    prevent_destroy = true
  }
}

resource "github_repository_vulnerability_alerts" "this" {
  for_each = github_repository.this

  repository = each.value.name
  enabled    = true
}

locals {
  github_environments = {
    for k, v in local.ci_roles : "${v.repo}/${v.environment}" => {
      repo_key    = v.repo
      environment = v.environment
      role_arn    = aws_iam_role.github[k].arn
      access      = v.access
    }
  }

  # Environment variables published to every pipeline environment.
  github_environment_variables = merge([
    for key, env in local.github_environments : {
      "${key}/AWS_ROLE_ARN" = { env_key = key, name = "AWS_ROLE_ARN", value = env.role_arn }
      "${key}/AWS_REGION"   = { env_key = key, name = "AWS_REGION", value = var.aws_region }
    }
  ]...)
}

resource "github_repository_environment" "this" {
  for_each = local.github_environments

  repository  = github_repository.this[each.value.repo_key].name
  environment = each.value.environment

  # Production deployments wait for an explicit approval.
  dynamic "reviewers" {
    for_each = each.value.environment == "production" ? [1] : []

    content {
      users = var.github_reviewer_ids
    }
  }

  # Apply environments only accept deployments from protected branches (main);
  # plan environments must stay open to pull-request branches.
  dynamic "deployment_branch_policy" {
    for_each = each.value.access == "apply" ? [1] : []

    content {
      protected_branches     = true
      custom_branch_policies = false
    }
  }
}

resource "github_actions_environment_variable" "this" {
  for_each = local.github_environment_variables

  repository    = github_repository_environment.this[each.value.env_key].repository
  environment   = github_repository_environment.this[each.value.env_key].environment
  variable_name = each.value.name
  value         = each.value.value
}

# Alarm subscriptions in retail-infra; a secret so it is masked in public workflow logs.
# Plan environments get it too, so plans (including the saved prod plan) keep the subscription.
resource "github_actions_environment_secret" "alert_email" {
  for_each = { for k, v in local.github_environments : k => v if v.repo_key == "infra" }

  repository  = github_repository_environment.this[each.key].repository
  environment = github_repository_environment.this[each.key].environment
  secret_name = "ALERT_EMAIL"
  value       = var.alert_email
}

resource "github_branch_protection" "main" {
  for_each = var.protected_repositories

  repository_id                   = github_repository.this[each.value].node_id
  pattern                         = "main"
  enforce_admins                  = true
  require_conversation_resolution = true
  allows_force_pushes             = false
  allows_deletions                = false

  required_status_checks {
    strict   = true
    contexts = ["ci"]
  }

  # Single maintainer: a pull request is required, but GitHub does not allow
  # self-approval, so the approval count is 0. Raise to 1 with a second maintainer.
  required_pull_request_reviews {
    required_approving_review_count = 0
    dismiss_stale_reviews           = true
  }
}

# Production stages in retail-platform-infra and retail-infra run only when enabled.
resource "github_actions_variable" "production_enabled" {
  for_each = toset(["platform", "infra"])

  repository    = github_repository.this[each.value].name
  variable_name = "PRODUCTION_ENABLED"
  value         = tostring(var.production_enabled)
}
