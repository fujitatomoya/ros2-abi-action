#!/usr/bin/env bash
#
# Unit tests for scripts/resolve-refs.sh against a local repository shaped
# like a pull request whose target branch moved on after it was forked:
#
#   fork --- landed --- later   <- target branch ("rolling")
#     \            \
#      pr-head ---- merge       <- refs/pull/N/merge, the event commit
#
# The base side must be "landed" (the merge commit's first parent), never
# "fork" or whatever the branch points at later, and the PR side the merge.
# When the event commit is not that merge, the script falls back to the
# target branch name against the pull request head and says so.
# shellcheck source=test/lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
cd "$REPO_ROOT"

RESOLVE=scripts/resolve-refs.sh

export GIT_AUTHOR_NAME=fixture GIT_AUTHOR_EMAIL=fixture@example.invalid
export GIT_COMMITTER_NAME=fixture GIT_COMMITTER_EMAIL=fixture@example.invalid
# Ignore the developer's git configuration (commit signing, hooks, default
# branch) so the fixture builds the same everywhere.
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

origin="$TEST_TMP/origin"
git init -q "$origin"
(
  cd "$origin"
  git checkout -q -b rolling
  echo fork > base.txt && git add . && git commit -qm fork
  git checkout -q -b pr
  echo pr > pr.txt && git add . && git commit -qm pr-head
  git checkout -q rolling
  echo landed > base.txt && git commit -qam landed
  git checkout -q -b merge
  git merge -q --no-ff -m merge pr
  # The target branch keeps moving after the merge commit was computed.
  git checkout -q rolling
  echo later > base.txt && git commit -qam later
)
fork_sha=$(git -C "$origin" rev-parse 'pr^')
head_sha=$(git -C "$origin" rev-parse pr)
landed_sha=$(git -C "$origin" rev-parse 'merge^1')
merge_sha=$(git -C "$origin" rev-parse merge)
later_sha=$(git -C "$origin" rev-parse rolling)

# checkout <dir> <branch> <depth>: what actions/checkout leaves behind.
checkout() {
  git clone -q --depth "$3" --branch "$2" "file://$origin" "$1"
}

begin "pull request: merge commit against its first parent"
checkout "$TEST_TMP/merge" merge 2
out="$TEST_TMP/merge.out"
expect_success env REPO_DIR="$TEST_TMP/merge" PR_HEAD_SHA="$head_sha" GITHUB_OUTPUT="$out" bash "$RESOLVE"
assert_eq "$(output_value "$out" base-ref)" "$landed_sha"
assert_eq "$(output_value "$out" pr-ref)" "$merge_sha"
assert_not_contains "$OUT" "::warning::"
ok

begin "base is neither the fork point nor the current branch tip"
[[ "$landed_sha" != "$fork_sha" && "$landed_sha" != "$later_sha" ]] || fail "fixture commits coincide"
assert_not_contains "$(cat "$out")" "$fork_sha"
assert_not_contains "$(cat "$out")" "$later_sha"
ok

begin "not a pull request event: both sides are the event commit"
checkout "$TEST_TMP/dispatch" rolling 2
out="$TEST_TMP/dispatch.out"
expect_success env REPO_DIR="$TEST_TMP/dispatch" PR_HEAD_SHA= GITHUB_OUTPUT="$out" bash "$RESOLVE"
assert_eq "$(output_value "$out" base-ref)" "$later_sha"
assert_eq "$(output_value "$out" pr-ref)" "$later_sha"
assert_not_contains "$OUT" "::warning::"
ok

begin "event commit is not a merge (pull_request_target): target branch vs head, with a warning"
out="$TEST_TMP/target.out"
expect_success env REPO_DIR="$TEST_TMP/dispatch" PR_HEAD_SHA="$head_sha" BASE_REF=rolling \
  GITHUB_OUTPUT="$out" bash "$RESOLVE"
assert_contains "$OUT" "::warning::"
assert_eq "$(output_value "$out" base-ref)" "rolling"
assert_eq "$(output_value "$out" pr-ref)" "$head_sha"
ok

begin "a merge of some other pull request is not mistaken for this one"
out="$TEST_TMP/other.out"
expect_success env REPO_DIR="$TEST_TMP/merge" PR_HEAD_SHA="$fork_sha" BASE_REF=rolling \
  GITHUB_OUTPUT="$out" bash "$RESOLVE"
assert_contains "$OUT" "::warning::"
assert_eq "$(output_value "$out" base-ref)" "rolling"
assert_eq "$(output_value "$out" pr-ref)" "$fork_sha"
ok

begin "depth-1 checkout hides the parents: warning, never the merge commit as base"
checkout "$TEST_TMP/shallow" merge 1
out="$TEST_TMP/shallow.out"
expect_success env REPO_DIR="$TEST_TMP/shallow" PR_HEAD_SHA="$head_sha" BASE_REF=rolling \
  GITHUB_OUTPUT="$out" bash "$RESOLVE"
assert_contains "$OUT" "::warning::"
assert_eq "$(output_value "$out" base-ref)" "rolling"
assert_eq "$(output_value "$out" pr-ref)" "$head_sha"
ok

begin "missing checkout fails"
expect_failure env REPO_DIR="$TEST_TMP/does-not-exist" PR_HEAD_SHA="$head_sha" bash "$RESOLVE"
assert_contains "$OUT" "::error::"
ok
