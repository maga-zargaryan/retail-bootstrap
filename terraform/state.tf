data "aws_caller_identity" "current" {}

data "aws_partition" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
}

# Terraform state for every retail-store layer: bootstrap/, platform/{shared,dev,prod}/, infra/{dev,prod}/.
module "state_bucket" {
  source = "./modules/secure-bucket"

  name = "retail-tfstate-${local.account_id}-${var.aws_region}"
}
