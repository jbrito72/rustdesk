#!/usr/bin/env bash
# Move the custom branch onto a new upstream release tag.
# Usage: .github/custom/update.sh 1.5.4
# Re-applies our customizations deterministically instead of rebasing (the CI
# file is large and a rebase of it conflicts easily):
#   1. new branch from the upstream tag
#   2. restore our own files (custom-build.yml, .github/custom, CUSTOM.md)
#   3. re-run trim_workflow.py on flutter-build.yml
#   4. apply every .github/custom/patches/*.patch (your own source patches)
set -euo pipefail
TAG="${1:?usage: update.sh <upstream-tag, e.g. 1.5.4>}"
cd "$(git rev-parse --show-toplevel)"
git diff --quiet && git diff --cached --quiet || { echo "working tree not clean"; exit 1; }

OLD="$(git rev-parse HEAD)"
OLD_BRANCH="$(git rev-parse --abbrev-ref HEAD)"
git fetch upstream --tags
git rev-parse -q --verify "refs/tags/$TAG" >/dev/null || { echo "tag $TAG not found"; exit 1; }

git branch -f "custom-backup-$(date +%Y%m%d-%H%M%S)" "$OLD"
git checkout -B custom-new "$TAG"
git submodule update --init --recursive

git checkout "$OLD" -- .github/workflows/custom-build.yml .github/custom CUSTOM.md
python3 -I .github/custom/trim_workflow.py .github/workflows/flutter-build.yml

shopt -s nullglob
for p in .github/custom/patches/*.patch; do
  echo "applying $p"
  git apply --3way "$p"
done

git add -A
git commit -q -m "custom: rebase customizations onto $TAG"
git branch -M custom-new "$OLD_BRANCH"
echo "done: $OLD_BRANCH is now upstream $TAG + customizations."
echo "next: git push --force-with-lease origin $OLD_BRANCH && gh workflow run custom-build.yml -f tag=custom-$TAG"
