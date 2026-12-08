#!/usr/bin/env bash
# Starts a release build for an existing Lumen-Bridge-CB tag.
set -euo pipefail
TAG="${1:-}"
if [ -z "$TAG" ]; then
  echo "usage: $0 v2.5.0-FC4" >&2
  exit 2
fi
gh workflow run release.yml \
  -R Lumen-Bridge/Lumen-Bridge-App \
  -f "tag=$TAG"
echo "Started $TAG: https://github.com/Lumen-Bridge/Lumen-Bridge-App/actions"
