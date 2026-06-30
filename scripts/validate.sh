#!/usr/bin/env bash
###############################################################################
# scripts/validate.sh
# Local format + init + validate + plan pipeline.
#
# NOTE: When Claude runs this, it must be invoked through the rtk proxy, e.g.
#   rtk bash scripts/validate.sh
# (See CLAUDE.md - every command in this repo is executed via rtk.)
###############################################################################
set -euo pipefail

# Move to the repo root regardless of where the script is called from.
cd "$(dirname "$0")/.."

VAR_FILE="${1:-terraform.tfvars}"

echo "==> terraform fmt -recursive"
terraform fmt -recursive

echo "==> terraform init"
terraform init -input=false

echo "==> terraform validate"
terraform validate

if [ -f "$VAR_FILE" ]; then
  echo "==> terraform plan -var-file=$VAR_FILE"
  terraform plan -input=false -var-file="$VAR_FILE"
else
  echo "==> $VAR_FILE not found; skipping plan."
  echo "    Copy terraform.tfvars.example to terraform.tfvars to run a plan."
fi

echo "==> Validation complete."
