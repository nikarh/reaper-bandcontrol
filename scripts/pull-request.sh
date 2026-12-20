#!/usr/bin/env bash
# CI: the second half of a workflow that proposes a change (Create a release PR, Docs, Newest REAPER). A job without
# credentials makes the change and hands it over as a patch (`git diff --cached --binary --no-renames`); this commits
# it to BRANCH, opens the pull request or updates the open one, and approves the pull request's held checks. It runs
# nothing but git and gh, in the job that holds the token.
#
#   scripts/pull-request.sh BRANCH TITLE BODY_FILE LABEL PATCH PATH...
#
# PATH: the files and directories the change may touch. Anything else in the patch, a symlink or a submodule, and it
# fails before applying it. An empty patch changes nothing and opens nothing.
#
# Needs GH_TOKEN (contents, pull-requests and actions: write), GITHUB_REPOSITORY, and a checkout of the commit the
# patch was made on that can push.
set -euo pipefail

if [[ $# -lt 6 ]]; then
  echo "usage: $0 BRANCH TITLE BODY_FILE LABEL PATCH PATH..." >&2
  exit 2
fi
branch=$1 title=$2 body=$3 label=$4 patch=$5
shift 5
allowed=("$@")

if [[ ! -s $patch ]]; then
  echo "Nothing changed."
  exit 0
fi

# The paths, checked before anything is written.
while IFS=$'\t' read -r _ _ path; do
  ok=
  for prefix in "${allowed[@]}"; do
    if [[ $path == "$prefix" || $path == "$prefix"/* ]]; then ok=1; fi
  done
  if [[ -z $ok || $path == *..* ]]; then
    echo "::error::the change touches $path, which it may not"
    exit 1
  fi
done < <(git apply --numstat "$patch")
if git apply --summary "$patch" | grep -E 'mode (120000|160000)'; then
  echo "::error::the change adds a symlink or a submodule"
  exit 1
fi

git config user.name 'github-actions[bot]'
git config user.email '41898282+github-actions[bot]@users.noreply.github.com'
git switch -c "$branch"
git apply --index "$patch"
git commit -q -m "$title"
git show --stat HEAD
# The branch belongs to the workflow: an earlier pull request's commit is replaced.
git push --force origin "$branch"
sha=$(git rev-parse HEAD)

number=$(gh pr list --head "$branch" --state open --json number --jq '.[0].number // empty')
if [[ -n $number ]]; then
  gh pr edit "$number" --title "$title" --body-file "$body" --add-label "$label"
else
  gh pr create --base main --head "$branch" --title "$title" --body-file "$body" --label "$label"
fi

# A pull request opened with GITHUB_TOKEN gets its pull_request checks, but they wait for an approval, as an outside
# contributor's would. They are approved here: only the runs of the commit pushed above.
waiting() {
  gh api "repos/$GITHUB_REPOSITORY/actions/runs?head_sha=$sha&event=pull_request&status=action_required" \
    --jq '.workflow_runs[].id'
}
# The runs appear a few seconds after the push; give the last of them a moment too.
for _ in $(seq 30); do [[ -n "$(waiting)" ]] && break; sleep 5; done
sleep 10
ids=$(waiting)
if [[ -z $ids ]]; then
  echo "::warning::No checks of the pull request wait for approval."
  exit 0
fi
for id in $ids; do
  echo "Approving run $id"
  gh api -X POST "repos/$GITHUB_REPOSITORY/actions/runs/$id/approve" > /dev/null
done
