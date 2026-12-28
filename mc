#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
export AWS_PROFILE="${AWS_PROFILE:-minecraft-operator}"
hosts=$(aws ec2 describe-instances --filters \
  'Name=iam-instance-profile.arn,Values=arn:aws:iam::*:instance-profile/mod-minecraft-profile-*' \
  'Name=instance-state-name,Values=pending,running,stopping,stopped' \
  --query 'Reservations[].Instances[].[InstanceId,State.Name]' --output json)
instance=$(jq -er 'if length == 1 then .[0][0] else error("Expected one Minecraft host; check profile and region") end' <<< "$hosts")
state=$(jq -er '.[0][1]' <<< "$hosts")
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
