#!/usr/bin/env python3
"""Detect the final review verdict in a Fresh Eyes review file.

The ONE home for the verdict marker. Both fresheyes.sh (the launcher) and
fresheyes-progress.sh (the poller) call this file, so they can never disagree
about what a completed review looks like. Do not copy this regex elsewhere.

Usage: fresheyes-verdict.py <review-file> [<run-handle>]
Prints "passed" or "failed" and exits 0.
Exits 1 when the file is missing/unreadable or carries no verdict of its own.

A review quotes what it reads, so the marker phrase anywhere in the file is not
a verdict (upstream #5, #13). Two rules decide which line is:

- The marker is a whole line of its own, flush left, plain, in bold or as a
  heading. An indented, line-numbered, blockquoted or inline copy is a quote.
- With a run handle, the verdict is bound to the run: the last FRESHEYES-RUN
  line in the file must carry this handle, and the line just above it (blank
  lines or horizontal rules aside) must be the marker. A quoted pair carries
  another run's handle, and a run's handle is unknown before the run starts, so
  no file can carry it. Without a handle (a record from before the run marker
  existed) the last flush-left marker wins.

The run marker itself is read by fresheyes-handle.py, its one home.

Usage: fresheyes-verdict.py --no-files-examined <review-file>
Exits 0 when the review's "Files Examined" section is present and lists no
file: the reviewer says it read nothing, so the text is not a review whatever
its verdict says. The section lists no file when every group in it (the text
under the heading, and under each subheading) either starts with a line that
says so ("None.", "- n/a", ...), whatever explains it below, or has no list
entry, table row or path-naming line other than such a line. A table's header
row and rule name no file. Exits 1 otherwise, including when the file is
unreadable or has no such section. The FIRST such heading is the review's own;
the prompt puts it first, and a later one is a quotation.
"""

import importlib.util
import re
import sys
from pathlib import Path

VERDICT_RE = re.compile(
    r"^(?:#{1,6}[ \t]+)?(?:\*\*|__)?INDEPENDENT CODE REVIEW[ \t]+(PASSED|FAILED)\b"
    r"[ \t]*(?:\*\*|__)?[ \t]*$",
    re.IGNORECASE,
)
RULE_RE = re.compile(r"^\s*(?:-{3,}|\*{3,}|_{3,})\s*$")
FILES_HEADING = re.compile(r"^\s*(#{1,6})\s*files\s+examined\s*:?\s*$", re.IGNORECASE)
HEADING_RE = re.compile(r"^\s*(#{1,6})\s")
TABLE_RULE_RE = re.compile(r"^\s*\|?\s*:?-{3,}:?\s*(?:\|\s*:?-{3,}:?\s*)*\|?\s*$")
# A path-like token: one with a slash, or a name with a short extension.
PATH_RE = re.compile(r"(?:^|[\s`(\[,'\"])[\w.~-]*(?:/[\w.-]+|[\w-]\.[A-Za-z0-9]{1,8})(?=$|[\s`)\],:;'\"])")
LIST_ENTRY = re.compile(r"^\s*(?:[-*+]|\d+[.)])\s+(.*\S)")
# A sentence that says no file was read may go on to say why. A short word
# ("None", "n/a", "nothing", "no files") must stand alone: then punctuation
# and a space or the end of the line, the end of the line, or a parenthesis or
# dash, with emphasis markup allowed around it. "None.", "**None.**",
# "None (reads failed)" and "No files were examined because ..." match; a file
# named none.py and prose like "None of these were modified" do not.
NO_FILE = re.compile(
    r"^[\s*_`]*(?:"
    r"(?:no\s+files?|nothing)\s+(?:(?:was|were)\s+)?(?:examined|read)\b"
    r"|"
    r"(?:none|n/?a|nothing|no\s+files?)[*_`]*"
    r"(?:[.:;,!][*_`]*(?=\s|$)|\s*$|\s+[(\u2014\u2013-])"
    r")",
    re.IGNORECASE,
)


def read(path):
    try:
        return Path(path).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return None


def load_marker_re():
    path = Path(__file__).resolve().with_name("fresheyes-handle.py")
    spec = importlib.util.spec_from_file_location("fresheyes_handle", path)
    module = importlib.util.module_from_spec(spec)
    # The poller promises to write nothing; no __pycache__ beside the skill.
    sys.dont_write_bytecode = True
    spec.loader.exec_module(module)
    return module.MARKER_RE


def verdict_of(line):
    match = VERDICT_RE.match(line)
    return match.group(1).lower() if match else ""


def bound_verdict(lines, handle):
    marker_re = load_marker_re()
    for index in range(len(lines) - 1, -1, -1):
        found = marker_re.match(lines[index])
        if not found:
            continue
        if found.group(1) != handle:
            return ""
        for above in range(index - 1, -1, -1):
            if not lines[above].strip() or RULE_RE.match(lines[above]):
                continue
            return verdict_of(lines[above])
        return ""
    return ""


def verdict(text: str, handle: str = "") -> str:
    lines = text.splitlines()
    if handle:
        return bound_verdict(lines, handle)
    found = ""
    for line in lines:
        found = verdict_of(line) or found
    return found


def table_cells(line):
    """The cells of a Markdown table row, or None when the line is not one."""
    stripped = line.strip()
    if not stripped.startswith("|"):
        return None
    return [cell.strip() for cell in stripped.strip("|").split("|")]


def names_a_file(content: str) -> bool:
    """Whether a line that is neither a list entry nor a table row names a path.

    Prose such as "Repository access failed." names none; "`src/a.py`, b.md" does.
    """
    return bool(PATH_RE.search(content))


def examined_no_files(text: str) -> bool:
    lines = text.splitlines()
    start = None
    heading_level = 0
    for i, line in enumerate(lines):
        match = FILES_HEADING.match(line)
        if match:
            start = i
            heading_level = len(match.group(1))
            break
    if start is None:
        return False
    body = lines[start + 1:]
    # Each subheading opens its own group. A group whose first line says no file
    # was read ignores the explanation under it, but a later group may still
    # list files.
    group_first = True
    group_negative = False
    for index, line in enumerate(body):
        if RULE_RE.match(line):
            break
        heading = HEADING_RE.match(line)
        if heading:
            if len(heading.group(1)) <= heading_level:
                break
            group_first = True
            group_negative = False
            continue
        if not line.strip() or group_negative:
            continue
        cells = table_cells(line)
        if cells is not None:
            if TABLE_RULE_RE.match(line):
                continue
            following = next((later for later in body[index + 1:] if later.strip()), "")
            if TABLE_RULE_RE.match(following):
                continue  # a header row names columns, not files
            content = next((cell for cell in cells if cell), "")
            if not content:
                continue
            if group_first and NO_FILE.match(content):
                group_negative = True
                continue
            group_first = False
            if not NO_FILE.match(content):
                return False
            continue
        entry = LIST_ENTRY.match(line)
        content = entry.group(1) if entry else line.strip()
        if group_first and NO_FILE.match(content):
            group_negative = True
            continue
        group_first = False
        if NO_FILE.match(content):
            continue
        if entry or names_a_file(content):
            return False
    return True


def main() -> int:
    args = sys.argv[1:]
    if len(args) == 2 and args[0] == "--no-files-examined":
        text = read(args[1])
        return 0 if text is not None and examined_no_files(text) else 1
    if len(args) not in (1, 2):
        return 1
    text = read(args[0])
    if text is None:
        return 1
    found = verdict(text, args[1] if len(args) == 2 else "")
    if not found:
        return 1
    print(found)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
