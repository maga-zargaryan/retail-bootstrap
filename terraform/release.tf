# Image releases: retail-app pushes one service image per tag (<service>/vX.Y.Z)
# from its "release" GitHub Environment. The role can only push to the
# retail-store/* ECR repositories; it cannot deploy anything.

locals {
  ecr_repository_arn_prefix = "arn:${local.partition}:ecr:${var.aws_region}:${local.account_id}:repository/retail-store"
}

data "aws_iam_policy_document" "release_trust" {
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
      values   = ["${local.oidc_subject_prefix["app"]}:environment:release"]
    }
  }
}

resource "aws_iam_role" "app_release" {
  name                 = "retail-github-actions-app_release"
  description          = "GitHub Actions release role for ${var.repositories["app"].name} (release)"
  assume_role_policy   = data.aws_iam_policy_document.release_trust.json
  max_session_duration = 3600

  tags = {
    Repository  = var.repositories["app"].name
    Environment = "release"
    Access      = "release"
  }
}

data "aws_iam_policy_document" "app_release" {
  statement {
    sid       = "RegistryLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  # DescribeImages lets the pipeline refuse a version that already exists.
  statement {
    sid = "PushImages"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:CompleteLayerUpload",
      "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer",
      "ecr:InitiateLayerUpload",
      "ecr:PutImage",
      "ecr:UploadLayerPart",
    ]
    resources = ["${local.ecr_repository_arn_prefix}/*"]
  }

  # Repositories are encrypted with the shared platform key.
  statement {
    sid       = "UseRegistryKey"
    actions   = ["kms:Decrypt", "kms:DescribeKey", "kms:GenerateDataKey"]
    resources = ["*"]

    condition {
      test     = "ForAnyValue:StringLike"
      variable = "kms:ResourceAliases"
      values   = ["alias/retail-*"]
    }
  }
}

resource "aws_iam_role_policy" "app_release" {
  name   = "push-images"
  role   = aws_iam_role.app_release.id
  policy = data.aws_iam_policy_document.app_release.json
}

# Only service version tags (<service>/v*) can deploy to the release environment.
resource "github_repository_environment" "app_release" {
  repository  = github_repository.this["app"].name
  environment = "release"

  deployment_branch_policy {
    protected_branches     = false
    custom_branch_policies = true
  }
}

resource "github_repository_environment_deployment_policy" "app_release_tags" {
  repository  = github_repository_environment.app_release.repository
  environment = github_repository_environment.app_release.environment
  tag_pattern = "*/v*"
}

resource "github_actions_environment_variable" "app_release" {
  for_each = {
    AWS_ROLE_ARN = aws_iam_role.app_release.arn
    AWS_REGION   = var.aws_region
  }

  repository    = github_repository_environment.app_release.repository
  environment   = github_repository_environment.app_release.environment
  variable_name = each.key
  value         = each.value
}
