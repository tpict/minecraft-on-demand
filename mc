#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
target=$(terraform -chdir=infra output -json mc)
region=$(jq -er .region <<< "$target")
instance=$(jq -er .instance_id <<< "$target")
export AWS_PROFILE="${AWS_PROFILE:-minecraft-operator}"
export AWS_REGION="$region"

state=$(aws ec2 describe-instances --instance-ids "$instance" \
  --query 'Reservations[0].Instances[0].State.Name' --output text)
if [[ $state != running ]]; then
  echo "Minecraft is asleep or starting (EC2: $state)." >&2
  exit 1
fi

command='sudo -n docker exec -i minecraft rcon-cli --config /data/.rcon-cli.yaml'
# With no arguments, rcon-cli opens an interactive console.
if (( $# )); then
  # Quote the whole Minecraft command so the remote shell treats it as one argument.
  command+=" -- $(jq -rn --arg cmd "$*" '$cmd | @sh')"
fi
exec aws ssm start-session --target "$instance" --document-name AWS-StartInteractiveCommand \
  --parameters "$(jq -cn --arg cmd "$command" '{command:[$cmd]}')"
