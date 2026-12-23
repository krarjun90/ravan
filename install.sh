#!/bin/bash
set -euo pipefail

main() {
  local repo="https://github.com/krarjun90/ravan.git"
  local folder="${RAVAN_DIR:-$HOME/ravan}"
  local helper="/Applications/Ravan.app/Contents/Helpers/ravan"

  [ "$(uname)" = "Darwin" ] || stop "Ravan runs only on macOS."
  [ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || stop "Ravan needs macOS 14 or later."
  xcode-select -p >/dev/null 2>&1 || stop "Ravan needs the Apple command line tools. Run: xcode-select --install
Then run this command again."

  if [ -d "$folder/.git" ]; then
    [ -f "$folder/scripts/install.sh" ] || stop "$folder is a different git repo. Set RAVAN_DIR to another folder."
    echo "Updating $folder"
    git -C "$folder" pull --ff-only </dev/null || stop "Cannot update $folder. Commit or undo your changes there, then try again."
  elif [ -e "$folder" ]; then
    stop "$folder exists but is not a git repo. Set RAVAN_DIR to another folder."
  else
    echo "Cloning Ravan into $folder"
    git clone "$repo" "$folder" </dev/null || stop "Cannot clone $repo."
  fi

  "$folder/scripts/install.sh" </dev/null

  if { : </dev/tty; } 2>/dev/null; then
    "$helper" install </dev/tty
  else
    echo "To connect your agents, run: $helper install"
  fi
}

stop() {
  echo "$1" >&2
  exit 1
}

main
