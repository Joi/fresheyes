#!/usr/bin/env bash
# Tests tests/lib/store-guard.sh, the check that a fake review left no findings
# record in a real repository's store (jibot-code#a6xk). Each case runs the
# guard in a subshell against disposable repositories, because the guard exits
# on failure.
set -euo pipefail

SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GUARD="$SELF_DIR/lib/store-guard.sh"

TOP="$(cd "$(mktemp -d)" && pwd -P)"
cleanup() {
  rm -rf "${TOP:?}"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

make_repo() {
  mkdir -p "$1"
  git -C "$1" init -q
  git -C "$1" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
}

# seed_record REPO HANDLE: what a review run with HANDLE writes to REPO's store.
seed_record() {
  local common oid
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir)"
  oid="$(git -C "$1" rev-parse HEAD)"
  mkdir -p "$common/fresheyes/reviews/$oid"
  printf '{"handle":"%s"}\n' "$2" > "$common/fresheyes/reviews/$oid/$2.json"
}

# run_case NAME ROOT CALLER_DIR BODY: runs the guard with ROOT_DIR=ROOT from
# CALLER_DIR, then BODY (a function name), then store_guard_check. Sets
# CASE_RC and CASE_ERR.
run_case() {
  local name="$1" root="$2" caller="$3" body="$4"
  local tmp="$TOP/case-$name"
  mkdir -p "$tmp/logs"
  CASE_ERR="$TOP/$name.err"
  set +e
  (
    cd "$caller"
    ROOT_DIR="$root"
    TEST_TMP="$tmp"
    # shellcheck source=lib/store-guard.sh
    source "$GUARD"
    store_guard_begin
    "$body" "$tmp"
    store_guard_check
  ) 2>"$CASE_ERR"
  CASE_RC=$?
  set -e
}

expect_leak() {
  [[ "$CASE_RC" -eq 1 ]] || fail "$1: exit $CASE_RC, want 1"
  grep -q "wrote to the repository's own review store" "$CASE_ERR" || fail "$1: no leak message: $(cat "$CASE_ERR")"
}

expect_pass() {
  [[ "$CASE_RC" -eq 0 ]] || fail "$1: exit $CASE_RC, want 0: $(cat "$CASE_ERR")"
}

REPO="$TOP/repo"
CALLER="$TOP/caller"
LINKED="$TOP/linked"
OUTSIDE="$TOP/outside"
make_repo "$REPO"
make_repo "$CALLER"
make_repo "$LINKED"
mkdir -p "$OUTSIDE"

body_leak_repo() {
  seed_record "$REPO" 20261225-000000-aaaaaa
  : > "$1/logs/fresheyes-20261225-000000-aaaaaa.log"
}
run_case leak "$REPO" "$OUTSIDE" body_leak_repo
expect_leak "a record whose handle names this file's log"

body_foreign_record() {
  seed_record "$REPO" 20261225-000000-bbbbbb
}
run_case foreign "$REPO" "$OUTSIDE" body_foreign_record
expect_pass "a record from another session's run"

body_existing_record() {
  : > "$1/logs/fresheyes-20261225-000000-aaaaaa.log"
}
run_case existing "$REPO" "$OUTSIDE" body_existing_record
expect_pass "a record that was there before the file began"

body_leak_caller() {
  seed_record "$CALLER" 20261225-000000-cccccc
  : > "$1/logs/fresheyes-20261225-000000-cccccc.log.status.json"
}
run_case caller "$REPO" "$CALLER" body_leak_caller
expect_leak "a record in the caller's repository"

linked_common="$(git -C "$LINKED" rev-parse --path-format=absolute --git-common-dir)"
mkdir -p "$TOP/elsewhere-store"
mkdir -p "$linked_common/fresheyes"
ln -s "$TOP/elsewhere-store" "$linked_common/fresheyes/reviews"
body_leak_linked() {
  seed_record "$LINKED" 20261225-000000-dddddd
  : > "$1/logs/fresheyes-20261225-000000-dddddd.log"
}
run_case linked "$LINKED" "$OUTSIDE" body_leak_linked
expect_leak "a record in a store that is a symlink"
[[ -n "$(find "$TOP/elsewhere-store" -name '*.json')" ]] || fail "linked store case wrote nowhere"

body_cwd() {
  git rev-parse --git-dir >/dev/null 2>&1 && fail "begin left the test inside a git repository"
  [[ "$PWD" == "$1/cwd" ]] || fail "begin moved to $PWD, want $1/cwd"
}
run_case cwd "$REPO" "$REPO" body_cwd
expect_pass "begin moves the test out of every repository"

set +e
(
  cd "$OUTSIDE"
  ROOT_DIR="$REPO"
  TEST_TMP="relative-tmp"
  # shellcheck source=lib/store-guard.sh
  source "$GUARD"
  store_guard_begin
) 2>"$TOP/relative.err"
rc=$?
set -e
[[ "$rc" -eq 1 ]] || fail "a relative TEST_TMP: exit $rc, want 1"
grep -q "TEST_TMP must be absolute" "$TOP/relative.err" || fail "a relative TEST_TMP: $(cat "$TOP/relative.err")"

printf 'fresheyes-store-guard tests passed\n'
