#!/usr/bin/env bash
###############################################################################
# scripts/destroy.sh
# Guarded teardown of all Terraform-managed infrastructure.
#
# NOTE: When Claude runs this, it must be invoked through the rtk proxy, e.g.
#   rtk bash scripts/destroy.sh
# (See CLAUDE.md - every command in this repo is executed via rtk.)
###############################################################################
set -euo pipefail

cd "$(dirname "$0")/.."

VAR_FILE="${1:-terraform.tfvars}"

echo "WARNING: this will DESTROY all infrastructure managed by this Terraform project."
read -r -p "Type 'destroy' to confirm: " confirm
if [ "$confirm" != "destroy" ]; then
  echo "Aborted."
  exit 1
fi

terraform destroy -input=false -var-file="$VAR_FILE"
echo "==> Destroy complete."
