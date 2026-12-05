# Account-level values consumed by retail-platform-infra and retail-infra.
locals {
  published_parameters = {
    "route53_zone_id"   = aws_route53_zone.primary.zone_id
    "route53_zone_name" = trimsuffix(aws_route53_zone.primary.name, ".")
    "boundary_arn"      = aws_iam_policy.boundary.arn
  }
}

resource "aws_ssm_parameter" "published" {
  for_each = local.published_parameters

  name  = "/retail-store/${each.key}"
  type  = "String"
  value = each.value
}
