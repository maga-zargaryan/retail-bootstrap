variable "aws_region" {
  description = "AWS region for the bootstrap resources and every retail-store environment."
  type        = string
}

variable "github_owner" {
  description = "GitHub user or organization that owns the retail-store repositories."
  type        = string
}

variable "github_reviewer_ids" {
  description = "Numeric GitHub user IDs allowed to approve production deployments."
  type        = list(number)
}

variable "repositories" {
  description = "Repositories created and managed by this layer, keyed by logical name."
  type = map(object({
    name        = string
    description = string
  }))

  validation {
    condition     = alltrue([for k in ["bootstrap", "platform", "infra", "app"] : contains(keys(var.repositories), k)])
    error_message = "repositories must define bootstrap, platform, infra and app."
  }
}

variable "repository_visibility" {
  description = "Visibility of the created repositories. Environments with required reviewers and branch protection need public repositories on a free GitHub plan."
  type        = string

  validation {
    condition     = contains(["public", "private"], var.repository_visibility)
    error_message = "repository_visibility must be public or private."
  }
}

variable "protected_repositories" {
  description = "Logical repository names whose main branch is protected. A repository must have a main branch before it can be listed."
  type        = set(string)
}

variable "route53_zone_name" {
  description = "Existing public hosted zone. It is imported, never created or deleted."
  type        = string
}

variable "route53_zone_id" {
  description = "ID of the existing public hosted zone."
  type        = string
}

variable "alert_email" {
  description = "Email address for budget and alarm notifications."
  type        = string
  sensitive   = true
}

variable "budget_limit_usd" {
  description = "Monthly cost budget limit in USD for the whole account."
  type        = string
}

variable "production_enabled" {
  description = "Whether pipelines plan and deploy production. False keeps production stages skipped."
  type        = bool
}
