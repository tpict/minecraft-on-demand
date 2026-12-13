#!/bin/bash
# Run from the repo root: bash iam/policy.sh plan   (or apply)
# Requires Pike 1.0.17 and jq. Pike's warnings go to stderr, policy JSON to stdout.
set -euo pipefail

case "${1:-}" in
  plan|apply) ;;
  *) echo 'Usage: bash iam/policy.sh plan|apply' >&2; exit 2 ;;
esac

account=""
if [[ $1 == apply ]]; then
  account=$(aws configure get sso_account_id --profile minecraft-plan)
fi

pike scan -d infra -p aws -o json | jq -e --arg mode "$1" --arg account "$account" -f iam/policy.jq
