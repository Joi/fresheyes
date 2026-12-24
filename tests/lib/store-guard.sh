# Sourced by the test files that run fresheyes.sh with a fake provider.
#
# A manual review in a git repository writes a findings record to
# <git common dir>/fresheyes/reviews/<HEAD>/<handle>.json, and --evidence reads
# those records back. A fake review run from the caller's checkout therefore
# leaves a zero-finding record on the real HEAD, which can then speak for that
# commit ahead of a real review (jibot-code#a6xk). store_guard_begin moves the
# test into a directory that is not in any git repository; store_guard_check
# fails the file if a store it could have reached gained a record from one of
# its runs anyway. Those stores are the checkout that holds the tests and the
# repository the caller ran the test from, when that is another one.
#
# Needs ROOT_DIR and an absolute TEST_TMP set before either call.
# This file lives under tests/lib/ so the tests/*.sh loop does not run it;
# tests/fresheyes-store-guard-test.sh tests it.

store_guard_fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# The trailing slash makes find enter a store that is itself a symlink, as the
# evidence writer does.
store_guard_list() {
  local dir
  while IFS= read -r dir; do
    [[ -n "$dir" && -d "$dir" ]] || continue
    find "$dir/" -type f -name '*.json' 2>/dev/null
  done <<< "$STORE_GUARD_DIRS" | LC_ALL=C sort
}

store_guard_add_repo() {
  local common store
  common="$(git -C "$1" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)" || return 0
  [[ -n "$common" ]] || return 0
  store="$common/fresheyes/reviews"
  case $'\n'"$STORE_GUARD_DIRS"$'\n' in
    *$'\n'"$store"$'\n'*) ;;
    *) STORE_GUARD_DIRS+="$store"$'\n' ;;
  esac
}

store_guard_begin() {
  case "$TEST_TMP" in
    /*) ;;
    *) store_guard_fail "store guard: TEST_TMP must be absolute, got '$TEST_TMP' (a relative TMPDIR?)" ;;
  esac
  STORE_GUARD_DIRS=""
  store_guard_add_repo "$ROOT_DIR"
  store_guard_add_repo "$PWD"
  STORE_GUARD_BEFORE="$TEST_TMP/store-guard-before.txt"
  store_guard_list > "$STORE_GUARD_BEFORE"

  mkdir -p "$TEST_TMP/cwd"
  cd "$TEST_TMP/cwd"
  # A TMPDIR inside some checkout would otherwise put that checkout's store
  # in reach; git does not search at or above a ceiling directory.
  export GIT_CEILING_DIRECTORIES="$TEST_TMP"
  if git rev-parse --git-dir >/dev/null 2>&1; then
    store_guard_fail "store guard: $TEST_TMP/cwd is inside a git repository"
  fi
}

store_guard_check() {
  local added path handle leaked=""
  [[ -n "$STORE_GUARD_DIRS" ]] || return 0
  added="$(store_guard_list | LC_ALL=C comm -13 "$STORE_GUARD_BEFORE" -)"
  [[ -n "$added" ]] || return 0
  # Another session may run a real review in this clone meanwhile; only a
  # record whose run handle names a log this file wrote is this file's.
  while IFS= read -r path; do
    [[ -n "$path" ]] || continue
    handle="$(basename "$path" .json)"
    if [[ -n "$(find "$TEST_TMP" -name "fresheyes-$handle.log*" -print -quit 2>/dev/null)" ]]; then
      leaked+="$path"$'\n'
    fi
  done <<< "$added"
  [[ -z "$leaked" ]] || store_guard_fail "a fake review wrote to the repository's own review store:"$'\n'"$leaked"
}
