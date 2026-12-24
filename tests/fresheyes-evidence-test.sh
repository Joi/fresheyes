#!/usr/bin/env bash
# The fleet evidence line and the delta-pass refusal (kata jibot-code#ws1b):
# a manual review prints `review: fresheyes --<provider> pass=N blocker=N
# substantive=N fixed=N rebutted=N oid=<40-hex>` and, given --kata, posts it;
# --since refuses unless the review it follows was recorded with a BLOCKER;
# --evidence prints (and posts) the line for a later HEAD with no review.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RUNNER="$ROOT_DIR/skills/fresheyes/fresheyes.sh"
PROGRESS_SCRIPT="$ROOT_DIR/skills/fresheyes/fresheyes-progress.sh"
HELPER="$ROOT_DIR/skills/fresheyes/fresheyes-evidence.py"

TEST_TMP="$(mktemp -d)"
FAKE_BIN="$TEST_TMP/bin"
REPO="$TEST_TMP/repo"
mkdir -p "$FAKE_BIN" "$REPO"

cleanup() {
  rm -rf "$TEST_TMP"
}
trap cleanup EXIT

fail() {
  printf 'FAIL: %s\n' "$*" >&2
  exit 1
}

# The fake reviewer writes $TEST_TMP/review.md and this run's marker. Paths are
# found beside the binary, so a systemd-run child with a bare environment finds
# them too.
cat > "$FAKE_BIN/codex" <<'PY'
#!/usr/bin/env python3
import os
import re
import sys

if sys.argv[1:] == ["--version"]:
    print("codex-cli 0.166.0")
    raise SystemExit(0)

if not sys.stdin.isatty():
    sys.stdin.read()

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
prompt = sys.argv[-1]
with open(os.path.join(root, "last.prompt"), "w", encoding="utf-8") as handle:
    handle.write(prompt)
found = re.search(r"FRESHEYES-RUN:\s*([A-Za-z0-9][A-Za-z0-9._-]*)", prompt)
with open(os.path.join(root, "review.md"), encoding="utf-8") as handle:
    review = handle.read()
output_path = sys.argv[sys.argv.index("-o") + 1]
with open(output_path, "w", encoding="utf-8") as handle:
    handle.write(review)
    if found:
        handle.write("FRESHEYES-RUN: %s\n" % found.group(1))
PY
chmod +x "$FAKE_BIN/codex"

# The fake kata records each call's argv and the body file's text, and fails
# when $TEST_TMP/kata.fail exists.
cat > "$FAKE_BIN/kata" <<'PY'
#!/usr/bin/env python3
import os
import sys

root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
args = sys.argv[1:]
body = ""
if "--body-file" in args:
    with open(args[args.index("--body-file") + 1], encoding="utf-8") as handle:
        body = handle.read()
with open(os.path.join(root, "kata.calls"), "a", encoding="utf-8") as handle:
    handle.write("ARGV " + " ".join(args) + "\n" + body + "\nEND\n")
with open(os.path.join(root, "kata.env"), "a", encoding="utf-8") as handle:
    handle.write("KATA_SERVER=%s\n" % os.environ.get("KATA_SERVER", ""))
if os.path.exists(os.path.join(root, "kata.fail")):
    print("daemon unreachable", file=sys.stderr)
    raise SystemExit(7)
PY
chmod +x "$FAKE_BIN/kata"

git -C "$REPO" init -q
git -C "$REPO" config user.email test@example.com
git -C "$REPO" config user.name test
printf 'one\n' > "$REPO/a.txt"
git -C "$REPO" add a.txt
git -C "$REPO" commit -qm first
ROOT_OID="$(git -C "$REPO" rev-parse HEAD)"
# A whole-branch scope (jibot-code#nc0c): only such a review is evidence, and
# only measured against the branch it lands on, here origin/main at ROOT_OID.
git -C "$REPO" update-ref refs/remotes/origin/main "$ROOT_OID"
BRANCH_SCOPE="Review the changes between $ROOT_OID and this branch using git diff $ROOT_OID...HEAD"

commit_change() {
  printf '%s\n' "$1" >> "$REPO/a.txt"
  git -C "$REPO" commit -qam "$1"
  git -C "$REPO" rev-parse HEAD
}

write_review() {  # write_review <PASSED|FAILED> <issue bullets...>
  local verdict="$1"
  shift
  {
    printf '## Files Examined\n- a.txt\n\n## Issues Found\n'
    local bullet
    for bullet in "$@"; do
      printf '%s\n' "$bullet"
    done
    printf '\n## Summary\n- **critical** in the summary is not a finding\n\n---\n'
    printf '**INDEPENDENT CODE REVIEW %s**\n' "$verdict"
  } > "$TEST_TMP/review.md"
}

# run_fe <name> <args...>: the runner in the repo with the fakes. Leaves the
# exit status in $status and <name>.stdout / <name>.stderr under $TEST_TMP.
run_fe() {
  local name="$1"
  shift
  rm -f "$TEST_TMP/last.prompt"
  set +e
  (
    cd "$REPO" &&
      PATH="$FAKE_BIN:$PATH" \
      FRESHEYES_LOG_DIR="$TEST_TMP/$name-logs" \
      FRESHEYES_GLOBAL_LOG_DIR="$TEST_TMP/$name-global-logs" \
      FRESHEYES_GPT_MODEL= \
      FRESHEYES_MODEL= \
      FRESHEYES_REASONING= \
      FRESHEYES_PROVIDER= \
      FRESHEYES_MODE= \
      FRESHEYES_DETACH="${RUN_DETACH:-setsid}" \
      timeout 30s bash "$RUNNER" "$@" </dev/null
  ) >"$TEST_TMP/$name.stdout" 2>"$TEST_TMP/$name.stderr"
  status=$?
  set -e
}

last_line() {
  tail -n 1 "$1"
}

expect_line() {  # expect_line <file> <want>
  local got
  got="$(last_line "$1")"
  [[ "$got" == "$2" ]] || fail "last line of $1 is '$got', want '$2'"
}

# --- 1. counting: critical is a BLOCKER, major SUBSTANTIVE, the rest neither ---
cat > "$TEST_TMP/count.md" <<'EOF'
## Issues Found
- **critical** `a:1` - quoted report, not this review's
## Files Examined
- a.txt

## Issues Found
- **critical** `a.txt:1` - one
- **major** `a.txt:2` - two
- **[major]** `a.txt:3` - three
1. **minor** `a.txt:4` - not counted
- **nit** `a.txt:5` - not counted
- **Critical** `a.txt:6` - case does not matter

## Summary
- **major** in the summary is not counted
EOF
got="$(python3 "$HELPER" count "$TEST_TMP/count.md" failed)"
[[ "$got" == "blocker=2 substantive=2" ]] || fail "count: got '$got', want blocker=2 substantive=2"
printf '## Issues Found\n- **minor** `a:1` - small\n' > "$TEST_TMP/count-failed.md"
got="$(python3 "$HELPER" count "$TEST_TMP/count-failed.md" failed)"
[[ "$got" == "blocker=0 substantive=1" ]] || fail "a FAILED review with no critical or major must count one SUBSTANTIVE, got '$got'"
# A fenced excerpt after the real section neither replaces it nor ends it.
cat > "$TEST_TMP/count-fenced.md" <<'EOF'
## Issues Found
- **critical** `a.txt:1` - real
```
## Issues Found
- **nit** `x:1` - quoted
---
```
- **major** `a.txt:2` - real, after the excerpt

## Summary
EOF
got="$(python3 "$HELPER" count "$TEST_TMP/count-fenced.md" failed)"
[[ "$got" == "blocker=1 substantive=1" ]] || fail "a fenced excerpt changed the count: got '$got'"
got="$(python3 "$HELPER" count "$TEST_TMP/count-failed.md" passed)"
[[ "$got" == "blocker=0 substantive=0" ]] || fail "a PASSED review with only minor findings counts nothing, got '$got'"

# --- 2. a full review prints the line for HEAD at launch and records it ---
H1="$(commit_change second)"
write_review FAILED '- **critical** `a.txt:1` - broken' '- **major** `a.txt:2` - wrong' '- **minor** `a.txt:3` - small'
run_fe full --foreground --gpt "$BRANCH_SCOPE"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/full.stderr" >&2; fail "full review exited $status"; }
expect_line "$TEST_TMP/full.stdout" "review: fresheyes --gpt pass=1 blocker=1 substantive=1 fixed=0 rebutted=0 oid=$H1"
ls "$REPO/.git/fresheyes/reviews/$H1/"*.json >/dev/null 2>&1 || fail "the full review wrote no findings record for $H1"
grep -q "\"evidence\":\"review: fresheyes --gpt pass=1 blocker=1 substantive=1 fixed=0 rebutted=0 oid=$H1\"" \
  "$TEST_TMP"/full-logs/fresheyes-*.log.status.json || fail "status.json does not carry the evidence line"
[[ ! -e "$TEST_TMP/kata.calls" ]] || fail "a review without --kata called kata"

# A --local review is advisory: no line and no record.
rm -rf "$REPO/.git/fresheyes"
run_fe local --foreground --local "Review a.txt."
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/local.stderr" >&2; fail "local review exited $status"; }
if grep -q '^review: ' "$TEST_TMP/local.stdout"; then fail "a --local review printed an evidence line"; fi
[[ ! -e "$REPO/.git/fresheyes" ]] || fail "a --local review wrote a findings record"
run_fe full-again --foreground --gpt "$BRANCH_SCOPE"

# --- 3. --kata posts the line; --fixed and --rebutted fill in its counts ---
cat > "$TEST_TMP/rebuttals.md" <<'EOF'
- Finding: a.txt:2 is wrong. Rebuttal: it is meant to be; see the README.
EOF
run_fe posted --foreground --gpt --kata proj#ab12 --fixed 1 --rebutted 1 --rebuttals "$TEST_TMP/rebuttals.md" "$BRANCH_SCOPE"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/posted.stderr" >&2; fail "--kata review exited $status"; }
want="review: fresheyes --gpt pass=1 blocker=1 substantive=1 fixed=1 rebutted=1 oid=$H1"
grep -Fq "$want" "$TEST_TMP/posted.stdout" || fail "--kata review did not print '$want'"
grep -Fq "Posted to proj#ab12." "$TEST_TMP/posted.stdout" || fail "--kata review does not say it posted"
grep -Eq '^ARGV comment proj#ab12 --body-file [^ ]+ --idempotency-key fresheyes-evidence-[0-9a-f]+ --agent$' "$TEST_TMP/kata.calls" \
  || { cat "$TEST_TMP/kata.calls" >&2; fail "kata was not called as: comment <ref> --body-file F --idempotency-key K --agent"; }
python3 - "$TEST_TMP/kata.calls" "$want" "$H1" <<'PY'
import sys
calls, want, head = sys.argv[1:4]
body = open(calls, encoding="utf-8").read().split("\n", 1)[1].split("\nEND\n", 1)[0]
lines = body.splitlines()
if lines[0] != want:
    raise SystemExit("FAIL: the comment's first line is %r, want %r" % (lines[0], want))
if sum(1 for line in lines if line.strip().startswith("review:")) != 1:
    raise SystemExit("FAIL: the comment carries more than one review: line")
if "reviewed head %s" % head not in body:
    raise SystemExit("FAIL: the comment does not name the reviewed head")
if "Rebuttal: it is meant to be" not in body:
    raise SystemExit("FAIL: the comment does not carry the rebuttals")
PY
grep -q '"evidence_posted":true' "$TEST_TMP"/posted-logs/fresheyes-*.log.status.json \
  || fail "status.json does not record evidence_posted true"

# A failed post is reported and recorded; the review itself still succeeds.
: > "$TEST_TMP/kata.fail"
run_fe post-fails --foreground --gpt --kata proj#ab12 "$BRANCH_SCOPE"
rm -f "$TEST_TMP/kata.fail"
[[ "$status" -eq 0 ]] || fail "a failed kata post changed the review's exit status to $status"
grep -Fq "could not post the evidence line to proj#ab12 (kata exit 7)" "$TEST_TMP/post-fails.stderr" \
  || fail "a failed post is not reported"
grep -q '"evidence_posted":false' "$TEST_TMP"/post-fails-logs/fresheyes-*.log.status.json \
  || fail "status.json does not record evidence_posted false"
if grep -Fq "Posted to" "$TEST_TMP/post-fails.stdout"; then
  fail "a failed post claims it posted"
fi

# --- 4. refusals before any review ---
expect_refusal() {  # expect_refusal <name> <needle> <args...>
  local name="$1" needle="$2"
  shift 2
  run_fe "$name" "$@"
  [[ "$status" -ne 0 ]] || fail "$name: expected a refusal, got exit 0"
  [[ ! -e "$TEST_TMP/last.prompt" ]] || fail "$name: the reviewer was launched"
  grep -Fq -- "$needle" "$TEST_TMP/$name.stderr" \
    || { cat "$TEST_TMP/$name.stderr" >&2; fail "$name: stderr does not say: $needle"; }
}
expect_refusal rebutted-no-prose "needs --rebuttals FILE" --foreground --gpt --kata proj#ab12 --rebutted 1 "Review a.txt."
printf 'review: fresheyes --gpt pass=1\n' > "$TEST_TMP/bad-rebuttals.md"
expect_refusal rebuttals-review-line "two evidence lines" --foreground --gpt --kata proj#ab12 --rebuttals "$TEST_TMP/bad-rebuttals.md" "Review a.txt."
printf '  \n\t\n' > "$TEST_TMP/blank-rebuttals.md"
expect_refusal rebuttals-blank "holds no text" --foreground --gpt --kata proj#ab12 --rebutted 1 --rebuttals "$TEST_TMP/blank-rebuttals.md" "Review a.txt."
expect_refusal local-kata "a local review is advisory" --foreground --local --kata proj#ab12 "Review a.txt."
expect_refusal bad-fixed "requires a whole number" --foreground --gpt --fixed x "Review a.txt."
expect_refusal bad-kata "requires an issue reference" --foreground --gpt --kata 'proj#ab 12' "Review a.txt."
expect_refusal kata-automatic "manual reviews only" --gpt --automatic --kata proj#ab12

# --- 5. --since refuses without a recorded BLOCKER ---
# No record: the base was never reviewed here.
H_UNREVIEWED="$(commit_change unreviewed)"
commit_change after-unreviewed >/dev/null
expect_refusal delta-no-record "no fresheyes review is recorded for $H_UNREVIEWED" --foreground --gpt --since "$H_UNREVIEWED"

# A review with only SUBSTANTIVE findings: no blocker to fix, so no delta.
H2="$(git -C "$REPO" rev-parse HEAD)"
write_review FAILED '- **major** `a.txt:2` - wrong'
run_fe no-blocker --foreground --gpt "$BRANCH_SCOPE"
[[ "$status" -eq 0 ]] || fail "no-blocker review exited $status"
expect_line "$TEST_TMP/no-blocker.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=1 fixed=0 rebutted=0 oid=$H2"
commit_change substantive-fix >/dev/null
expect_refusal delta-no-blocker "found no BLOCKER" --foreground --gpt --since "$H2"
grep -Fq -- "--evidence --fixed N" "$TEST_TMP/delta-no-blocker.stderr" \
  || fail "the no-blocker refusal does not say what to do instead"

# --- 6. after a BLOCKER, the delta runs and its line is cumulative ---
H3="$(git -C "$REPO" rev-parse HEAD)"
write_review FAILED '- **critical** `a.txt:1` - broken' '- **major** `a.txt:2` - wrong'
run_fe blocker --foreground --gpt "$BRANCH_SCOPE"
expect_line "$TEST_TMP/blocker.stdout" "review: fresheyes --gpt pass=1 blocker=1 substantive=1 fixed=0 rebutted=0 oid=$H3"
H4="$(commit_change blocker-fix)"
write_review PASSED '- **minor** `a.txt:9` - small'
run_fe delta --foreground --gpt --since "$H3" --fixed 2
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/delta.stderr" >&2; fail "the delta after a BLOCKER exited $status"; }
[[ -s "$TEST_TMP/last.prompt" ]] || fail "the delta after a BLOCKER never launched the reviewer"
expect_line "$TEST_TMP/delta.stdout" "review: fresheyes --gpt pass=2 blocker=1 substantive=1 fixed=2 rebutted=0 oid=$H4"

# One delta per whole-branch review: a second delta from H3 is refused, and so
# is a delta from a delta (ruling jibot-code#41e2).
H4b="$(commit_change after-delta)"
expect_refusal delta-twice "a delta from $H3 already ran" --foreground --gpt --since "$H3"
expect_refusal delta-of-delta "was itself a delta pass" --foreground --gpt --since "$H4"

# A finding the delta raises adds to the totals of the review it follows.
H5="$(git -C "$REPO" rev-parse HEAD)"
write_review FAILED '- **critical** `a.txt:1` - broken' '- **major** `a.txt:2` - wrong'
run_fe blocker-b --foreground --gpt "$BRANCH_SCOPE"
# A later, narrower review of the same commit that finds nothing does not
# replace the record that found the BLOCKER, and is no evidence line itself
# (jibot-code#nc0c).
write_review PASSED
rm -f "$TEST_TMP/kata.calls"
run_fe narrow-b --foreground --gpt --kata proj#ab12 "Review README only."
[[ "$status" -eq 0 ]] || fail "narrow-b exited $status"
if grep -q '^review: ' "$TEST_TMP/narrow-b.stdout"; then fail "a narrow review printed an evidence line"; fi
[[ ! -e "$TEST_TMP/kata.calls" ]] || fail "a narrow review posted an evidence line"
grep -Fq "not a whole-branch review" "$TEST_TMP/narrow-b.stderr" || fail "a narrow review's launch does not warn that it is no evidence"
grep -Fq "did not cover the branch's whole change, so no evidence line was posted" "$TEST_TMP/narrow-b.stderr" \
  || fail "a narrow review with --kata does not say why nothing was posted"
H5b="$(commit_change blocker-fix-b)"
write_review FAILED '- **critical** `a.txt:1` - the fix broke this'
run_fe delta-finds --foreground --gpt --since "$H5"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/delta-finds.stderr" >&2; fail "delta-finds exited $status (a clean narrow review hid the BLOCKER?)"; }
expect_line "$TEST_TMP/delta-finds.stdout" "review: fresheyes --gpt pass=2 blocker=2 substantive=1 fixed=0 rebutted=0 oid=$H5b"
: "${H4b:?}"

# --- 7. --evidence: the line for a later HEAD, with no review ---
H6="$(commit_change doc-only)"
run_fe evidence --evidence --fixed 3
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/evidence.stderr" >&2; fail "--evidence exited $status"; }
[[ ! -e "$TEST_TMP/last.prompt" ]] || fail "--evidence launched a reviewer"
expect_line "$TEST_TMP/evidence.stdout" "review: fresheyes --gpt pass=2 blocker=2 substantive=1 fixed=3 rebutted=0 oid=$H6"
grep -Fq "reviewed head $H5b" "$TEST_TMP/evidence.stderr" || fail "--evidence does not name the reviewed head"
rm -f "$TEST_TMP/kata.calls"
run_fe evidence-post --evidence --fixed 2 --rebutted 1 --rebuttals "$TEST_TMP/rebuttals.md" --kata proj#ab12
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/evidence-post.stderr" >&2; fail "--evidence --kata exited $status"; }
grep -Fq "review: fresheyes --gpt pass=2 blocker=2 substantive=1 fixed=2 rebutted=1 oid=$H6" "$TEST_TMP/kata.calls" \
  || fail "--evidence --kata did not post the line"
grep -Fq "reviewed head $H5b" "$TEST_TMP/kata.calls" || fail "--evidence --kata does not name the reviewed head"
: > "$TEST_TMP/kata.fail"
run_fe evidence-post-fails --evidence --kata proj#ab12
rm -f "$TEST_TMP/kata.fail"
[[ "$status" -ne 0 ]] || fail "--evidence exits 0 when its post failed"
expect_refusal evidence-scope "give it no scope text" --evidence "Review a.txt."

# No record on HEAD's history: --evidence refuses.
EMPTY="$TEST_TMP/empty-repo"
git init -q "$EMPTY"
git -C "$EMPTY" -c user.email=t@e -c user.name=t commit -q --allow-empty -m only
set +e
(cd "$EMPTY" && bash "$RUNNER" --evidence) >"$TEST_TMP/evidence-none.stdout" 2>"$TEST_TMP/evidence-none.stderr"
status=$?
set -e
[[ "$status" -eq 3 ]] || fail "--evidence with no recorded review exited $status, want 3"
grep -Fq "no fresheyes review is recorded" "$TEST_TMP/evidence-none.stderr" || fail "--evidence with no record does not say why"

# A new branch forked from a reviewed commit that origin's default branch
# already holds does not inherit that review.
git -C "$REPO" update-ref refs/remotes/origin/main "$H6"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$REPO" checkout -q -b other "$H5b"
commit_change unreviewed-branch-work >/dev/null
run_fe evidence-forked --evidence
[[ "$status" -eq 3 ]] || fail "--evidence on an unreviewed branch over a landed review exited $status, want 3"
grep -Fq "already contains" "$TEST_TMP/evidence-forked.stderr" || fail "the forked-branch refusal does not say why"

# origin/HEAD dangling at origin/master, which this clone does not have (the
# remote renamed it to main): the guard falls through to origin/main and still
# refuses (jibot-code#9s8v).
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
run_fe evidence-dangling --evidence
[[ "$status" -eq 3 ]] || fail "--evidence with a dangling origin/HEAD exited $status, want 3 (posted a landed review?)"
grep -Fq "refs/remotes/origin/main already contains" "$TEST_TMP/evidence-dangling.stderr" \
  || fail "the dangling-origin/HEAD refusal does not name origin/main: $(cat "$TEST_TMP/evidence-dangling.stderr")"
[[ ! -s "$TEST_TMP/evidence-dangling.stdout" ]] || fail "--evidence with a dangling origin/HEAD printed a line"

# merge-base failing (not exit 1, "not contained") cannot clear the guard.
REAL_GIT_9S8V="$(command -v git)"
cat > "$FAKE_BIN/git" <<EOF
#!/usr/bin/env bash
if [[ "\$1" == "merge-base" && "\$2" == "--is-ancestor" ]]; then exit 128; fi
exec "$REAL_GIT_9S8V" "\$@"
EOF
chmod +x "$FAKE_BIN/git"
run_fe evidence-mb-error --evidence
rm -f "$FAKE_BIN/git"
[[ "$status" -eq 3 ]] || fail "--evidence with a failing merge-base exited $status, want 3"
grep -Fq "could not tell whether" "$TEST_TMP/evidence-mb-error.stderr" \
  || fail "the merge-base-error refusal does not say why: $(cat "$TEST_TMP/evidence-mb-error.stderr")"

# origin/HEAD still resolves at a retained origin/master that predates the
# review, while the reviewed commit landed on origin/main: every candidate is
# checked, so origin/main's refusal still fires.
ROOT_COMMIT="$(git -C "$REPO" rev-list --max-parents=0 HEAD | head -n 1)"
git -C "$REPO" update-ref refs/remotes/origin/master "$ROOT_COMMIT"
run_fe evidence-stale-master --evidence
[[ "$status" -eq 3 ]] || fail "--evidence with a stale origin/master exited $status, want 3 (checked only origin/HEAD?)"
grep -Fq "refs/remotes/origin/main already contains" "$TEST_TMP/evidence-stale-master.stderr" \
  || fail "the stale-master refusal does not name origin/main: $(cat "$TEST_TMP/evidence-stale-master.stderr")"
git -C "$REPO" update-ref -d refs/remotes/origin/master

# origin/HEAD dangling and neither fallback present: origin is known but its
# default branch is not, so the guard cannot run and refuses.
git -C "$REPO" update-ref -d refs/remotes/origin/main
run_fe evidence-no-base --evidence
[[ "$status" -eq 3 ]] || fail "--evidence with no resolvable origin branch exited $status, want 3"
grep -Fq "none of origin/HEAD, origin/main and origin/master resolves" "$TEST_TMP/evidence-no-base.stderr" \
  || fail "the no-base refusal does not say why: $(cat "$TEST_TMP/evidence-no-base.stderr")"

# A resolvable base that predates the reviewed commit (merge-base exit 1):
# the branch's own review is posted for the later HEAD.
git -C "$REPO" update-ref refs/remotes/origin/main "$ROOT_OID"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
H_OTHER="$(git -C "$REPO" rev-parse HEAD)"
run_fe evidence-unlanded --evidence --fixed 1
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/evidence-unlanded.stderr" >&2; fail "--evidence over an unlanded review exited $status, want 0"; }
expect_line "$TEST_TMP/evidence-unlanded.stdout" "review: fresheyes --gpt pass=2 blocker=2 substantive=1 fixed=1 rebutted=0 oid=$H_OTHER"
grep -Fq "reviewed head $H5b" "$TEST_TMP/evidence-unlanded.stderr" || fail "--evidence over an unlanded review does not name the reviewed head"

git -C "$REPO" checkout -q -
git -C "$REPO" symbolic-ref --delete refs/remotes/origin/HEAD

# A branch reviewed and then rebased onto a moved origin/main (jibot-code#fxse):
# the reviewed commit left HEAD's history, so --evidence matches the record by
# the patch id of the whole change from each side's merge base. Only an exact
# match counts.
MAIN_REPO="$REPO"
REPO="$TEST_TMP/rebase-repo"
mkdir -p "$REPO"
git -C "$REPO" init -q
git -C "$REPO" config user.email test@example.com
git -C "$REPO" config user.name test
printf 'one\n' > "$REPO/a.txt"
printf 'bee\n' > "$REPO/b.txt"
git -C "$REPO" add a.txt b.txt
git -C "$REPO" commit -qm base
RB_BASE="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" branch -q -M main
git -C "$REPO" update-ref refs/remotes/origin/main "$RB_BASE"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$REPO" checkout -q -b feat
RB_F1="$(commit_change feat-change)"
write_review FAILED "- **major** a substantive finding"
run_fe rb-review --foreground --gpt "Review the changes between origin/main and this branch using git fetch origin && git diff origin/main...HEAD"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/rb-review.stderr" >&2; fail "rebase case: the review exited $status"; }
RB_F2="$(commit_change fix-after-review)"
# origin/main moves with a change to another file, and the branch is rebased
# onto it without a conflict.
git -C "$REPO" checkout -q main
printf 'bee two\n' >> "$REPO/b.txt"
git -C "$REPO" commit -qam main-moves
RB_M1="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" update-ref refs/remotes/origin/main "$RB_M1"
git -C "$REPO" checkout -q feat
git -C "$REPO" rebase -q main
RB_HEAD="$(git -C "$REPO" rev-parse HEAD)"
[[ "$RB_HEAD" != "$RB_F2" ]] || fail "rebase case: the rebase did not move HEAD"
git -C "$REPO" merge-base --is-ancestor "$RB_F1" HEAD && fail "rebase case: the reviewed commit is still on HEAD's history"
rm -f "$TEST_TMP/kata.calls"
run_fe rb-evidence --evidence --fixed 1 --kata proj#ab12
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/rb-evidence.stderr" >&2; fail "--evidence on a cleanly rebased branch exited $status, want 0"; }
expect_line "$TEST_TMP/rb-evidence.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=1 fixed=1 rebutted=0 oid=$RB_HEAD"
RB_F1_NEW="$(git -C "$REPO" rev-parse HEAD~1)"
grep -Fq "reviewed head $RB_F1; not on HEAD's history, but its change matches $RB_F1_NEW's by patch id" "$TEST_TMP/rb-evidence.stderr" \
  || fail "--evidence after a rebase does not name the reviewed head and its match: $(cat "$TEST_TMP/rb-evidence.stderr")"
grep -Fq "reviewed head $RB_F1." "$TEST_TMP/kata.calls" || fail "the posted comment does not name the original reviewed head"
grep -Fq "matches $RB_F1_NEW by patch id (rebased)" "$TEST_TMP/kata.calls" || fail "the posted comment does not name the patch-id match"

# A rebase whose conflict resolution changed the code: the change is not the
# one reviewed, so --evidence refuses.
git -C "$REPO" checkout -q -b feat2 "$RB_BASE"
sed 's/^one$/one-feat/' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam feat2-change
write_review PASSED
run_fe rb2-review --foreground --gpt "Review the changes between origin/main and this branch using git fetch origin && git diff origin/main...HEAD"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/rb2-review.stderr" >&2; fail "conflict case: the review exited $status"; }
git -C "$REPO" checkout -q main
sed 's/^one$/one-main/' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam main-conflicts
git -C "$REPO" update-ref refs/remotes/origin/main "$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q feat2
set +e
git -C "$REPO" rebase -q main >/dev/null 2>&1
set -e
printf 'one-feat-main\n' > "$REPO/a.txt"
git -C "$REPO" add a.txt
GIT_EDITOR=true git -C "$REPO" rebase --continue >/dev/null 2>&1 || fail "conflict case: rebase --continue failed"
run_fe rb2-evidence --evidence
[[ "$status" -eq 3 ]] || fail "--evidence after a rebase with a changed resolution exited $status, want 3"
grep -Fq "no fresheyes review is recorded" "$TEST_TMP/rb2-evidence.stderr" \
  || fail "the changed-resolution refusal does not say why: $(cat "$TEST_TMP/rb2-evidence.stderr")"
[[ ! -s "$TEST_TMP/rb2-evidence.stdout" ]] || fail "--evidence after a changed resolution printed a line"

# The same change re-applied on the moved base matches (the control); with
# different indentation it is a different change: the patch id keeps whitespace.
git -C "$REPO" checkout -q -b feat3 "$RB_M1"
printf 'feat-change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam reapplied
run_fe rb3-control --evidence
[[ "$status" -eq 0 ]] || fail "--evidence over an identical re-application exited $status, want 0: $(cat "$TEST_TMP/rb3-control.stderr")"
git -C "$REPO" checkout -q -b feat4 "$RB_M1"
printf '  feat-change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam reindented
run_fe rb4-evidence --evidence
[[ "$status" -eq 3 ]] || fail "--evidence over a re-indented re-application exited $status, want 3"

# Review findings on the patch-id match (jibot-code#fxse, run
# 20261224-231759-a069b9). Records are written with the helper's finish
# command; `line` runs the helper directly.
rec_for() {  # rec_for <oid> <PASSED|FAILED> [bullets...]: record one review of <oid>
  local oid="$1" verdict="$2"
  shift 2
  write_review "$verdict" "$@"
  (cd "$REPO" && python3 "$HELPER" finish --oid "$oid" --provider gpt --handle "h-$oid-$verdict" \
    --result "$TEST_TMP/review.md" --verdict "$(printf '%s' "$verdict" | tr 'A-Z' 'a-z')" \
    --range-base "$(git merge-base "$oid" refs/remotes/origin/main)" --range-ref origin/main) >/dev/null
}
line_in() {  # line_in <dir> <name>: the helper's line in <dir>; status in $status
  set +e
  (cd "$1" && python3 "$HELPER" line) >"$TEST_TMP/$2.stdout" 2>"$TEST_TMP/$2.stderr"
  status=$?
  set -e
}
fresh_repo() {  # fresh_repo <name>: a repo with a.txt and b.txt on main, origin/main at it
  REPO="$TEST_TMP/$1"
  mkdir -p "$REPO"
  git -C "$REPO" init -q
  git -C "$REPO" config user.email test@example.com
  git -C "$REPO" config user.name test
  printf 'one\n' > "$REPO/a.txt"
  printf 'bee\n' > "$REPO/b.txt"
  git -C "$REPO" add a.txt b.txt
  git -C "$REPO" commit -qm base
  git -C "$REPO" branch -q -M main
  git -C "$REPO" update-ref refs/remotes/origin/main HEAD
  git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
}
move_main() {  # move_main: a commit to b.txt on main, origin/main follows
  git -C "$REPO" checkout -q main
  printf 'moved %s\n' "$RANDOM" >> "$REPO/b.txt"
  git -C "$REPO" commit -qam main-moves
  git -C "$REPO" update-ref refs/remotes/origin/main HEAD
}

# A review landed on origin/main is not reused through a stale origin/HEAD
# (origin/master) that does not hold it.
fresh_repo landed-repo
git -C "$REPO" update-ref refs/remotes/origin/master HEAD
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
LD_BASE="$(git -C "$REPO" rev-parse HEAD)"
LD_R="$(commit_change landed-change)"
rec_for "$LD_R" PASSED
git -C "$REPO" update-ref refs/remotes/origin/main "$LD_R"
git -C "$REPO" checkout -q -b reapply "$LD_BASE"
printf 'unrelated\n' >> "$REPO/b.txt"
git -C "$REPO" commit -qam unrelated-first
git -C "$REPO" update-ref refs/remotes/origin/master HEAD
commit_change landed-change >/dev/null
line_in "$REPO" landed
[[ "$status" -eq 3 ]] || fail "a review origin/main holds was reused through a stale origin/master (exit $status): $(cat "$TEST_TMP/landed.stderr")"

# The same edit in the other of two identical blocks: the patch ids agree, the
# change does not.
fresh_repo blocks-repo
blk='c1\nc2\nc3\nTARGET\nc4\nc5\nc6\n'
printf "$blk$blk" > "$REPO/a.txt"
git -C "$REPO" commit -qam blocks
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
BK_BASE="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q -b first
awk 'BEGIN{n=0} /^TARGET$/{n++; if(n==1){print "EDITED"; next}} {print}' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam edit-first
BK_R="$(git -C "$REPO" rev-parse HEAD)"
rec_for "$BK_R" PASSED
move_main
BK_M="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q -b second "$BK_M"
awk 'BEGIN{n=0} /^TARGET$/{n++; if(n==2){print "EDITED"; next}} {print}' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam edit-second
[[ "$(git -C "$REPO" diff-tree -p "$BK_BASE" "$BK_R" | git patch-id --verbatim | cut -d' ' -f1)" == \
   "$(git -C "$REPO" diff-tree -p "$BK_M" HEAD | git patch-id --verbatim | cut -d' ' -f1)" ]] \
  || fail "blocks case: the fixture's patch ids differ, so it tests nothing"
line_in "$REPO" blocks
[[ "$status" -eq 3 ]] || fail "an edit to the other identical block was matched (exit $status)"
git -C "$REPO" checkout -q -b first-rebased "$BK_M"
git -C "$REPO" cherry-pick "$BK_R" >/dev/null
line_in "$REPO" blocks-control
[[ "$status" -eq 0 ]] || fail "blocks control: the same block's rebase did not match (exit $status): $(cat "$TEST_TMP/blocks-control.stderr")"

# diff.relative from a subdirectory does not narrow the comparison.
fresh_repo relative-repo
mkdir -p "$REPO/sub"
printf 'x\n' > "$REPO/sub/x.txt"
git -C "$REPO" add sub/x.txt
git -C "$REPO" commit -qm sub
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b rel
printf 'sub change\n' >> "$REPO/sub/x.txt"
printf 'top change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam rel-change
RL_R="$(git -C "$REPO" rev-parse HEAD)"
rec_for "$RL_R" PASSED
move_main
git -C "$REPO" checkout -q -b rel2
printf 'sub change\n' >> "$REPO/sub/x.txt"
printf 'other top change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam rel2-change
git -C "$REPO" config diff.relative true
line_in "$REPO/sub" relative
[[ "$status" -eq 3 ]] || fail "diff.relative from a subdirectory matched a different change (exit $status)"

# Two reviews of the same change: the one with a BLOCKER speaks, whichever oid
# sorts first.
fresh_repo two-repo
TW_BASE="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q -b clean
TW_A="$(commit_change twin-change)"
git -C "$REPO" checkout -q -b blocked "$TW_BASE"
printf 'twin-change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam "twin change, another message"
TW_B="$(git -C "$REPO" rev-parse HEAD)"
[[ "$TW_A" != "$TW_B" ]] || fail "two-review case: the two commits are one"
rec_for "$TW_A" PASSED
rec_for "$TW_B" FAILED "- **critical** a blocker"
move_main
git -C "$REPO" checkout -q -b twin-rebased
git -C "$REPO" cherry-pick "$TW_A" >/dev/null
line_in "$REPO" twins
[[ "$status" -eq 0 ]] || fail "two-review case exited $status: $(cat "$TEST_TMP/twins.stderr")"
grep -Fq "blocker=1" "$TEST_TMP/twins.stdout" || fail "a clean review hid an equivalent blocker review: $(cat "$TEST_TMP/twins.stdout")"

# A squash of the reviewed change that landed on origin/main is not matched
# through a stale origin/master that predates it (fresheyes --gpt run
# 20261224-232937-40fed2).
fresh_repo squash-repo
SQ_BASE="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" update-ref refs/remotes/origin/master "$SQ_BASE"
git -C "$REPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
git -C "$REPO" checkout -q -b sq-feat
SQ_R="$(commit_change squash-change)"
rec_for "$SQ_R" FAILED "- **major** a finding"
git -C "$REPO" checkout -q main
printf 'squash-change\n' >> "$REPO/a.txt"
git -C "$REPO" commit -qam "squash of sq-feat"
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b after-squash
printf 'new work\n' >> "$REPO/b.txt"
git -C "$REPO" commit -qam new-work
line_in "$REPO" squash
[[ "$status" -eq 3 ]] || fail "a landed squash of a reviewed change was matched through a stale origin/master (exit $status): $(cat "$TEST_TMP/squash.stderr")"

# A clean rebase over a nearby edit in the same file changes the diff's
# context lines, not the change: it matches.
fresh_repo context-repo
printf 'l1\nl2\nl3\nl4\nl5\nl6\nl7\nl8\n' > "$REPO/a.txt"
git -C "$REPO" commit -qam lines
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q -b ctx
sed 's/^l5$/l5-branch/' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam ctx-change
CX_R="$(git -C "$REPO" rev-parse HEAD)"
rec_for "$CX_R" PASSED
git -C "$REPO" checkout -q main
sed 's/^l2$/l2-main/' "$REPO/a.txt" > "$REPO/a.tmp" && mv "$REPO/a.tmp" "$REPO/a.txt"
git -C "$REPO" commit -qam main-near
git -C "$REPO" update-ref refs/remotes/origin/main HEAD
git -C "$REPO" checkout -q ctx
git -C "$REPO" rebase -q main
line_in "$REPO" context
[[ "$status" -eq 0 ]] || fail "a clean rebase over a nearby same-file edit was refused (exit $status): $(cat "$TEST_TMP/context.stderr")"
grep -Fq "reviewed head $CX_R" "$TEST_TMP/context.stderr" || fail "the same-file rebase does not name the reviewed head"

# --- jibot-code#nc0c: only a review of the branch's whole change is evidence ---
# scope-range reads the range from the scope's git diff commands.
fresh_repo scope-repo
SC_BASE="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q -b sc
commit_change sc-one >/dev/null
commit_change sc-two >/dev/null
SC_TIP="$(git -C "$REPO" rev-parse HEAD)"
scope_is() {  # scope_is <want: base ref, or empty> <scope text>
  local got rc
  set +e
  got="$(cd "$REPO" && python3 "$HELPER" scope-range "$SC_TIP" "$2")"
  rc=$?
  set -e
  if [[ -n "$1" ]]; then
    [[ "$rc" -eq 0 && "$got" == "$1" ]] || fail "scope-range '$2': exit $rc, got '$got', want '$1'"
  else
    [[ "$rc" -eq 1 && -z "$got" ]] || fail "scope-range '$2': exit $rc, got '$got', want exit 1 and nothing"
  fi
}
scope_is "$SC_BASE origin/main" "Review the changes between origin/main and this branch using git fetch origin && git diff origin/main...HEAD"
scope_is "$SC_BASE origin/main" "Review the changes between origin/main and this branch using git diff origin/main...HEAD."
scope_is "" "Review the staged changes using git diff --cached."
scope_is "" "Review the staged changes using git diff --cached. If nothing is staged, review the most recent commit using git show HEAD."
scope_is "" "Review a.txt only."
scope_is "" "Review only a.txt using git diff origin/main...HEAD"
scope_is "" "Review the changes between origin/main and this branch using git diff origin/main...HEAD | head -50"
scope_is "" "Review the changes between origin/main and this branch using git diff origin/main...HEAD -- a.txt"
scope_is "" "Review the changes between origin/main and this branch using git diff origin/main...HEAD. Only a.txt."
scope_is "" "Review the changes between origin/main and this branch using git diff origin/main..HEAD"
scope_is "" "Review the changes between origin/main and this branch using git diff origin/fleet...HEAD"
scope_is "" "Review the changes between no-such-ref and this branch using git diff no-such-ref...HEAD"
scope_is "$(git -C "$REPO" rev-parse HEAD~1) HEAD~1" "Review the changes between HEAD~1 and this branch using git diff HEAD~1...HEAD"

# A passing staged-only, tip-commit or single-file review of the branch yields
# no evidence line, launched or recomputed.
write_review PASSED
rm -f "$TEST_TMP/kata.calls"
for narrow_scope in "Review the staged changes using git diff --cached." \
                    "Review the most recent commit using git show HEAD." \
                    "Review a.txt only."; do
  run_fe sc-narrow --foreground --gpt --kata proj#ab12 "$narrow_scope"
  [[ "$status" -eq 0 ]] || { cat "$TEST_TMP/sc-narrow.stderr" >&2; fail "narrow review '$narrow_scope' exited $status"; }
  if grep -q '^review: ' "$TEST_TMP/sc-narrow.stdout"; then fail "narrow review '$narrow_scope' printed an evidence line"; fi
done
[[ ! -e "$TEST_TMP/kata.calls" ]] || fail "a narrow review posted an evidence line"
run_fe sc-evidence --evidence --kata proj#ab12
[[ "$status" -eq 3 ]] || fail "--evidence over narrow reviews only exited $status, want 3"
grep -Fq "did not review the branch's whole change" "$TEST_TMP/sc-evidence.stderr" \
  || fail "--evidence over narrow reviews does not say why: $(cat "$TEST_TMP/sc-evidence.stderr")"
[[ ! -s "$TEST_TMP/sc-evidence.stdout" ]] || fail "--evidence over narrow reviews printed a line"
[[ ! -e "$TEST_TMP/kata.calls" ]] || fail "--evidence over narrow reviews posted"

# A whole-branch-shaped scope that starts above the default branch (only the
# tip commit) is no evidence either.
run_fe sc-tip --foreground --gpt "Review the changes between HEAD~1 and this branch using git diff HEAD~1...HEAD"
[[ "$status" -eq 0 ]] || fail "sc-tip exited $status"
if grep -q '^review: ' "$TEST_TMP/sc-tip.stdout"; then fail "a review of the tip commit alone printed an evidence line"; fi
grep -Fq "but the branch leaves refs/remotes/origin/main at $SC_BASE" "$TEST_TMP/sc-tip.stderr" \
  || fail "the tip-only review does not say why it is no evidence: $(cat "$TEST_TMP/sc-tip.stderr")"

# The control: the whole-branch review is evidence, and records its range.
SC_HEAD="$(git -C "$REPO" rev-parse HEAD)"
run_fe sc-branch --foreground --gpt "Review the changes between origin/main and this branch using git fetch origin && git diff origin/main...HEAD"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/sc-branch.stderr" >&2; fail "sc-branch exited $status"; }
expect_line "$TEST_TMP/sc-branch.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=0 fixed=0 rebutted=0 oid=$SC_HEAD"
# The reviewer is given the captured commits, not live refs.
grep -Fq "git diff --no-relative $SC_BASE..$SC_HEAD" "$TEST_TMP/last.prompt" || fail "the whole-branch prompt does not name the captured range"
if grep -Fq "origin/main...HEAD" "$TEST_TMP/last.prompt"; then fail "the whole-branch prompt still diffs live refs"; fi
grep -lq "\"range_base\": \"$SC_BASE\"" "$REPO/.git/fresheyes/reviews/$SC_HEAD/"*.json \
  || fail "the whole-branch record does not name its range base"

# A narrow review at a later HEAD does not stop --evidence finding the
# whole-branch review below it.
commit_change sc-three >/dev/null
run_fe sc-later-narrow --foreground --gpt "Review a.txt only."
run_fe sc-evidence-2 --evidence
[[ "$status" -eq 0 ]] || fail "--evidence over a narrow review above a whole-branch one exited $status: $(cat "$TEST_TMP/sc-evidence-2.stderr")"
grep -Fq "reviewed head $SC_HEAD" "$TEST_TMP/sc-evidence-2.stderr" || fail "--evidence did not fall through to the whole-branch review"

# A record from before ranges were recorded (no range_base) is no evidence.
fresh_repo legacy-repo
git -C "$REPO" checkout -q -b lg
LG_R="$(commit_change legacy-change)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$LG_R" --provider gpt --handle legacy \
  --result "$TEST_TMP/review.md" --verdict passed) >"$TEST_TMP/legacy-finish.stdout" 2>"$TEST_TMP/legacy-finish.stderr"
[[ ! -s "$TEST_TMP/legacy-finish.stdout" ]] || fail "finish without a range printed a line"
line_in "$REPO" legacy
[[ "$status" -eq 3 ]] || fail "a record with no range was accepted (exit $status)"

# A delta after a narrow BLOCKER review stays narrow; after a whole-branch one
# it carries the range (section 6 is the control).
LG_FIX="$(commit_change legacy-fix)"
write_review FAILED '- **critical** `a.txt:1` - broken'
(cd "$REPO" && python3 "$HELPER" finish --oid "$LG_FIX" --provider gpt --handle narrow-blocker \
  --result "$TEST_TMP/review.md" --verdict failed) >/dev/null 2>&1
commit_change legacy-fix-2 >/dev/null
write_review PASSED
run_fe lg-delta --foreground --gpt --since "$LG_FIX"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/lg-delta.stderr" >&2; fail "lg-delta exited $status"; }
if grep -q '^review: ' "$TEST_TMP/lg-delta.stdout"; then fail "a delta after a narrow review printed an evidence line"; fi

# A narrow record is not matched after a rebase either.
fresh_repo rb-narrow-repo
git -C "$REPO" checkout -q -b rn
RN_R="$(commit_change rn-change)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$RN_R" --provider gpt --handle rn \
  --result "$TEST_TMP/review.md" --verdict passed) >/dev/null 2>&1
move_main
git -C "$REPO" checkout -q rn
git -C "$REPO" rebase -q main
line_in "$REPO" rb-narrow
[[ "$status" -eq 3 ]] || fail "a narrow record matched by patch id after a rebase (exit $status)"
rec_for "$RN_R" PASSED
line_in "$REPO" rb-narrow-control
[[ "$status" -eq 0 ]] || fail "rb-narrow control: the whole-branch record did not match (exit $status): $(cat "$TEST_TMP/rb-narrow-control.stderr")"

# A repository that lands on another branch names it with fresheyes.baseRef.
fresh_repo baseref-repo
git -C "$REPO" checkout -q -b fleet
commit_change fleet-only >/dev/null
git -C "$REPO" update-ref refs/remotes/origin/fleet HEAD
git -C "$REPO" checkout -q -b on-fleet
BR_HEAD="$(commit_change on-fleet-change)"
write_review PASSED
run_fe br-review --foreground --gpt "Review the changes between origin/fleet and this branch using git diff origin/fleet...HEAD"
if grep -q '^review: ' "$TEST_TMP/br-review.stdout"; then fail "a review against a branch origin/main lacks was evidence without fresheyes.baseRef"; fi
git -C "$REPO" config fresheyes.baseRef origin/fleet
line_in "$REPO" baseref
[[ "$status" -eq 0 ]] || fail "fresheyes.baseRef did not admit the review against it (exit $status): $(cat "$TEST_TMP/baseref.stderr")"
expect_line "$TEST_TMP/baseref.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=0 fixed=0 rebutted=0 oid=$BR_HEAD"

# With fresheyes.baseRef set, it alone decides: a branch landing on fleet that
# merged in a later origin/main commit, reviewed against origin/main, left that
# commit out, and origin/main holding the range start does not excuse it.
move_main
git -C "$REPO" checkout -q on-fleet
git -C "$REPO" merge -q --no-edit main >/dev/null
BR_MERGED="$(commit_change after-merge)"
run_fe br-main --foreground --gpt "Review the changes between origin/main and this branch using git diff origin/main...HEAD"
[[ "$status" -eq 0 ]] || fail "br-main exited $status"
if grep -q '^review: ' "$TEST_TMP/br-main.stdout"; then fail "a review against origin/main counted for a branch landing on fresheyes.baseRef"; fi
# --evidence passes over it to the earlier review against origin/fleet.
line_in "$REPO" br-main-line
[[ "$status" -eq 0 ]] || fail "br-main-line exited $status"
grep -Fq "reviewed head $BR_HEAD;" "$TEST_TMP/br-main-line.stderr" \
  || fail "--evidence took the review against origin/main: $(cat "$TEST_TMP/br-main-line.stderr")"
run_fe br-fleet --foreground --gpt "Review the changes between origin/fleet and this branch using git diff origin/fleet...HEAD"
expect_line "$TEST_TMP/br-fleet.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=0 fixed=0 rebutted=0 oid=$BR_MERGED"

# With no origin and no fresheyes.baseRef there is no branch to measure a
# range against, so nothing is evidence; a configured fresheyes.baseRef that
# does not resolve fails every check too.
NB="$TEST_TMP/nobase-repo"
git init -q "$NB"
git -C "$NB" config user.email t@e
git -C "$NB" config user.name t
printf 'x\n' > "$NB/a.txt"; git -C "$NB" add a.txt; git -C "$NB" commit -qm one
printf 'y\n' >> "$NB/a.txt"; git -C "$NB" commit -qam two
printf 'z\n' >> "$NB/a.txt"; git -C "$NB" commit -qam three
NB_HEAD="$(git -C "$NB" rev-parse HEAD)"
write_review PASSED
(cd "$NB" && python3 "$HELPER" finish --oid "$NB_HEAD" --provider gpt --handle nb --result "$TEST_TMP/review.md" \
  --verdict passed --range-base "$(git -C "$NB" rev-parse HEAD~1)" --range-ref HEAD~1) >"$TEST_TMP/nb-finish.stdout" 2>/dev/null
[[ ! -s "$TEST_TMP/nb-finish.stdout" ]] || fail "with no origin and no baseRef a ranged record printed a line"
line_in "$NB" nobase-none
[[ "$status" -eq 3 ]] || fail "with no origin and no baseRef --evidence accepted a range (exit $status)"
grep -Fq "no origin and no git config fresheyes.baseRef" "$TEST_TMP/nobase-none.stderr" \
  || fail "the no-landing-branch refusal does not say why: $(cat "$TEST_TMP/nobase-none.stderr")"
git -C "$NB" config fresheyes.baseRef origin/no-such-branch
line_in "$NB" nobase
[[ "$status" -eq 3 ]] || fail "an unresolved fresheyes.baseRef admitted a range (exit $status)"
grep -Fq "does not resolve" "$TEST_TMP/nobase.stderr" || fail "the unresolved-baseRef refusal does not say why: $(cat "$TEST_TMP/nobase.stderr")"

# The rebase match uses the range a record reviewed: a review of F..R on a
# branch landing on fleet (fleet = main + F) does not vouch for a squash of
# F and R onto main.
fresh_repo tworange-repo
TR_A="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" checkout -q -b fleet
TR_F="$(commit_change fleet-f)"
git -C "$REPO" update-ref refs/remotes/origin/fleet HEAD
git -C "$REPO" config fresheyes.baseRef origin/fleet
git -C "$REPO" checkout -q -b r
TR_R="$(commit_change r-change)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$TR_R" --provider gpt --handle tr --result "$TEST_TMP/review.md" \
  --verdict passed --range-base "$TR_F" --range-ref origin/fleet) >/dev/null 2>&1
git -C "$REPO" checkout -q -b squash "$TR_A"
git -C "$REPO" diff "$TR_A" "$TR_R" | git -C "$REPO" apply
git -C "$REPO" commit -qam "squash of F and R"
line_in "$REPO" tworange
[[ "$status" -eq 3 ]] || fail "a review of F..R vouched for a squash of F and R onto main (exit $status): $(cat "$TEST_TMP/tworange.stdout")"

# Delta check and delta totals read the same prior review: a whole-branch pass
# and a single-file blocker at one commit gives no delta (the whole-branch
# record speaks, and it found no BLOCKER).
fresh_repo mixed-repo
git -C "$REPO" checkout -q -b mx
MX_R="$(commit_change mx-change)"
rec_for "$MX_R" PASSED
write_review FAILED '- **critical** `a.txt:1` - broken'
(cd "$REPO" && python3 "$HELPER" finish --oid "$MX_R" --provider gpt --handle mx-narrow --result "$TEST_TMP/review.md" \
  --verdict failed) >/dev/null 2>&1
set +e
(cd "$REPO" && python3 "$HELPER" delta-check --since "$MX_R") 2>"$TEST_TMP/mixed.stderr"
status=$?
set -e
[[ "$status" -eq 3 ]] || fail "delta-check took the narrow blocker over the whole-branch record (exit $status)"
grep -Fq "found no BLOCKER" "$TEST_TMP/mixed.stderr" || fail "mixed delta-check does not say why: $(cat "$TEST_TMP/mixed.stderr")"

# A delta from a narrow review of a commit does not use up the delta a later
# whole-branch review of that commit allows (the delta names its review).
fresh_repo bind-repo
git -C "$REPO" checkout -q -b bd
BD_R="$(commit_change bd-change)"
write_review FAILED '- **critical** `a.txt:1` - broken'
(cd "$REPO" && python3 "$HELPER" finish --oid "$BD_R" --provider gpt --handle bd-narrow --result "$TEST_TMP/review.md" \
  --verdict failed) >/dev/null 2>&1
BD_D="$(commit_change bd-narrow-fix)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$BD_D" --provider gpt --handle bd-narrow-delta --result "$TEST_TMP/review.md" \
  --verdict passed --since "$BD_R") >/dev/null 2>&1
rec_for "$BD_R" FAILED '- **critical** `a.txt:1` - broken'
set +e
(cd "$REPO" && python3 "$HELPER" delta-check --since "$BD_R") 2>"$TEST_TMP/bind.stderr"
status=$?
set -e
[[ "$status" -eq 0 ]] || fail "a narrow review's delta used up the whole-branch review's delta: $(cat "$TEST_TMP/bind.stderr")"

# A range that starts below where the branch leaves the landing branch takes
# in landing commits, and a branch commit reverting one cancels out of the
# diff unseen: such a record is not evidence.
fresh_repo revert-repo
RV_A="$(git -C "$REPO" rev-parse HEAD)"
printf 'setting=on\n' > "$REPO/c.txt"
git -C "$REPO" add c.txt
git -C "$REPO" commit -qm "M turns the setting on"
RV_M="$(git -C "$REPO" rev-parse HEAD)"
git -C "$REPO" update-ref refs/remotes/origin/main "$RV_M"
git -C "$REPO" checkout -q -b rv
git -C "$REPO" rm -q c.txt
git -C "$REPO" commit -qm "revert M"
RV_R="$(commit_change rv-change)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$RV_R" --provider gpt --handle rv-low --result "$TEST_TMP/review.md" \
  --verdict passed --range-base "$RV_A" --range-ref stale) >"$TEST_TMP/revert-finish.stdout" 2>/dev/null
[[ ! -s "$TEST_TMP/revert-finish.stdout" ]] || fail "a range from below the fork point printed a line"
line_in "$REPO" revert
[[ "$status" -eq 3 ]] || fail "a range from below the fork point was accepted (exit $status)"
rec_for "$RV_R" PASSED
line_in "$REPO" revert-control
[[ "$status" -eq 0 ]] || fail "revert control: the range from the fork point was refused: $(cat "$TEST_TMP/revert-control.stderr")"

# Only the landing branch measures coverage: a retained origin/master that
# holds a topic's first commit does not admit a review of the second alone.
fresh_repo divergent-repo
git -C "$REPO" checkout -q -b dv
DV_T1="$(commit_change dv-first)"
git -C "$REPO" update-ref refs/remotes/origin/master "$DV_T1"
DV_T2="$(commit_change dv-second)"
write_review PASSED
(cd "$REPO" && python3 "$HELPER" finish --oid "$DV_T2" --provider gpt --handle dv --result "$TEST_TMP/review.md" \
  --verdict passed --range-base "$DV_T1" --range-ref origin/master) >"$TEST_TMP/divergent-finish.stdout" 2>/dev/null
[[ ! -s "$TEST_TMP/divergent-finish.stdout" ]] || fail "a review against a stale origin/master printed a line"
line_in "$REPO" divergent
[[ "$status" -eq 3 ]] || fail "a review against a stale origin/master was accepted (exit $status)"

# The launch runs the scope's git fetch before it freezes the range: a clone
# missing its origin/main tracking ref gets it, and the review is evidence.
FT_REMOTE="$TEST_TMP/fetch-remote.git"
git init -q --bare "$FT_REMOTE"
fresh_repo fetch-repo
git -C "$REPO" remote add origin "$FT_REMOTE"
git -C "$REPO" push -q origin main
git -C "$REPO" checkout -q -b ft
FT_HEAD="$(commit_change ft-change)"
git -C "$REPO" symbolic-ref --delete refs/remotes/origin/HEAD
git -C "$REPO" update-ref -d refs/remotes/origin/main
write_review PASSED
run_fe fetch-review --foreground --gpt "Review the changes between origin/main and this branch using git fetch origin && git diff origin/main...HEAD"
[[ "$status" -eq 0 ]] || { cat "$TEST_TMP/fetch-review.stderr" >&2; fail "fetch-review exited $status"; }
expect_line "$TEST_TMP/fetch-review.stdout" "review: fresheyes --gpt pass=1 blocker=0 substantive=0 fixed=0 rebutted=0 oid=$FT_HEAD"

REPO="$MAIN_REPO"

# --- 8. a detached review: the child names the parent's HEAD, and the poller hands back the line ---
REAL_GIT="$(command -v git)"
RELEASE="$TEST_TMP/release-child-git"
cat > "$FAKE_BIN/git" <<EOF
#!/usr/bin/env bash
if [[ "\${FRESHEYES_DAEMONIZED:-0}" == "1" ]]; then
  for _ in \$(seq 1 100); do
    [[ -e "$RELEASE" ]] && break
    sleep 0.1
  done
fi
exec "$REAL_GIT" "\$@"
EOF
chmod +x "$FAKE_BIN/git"
cat > "$FAKE_BIN/systemd-run" <<'EOF'
#!/usr/bin/env bash
child_env=()
cmd=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --setenv) child_env+=("$2"); shift 2 ;;
    --user|--collect|--quiet|--wait|--property=*) shift ;;
    *) cmd+=("$1"); shift ;;
  esac
done
[[ ${#cmd[@]} -gt 0 ]] || exit 1
env -i "${child_env[@]}" "${cmd[@]}" </dev/null >/dev/null 2>&1 &
exit 0
EOF
chmod +x "$FAKE_BIN/systemd-run"

check_detached() {
  local method="$1" name="detached-$1" head handle result json
  head="$(git -C "$REPO" rev-parse HEAD)"
  rm -f "$RELEASE" "$TEST_TMP/kata.calls"
  write_review PASSED
  rm -f "$TEST_TMP/kata.env"
  RUN_DETACH="$method" KATA_SERVER=http://kata.test:1 run_fe "$name" --gpt --kata proj#ab12 "$BRANCH_SCOPE"
  [[ "$status" -eq 0 ]] || { cat "$TEST_TMP/$name.stderr" >&2; fail "$name: launch exited $status"; }
  handle="$(sed -n 's/^FRESHPID=//p' "$TEST_TMP/$name.stdout")"
  [[ -n "$handle" ]] || fail "$name: no FRESHPID"
  commit_change "moved during $method" >/dev/null
  : > "$RELEASE"
  for _ in $(seq 1 150); do
    grep -q '"state":"complete"' "$TEST_TMP/$name-logs/fresheyes-$handle.log.status.json" 2>/dev/null && break
    sleep 0.1
  done
  want="review: fresheyes --gpt pass=1 blocker=0 substantive=0 fixed=0 rebutted=0 oid=$head"
  set +e
  result="$(FRESHEYES_LOG_DIR="$TEST_TMP/$name-logs" FRESHEYES_GLOBAL_LOG_DIR="$TEST_TMP/$name-global-logs" \
    bash "$PROGRESS_SCRIPT" --result "$handle")"
  json="$(FRESHEYES_LOG_DIR="$TEST_TMP/$name-logs" FRESHEYES_GLOBAL_LOG_DIR="$TEST_TMP/$name-global-logs" \
    bash "$PROGRESS_SCRIPT" --json "$handle")"
  set -e
  [[ "$(printf '%s\n' "$result" | tail -n 1)" == "$want" ]] \
    || fail "$name: --result does not end with '$want': $(printf '%s\n' "$result" | tail -n 3)"
  python3 - "$json" "$want" <<'PY'
import json, sys
record = json.loads(sys.argv[1])
if record.get("evidence") != sys.argv[2] or record.get("evidence_posted") is not True:
    raise SystemExit("FAIL: --json evidence fields wrong: %r" % record)
PY
  grep -Fq "$want" "$TEST_TMP/kata.calls" || fail "$name: the detached child did not post the line"
  grep -Fq "git diff --no-relative $ROOT_OID..$head" "$TEST_TMP/last.prompt" || fail "$name: the child's reviewer was not given the parent's captured range"
  grep -Fxq "KATA_SERVER=http://kata.test:1" "$TEST_TMP/kata.env" || fail "$name: kata's routing did not reach the child"
}

if command -v setsid >/dev/null 2>&1; then
  check_detached setsid
else
  printf 'skip: detached evidence check through setsid (no setsid)\n'
fi
check_detached systemd-run

printf 'fresheyes evidence tests passed\n'
