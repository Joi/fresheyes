#!/usr/bin/env python3
"""Review evidence for the fleet's review cycle (kata jibot-code#ws1b).

The fleet's handoff gate reads one line per kata issue:

    review: fresheyes --<provider> pass=N blocker=N substantive=N fixed=N rebutted=N oid=<40-hex>

This file is the one place fresheyes writes that line, so no session needs to
know its grammar. It also keeps a findings record per reviewed commit, and a
delta pass (--since) reads the record of the pass it follows: a delta runs only
after a pass that found a BLOCKER, with commits since it (ruling
jibot-code#41e2: "one delta pass only when a BLOCKER fix changed behaviour").

Severity mapping, the fleet's existing one (kata-repoman's review node,
jibot-code#m2ae): a **critical** bullet under "## Issues Found" is a BLOCKER, a
**major** bullet is SUBSTANTIVE, minor and nit are neither. A FAILED review
with no critical or major bullet still counts one SUBSTANTIVE finding, so a
failed review never yields a clean line.

Records live in <git common dir>/fresheyes/reviews/<oid>/<run handle>.json:
shared by every worktree of the repository, outside the working tree, keyed by
the commit HEAD named when the pass was launched, one file per run. The record
with the most findings speaks for a commit. A delta refuses after another
delta, and a second delta from the same review.

Each record names the range its review examined (jibot-code#nc0c): range_base,
the merge base of HEAD with the ref of the whole-branch scope ("Review the
changes between <ref> and this branch using git diff <ref>...HEAD"), or for
a delta the range_base of the review it follows. A
record without one reviewed something narrower (staged changes, the tip
commit, one file) and is never evidence for the branch. A record covers the
branch when its range_base is on the branch it lands on: git config
fresheyes.baseRef when set, else any default-branch candidate (origin/HEAD,
origin/main, origin/master). With no origin and no fresheyes.baseRef there
is nothing to measure against, and any recorded range counts.

Usage:
  fresheyes-evidence.py count <result-file> <passed|failed>
      Print "blocker=N substantive=N" for one review result.
  fresheyes-evidence.py scope-range <head oid> <scope text>
      Print "<base oid> <ref>" when the scope is exactly "Review the changes
      between <ref> and this branch using [git fetch origin && ]git diff
      <ref>...HEAD" (base: the merge base of <ref> and <head oid>); otherwise
      print nothing and exit 1.
  fresheyes-evidence.py finish --oid O --provider P --handle H --result F
                               --verdict V [--since S] [--range-base B --range-ref R]
                               --fixed N --rebutted N
      Count the result, write the record for O and, when the record covers
      the branch, print the evidence line.
  fresheyes-evidence.py line --fixed N --rebutted N
      Print the evidence line for HEAD from the newest record on HEAD's
      history that covers the branch; on stderr, name the reviewed commit when it is not HEAD. With
      none there that origin's default branch lacks, accept a record whose
      whole change matches a branch commit's by patch id (a rebase).
  fresheyes-evidence.py delta-check --since S
      Exit 0 when S has a whole-branch record with at least one BLOCKER and no
      delta has run from it; otherwise print why on stderr and exit 3.

Every command runs in the repository under review (the current directory).
Exit 2 is a usage error or a missing repository.
"""

import json
import os
import re
import subprocess
import sys
import tempfile
import time

OID_RE = re.compile(r"^[0-9a-f]{40}([0-9a-f]{24})?$")
COUNT_RE = re.compile(r"^[0-9]{1,6}$")
# --local is advisory and never handoff evidence (SKILL.md, jibot-code#401h):
# the runner writes neither a line nor a record for it.
PROVIDERS = ("gpt", "claude")
ISSUES_HEADING = re.compile(r"^\s*#{1,6}\s*issues\s+found\s*:?\s*$", re.IGNORECASE)
ANY_HEADING = re.compile(r"^\s*#{1,6}\s")
RULE = re.compile(r"^\s*(-{3,}|\*{3,}|_{3,})\s*$")
BULLET = re.compile(
    r"^\s*(?:[-*+]|\d+[.)])\s+(?:\*\*|__)?\[?(critical|major|minor|nit)\]?(?:\*\*|__)?\b",
    re.IGNORECASE,
)
# How far back `line` looks for a record. A branch reviewed and then given
# more than this many commits needs a fresh review anyway.
HISTORY_LIMIT = 2000
FENCE = re.compile(r"^\s*(```|~~~)")
_STORE = None


def die(msg, code=2):
    print("fresheyes-evidence: %s" % msg, file=sys.stderr)
    sys.exit(code)


def git(*args):
    proc = subprocess.run(["git", *args], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, text=True)
    if proc.returncode != 0:
        return None
    return proc.stdout


def store_dir():
    global _STORE
    if _STORE is None:
        out = git("rev-parse", "--path-format=absolute", "--git-common-dir")
        if not out or not out.strip():
            die("not inside a git repository: %s" % os.getcwd())
        _STORE = os.path.join(out.strip(), "fresheyes", "reviews")
    return _STORE


def commit_of(rev):
    out = git("rev-parse", "--verify", "--quiet", rev + "^{commit}")
    return out.strip() if out else None


def load(path, oid=None):
    try:
        with open(path, encoding="utf-8") as handle:
            rec = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(rec, dict) or not OID_RE.match(str(rec.get("oid", ""))):
        return None
    if oid is not None and rec["oid"] != oid:
        return None
    for key in ("pass", "blocker", "substantive", "total_blocker", "total_substantive"):
        if not isinstance(rec.get(key), int) or rec[key] < 0:
            return None
    if rec.get("provider") not in PROVIDERS:
        return None
    if "range_base" in rec and not OID_RE.match(str(rec["range_base"])):
        return None
    return rec


def records_of(oid):
    """Every run's record for one commit. One file per run, so a later review
    of the same commit (another scope, provider or worktree) never replaces an
    earlier one."""
    directory = os.path.join(store_dir(), oid)
    try:
        names = sorted(os.listdir(directory))
    except OSError:
        return []
    found = [load(os.path.join(directory, name), oid) for name in names if name.endswith(".json")]
    return [rec for rec in found if rec]


def best(recs):
    """The record that speaks among several: the one with the most findings,
    so a cleaner later review cannot hide a BLOCKER an earlier one found;
    among equals, the newest. None for none."""
    recs = list(recs)
    if not recs:
        return None
    return max(recs, key=lambda r: (r["total_blocker"] + r["total_substantive"],
                                    r["total_blocker"], r.get("at", "")))


def read_record(oid):
    """The record that speaks for a commit, whatever its range."""
    return best(records_of(oid))


def all_records():
    root = store_dir()
    try:
        oids = [d for d in os.listdir(root) if OID_RE.match(d)]
    except OSError:
        return []
    out = []
    for oid in oids:
        out.extend(records_of(oid))
    return out


def write_record(rec):
    directory = os.path.join(store_dir(), rec["oid"])
    os.makedirs(directory, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".tmp-", suffix=".part")
    with os.fdopen(fd, "w", encoding="utf-8") as handle:
        json.dump(rec, handle, sort_keys=True, indent=1)
        handle.write("\n")
    name = re.sub(r"[^A-Za-z0-9._-]", "_", rec.get("handle") or "run") or "run"
    os.replace(tmp, os.path.join(directory, name + ".json"))


def count(text, verdict):
    """(blocker, substantive) for one review's text."""
    # Fenced blocks are quotations: their headings and bullets are not the
    # review's own, so they are dropped before anything is read.
    lines = []
    fenced = False
    for line in text.splitlines():
        if FENCE.match(line):
            fenced = not fenced
            continue
        if not fenced:
            lines.append(line)
    # The review's own section is the LAST such heading: the reviewer writes its
    # report after everything it read, and a quoted report sits above it.
    starts = [i for i, line in enumerate(lines) if ISSUES_HEADING.match(line)]
    blocker = substantive = 0
    if starts:
        for line in lines[starts[-1] + 1:]:
            if ANY_HEADING.match(line) or RULE.match(line):
                break
            match = BULLET.match(line)
            if not match:
                continue
            severity = match.group(1).lower()
            if severity == "critical":
                blocker += 1
            elif severity == "major":
                substantive += 1
    if verdict == "failed" and blocker + substantive == 0:
        substantive = 1
    return blocker, substantive


def evidence_line(rec, oid, fixed, rebutted):
    return ("review: fresheyes --%s pass=%d blocker=%d substantive=%d fixed=%d "
            "rebutted=%d oid=%s" % (rec["provider"], rec["pass"], rec["total_blocker"],
                                    rec["total_substantive"], fixed, rebutted, oid))


def parse_opts(argv, names):
    opts = {}
    i = 0
    while i < len(argv):
        key = argv[i]
        if not key.startswith("--") or key[2:] not in names or i + 1 >= len(argv):
            die("unexpected argument: %s" % key)
        opts[key[2:]] = argv[i + 1]
        i += 2
    return opts


def need_count(opts, name):
    value = opts.get(name, "0")
    if not COUNT_RE.match(value):
        die("--%s must be a whole number of at most six digits, got '%s'" % (name, value))
    return int(value)


def cmd_count(argv):
    if len(argv) != 2 or argv[1] not in ("passed", "failed"):
        die("usage: count <result-file> <passed|failed>")
    try:
        with open(argv[0], encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError as exc:
        die("cannot read %s: %s" % (argv[0], exc))
    blocker, substantive = count(text, argv[1])
    print("blocker=%d substantive=%d" % (blocker, substantive))
    return 0


def cmd_finish(argv):
    opts = parse_opts(argv, ("oid", "provider", "handle", "result", "verdict",
                             "since", "range-base", "range-ref", "fixed", "rebutted"))
    oid = opts.get("oid", "")
    if not OID_RE.match(oid):
        die("--oid must be a full commit id, got '%s'" % oid)
    provider = opts.get("provider", "")
    if provider not in PROVIDERS:
        die("--provider must be gpt or claude (a --local review is advisory), got '%s'" % provider)
    verdict = opts.get("verdict", "")
    if verdict not in ("passed", "failed"):
        die("--verdict must be passed or failed, got '%s'" % verdict)
    since = opts.get("since", "")
    if since and not OID_RE.match(since):
        die("--since must be a full commit id, got '%s'" % since)
    range_base = opts.get("range-base", "")
    if range_base and not OID_RE.match(range_base):
        die("--range-base must be a full commit id, got '%s'" % range_base)
    if since and range_base:
        die("--range-base is for a whole-branch review; a delta (--since) takes the "
            "range of the review it follows")
    fixed = need_count(opts, "fixed")
    rebutted = need_count(opts, "rebutted")
    try:
        with open(opts.get("result", ""), encoding="utf-8", errors="replace") as handle:
            text = handle.read()
    except OSError as exc:
        die("cannot read the result: %s" % exc)
    blocker, substantive = count(text, verdict)
    rec = {
        "oid": oid,
        "provider": provider,
        "handle": opts.get("handle", ""),
        "verdict": verdict,
        "blocker": blocker,
        "substantive": substantive,
        "at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
    }
    if since:
        # The delta continues the whole-branch review it follows when there is
        # one; a delta after a narrower review stays narrow.
        target = coverage_target()
        prior = prior_record(since, target)
        if prior:
            rec["since_handle"] = prior.get("handle") or ""
        if prior and not_covering(prior, target) is None:
            rec["range_base"] = prior["range_base"]
            if prior.get("range_ref"):
                rec["range_ref"] = prior["range_ref"]
        rec["since"] = since
        rec["pass"] = (prior["pass"] if prior else 1) + 1
        rec["total_blocker"] = (prior["total_blocker"] if prior else 0) + blocker
        rec["total_substantive"] = (prior["total_substantive"] if prior else 0) + substantive
    else:
        rec["pass"] = 1
        rec["total_blocker"] = blocker
        rec["total_substantive"] = substantive
        if range_base:
            rec["range_base"] = range_base
            ref = opts.get("range-ref", "")
            if ref:
                rec["range_ref"] = ref
    try:
        write_record(rec)
    except OSError as exc:
        # The line is still right for this run; only a later delta or --evidence
        # loses its record.
        print("fresheyes-evidence: could not write the findings record: %s" % exc,
              file=sys.stderr)
    why = not_covering(rec, coverage_target())
    if why:
        print("fresheyes-evidence: no evidence line: %s" % why, file=sys.stderr)
        return 0
    print(evidence_line(rec, oid, fixed, rebutted))
    return 0


def git_status(*args):
    """A git command's exit status alone, for commands that answer by it."""
    return subprocess.run(["git", *args], stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL).returncode


def landed_bases():
    """Every ref that may be origin's default branch, as resolved refs, and
    whether origin is known here at all. A review of a commit any of them
    holds is an earlier change's. All are checked, not the first: origin/HEAD
    can dangle at a branch the remote dropped (origin/master after a rename to
    main), or still resolve because fetch did not prune it, while the commit
    landed on origin/main (jibot-code#9s8v)."""
    target = (git("symbolic-ref", "--quiet", "refs/remotes/origin/HEAD") or "").strip()
    candidates = [target] if target else []
    candidates += ["refs/remotes/origin/main", "refs/remotes/origin/master"]
    known = bool(target) or git("remote", "get-url", "origin") is not None
    # A repository that lands on another branch names it (jibot-code#nc0c).
    configured = (git("config", "--get", "fresheyes.baseRef") or "").strip()
    if configured:
        full = (git("rev-parse", "--verify", "--quiet", "--symbolic-full-name", configured) or "").strip()
        candidates.insert(0, full or configured)
    bases = []
    for ref in candidates:
        if ref not in bases and commit_of(ref):
            bases.append(ref)
    return bases, known


def coverage_target():
    """(ref, problem): the one branch this repository lands on, or why there
    is none to measure against (jibot-code#nc0c). git config fresheyes.baseRef
    when set; otherwise the first of origin/HEAD's target, origin/main and
    origin/master that resolves, so a stale retained ref cannot stand in for
    the real one. With none, nothing can show a review covered the branch."""
    configured = (git("config", "--get", "fresheyes.baseRef") or "").strip()
    if configured:
        if commit_of(configured):
            return configured, None
        return None, ("git config fresheyes.baseRef names %s, which does not resolve to "
                      "a commit, so it cannot tell whether a review covered the branch; "
                      "fetch it or correct the setting" % configured)
    bases, known = landed_bases()
    if bases:
        return bases[0], None
    if known:
        return None, ("origin is configured but none of origin/HEAD, origin/main and "
                      "origin/master resolves, so it cannot tell whether a review covered "
                      "the branch; fetch origin and retry")
    return None, ("this repository has no origin and no git config fresheyes.baseRef, so "
                  "there is no branch to measure a review's range against; set "
                  "fresheyes.baseRef to the branch this one lands on")


def not_covering(rec, target):
    """None when rec's review covered the branch's whole change against the
    branch it lands on; otherwise why not (jibot-code#nc0c). It covers it when
    its range starts exactly where the reviewed commit leaves the landing
    branch (a merge base of the two): a range starting lower also takes in
    landing-branch commits, and a branch commit that reverts one of them
    then cancels out of the diff unseen."""
    ref, problem = target
    base = rec.get("range_base")
    if not base:
        return ("the review of %s (run %s) did not review the branch's whole change: "
                "its scope was not 'Review the changes between <ref> and this branch "
                "using git diff <ref>...HEAD' (a staged, single-commit or single-file "
                "review, or one recorded before fresheyes recorded review ranges)"
                % (rec["oid"], rec.get("handle") or "unknown"))
    if problem:
        return problem
    # 0: the landing branch holds the reviewed commit; 1: it does not;
    # anything else is an error, and an error cannot show coverage.
    status = git_status("merge-base", "--is-ancestor", rec["oid"], ref)
    if status == 0:
        return ("%s already contains the reviewed commit %s: it reviewed an earlier "
                "change, not this branch. Review this branch first." % (ref, rec["oid"]))
    if status != 1:
        return ("could not tell whether %s already contains the reviewed commit %s "
                "(git merge-base exited %d)" % (ref, rec["oid"], status))
    out = git("merge-base", "--all", rec["oid"], ref)
    if not out or not out.split():
        return ("could not tell whether the review of %s covered the branch: git "
                "merge-base of it and %s failed" % (rec["oid"], ref))
    forks = out.split()
    if base in forks:
        return None
    return ("the review of %s (run %s) reviewed the change from %s%s, but the branch "
            "leaves %s at %s: the review did not cover exactly the branch's change"
            % (rec["oid"], rec.get("handle") or "unknown", base,
               " (%s)" % rec["range_ref"] if rec.get("range_ref") else "", ref,
               " or ".join(forks)))


def covering_records(oid, target):
    return [r for r in records_of(oid) if not_covering(r, target) is None]


def covering(oid, target):
    """The record that speaks for oid among those that cover the branch."""
    return best(covering_records(oid, target))


def prior_record(since, target):
    """The record a delta from `since` continues, for both the delta check and
    the delta's own totals: the covering one when there is one, else the one
    that speaks for the commit."""
    return covering(since, target) or read_record(since)


# The one scope that records a range: the fleet's whole-branch sentence, as
# the whole scope. Free text around a `git diff` can narrow it ("only a.txt",
# "| head -50"), so nothing else is read as a whole-branch review.
BRANCH_SCOPE = re.compile(
    r"^Review the changes between (?P<ref>[^\s.\-][^\s]*) and this branch using "
    r"(?:git fetch origin && )?git diff (?P=ref)\.\.\.HEAD\.?$")


def scope_range(scope, head):
    """(range base, ref) when the scope is the whole-branch sentence for a ref
    that resolves, else None. The base is the merge base of ref and head."""
    match = BRANCH_SCOPE.match(scope.strip())
    if not match:
        return None
    ref = match.group("ref")
    if not commit_of(ref):
        return None
    base = merge_base(ref, head)
    return (base, ref) if base else None


def cmd_scope_range(argv):
    if len(argv) != 2 or not OID_RE.match(argv[0]):
        die("usage: scope-range <head oid> <scope text>")
    found = scope_range(argv[1], argv[0])
    if not found:
        return 1
    print("%s %s" % found)
    return 0


def patch_id(base, oid):
    """The patch id of the whole change from base to oid, or None when git
    cannot say or the change is empty. diff-tree is plumbing, so diff.relative,
    external diff drivers, textconv and color in the user's config do not
    narrow or rewrite it; --binary hashes binary contents, not the "Binary
    files differ" line; --verbatim keeps whitespace (an indentation change is a
    change). -U0 leaves out context lines, so a clean rebase over a nearby
    edit in the same file keeps its patch id. A patch id ignores where a hunk
    sits and what surrounds it, so it only nominates a match: same_change()
    decides."""
    diff = subprocess.run(
        ["git", "diff-tree", "-r", "-p", "-U0", "--binary", "--no-renames", base, oid],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    if diff.returncode != 0 or not diff.stdout.strip():
        return None
    pid = subprocess.run(["git", "patch-id", "--verbatim"], input=diff.stdout,
                         stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    fields = pid.stdout.split() if pid.returncode == 0 else []
    return fields[0].decode("ascii", "replace") if fields else None


def merge_base(a, b):
    out = git("merge-base", a, b)
    return out.strip() if out and out.strip() else None


def same_change(oid_base, oid, head_base, commit):
    """True when replaying the reviewed change (oid_base..oid) onto head_base
    without a conflict gives exactly commit's tree: the branch commit is that
    change, at the same places, and nothing else."""
    out = git("merge-tree", "--write-tree", "--no-messages",
              "--merge-base=%s" % oid_base, head_base, oid)
    want = (git("rev-parse", "--verify", "--quiet", commit + "^{tree}") or "").strip()
    # git() is None on a nonzero exit, so a conflicted replay never matches.
    return bool(out and want) and out.split()[0] == want


def rebased_match(head, history, bases, target):
    """(record, reviewed oid, matching commit) for a review of this branch's
    change before a rebase moved it off HEAD's history, else None
    (jibot-code#fxse). A record is eligible only when no default-branch
    candidate holds its commit (and git can say so for each). It matches when
    the change it reviewed, from its range_base, has the same patch id as the whole change of HEAD, or of a commit on HEAD's history
    that no candidate holds, from HEAD's merge base, and replaying the reviewed
    change onto HEAD's merge base gives that commit's tree exactly. The newest
    matching commit wins; among records that match it, the one with the most
    findings, as read_record() rules for one commit."""
    on_history = set(history)
    eligible = []
    for rec in all_records():
        oid = rec["oid"]
        if oid in on_history or not commit_of(oid) or not_covering(rec, target) is not None:
            continue
        # 1 from every candidate: none holds it. 0 is a landed review, and an
        # error cannot show it is this branch's.
        if all(git_status("merge-base", "--is-ancestor", oid, base) == 1 for base in bases):
            eligible.append(rec)
    if not eligible:
        return None
    # The change a record vouches for is the range it reviewed, range_base to
    # its commit (jibot-code#nc0c), never a wider one recomputed from a base.
    nominated = {}
    for rec in eligible:
        pid = patch_id(rec["range_base"], rec["oid"])
        if pid:
            nominated.setdefault(pid, []).append(rec)
    if not nominated:
        return None
    for base in [target[0]]:
        head_base = merge_base(head, base)
        if not head_base:
            continue
        # Branch commits only: none a default-branch candidate holds, so a
        # squash of the reviewed change that already landed is never matched.
        above = (git("rev-list", "--max-count=%d" % HISTORY_LIMIT, head, "^" + head_base,
                     *["^" + b for b in bases]) or "").split()
        for commit in above:  # newest first: the latest match wins
            pid = patch_id(head_base, commit)
            recs = [(rec, rec["oid"]) for rec in nominated.get(pid, [])
                    if same_change(rec["range_base"], rec["oid"], head_base, commit)]
            if recs:
                rec, oid = max(recs, key=lambda pair: (
                    pair[0]["total_blocker"] + pair[0]["total_substantive"],
                    pair[0]["total_blocker"], pair[0].get("at", "")))
                return rec, oid, commit
    return None


def cmd_line(argv):
    opts = parse_opts(argv, ("fixed", "rebutted"))
    fixed = need_count(opts, "fixed")
    rebutted = need_count(opts, "rebutted")
    head = commit_of("HEAD")
    if not head:
        die("no HEAD commit in %s" % os.getcwd())
    history = (git("rev-list", "--max-count=%d" % HISTORY_LIMIT, head) or "").split()
    bases, known = landed_bases()
    target = coverage_target()
    found = None
    narrow = None
    for oid in history:
        rec = covering(oid, target)
        if rec:
            found = (oid, rec)
            break
        if narrow is None:
            others = records_of(oid)
            if others:
                narrow = not_covering(best(others), target)
    refusal = None
    if found and found[0] == head:
        print(evidence_line(found[1], head, fixed, rebutted))
        return 0
    if found:
        oid, rec = found
        if known and not bases:
            die("origin is configured but none of origin/HEAD, origin/main and "
                "origin/master resolves, so it cannot tell whether %s has already "
                "landed; fetch origin and retry." % oid, 3)
        for base in bases:
            # 0: base contains oid; 1: it does not; anything else is an
            # error, and an error cannot show the review is this branch's.
            status = git_status("merge-base", "--is-ancestor", oid, base)
            if status == 0:
                refusal = ("the newest recorded review on HEAD's history is of %s, which %s "
                           "already contains: it reviewed an earlier change, not this branch. "
                           "Review this branch first." % (oid, base))
                break
            if status != 1:
                die("could not tell whether %s already contains the reviewed commit %s "
                    "(git merge-base exited %d); refusing to post evidence that may be "
                    "an earlier change's." % (base, oid, status), 3)
        if refusal is None:
            print("fresheyes-evidence: reviewed head %s; HEAD %s is %s commit(s) later"
                  % (oid, head, (git("rev-list", "--count", "%s..%s" % (oid, head)) or "?").strip()),
                  file=sys.stderr)
            print(evidence_line(rec, head, fixed, rebutted))
            return 0
    elif narrow:
        refusal = ("no whole-branch review is recorded on HEAD's history: %s. Review the "
                   "branch: fresheyes.sh --gpt 'Review the changes between origin/main and "
                   "this branch using git fetch origin && git diff origin/main...HEAD'" % narrow)
    else:
        refusal = ("no fresheyes review is recorded for HEAD or the %d commits before it; "
                   "run a review first" % (HISTORY_LIMIT - 1))
    # No review of this branch on HEAD's history: a rebase may have moved the
    # reviewed commit off it (jibot-code#fxse).
    match = rebased_match(head, history, bases, target)
    if match:
        rec, oid, commit = match
        later = (git("rev-list", "--count", "%s..%s" % (commit, head)) or "?").strip()
        print("fresheyes-evidence: reviewed head %s; not on HEAD's history, but its change "
              "matches %s's by patch id (a rebase); HEAD %s is %s commit(s) later"
              % (oid, commit, head, later), file=sys.stderr)
        print("fresheyes-evidence: patch-id match %s" % commit, file=sys.stderr)
        print(evidence_line(rec, head, fixed, rebutted))
        return 0
    die(refusal, 3)


def cmd_delta_check(argv):
    opts = parse_opts(argv, ("since",))
    since = opts.get("since", "")
    if not OID_RE.match(since):
        die("--since must be a full commit id, got '%s'" % since)
    rec = prior_record(since, coverage_target())
    if rec is None:
        die("refusing the delta pass: no fresheyes review is recorded for %s. A delta "
            "pass follows a review this fresheyes recorded in this repository (one run "
            "elsewhere, under an older fresheyes, or of a snapshot commit has no "
            "record). Run the whole-branch review instead." % since, 3)
    if rec.get("since"):
        die("refusing the delta pass: the review of %s (run %s) was itself a delta pass; "
            "the review cycle runs one delta after the whole-branch review (ruling "
            "jibot-code#41e2). Fix what it raised and post the evidence line." %
            (since, rec.get("handle") or "unknown"), 3)
    # A delta is bound to the review it followed (since_handle), so a delta
    # from an older or narrower review of the same commit does not use up the
    # one a later whole-branch review allows. A delta recorded before deltas
    # named their review counts against a review that names no range either.
    earlier = [r for r in all_records() if r.get("since") == since and (
        r.get("since_handle") == rec.get("handle") if "since_handle" in r
        else not rec.get("range_base"))]
    if earlier:
        die("refusing the delta pass: a delta from %s already ran (run %s, reviewed %s); "
            "the review cycle runs one (ruling jibot-code#41e2). Fix what it raised and "
            "post the evidence line." % (since, earlier[0].get("handle") or "unknown",
                                         earlier[0]["oid"]), 3)
    if rec["blocker"] == 0:
        die("refusing the delta pass: the review of %s (run %s) found no BLOCKER, so "
            "there is no blocker fix to review (ruling jibot-code#41e2). Fix or rebut "
            "its SUBSTANTIVE findings and post the evidence line: fresheyes.sh "
            "--evidence --fixed N [--rebutted N --rebuttals FILE] [--kata REF]."
            % (since, rec.get("handle") or "unknown"), 3)
    return 0


def main():
    if len(sys.argv) < 2:
        die("usage: count|scope-range|finish|line|delta-check ...")
    command, argv = sys.argv[1], sys.argv[2:]
    handlers = {"count": cmd_count, "finish": cmd_finish, "line": cmd_line,
                "delta-check": cmd_delta_check, "scope-range": cmd_scope_range}
    if command not in handlers:
        die("unknown command: %s" % command)
    return handlers[command](argv)


if __name__ == "__main__":
    sys.exit(main())
