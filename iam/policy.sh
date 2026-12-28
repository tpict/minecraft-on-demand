#!/bin/bash
# Run from the repo root: bash iam/policy.sh plan   (or apply, operator)
# Requires Pike 1.0.17 and jq. Pike's warnings go to stderr, policy JSON to stdout.
set -euo pipefail

case "${1:-}" in
  plan|apply) ;;
  operator)
    # Runtime access is scoped to the deployed instance, not inferred by Pike.
    AWS_PROFILE=minecraft-plan terraform -chdir=infra output -json mc | jq -e -f iam/operator.jq
    exit ;;
  *) echo 'Usage: bash iam/policy.sh plan|apply|operator' >&2; exit 2 ;;
esac

account=${MINECRAFT_ACCOUNT_ID:-$(aws configure get sso_account_id --profile minecraft-plan)}
[[ $account =~ ^[0-9]{12}$ ]] || { echo 'Invalid deployment account' >&2; exit 1; }

pike scan -d infra -p aws -o json | jq -e --arg mode "$1" --arg account "$account" -f iam/policy.jq
