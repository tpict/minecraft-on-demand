#!/bin/sh
set -eu
url=https://github.com/timvisee/lazymc/releases/download/v0.2.11/lazymc-v0.2.11-linux-x64-static
sha256=5a4149570efe224c3d06ce9d1468b7bfd43eb569f1275fa5028ca32e43555758
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
curl -fsSL --retry 5 "$url" -o "$tmp"
echo "$sha256  $tmp" | sha256sum -c -
install -m 0755 "$tmp" /usr/local/bin/lazymc
