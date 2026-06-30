# versions.tf
# Pin Terraform core and provider versions so the deployment is reproducible.
# The upper bound guards against an untested major (2.x) selecting silently.
terraform {
  required_version = ">= 1.5.0, < 2.0.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.60"
    }
  }

  # ---------------------------------------------------------------------------
  # Remote state backend (recommended for any shared/prod use).
  #
  # Local state ships by default so `init` works out of the box. To go remote,
  # first bootstrap the bucket (see README "Remote state backend"), then
  # uncomment this block and re-run `rtk terraform init -migrate-state`.
  #
  # backend "s3" {
  #   bucket       = "REPLACE-with-your-state-bucket"
  #   key          = "client-aws/dev/terraform.tfstate"
  #   region       = "us-east-1"
  #   encrypt      = true
  #   use_lockfile = true # native S3 state locking (Terraform >= 1.10)
  # }
  # ---------------------------------------------------------------------------
}
