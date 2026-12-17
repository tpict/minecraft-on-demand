#!/bin/bash
# Run from the repo root: bash iam/policy.sh plan   (or apply, operator)
# Requires Pike 1.0.17 and jq. Pike's warnings go to stderr, policy JSON to stdout.
set -euo pipefail

case "${1:-}" in
  plan|apply) ;;
  operator)
    # Runtime access is scoped to the deployed instance, not inferred by Pike.
    terraform -chdir=infra output -json mc | jq -e -f iam/operator.jq
    exit ;;
  *) echo 'Usage: bash iam/policy.sh plan|apply|operator' >&2; exit 2 ;;
esac

account=""
if [[ $1 == apply ]]; then
  account=$(aws configure get sso_account_id --profile minecraft-plan)
fi

pike scan -d infra -p aws -o json | jq -e --arg mode "$1" --arg account "$account" -f iam/policy.jq
