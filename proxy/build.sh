#!/usr/bin/env bash
# Terraform external data source. Also usable directly: bash proxy/build.sh owner/repo branch
set -euo pipefail
cd "$(dirname "$0")"
repository=${1-tpict/lazymc}
[[ $repository =~ ^[a-zA-Z0-9-]+/[a-zA-Z0-9_-][a-zA-Z0-9_.-]*$ ]] || { echo 'Expected GitHub owner/repo' >&2; exit 1; }
repo="https://github.com/$repository.git"
ref="refs/heads/${2-with-stop-and-transfer}"
git check-ref-format "$ref" || { echo "Invalid branch: $ref" >&2; exit 1; }
commit=$(git ls-remote --refs "$repo" "$ref" | awk -v ref="$ref" '$2 == ref {print $1}')
[[ $commit =~ ^[0-9a-f]{40}$ ]] || { echo "Cannot resolve $ref in $repository" >&2; exit 1; }

mkdir -p dist
tmp=$(mktemp -d dist/build.XXXXXXXX)
trap 'rm -rf "$tmp"' EXIT
docker build --platform linux/amd64 -f - --output "type=local,dest=$tmp" \
  "$repo#$commit" < build.Dockerfile >&2

# Keep earlier saved plans usable when a different branch is built.
sha256=$(shasum -a 256 "$tmp/lazymc" | cut -d' ' -f1)
mkdir -p "dist/$sha256"
mv "$tmp/lazymc" "dist/$sha256/lazymc"
# The smoke image uses the most recent local build.
ln -f "dist/$sha256/lazymc" dist/lazymc
jq -n --arg commit "$commit" --arg sha256 "$sha256" '{commit: $commit, sha256: $sha256}'
