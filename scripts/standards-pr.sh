#!/usr/bin/env bash
# Called only from the trusted default branch. Never check out a PR branch or
# run downloaded content. A dedicated bot branch carries data files only.
set -euo pipefail
branch=automation/standards
ref="refs/heads/$branch"
files=(security/standards/catalog.json security/standards/manifest.json)
title="Review updated standards sources"
author="41898282+github-actions[bot]@users.noreply.github.com"

[[ "$GITHUB_REF" != "$ref" && "$GITHUB_REF" == refs/heads/* ]]
git diff --cached --quiet
git add -- "${files[@]}"
if git diff --cached --quiet -- "${files[@]}"; then exit 0; fi
git config --local credential.helper '!gh auth git-credential'
remote=$(git ls-remote --heads origin "$ref")
previous=${remote%%$'\t'*}
publish=true
if [[ -n "$previous" ]]; then
  git fetch --no-tags --depth=2 origin "$ref"
  [[ $(git rev-parse FETCH_HEAD) == "$previous" ]]
  # Refuse to replace another contributor's work, even in the bot namespace.
  [[ $(git show -s --format=%ae FETCH_HEAD) == "$author" ]]
  git diff --quiet FETCH_HEAD^ FETCH_HEAD -- . \
    ':(exclude)security/standards/catalog.json' ':(exclude)security/standards/manifest.json'
  if git diff --quiet FETCH_HEAD -- "${files[@]}"; then publish=false; fi
fi
if [[ "$publish" == true ]]; then
  git -c user.name='github-actions[bot]' -c user.email="$author" commit -m "$title"
  git push --force-with-lease="$ref:$previous" origin "HEAD:$ref"
fi
compare="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/compare/$GITHUB_REF_NAME...$branch"
echo "Review branch [$branch]($compare) is available." >> "$GITHUB_STEP_SUMMARY"
open=$(gh api --method GET "repos/$GITHUB_REPOSITORY/pulls" -f head="$GITHUB_REPOSITORY_OWNER:$branch" \
  -f base="$GITHUB_REF_NAME" -f state=open --jq 'length')
if [[ "$open" == 0 ]]; then
  if ! gh pr create --repo "$GITHUB_REPOSITORY" --head "$branch" --base "$GITHUB_REF_NAME" \
    --title "$title" --body 'Review the publication pins, source hashes and control diff against docs/standards-sources.md. Re-run the offline and native checks. This proposal never changes executable policy. Review any rule changes separately.'; then
    echo "::error::Could not create a PR. The branch is preserved at $compare"
    exit 1
  fi
fi
