#!/usr/bin/env bash
#
# resolve-refs.sh
#
# Resolve the two commits of the repository under test whose builds are
# compared.
#
# A pull request is judged by what merging it does to its target branch, so
# both sides must carry the same target-branch history and differ by the pull
# request alone:
#
#   pr    GitHub's test merge commit of the pull request (refs/pull/N/merge,
#         which is what a pull_request event checks out by default): the target
#         branch with the pull request merged in.
#   base  The first parent of that merge commit: the target branch exactly as
#         it was when the merge was computed.
#
# Building the bare pull request head against the tip of the target branch
# instead compares two different histories as soon as the target branch moves
# on: everything merged there after the pull request was forked is reported as
# if the pull request reverted it (a data member "deleted", a function
# "removed"), on a pull request that touches none of it. Pinning the base side
# to the merge commit's parent, not to the branch name, also keeps a re-run
# from picking up a newer target branch than the merge was made against.
#
# Inputs (environment):
#   REPO_DIR     Checkout of the repository under test at the event commit,
#                with the parents of that commit available (fetch-depth: 2).
#   PR_HEAD_SHA  Head commit of the pull request
#                (github.event.pull_request.head.sha); empty on other events.
#   BASE_REF     Pull request target branch (github.base_ref); only used by
#                the second fallback below.
#
# Outputs (written to $GITHUB_OUTPUT when set, always echoed):
#   base-ref     Commit (or, in the second fallback, branch) to build as the
#                base side.
#   pr-ref       Commit to build as the pull request side.
#
# Fallbacks:
#   - Not a pull request event (workflow_dispatch, ...): both sides are the
#     event commit, so only the related pull requests applied on the PR side
#     make a difference.
#   - The event commit is not the test merge of the pull request (e.g.
#     pull_request_target, which runs on the target branch): the target branch
#     against the pull request head, with a warning about the consequence.
#
set -euo pipefail

REPO_DIR="${REPO_DIR:-.}"
PR_HEAD_SHA="${PR_HEAD_SHA:-}"
BASE_REF="${BASE_REF:-}"

if ! event_sha="$(git -C "$REPO_DIR" rev-parse --verify --quiet 'HEAD^{commit}')"; then
  echo "::error::'$REPO_DIR' is not a git checkout of the repository under test." >&2
  exit 1
fi

if [[ -z "$PR_HEAD_SHA" ]]; then
  base_ref="$event_sha"
  pr_ref="$event_sha"
  echo "Not a pull request event: both sides are built from $event_sha."
else
  # "<commit> <parent>..." of the event commit; a test merge has two parents,
  # the target branch first and the pull request head second.
  read -r -a parents <<< "$(git -C "$REPO_DIR" rev-list --parents -n 1 "$event_sha")"
  if [[ "${#parents[@]}" -eq 3 && "${parents[2]}" == "$PR_HEAD_SHA" ]]; then
    base_ref="${parents[1]}"
    pr_ref="$event_sha"
    echo "Pull request head $PR_HEAD_SHA merged into its target branch at $base_ref."
  else
    base_ref="${BASE_REF:-$event_sha}"
    pr_ref="$PR_HEAD_SHA"
    echo "::warning::$event_sha is not the test merge commit of pull request head" \
         "$PR_HEAD_SHA (run on a pull_request event, with the event commit checked" \
         "out at fetch-depth 2). Comparing '$base_ref' with the pull request head as" \
         "they are: changes that landed on the target branch after the pull request" \
         "was forked will show up as ABI changes."
  fi
fi

echo "Resolved base: $base_ref"
echo "Resolved pr:   $pr_ref"

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "base-ref=$base_ref"
    echo "pr-ref=$pr_ref"
  } >> "$GITHUB_OUTPUT"
fi
