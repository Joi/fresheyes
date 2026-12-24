# The fleet fork

`Joi/fresheyes` is the fork of `danshapiro/fresheyes` that Joi's machines run.
Joi decided on 2026-09-21 to maintain it (kata jibot-code#samy): fresheyes is
the required review before every repoman handoff, and several open upstream
issues were defects in that review.

On 2026-09-22 Dan merged all eight of the fork's pull requests (#4, #14, #17,
#20, #21, #22, #23, #25) and added an MIT LICENSE (#26). Since
`fleet-2026.09.24` the integration branch is `upstream/main` plus one fleet
patch, `fix/sol-review-default`, and the docs under `docs/`. The merge had one
conflict, in `fresheyes.sh`, where Dan had rewrapped the `env -u` line of the
two Claude launches; it took upstream's wrapping. `git diff upstream/main --
skills tests` at that tag is the Sol default and its tests, nothing else, so
it was tested on macOS only: Linux had passed the same code under `upstream/main`
and the fix branches.

`fleet-2026.10.01` added `fix/gpt61-codex-floor` (upstream pull request #29,
open): GPT-6.1 gets its own Codex CLI floor, 0.159.1. `fleet-2026.10.16` merges
upstream 9997894 (Dan, 2026-09-26), which made `claude-opus-5-5` and
`gpt-6-sol` upstream's defaults, and re-merges the fix branch after its rebase
onto that commit (kata jibot-code#3vnz). The fork kept both of its default
lines; see the next section. `git diff upstream/main -- skills tests` at that
tag is the two default lines, the GPT-6.1 arm, the fork's GPT paragraph in
`SKILL.md`, and their tests.

`fleet-2026.10.24` adds two fix branches (kata jibot-code#b7gw), and
`fleet-2026.10.24.2` and `.3` add that day's review fixes to the first:
`fix/claude-reviewer-git-guard`, the Claude reviewer's `git` guard (see the next
section), and `fix/branch-scope-origin-main`, which changes the
branch-review scope example in `SKILL.md` from `main...HEAD` to
`origin/main...HEAD`.

`fleet-2026.11.09` adds `fix/local-codex-provider` (kata jibot-code#c3r7):
`--local`, a Codex review against an OpenAI-compatible server of one's own,
with the provider passed on the `codex exec` line. On this branch the
provider defaulted to azbd3's GLM-5.3-Flash on port 8080 (see the next
section). `fleet-2026.12.12` moves the default to Qwen3.8-Flash-Next on oMLX,
port 8081, after the azbd3 cutover (kata jibot-code#zs7j), and SKILL.md says a
`--local` PASSED is advisory.
`fleet-2026.12.14` moves the GPT default to `gpt-6.1-sol` and the Astra id in
`SKILL.md` to `gpt-6.3-astra`, matching `routing.toml` (kata jibot-code#m1h1).
`fleet-2026.12.23` adds the evidence line and the delta-pass refusal (kata
jibot-code#ws1b; see the section on them below).
`fleet-2026.12.23.2` moves the GPT default to `gpt-6.2-sol`, matching
`routing.toml` after the accepted trial jibot-code#wnyn (kata jibot-code#6ha0).
`fleet-2026.12.24` adds `fix/skill-caller-notes` (kata jibot-code#1h0p):
two caller notes at the end of `SKILL.md`'s Common Mistakes (check a
reviewer's runtime claim before acting on it, keep composed procedures out of
a document under review). The branch is cut
from 9997894, the merge base, because the integration branch has not taken
upstream since; it merges cleanly into `upstream/main` too.
`fleet-2026.12.24.3` makes `--evidence`'s landed-review guard check its
own inputs (kata jibot-code#9s8v): it checks every resolving candidate for
the default branch, refuses when origin is known but none resolves, and
refuses on a `git merge-base` error instead of passing.
`fleet-2026.12.24.4` lets `--evidence` find a rebased branch's own review
(kata jibot-code#fxse): with no unlanded record on HEAD's history, it accepts
a record whose whole change has the same patch id as HEAD's or an earlier
branch commit's, and names both commits.
`fleet-2026.12.24.5` takes that patch id from zero-context diffs, so a clean
rebase over a nearby same-file edit still matches, and never matches a commit
a default-branch candidate holds, such as a landed squash (jibot-code#fxse).
`fleet-2026.12.25` makes only a review of the branch's whole change evidence
(jibot-code#nc0c): the scope must be exactly `Review the changes between <ref>
and this branch using [git fetch origin && ]git diff <ref>...HEAD`, the
reviewer is given the commits it resolves to at launch, and a record counts
only when the landing branch (`git config fresheyes.baseRef`, else origin's
default branch) holds the start of its range. Records from earlier tags carry
no range and are passed over. It also carries the provider tests' store guard
(jibot-code#a6xk).
`fleet-2026.12.25.2` tightens that (jibot-code#nc0c, fresheyes --gpt run
20261225-021506-0fac64): a range must start exactly where the reviewed commit
leaves the one landing branch, so a stale retained ref or a range from below
the fork point is not evidence; with neither origin nor `fresheyes.baseRef`
nothing is; the launch runs the scope's `git fetch origin` before freezing the
range; the reviewer's diff is `--no-relative`; and a delta uses up only the
delta of the review it follows.

This file exists only on the integration branch. It is not offered upstream.

## Branches

| Ref | What it is |
|-----|------------|
| `upstream/main` | Dan Shapiro's `main`. Read-only for us. |
| `origin/main` | A mirror of `upstream/main`. Fast-forward only; nothing of ours is committed there. |
| `origin/feat/fleet-snapshot` | The integration branch: `upstream/main` plus our patches. The only branch a machine runs. |
| `origin/fix/*`, `origin/feat/*` | One branch per fix, each cut from `upstream/main`, each with its own upstream PR. `fix/sol-review-default` is the exception (below). |
| `fleet-YYYY.MM.DD` | Annotated tags on the integration branch. Consumers pin a tag. |

The remotes are `origin` = `git@github.com:Joi/fresheyes.git` and
`upstream` = `https://github.com/danshapiro/fresheyes.git`. A clone that lacks
`upstream` adds it with `git remote add upstream <url>`. Fetch each remote by
name (`git fetch origin && git fetch upstream`); `git fetch origin upstream`
reads `upstream` as a refspec and fails.

## The four rules

1. There is one integration branch, `feat/fleet-snapshot`. It is
   `upstream/main` plus our patches, tagged `fleet-YYYY.MM.DD`. Consumers pin a
   tag, never a working tree (kata jibot-code#knpg, jibot-code#112s).
2. Every fix is its own small branch cut from `upstream/main`, with its own
   pull request against `danshapiro/fresheyes` `main`. The same branch is then
   merged into the integration branch. When Dan pushes, rebase the fix branch.
3. Satisfied: upstream is MIT-licensed since pull request #26 (2026-09-22,
   kata jibot-code#psha); tags from `fleet-2026.09.24` on carry `LICENSE`. The fleet-only
   restriction that held until then no longer applies; anything redistributed
   keeps the licence file.
4. It is not a rename and not a rewrite. The diff from upstream stays small
   enough that Dan can take every piece of it.

## Where the fork differs from the README

Both default reviewer models are fleet routing, not upstream's. The source of
truth is dotfiles-private `routing/routing.toml` `[review]`:
`fresheyes_gpt_model` and `astra_built_reviewer_model`. Its
`scripts/routing/routing-project` compares the two literal `MODEL="${...}"`
lines in `fresheyes.sh` with those fields, so a merge that changes either line
shows up as routing drift. Change `routing.toml` first, then this branch.

The default GPT reviewer is `gpt-6.2-sol`, not upstream's `gpt-6-sol` (9997894;
before that `gpt-6-astra`, 2f8e2b3). The fork keeps Sol because of the fleet's
review cost ruling (kata jibot-code#g0rk). `fix/sol-review-default` set it to
`gpt-5.6-sol`; `fleet-2026.12.14` moved the line on the integration branch to
`gpt-6.1-sol`, the model `routing.toml` has named since the accepted trial
jibot-code#qbnc (kata jibot-code#m1h1), so the line now lives only on this
branch, like the Fable line below. `fleet-2026.12.23.2` moved it to
`gpt-6.2-sol` after the accepted trial jibot-code#wnyn (kata jibot-code#6ha0).
GPT-6.2 needs Codex CLI 0.166.0 or newer (the Codex catalog's
`minimal_client_version` for `gpt-6.2-sol`). GPT-6.1 needs Codex CLI 0.159.1 or newer;
GPT-6.3 Astra needs 0.177.0 or newer (0.173.0 was refused, kata jibot-code#m8cx),
and the runner checks all three before it launches. The lookup order in `skills/fresheyes/fresheyes.sh` is
`FRESHEYES_GPT_MODEL`, then the older `FRESHEYES_MODEL`, then `gpt-6.2-sol`, so
a Mac with neither variable set runs Sol, and a Mac that still sets
`FRESHEYES_MODEL` runs whatever that names. The README's sentences about the
default models describe upstream, not this branch. To use Astra for one
review, set the variable on that command alone, so it does not stay in the
shell for the next review:

```bash
FRESHEYES_GPT_MODEL=gpt-6.3-astra bash skills/fresheyes/fresheyes.sh --gpt "<scope>"
```

`fix/sol-review-default` is fleet policy, not a fix, so it has no upstream pull
request and is the one branch outside rule 2. It was cut before
`fix/codex-skip-git-repo-check` was merged and still carries a copy of that fix
(12a2ff2, the same change as fd5e85b). Nothing is lost by that on the
integration branch; do not open a pull request from it as it stands.

The default Claude reviewer is `claude-fable-5-2` (Fable 5.2, since 2026-11-10, kata jibot-code#tng5; `claude-fable-5-1` before that), not upstream's
`claude-opus-5-5` (9997894). Routing ruling jibot-code#g0rk says an Astra-built
change is reviewed by Fable, and a Codex executor's `/do-it` review sets only
`FRESHEYES_PROVIDER=claude`, so this default is that reviewer's model. The
merge of 9997894 set the line back by hand and turned upstream's two Opus 5.5
gate tests into explicit `FRESHEYES_CLAUDE_MODEL=claude-opus-5-5` cases.
Upstream's Opus 5.5 gate arm (Claude Code 2.1.280) is kept for callers who name
it. Moving the fleet to Opus 5.5 is a routing question (kata jibot-code#9nbr).

The Fable line is fleet policy like the Sol line, but it has no branch of its
own: it lives only on the integration branch, set in the merge ece38e8, and is
the second exception to rule 2. The next merge of upstream must check both
default lines against `routing.toml` and set either back by hand. The routing
check catches a miss, and so does
`test_fable_5_2_default_rejects_old_claude_code` in
`tests/fresheyes-claude-provider-test.sh`. That test runs the default on Claude
Code 2.1.289 and expects the Fable 5.2 gate's error (2.1.290: the API refuses
older CLIs with '400 ... version 2.1.290 or newer is required', seen on a
2.1.280 cell image and a 2.1.267 jibotmac on 2026-11-10).

The `--local` defaults are the third piece of fleet policy on this branch
(kata jibot-code#c3r7, the first consumer of azbd3, jibot-code#ea1r). Upstream's
`fix/local-codex-provider` requires `FRESHEYES_LOCAL_BASE_URL` and
`FRESHEYES_LOCAL_MODEL` and refuses without them; the integration branch
defaults them to `http://azbd3:8081/v1` and `Qwen3.8-Flash-Next-oQ4e-mtp`
(oMLX on azbd3, the resident model since 2026-12-12, kata jibot-code#zs7j;
GLM-5.3-Flash on 8080 before that), with provider id `azbd3`, so
`fresheyes.sh --local` works on every fleet Mac on the tailnet with nothing
set. The three lines live only on the integration branch (first in the merge's
follow-up commit; the URL and model last set in the zs7j commit), not on a fix
branch, and
the fleet case in `tests/fresheyes-gpt-provider-test.sh` replaces upstream's
missing-variable case (which cannot be expressed once defaults exist). The
local reviewer may read private repos: azbd3 is a trusted machine on the
tailnet and no request leaves it (cell-fleet `ops/baton/ROUTING.md` Gate 1 bars
the z.ai and Moonshot lanes from private material; this one is exempt because
it is not a third party; the model is Qwen's, the hardware and the serving
are ours, and dotfiles-private `routing.toml` carries it as the trusted card
`qwen3.8-flash-next-azbd3`). In the jibot-code#401h bake-off it decoded at
107-127 tokens per second with MTP on, prefilled at 4.6-5.2 thousand, refused
prompts above its 262144-token context, and finished each of five branch
reviews in 3-14 minutes at reasoning medium. Its PASSED is advisory, never the
independent review before a handoff: in that bake-off it passed four of five
known-bad changes and graded real defects minor. It also writes the verdict in
brackets (`INDEPENDENT CODE REVIEW [FAILED]`), which `fresheyes-verdict.py`
does not match, so a caller that reads only the recorded verdict sees none;
read the review text. The advisory sentence in SKILL.md belongs to this same
piece of fleet policy.
`routing.toml` does not yet carry these two values; add a `[review]` field and
teach `routing-project` the third line before the next upstream merge, or
check them by hand.

Since `fleet-2026.09.22` a review result is bound to the run that produced it
(`fix/result-handle-binding`, upstream pull request 25, merged 2026-09-22, kata
jibot-code#we92): the
prompt carries the run's handle and asks for it back as a `FRESHEYES-RUN:` line —
`run_handle` in automatic mode — and both the runner and `fresheyes-progress.sh`
refuse a result carrying a DIFFERENT run's marker (state `handle_mismatch`, exit 6,
the text withheld). A result with no marker is delivered with `handle_verified:false`
in manual mode and blocks the commit in automatic mode. Two limits are deliberate and
written down in the spec: a reviewer that copies an old review's body and writes the
current handle on it is not detected (jibot-code#g0hr owns restricting what the
reviewer may read), and the poller reports a GPT automatic result as unverified
because it reads that run's transcript. One defect found while doing it is NOT fixed
there and is open: jibot-code#w7ts, a `.locator` repointed out of the log directory by
`..` or a symlink, which `--result` then prints as the review — it predates the fork.

Since `fleet-2026.09.21.3` the Claude reviewer runs read-only
(`fix/claude-reviewer-read-only`, upstream pull request 23, merged 2026-09-22): no bypass flag,
only Bash/Read/Glob/Grep, only the four git read commands pre-approved, and no
user settings, hooks, plugins, MCP servers or repo `CLAUDE.md` loaded. It needs
a logged-in CLI: `apiKeyHelper` or an `env` block in `settings.json` is ignored.
Two limits remained, both in the spec under `docs/superpowers/specs/`: a managed
policy file can grant Bash again, and a diff helper already defined in the
machine's own git config still runs under a plain `git diff`.

Since `fleet-2026.10.24` (`fix/claude-reviewer-git-guard`, kata
jibot-code#b7gw) the reviewer's `git` is `skills/fresheyes/fresheyes-git-guard.sh`,
through a per-launch shim first on its PATH. The pre-approval covered every
argument list after `git diff`, and `git diff --output=<file>` writes a file;
the comma-joined rule hid that only because Claude Code 2.1.310 never matched
it, so the rules are now one per command. The guard refuses every subcommand
but the four (and the read forms of the few that Claude Code runs itself),
refuses `-c`, `--output`, `--ext-diff`, `--textconv`, `--remerge-diff`,
`--submodule=diff`, `--help` and their abbreviations in every argument, `--` or not (an option that takes a
value can swallow the `--`), scrubs `GIT_EXTERNAL_DIFF`, `GIT_TRACE*` and
`GIT_CONFIG_*`, passes `--no-ext-diff --no-textconv`, and sets every signature
verifier to `/usr/bin/false`, so a configured external diff, textconv driver,
merge driver, verifier or man viewer no longer runs. It also exports
`GIT_NO_LAZY_FETCH=1`, so a read in a partial clone fetches no missing object.
git honours that variable fully from 2.45.2 on, so with an older git the guard
refuses to run in a partial clone (`fleet-2026.10.24.3`). Two limits remain: the managed policy file
above, and a filter driver (`filter.<name>.clean`, such as git-lfs) that the
repository's attributes assign, which still runs when `git diff` reads the
working tree. `/usr/bin/git ...` and `env git ...` do not reach the guard;
Claude Code denies both (measured on 2.1.310).

Since `fleet-2026.10.26` a manual review that examined no files is not a
completed review (`fix/unreviewed-exit-code`, upstream pull request 34, kata
jibot-code#9w74, upstream issue 18). When the review's own Files Examined list
names no file ("None.", "No files were examined because ..."), the runner
prints the reviewer's text, records state `unreviewed` with no verdict and
exits 7, and `fresheyes-progress.sh` reports the same state with exit 7 from
`--json` and `--result`. A caller that reads only the exit status, or only
`state` and `verdict`, no longer records such a run as a review. Automatic
mode is unchanged: its JSON has no files list, and it blocks the commit
unless the review approves.

Since `fleet-2026.10.26.2` a later review round can review only what changed
and carry the caller's rebuttals (`fix/delta-review-since-rebuttals`, upstream
pull request 33, kata jibot-code#aew7, upstream issue 19). `--since <commit>`
reviews `git diff <commit>..HEAD`, two dots, and records `reviewed_base` and
`reviewed_head`, which `fresheyes-progress.sh --json` reports; the next
round's `--since` is the previous run's `reviewed_head`. `--rebuttals <file>`
gives the reviewer the findings the caller declined, with its reasons, to be
raised again only on new evidence. Together they are the delta pass of the
fleet's review cycle (ruling jibot-code#41e2, after jibot-code#yqcv). Both are
manual-mode only; `SKILL.md` describes them.

Since `fleet-2026.10.26.3` the verdict is bound to the run as the result is
(`fix/verdict-bound-to-run`, upstream pull request 32, kata jibot-code#f1vd,
upstream issues 13 and 5). `fresheyes-verdict.py` reads `INDEPENDENT CODE
REVIEW PASSED` or `FAILED` only as a flush-left line of its own, and, given the
run's handle, only from the line just above the last `FRESHEYES-RUN:` line,
which must carry that handle. The runner passes its handle and reads the
verdict and the Files Examined list from the result file alone, never the GPT
transcript. The poller, when it has no readable `status.json`, reads a GPT
run's `.result.md` sidecar rather than its transcript and asks for the bound
verdict when the result carries the run's marker. A review that quotes a
verdict and gives none of its own now reports `complete` with no `verdict`.
One limit is deliberate: a result with no run marker at all, read by the poller
without a `status.json`, is a pre-binding result and still takes its last
flush-left marker.

Since `fleet-2026.10.28` the poller applies the no-files check when it has no
readable `status.json` (kata jibot-code#1ys6, a commit on
`fix/unreviewed-exit-code`, so upstream pull request 34 carries it). Before
that, a missing or malformed status file sent the poller to read the verdict
off the result alone, and a result with "Files Examined: None.", a PASSED
marker and the run's own marker reached `complete` with verdict `passed`,
where the runner would have recorded `unreviewed`. The poller now runs
`fresheyes-verdict.py --no-files-examined` on the same result file it read the
verdict from, the `.result.md` sidecar for a GPT run, and reports
`unreviewed` with exit 7 from `--json` and `--result`. A finished run with no
verdict at all gets the same check before it is reported `died`, since the
runner checks for no files whether or not there is a verdict. A status file
that parses but records no state counts as missing, and its `verdict` field no
longer reaches the JSON. A handle mismatch still wins.

Since `fleet-2026.12.23` fresheyes writes the fleet's review evidence itself
and refuses a delta pass that has no blocker fix to review (kata
jibot-code#ws1b, piece 3b of the rules review jibot-code#g0fd). It is fleet
policy, the fourth piece on this branch: the grammar is repoman's
(cell-fleet `ops/repoman/repomancore/review.py`) and the delta rule is ruling
jibot-code#41e2, so it has no upstream pull request. It was built on a branch
cut from this one, not from `upstream/main`, because it extends `--since`,
which upstream has not merged.

- A manual review in a git repository ends with
  `review: fresheyes --<provider> pass=N blocker=N substantive=N fixed=N rebutted=N oid=<40-hex>`,
  also recorded in `status.json` as `evidence` and printed last by the
  poller's `--result`. `oid` is HEAD at launch, resolved by the parent and
  forwarded to a detached child as `FRESHEYES_EVIDENCE_OID`.
- `skills/fresheyes/fresheyes-evidence.py` is the line's one home. A critical
  bullet under the review's own `## Issues Found` is a BLOCKER, a major one
  SUBSTANTIVE, minor and nit neither, and a FAILED review with neither counts
  one SUBSTANTIVE: the mapping kata-repoman's review node already used
  (jibot-code#m2ae).
- Each `--gpt` or `--claude` review writes a findings record to
  `<git common dir>/fresheyes/reviews/<oid>/<run handle>.json`; the run with
  the most findings speaks for a commit, so a later narrow or clean review
  cannot hide a BLOCKER. `--local` writes neither line nor record and refuses
  `--kata`, because its PASSED is advisory. `--since <oid>` refuses unless
  `<oid>` has a whole-change record with at least one BLOCKER and no delta has
  run from it yet: one delta, as ruling jibot-code#41e2 says. That record is the
  signal, chosen over a marker in the fix commit's message because the
  reviewer's output writes it and no session has to learn a convention. One
  consequence is deliberate: a review run on another machine, before this
  tag, or of a snapshot commit (do-it's in-pipeline passes) has no record, so
  its delta is refused and the whole branch is reviewed instead.
- Each record names the range its review examined (jibot-code#nc0c). Only
  one scope records a range: exactly `Review the changes between <ref> and
  this branch using [git fetch origin && ]git diff <ref>...HEAD`. Free text
  around a `git diff` can narrow it (`only a.txt`, `| head -50`), so nothing
  else counts. When the sentence has the fetch, the parent runs `git fetch
  origin` first (a failure is reported and the local ref used). It then
  resolves the range against the captured HEAD (`FRESHEYES_EVIDENCE_OID`):
  `range_base` is the merge base of `<ref>` and that commit. The reviewer is
  given `git diff --no-relative <range_base>..<oid>`, not live refs, so a
  checkout or fetch after launch, or `diff.relative`, cannot change what it
  reads; a detached child gets both as `FRESHEYES_RANGE_BASE` and
  `FRESHEYES_RANGE_REF`.
- A record covers the branch when its `range_base` is exactly where the
  reviewed commit leaves the landing branch (a `git merge-base --all` of the
  two). A range starting lower also takes in landing-branch commits, and a
  branch commit reverting one of them cancels out of the diff unseen. The
  landing branch is `git config fresheyes.baseRef` when set (one that does
  not resolve fails every check), else the first of `origin/HEAD`'s target,
  `origin/main` and `origin/master` that resolves; a stale retained ref
  never stands in for it. With neither origin nor `fresheyes.baseRef` there is
  nothing to measure against, and nothing is evidence.
- Only a covering record yields a line, at the end of a review or from
  `--evidence`, on HEAD's history and through the rebase match, which
  compares the change from the record's own `range_base`. Any other scope
  records no range: the run says at launch that it is no evidence, and with
  `--kata` posts nothing. Records written before this change have no range
  and are passed over, so a branch reviewed under an older tag is reviewed
  once more. Two reviews of jibot-code#fxse raised the missing scope as
  SUBSTANTIVE.
- A `--since` round takes the `range_base` of the round it follows, and the
  delta check and the delta's totals read the same prior record: the
  covering one when there is one. Each delta names that record
  (`since_handle`), and only a delta from the same record uses up the one
  delta it allows, so a delta after a narrow review of a commit does not block
  the delta after a later whole-branch review of it.
- `--fixed N`, `--rebutted N` and `--kata <issue>` fill in and post the line;
  `--evidence` prints or posts it for a later HEAD with no review, and
  refuses when the newest recorded review is of a commit `origin`'s default
  branch already holds. It checks each of `origin/HEAD`'s target,
  `origin/main` and `origin/master` that resolves, and refuses if any holds
  the reviewed commit: a clone whose `origin/HEAD` still named a branch the
  remote had dropped passed the guard and posted a landed commit's round
  (jibot-code#9s8v), and an unpruned `origin/master` can still resolve after
  the remote moved to `main`. When origin is configured, or `origin/HEAD`
  exists, but none of the three resolves, it refuses (exit 3), as it does on
  a `merge-base` error. When no record on HEAD's history is this branch's,
  because a rebase moved the reviewed head off it, `--evidence` takes a
  covering record of a commit that none of the default-branch candidates
  holds. Its reviewed change (`git diff-tree -p -U0 --binary` from its
  `range_base`, through `git patch-id --verbatim`, which keeps whitespace; no
  context lines, so a clean rebase over a nearby edit keeps it) must equal
  the change of HEAD or of a branch commit that no candidate holds (so a
  landed squash of the change is never matched), and replaying it onto HEAD's merge base with `git merge-tree` must give
  that commit's tree exactly, because a patch id ignores where a hunk sits.
  The newest matching commit wins; among records that match it, the one
  with the most findings (jibot-code#fxse). A rebase whose conflict
  resolution changed the code, a re-application with other indentation or
  in another identical block is refused (exit 3). stderr and the posted
  comment name the original reviewed head and the commit that matched it.
  kata is
  called as `kata comment <issue> --body-file F --idempotency-key K --agent`,
  `FRESHEYES_KATA_BIN` names another binary (the tests' fake).

## Making a fix

```bash
git fetch origin && git fetch upstream
git switch -c fix/<short-name> upstream/main
# change, test, commit
git push -u origin fix/<short-name>
gh pr create -R danshapiro/fresheyes --base main --head Joi:fix/<short-name>
```

Then merge it into the integration branch, from a worktree and never from a
machine's running checkout:

```bash
git switch -c integrate-<short-name> origin/feat/fleet-snapshot
git merge --no-ff origin/fix/<short-name>
# run the tests (below), get an independent review, then:
git push origin HEAD:refs/heads/feat/fleet-snapshot    # must be a fast-forward
```

Merge the branch; do not cherry-pick its commits. A cherry-pick puts the change
on the integration branch under new hashes, so git can no longer say which fix
branches are in it. `fix/version-probe-timeout` was in that state until Dan
merged its pull request (#17); since `fleet-2026.09.24` the question no longer
matters for it.

The fix tasks mostly edit `skills/fresheyes/fresheyes.sh`, so do them one at a
time.

## When upstream moves

```bash
git fetch origin && git fetch upstream
git push origin upstream/main:refs/heads/main           # fast-forward the mirror
git switch -c integrate-upstream-YYYYMMDD origin/feat/fleet-snapshot    # dated: the name is used once
git merge upstream/main
# read the default-model line (next paragraph), run the tests, get a review, then:
git push origin HEAD:refs/heads/feat/fleet-snapshot    # must be a fast-forward
```

After the merge, read the default-model lines in
`skills/fresheyes/fresheyes.sh` (`MODEL="${FRESHEYES_GPT_MODEL:-...}"`) and
confirm the GPT default is still `gpt-6.2-sol`. An upstream change to that line
merges without a conflict only when it does not touch it, so a clean merge is
not evidence.

Rule 2 then applies: rebase each fix branch whose pull request is still open
onto the new `upstream/main`, force-push it with `--force-with-lease`, and merge
the rewritten head into the integration branch again. The rebase gave the
commits new hashes, so without that second merge the branch reads as unmerged.
The merge changes no files when the rebase changed none. A fix branch whose pull
request Dan has merged or closed is left alone. The integration branch
itself is never rebased or force-pushed, because tags and consumers point into
it.

## Tests

```bash
failed=0
for t in tests/*.sh; do
  log="/tmp/$(basename "$t").log"
  if ! bash -n "$t" 2>"$log"; then
    rc=2
  else
    bash "$t" >"$log" 2>&1 </dev/null
    rc=$?
    if [ "$rc" -eq 0 ] && ! tail -n 1 "$log" | grep -Eq '(tests passed| passed, 0 failed)$'; then rc=1; fi
  fi
  echo "$t rc=$rc"; [ "$rc" -eq 0 ] || failed=1
done
[ "$failed" -eq 0 ]    # the loop's own status says nothing; this line does
```

The four files that run `fresheyes.sh` with a fake provider (the Claude and
GPT provider tests, detach and handle-binding) run it from a directory that is
in no git repository, through `tests/lib/store-guard.sh`, and each fails at its
end if the checkout's own `fresheyes/reviews` store, or that of the
repository it was started from, gained a record from one of its runs.
`tests/fresheyes-store-guard-test.sh` tests that check against disposable
repositories. Before that, each run of the loop left 31 zero-finding records on
HEAD, and `--evidence` read them ahead of the real review (jibot-code#a6xk,
jibot-code#fxse).

A file's exit status alone is not evidence that it ran. Nine of the ten files
set an EXIT trap that removes their temp directory, and when bash 3.2 meets a
syntax error it runs that trap and exits with the trap's status, 0, having run
no test (kata
jibot-code#0bts: a merge that dropped a closing brace in
`fresheyes-progress-test.sh` reported `rc=0`). Saving `$?` inside the trap does
not help, because bash 3.2 enters the trap with `$?` already 0. So the loop
checks the syntax first (`rc=2`) and requires the file's last line to be its
`tests passed` or `passed, 0 failed` line (`rc=1` without it). A new test file
ends with one of those two lines, or this loop fails it.

Unset `FRESHEYES_GPT_MODEL`, `FRESHEYES_MODEL`, `FRESHEYES_CLAUDE_MODEL`,
`FRESHEYES_PROVIDER` and `FRESHEYES_REASONING` first, or the fleet's shell pins
hide what the defaults are. The tests use fake `codex` and `claude` binaries
and start no real review.

`fresheyes.sh --help` prints the options and launches nothing, and an option
it does not know exits 2 having launched nothing (upstream eff0380, merged
into this branch for kata jibot-code#v9z2). Tags before that merge
(`fleet-2026.12.24` and older) take any unknown flag, `--help` included, as
the review scope and launch a real review: never probe them with a flag.

All twelve files pass on macOS as of 2026-12-24 on the merge of upstream/main
c767c35 for kata jibot-code#v9z2 (azbdmini: `/bin/bash` 3.2.57, git 2.56.1); the
twelfth is upstream's `fresheyes-argv-test.sh`, whose last line the fork changed
to `fresheyes-argv tests passed` so the loop above accepts it. Linux was not run.
All eleven files pass on macOS as of 2026-12-23 on the branch that became
`fleet-2026.12.23` (macct: `/bin/bash` 3.2.57); the eleventh is
`fresheyes-evidence-test.sh`. Linux was not run for this tag.
All ten files pass on macOS as of 2026-10-28 on the merge of
`fix/unreviewed-exit-code` for kata jibot-code#1ys6, 8ae597a (macct:
`/bin/bash` 3.2.57, Homebrew git 2.55.0), and on Linux (Lima on macct, Ubuntu
24.04, bash 5.2.21, git 2.43.0) against the same commit.
All ten files passed on macOS as of 2026-10-26 on the merge that became
`fleet-2026.10.26.3` (macct: `/bin/bash` 3.2.57, Homebrew git 2.55.0), and on
Linux (Lima on macct, Ubuntu 24.04, bash 5.2.21, git 2.43.0) against the same
commit.
All ten files passed on macOS as of 2026-10-26, on the merge that became
`fleet-2026.10.26.2` (macct: `/bin/bash` 3.2.57, Homebrew `setsid`), and on
Linux (Lima on macct, Ubuntu 24.04, git 2.43.0) against the same commit; the
tenth is `fresheyes-delta-scope-test.sh`.
All nine files pass on macOS as of 2026-10-24, on the merges that became
`fleet-2026.10.24` (azbdmini, `/bin/bash` 3.2.57, Homebrew git 2.55.0), and
on Linux (Lima on macct, Ubuntu 24.04, git 2.43.0) against the same commit;
the ninth is `fresheyes-git-guard-test.sh`.
All eight files passed on macOS as of 2026-10-16, on the merges that became
`fleet-2026.10.16` (macct: macOS 26.6.2, `/bin/bash` 3.2.57, Homebrew
`setsid`), and on Linux (Lima, Ubuntu 24.04) against the same commit.
All eight files passed on macOS as of 2026-09-24, on the merge of upstream
that became `fleet-2026.09.24` (macct: macOS 26.6.2, `/bin/bash` 3.2.57,
Homebrew `setsid`). They passed as of 2026-09-22 too (the eighth is
`fresheyes-handle-binding-test.sh`, added by jibot-code#we92). Seven passed as of
2026-09-21 (macct: macOS 26.6.2,
`/bin/bash` 3.2.57, Homebrew `setsid` installed). Getting there took five
fixes, and each one hid the next, because a test file stops at its first
failed assertion. macOS ships bash 3.2 and BSD userland; that is the whole of
it (kata jibot-code#3scf, upstream PRs #20, #21, #22):

- `ps -o sess=` prints `0` for every process, so the detach safety check in
  `fresheyes-claude-provider-test.sh` compared 0 with 0 and passed for the
  wrong reason. It now reads `getsid(2)` through python3. Test only.
- `mapfile` does not exist in bash 3.2, so the fake `systemd-run` in
  `fresheyes-detach-test.sh` could not model systemd's argv expansion. Test
  only.
- `${arg//'$'/'$$'}` in `fresheyes.sh` is a bash 4+ reading. bash 3.2 keeps
  the quotes as ordinary characters and expands the inner `$$` to its own pid,
  so a scope's `$` reached the provider as `'12345'`. A product bug, but a
  latent one: the systemd-run path needs systemd, so no Mac takes it, and
  Linux runs bash 4.4 or later, where the original spelling is correct.
- BSD `wc -l` pads its count, and `fresheyes-progress.sh` printed the padding
  as its legacy numeric progress output and inside `final_lines=`, breaking
  the space-separated `key=value` shape callers parse. A product bug that did
  bite on macOS.
- GNU `find -printf` does not exist on BSD find. The `snapshot_dir` helper in
  `fresheyes-detach-test.sh` and `fresheyes-progress-test.sh` discarded the
  error, and under `set -o pipefail` the failing pipeline took both files down
  at their last test with nothing printed at all. Test only.

On a Mac without `setsid` more of them fail (upstream #16).

A file still stops at its first failed assertion, so read the first `FAIL`
line rather than counting failures. An rc=1 with no `FAIL` line anywhere in
the log means a command failed under `set -o pipefail` with its stderr
discarded; re-run that file under `bash -x` to find it.

Linux was measured on 2026-09-21 (kata jibot-code#x48m): every file passes on
Ubuntu 24.04, on unmodified `upstream/main` and on this branch. One file is
flaky there: `fresheyes-detach-test.sh` fails at `crashed-at-launch exit code:
got 0, want 3` in 2 of 11 runs on unmodified `upstream/main` too, so
re-run it before reading a failure as a regression. macct has no container
runtime; a throwaway Lima VM does the job, run against a named commit so the
tree under test is not the working tree:

```bash
limactl start --name=fe-test --vm-type=vz --mount-none --tty=false template://ubuntu-24.04
limactl shell fe-test mkdir -p /tmp/t
git archive <commit> | limactl shell fe-test tar -x -C /tmp/t
limactl shell fe-test bash -c 'cd /tmp/t && for t in tests/*.sh; do bash -n "$t" && bash "$t" >/tmp/t.log 2>&1 </dev/null && tail -n 1 /tmp/t.log | grep -Eq "(tests passed| passed, 0 failed)$"; echo "$t rc=$?"; done'
limactl delete -f fe-test
```

A change that touches what these files cover is still run on Linux, where
upstream develops them, before it is tagged.

## Tagging

Tag the commit that was pushed to `feat/fleet-snapshot`, with an annotated tag
named for the day:

```bash
git tag -a fleet-YYYY.MM.DD -m "<what changed since the previous tag>" origin/feat/fleet-snapshot
git push origin fleet-YYYY.MM.DD
# verify the tag that origin holds, by name, against the branch that origin holds:
git fetch origin
git ls-remote --tags origin 'refs/tags/fleet-YYYY.MM.DD^{}'    # the commit the pushed tag names
git rev-parse origin/feat/fleet-snapshot                        # must be the same hash
```

`git describe --tags origin/feat/fleet-snapshot` is not that check: it succeeds
on an untagged head by naming an older tag plus a distance, and with
`--exact-match` it accepts any local tag on the commit, pushed or not.

A second tag on the same day takes a suffix: `fleet-YYYY.MM.DD.2`. A pushed tag
is never moved. Push nothing to `danshapiro/fresheyes`: fix branches are pushed
to `origin`, and a pull request is how they reach Dan.
