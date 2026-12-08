#!/usr/bin/env bash
#
# Starts a release build for an existing tag in this repository.
#
# Usage:
#   tools/release.sh v2.5.0-FB2
#
# The tag must exist here and match VERSION, pubspec.yaml and
# lib/app_version.dart. The release workflow builds APK, EXE, Linux,
# checksums and update.json.

set -euo pipefail

ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
TAG="${1:-}"
if [ -z "$TAG" ] || [ "$TAG" = "-h" ] || [ "$TAG" = "--help" ]; then
  sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
  [ -n "$TAG" ] || exit 2
  exit 0
fi

python3 "$ROOT/tools/release_version.py" validate "$TAG" >/dev/null
python3 "$ROOT/tools/release_version.py" check "$TAG"

if ! git -C "$ROOT" rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  echo "error: tag $TAG is not created locally; create and push it first" >&2
  exit 1
fi

gh workflow run release.yml \
  -R Lumen-Bridge/Lumen-Bridge-App \
  -f "tag=$TAG"

echo "Started Lumen-Bridge-App release for $TAG"
echo "Watch: https://github.com/Lumen-Bridge/Lumen-Bridge-App/actions"
