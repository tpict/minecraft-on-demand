#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
target=$(terraform -chdir=infra output -json mc)
read -r region cluster service container <<< "$(jq -r '[.region,.cluster,.service,.container] | @tsv' <<< "$target")"
export AWS_PROFILE="${AWS_PROFILE:-minecraft-operator}"
export AWS_REGION="$region"

task=$(aws ecs list-tasks --cluster "$cluster" --service-name "$service" \
  --desired-status RUNNING --query 'taskArns[0]' --output text)
if [[ -z $task || $task == None ]]; then
  echo 'Minecraft is asleep or starting; no running task found.' >&2
  exit 1
fi

command='rcon-cli --config /data/.rcon-cli.yaml'
if (( $# )); then
  command+=" -- $(jq -rn --arg cmd "$*" '$cmd | @sh')"
fi
exec aws ecs execute-command --cluster "$cluster" --task "$task" \
  --container "$container" --interactive --command "$command"
