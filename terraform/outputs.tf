output "state_bucket_name" {
  description = "Terraform state bucket for every retail-store layer."
  value       = module.state_bucket.id
}

output "plan_store_bucket_name" {
  description = "Bucket holding reviewed production plans between plan and apply."
  value       = module.plan_store.id
}

output "github_role_arns" {
  description = "CI role ARN per repository and environment."
  value       = merge({ for name, role in aws_iam_role.github : name => role.arn }, { app_release = aws_iam_role.app_release.arn })
}

output "permissions_boundary_arn" {
  description = "Boundary every pipeline-created IAM role must carry."
  value       = aws_iam_policy.boundary.arn
}

output "route53_zone_id" {
  description = "Imported public hosted zone."
  value       = aws_route53_zone.primary.zone_id
}

output "repository_urls" {
  description = "SSH clone URLs of the managed repositories."
  value       = { for k, r in github_repository.this : k => r.ssh_clone_url }
}
