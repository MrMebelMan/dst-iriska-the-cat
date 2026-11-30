#!/usr/bin/env bash
# Usage: tools/release.sh X.Y.Z "what changed"
# Sets the version in mod/modinfo.lua, checks the Lua, commits and creates the tag vX.Y.Z.
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:?usage: tools/release.sh X.Y.Z \"what changed\"}"
notes="${2:?usage: tools/release.sh X.Y.Z \"what changed\"}"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "version must look like 1.2.3" >&2; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "commit or stash your changes first" >&2; exit 1; }
git rev-parse -q --verify "refs/tags/v$version" >/dev/null && { echo "tag v$version already exists" >&2; exit 1; }

sed -i.bak -E "s/^version = \"[^\"]*\"/version = \"$version\"/" mod/modinfo.lua && rm mod/modinfo.lua.bak
python3 tools/check_lua.py
python3 tools/check_lua.py --tag "v$version"

git add mod/modinfo.lua
git commit -m "chore: release v$version"
git tag -a "v$version" -m "$notes"

cat <<MSG
Released v$version locally. Next:
  1. git push origin main "v$version"     (CI checks it and attaches iriska-the-cat-v$version.zip to a GitHub release)
  2. Steam: Don't Starve Mod Tools -> select Iriska The Cat -> Update Data (the mods/iriska-dev folder),
     Patch Notes: $notes -> Publish!
MSG
