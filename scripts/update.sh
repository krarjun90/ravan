#!/bin/bash
set -euo pipefail

tag="$1"
folder="$2"
export GIT_TERMINAL_PROMPT=0

if [ ! -d "$folder/.git" ]; then
  rm -rf "$folder"
  git init -q "$folder"
fi
git -C "$folder" fetch -q --depth 1 https://github.com/krarjun90/ravan.git "refs/tags/$tag"
git -C "$folder" checkout -q --force --detach FETCH_HEAD
exec "$folder/scripts/install.sh"
