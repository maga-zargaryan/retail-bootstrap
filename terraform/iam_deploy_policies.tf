locals {
  iam_arn_prefix = "arn:${local.partition}:iam::${local.account_id}"
  arn_regional   = "${var.aws_region}:${local.account_id}"
  zone_arn       = "arn:${local.partition}:route53:::hostedzone/${var.route53_zone_id}"

  # IAM names each repository may create. Every role it creates must carry the permissions boundary.
  deploy_iam = {
    platform = { prefix = "retail-platform-", pass_to = ["vpc-flow-logs.amazonaws.com"] }
    infra    = { prefix = "retail-workload-", pass_to = ["ecs-tasks.amazonaws.com"] }
  }

  service_linked_roles = {
    platform = ["elasticache.amazonaws.com"]
    infra = [
      "ecs.amazonaws.com",
      "ecs.application-autoscaling.amazonaws.com",
      "elasticache.amazonaws.com",
      "elasticloadbalancing.amazonaws.com",
      "rds.amazonaws.com",
    ]
  }

  # Keys are created by retail-platform-infra and always carry the project tag.
  project_tag = { key = "aws:ResourceTag/Project", value = "retail-store" }
}

# Caps every role created by CI: no IAM, Organizations or audit tampering, whatever policy is attached.
data "aws_iam_policy_document" "boundary" {
  statement {
    sid       = "AllowServiceActions"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid    = "DenyPrivilegeEscalation"
    effect = "Deny"
    actions = [
      "iam:*",
      "organizations:*",
      "account:*",
      "sts:AssumeRole",
      "cloudtrail:DeleteTrail",
      "cloudtrail:StopLogging",
      "cloudtrail:UpdateTrail",
      "kms:PutKeyPolicy",
      "kms:ScheduleKeyDeletion",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "boundary" {
  name        = "retail-permissions-boundary"
  description = "Permissions boundary required on every IAM role created by the retail-store pipelines."
  policy      = data.aws_iam_policy_document.boundary.json
}

data "aws_iam_policy_document" "deploy_iam" {
  for_each = local.deploy_iam

  statement {
    sid = "ManageBoundedRoles"
    actions = [
      "iam:CreateRole",
      "iam:PutRolePermissionsBoundary",
      "iam:AttachRolePolicy",
      "iam:DetachRolePolicy",
      "iam:PutRolePolicy",
      "iam:DeleteRolePolicy",
    ]
    resources = ["${local.iam_arn_prefix}:role/${each.value.prefix}*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PermissionsBoundary"
      values   = [aws_iam_policy.boundary.arn]
    }
  }

  statement {
    sid = "ManageOwnRoles"
    actions = [
      "iam:DeleteRole",
      "iam:TagRole",
      "iam:UntagRole",
      "iam:UpdateRole",
      "iam:UpdateRoleDescription",
      "iam:UpdateAssumeRolePolicy",
    ]
    resources = ["${local.iam_arn_prefix}:role/${each.value.prefix}*"]
  }

  statement {
    sid = "ManageOwnPolicies"
    actions = [
      "iam:CreatePolicy",
      "iam:DeletePolicy",
      "iam:CreatePolicyVersion",
      "iam:DeletePolicyVersion",
      "iam:TagPolicy",
      "iam:UntagPolicy",
    ]
    resources = ["${local.iam_arn_prefix}:policy/${each.value.prefix}*"]
  }

  statement {
    sid       = "PassOwnRoles"
    actions   = ["iam:PassRole"]
    resources = ["${local.iam_arn_prefix}:role/${each.value.prefix}*"]

    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = each.value.pass_to
    }
  }

  dynamic "statement" {
    for_each = length(local.service_linked_roles[each.key]) > 0 ? [1] : []

    content {
      sid       = "CreateServiceLinkedRoles"
      actions   = ["iam:CreateServiceLinkedRole"]
      resources = ["*"]

      condition {
        test     = "StringEquals"
        variable = "iam:AWSServiceName"
        values   = local.service_linked_roles[each.key]
      }
    }
  }
}

# Shared by both pipelines: DNS records in the imported zone and use of the project's KMS keys.
data "aws_iam_policy_document" "deploy_common" {
  statement {
    sid       = "DnsRecords"
    actions   = ["route53:ChangeResourceRecordSets"]
    resources = [local.zone_arn]
  }

  statement {
    sid = "UseProjectKeys"
    actions = [
      "kms:CreateGrant",
      "kms:Decrypt",
      "kms:DescribeKey",
      "kms:Encrypt",
      "kms:GenerateDataKey*",
      "kms:ReEncrypt*",
      "kms:RetireGrant",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = local.project_tag.key
      values   = [local.project_tag.value]
    }
  }

  statement {
    sid = "LogGroups"
    actions = [
      "logs:CreateLogGroup",
      "logs:DeleteLogGroup",
      "logs:PutRetentionPolicy",
      "logs:DeleteRetentionPolicy",
      "logs:AssociateKmsKey",
      "logs:DisassociateKmsKey",
      "logs:TagResource",
      "logs:UntagResource",
      "logs:TagLogGroup",
      "logs:UntagLogGroup",
    ]
    resources = ["arn:${local.partition}:logs:${local.arn_regional}:log-group:/retail-store/*"]
  }
}

data "aws_iam_policy_document" "deploy_platform" {
  source_policy_documents = [
    data.aws_iam_policy_document.deploy_iam["platform"].json,
    data.aws_iam_policy_document.deploy_common.json,
  ]

  statement {
    sid = "Networking"
    actions = [
      "ec2:*Vpc*",
      "ec2:*Subnet*",
      "ec2:*RouteTable*",
      "ec2:CreateRoute",
      "ec2:DeleteRoute",
      "ec2:ReplaceRoute",
      "ec2:*InternetGateway*",
      "ec2:*SecurityGroup*",
      "ec2:*NetworkAcl*",
      "ec2:*FlowLogs",
      "ec2:CreateTags",
      "ec2:DeleteTags",
    ]
    resources = ["*"]
  }

  # Keys can only be created with the project tag, and only project-tagged keys can be changed.
  statement {
    sid       = "CreateProjectKeys"
    actions   = ["kms:CreateKey", "kms:TagResource"]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/Project"
      values   = [local.project_tag.value]
    }
  }

  statement {
    sid = "ManageProjectKeys"
    actions = [
      "kms:CreateAlias",
      "kms:DeleteAlias",
      "kms:UpdateAlias",
      "kms:EnableKeyRotation",
      "kms:DisableKeyRotation",
      "kms:UpdateKeyDescription",
      "kms:PutKeyPolicy",
      "kms:ScheduleKeyDeletion",
      "kms:CancelKeyDeletion",
      "kms:TagResource",
      "kms:UntagResource",
    ]
    resources = ["*"]

    condition {
      test     = "StringEquals"
      variable = local.project_tag.key
      values   = [local.project_tag.value]
    }
  }

  statement {
    sid       = "ProjectKeyAliases"
    actions   = ["kms:CreateAlias", "kms:DeleteAlias", "kms:UpdateAlias"]
    resources = ["arn:${local.partition}:kms:${local.arn_regional}:alias/retail-*"]
  }

  statement {
    sid = "Certificates"
    actions = [
      "acm:RequestCertificate",
      "acm:DeleteCertificate",
      "acm:AddTagsToCertificate",
      "acm:RemoveTagsFromCertificate",
    ]
    resources = ["*"]
  }

  # Image repositories; force_delete empties them on teardown.
  statement {
    sid       = "ImageRepositories"
    actions   = ["ecr:*"]
    resources = ["arn:${local.partition}:ecr:${local.arn_regional}:repository/retail-store/*"]
  }

  statement {
    sid = "DataSubnetGroups"
    actions = [
      "rds:CreateDBSubnetGroup",
      "rds:ModifyDBSubnetGroup",
      "rds:DeleteDBSubnetGroup",
      "rds:AddTagsToResource",
      "rds:RemoveTagsFromResource",
      "elasticache:CreateCacheSubnetGroup",
      "elasticache:ModifyCacheSubnetGroup",
      "elasticache:DeleteCacheSubnetGroup",
      "elasticache:AddTagsToResource",
      "elasticache:RemoveTagsFromResource",
    ]
    resources = [
      "arn:${local.partition}:rds:${local.arn_regional}:subgrp:retail-*",
      "arn:${local.partition}:elasticache:${local.arn_regional}:subnetgroup:retail-*",
    ]
  }

  statement {
    sid = "PublishParameters"
    actions = [
      "ssm:PutParameter",
      "ssm:DeleteParameter",
      "ssm:DeleteParameters",
      "ssm:AddTagsToResource",
      "ssm:RemoveTagsFromResource",
    ]
    resources = [
      "arn:${local.partition}:ssm:${local.arn_regional}:parameter/retail-store/shared/*",
      "arn:${local.partition}:ssm:${local.arn_regional}:parameter/retail-store/dev/*",
      "arn:${local.partition}:ssm:${local.arn_regional}:parameter/retail-store/prod/*",
    ]
  }
}

data "aws_iam_policy_document" "deploy_infra" {
  source_policy_documents = [
    data.aws_iam_policy_document.deploy_iam["infra"].json,
    data.aws_iam_policy_document.deploy_common.json,
  ]

  statement {
    sid = "Containers"
    actions = [
      "ecs:*",
      "servicediscovery:*",
      "application-autoscaling:*",
    ]
    resources = ["*"]
  }

  statement {
    sid = "LoadBalancing"
    actions = [
      "elasticloadbalancing:*",
      "wafv2:*",
      "ec2:*SecurityGroup*",
      "ec2:CreateTags",
      "ec2:DeleteTags",
    ]
    resources = ["*"]
  }

  statement {
    sid = "ManagedDataStores"
    actions = [
      "rds:*",
      "elasticache:*",
    ]
    resources = ["*"]
  }

  statement {
    sid       = "CartTables"
    actions   = ["dynamodb:*"]
    resources = ["arn:${local.partition}:dynamodb:${local.arn_regional}:table/retail-*"]
  }

  statement {
    sid       = "OrderQueues"
    actions   = ["sqs:*"]
    resources = ["arn:${local.partition}:sqs:${local.arn_regional}:retail-*"]
  }

  # RDS stores and rotates the managed master password in Secrets Manager on the caller's behalf.
  statement {
    sid = "ManagedDatabaseSecret"
    actions = [
      "secretsmanager:CreateSecret",
      "secretsmanager:DeleteSecret",
      "secretsmanager:TagResource",
      "secretsmanager:RotateSecret",
      "secretsmanager:PutSecretValue",
      "secretsmanager:UpdateSecret",
    ]
    resources = ["arn:${local.partition}:secretsmanager:${local.arn_regional}:secret:rds!*"]
  }

  statement {
    sid = "Alarms"
    actions = [
      "cloudwatch:PutMetricAlarm",
      "cloudwatch:DeleteAlarms",
      "cloudwatch:TagResource",
      "cloudwatch:UntagResource",
      "sns:CreateTopic",
      "sns:DeleteTopic",
      "sns:SetTopicAttributes",
      "sns:Subscribe",
      "sns:Unsubscribe",
      "sns:TagResource",
      "sns:UntagResource",
    ]
    resources = ["*"]
  }

  statement {
    sid = "AccessLogBuckets"
    actions = [
      "s3:CreateBucket",
      "s3:DeleteBucket",
      "s3:PutBucket*",
      "s3:DeleteBucketPolicy",
      "s3:PutEncryptionConfiguration",
      "s3:PutLifecycleConfiguration",
    ]
    resources = ["arn:${local.partition}:s3:::retail-workload-*"]
  }

  # Emptying log buckets on teardown.
  statement {
    sid       = "AccessLogObjects"
    actions   = ["s3:DeleteObject", "s3:DeleteObjectVersion"]
    resources = ["arn:${local.partition}:s3:::retail-workload-*/*"]
  }
}

locals {
  deploy_policy_json = {
    platform = data.aws_iam_policy_document.deploy_platform.json
    infra    = data.aws_iam_policy_document.deploy_infra.json
  }
}

resource "aws_iam_policy" "deploy" {
  for_each = local.deploy_policy_json

  name        = "retail-github-actions-deploy-${each.key}"
  description = "Write permissions for the ${var.repositories[each.key].name} deployment pipeline."
  policy      = each.value
}
