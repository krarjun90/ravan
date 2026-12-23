#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

stop() {
  echo "$1" >&2
  exit 1
}

version="${1:-}"
notes="${2:-}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && [ -n "$notes" ] || stop 'usage: scripts/release.sh 1.2.0 "what is new"'
[ "$(git branch --show-current)" = main ] || stop "Switch to main first."
[ -z "$(git status --porcelain)" ] || stop "Commit your changes first."
git fetch -q --tags origin
[ -z "$(git log --oneline HEAD..origin/main)" ] || stop "Pull the new commits from GitHub first."
last="$(git tag -l 'v*' --sort=-v:refname | sed -n 1p)"
[ "$(printf '%s\n' "$last" "v$version" | sort -V | tail -1)" = "v$version" ] && [ "$last" != "v$version" ] || stop "The version must be higher than $last."

swift test
sed -i '' -E "/CFBundle(ShortVersionString|Version)</s|<string>[^<]*|<string>$version|" Resources/Info.plist
git commit -q -m "Release $version" Resources/Info.plist
git tag -a "v$version" -m "Ravan $version"
git push --atomic origin main "v$version"
gh release create "v$version" --verify-tag --title "Ravan $version" --notes "$notes"
