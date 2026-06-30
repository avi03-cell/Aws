# providers.tf
# Single AWS provider. Region is variable-driven; credentials come from the
# environment / shared config / instance role - never hardcoded here.
provider "aws" {
  region = var.aws_region
}
