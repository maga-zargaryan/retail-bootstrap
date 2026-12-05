# The public hosted zone is shared with other projects in this account, so it is
# never created or destroyed here: it is adopted with an import block, protected
# from deletion, and its settings are left alone (ignore_changes) so this project
# never fights another owner over them. Other layers only read its ID from SSM.
import {
  to = aws_route53_zone.primary
  id = var.route53_zone_id
}

resource "aws_route53_zone" "primary" {
  name = var.route53_zone_name

  lifecycle {
    prevent_destroy = true
    ignore_changes  = all
  }
}
