provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project    = "retail-store"
      Layer      = "bootstrap"
      Repository = "retail-bootstrap"
      ManagedBy  = "terraform"
    }
  }
}

# Authenticates with the GITHUB_TOKEN environment variable:
#   export GITHUB_TOKEN=$(gh auth token)
provider "github" {
  owner = var.github_owner
}
