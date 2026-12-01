"""Claude Code SessionEnd hook: clean up what the ending session left behind.

1. Stops processes started from the session. Claude Code puts
   CLAUDE_CODE_SESSION_ID in the environment of every command it runs, and
   servers and databases started from those commands inherit it, including
   daemonized ones (pg_ctl, devenv up, nohup ... &). Shared daemons a session
   may happen to start first (tmux, gpg-agent, editors, Docker VMs, ...) and
   everything running under them are left alone. Skipped on /clear and
   /resume, where the work continues in the same window.
2. Deletes the session's scratchpad directory, and its project directory
   under /private/tmp/claude-<uid> when that is left empty.
3. Removes ./result-style out-links that the session's Nix builds created, so
   garbage collection can free those builds. Links older than the session or
   tracked by git are kept.
4. Removes git worktrees the session created with `git worktree add`, but only
   when they have no uncommitted changes, no ignored files other than
   rebuildable ones (node_modules, .venv, ...), and their commits are safe
   elsewhere (merged into main/master or contained in a remote-tracking
   branch).
5. Deletes local git branches the session created, on the same condition, and
   only when git's reflog shows the branch was created during the session and
   it is not checked out in any worktree. main, master and the remote's default
   branch are never deleted, nor are remote branches.

The hook command starts this script in the background with nohup, so exiting
Claude Code isn't held up; the script then leaves Claude Code's session. Everything it does is logged to ~/.claude/session-cleanup.log.

Usage: python3 cleanup.py <path-to-git>   (hook input JSON on stdin)
"""

import datetime
import glob
import json
import os
import re
import shlex
import signal
import subprocess
import sys
import time

GIT = sys.argv[1] if len(sys.argv) > 1 else "git"
LOG = os.path.expanduser("~/.claude/session-cleanup.log")
UUID = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$")

# /clear and /resume end one conversation and continue in the same window:
# clean up after it, but leave the servers it started running.
KEEP_PROCESSES_REASONS = {"clear", "resume"}

# Never delete these branches, whoever created them.
PROTECTED_BRANCHES = {"main", "master"}

# Long-lived, shared programs that a session command can start for the first
# time (and so pass on the session ID). They, and everything running under
# them, are never stopped. Matched against the program's file name.
PROTECTED_PROGRAMS = {
    "tmux", "screen", "zellij",
    "gpg-agent", "scdaemon", "keyboxd", "dirmngr", "ssh-agent",
    "colima", "limactl", "lima", "docker", "podman", "orbstack",
    "nix-daemon", "claude", "code", "cursor", "zed", "emacs", "nvim",
}
# macOS apps (VS Code launched with `code .`, and so on).
PROTECTED_PATHS = ("/Applications/", ".app/Contents/")

# Ignored files a worktree can be removed with: things a build or package
# manager recreates. Anything else ignored (.env, local databases, .devenv
# state) keeps the worktree.
REBUILDABLE = {
    "node_modules", ".venv", "venv", "__pycache__", ".direnv",
    ".pytest_cache", ".mypy_cache", ".ruff_cache", ".next", ".turbo",
    ".parcel-cache", ".svelte-kit", ".astro", ".dart_tool", "dist", "build",
    "target", ".DS_Store",
}

SEPARATORS = ";&|()\n"


def log(msg):
    with open(LOG, "a") as f:
        f.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} [{SESSION}] {msg}\n")


def git(repo, *args):
    return subprocess.run(
        [GIT, "-C", repo, *args], capture_output=True, text=True, timeout=30
    )


def session_start(transcript):
    """Unix time the session started: its transcript's first timestamp."""
    try:
        with open(transcript) as f:
            for line in f:
                m = re.search(r'"timestamp":\s*"([^"]+)"', line)
                if m:
                    ts = m.group(1).replace("Z", "+00:00")
                    return datetime.datetime.fromisoformat(ts).timestamp()
    except (OSError, ValueError):
        pass
    return None


# --- scratchpad -------------------------------------------------------------


def clean_scratchpad():
    base = f"/private/tmp/claude-{os.getuid()}"
    for path in glob.glob(f"{base}/*/{SESSION}"):
        subprocess.run(["rm", "-rf", path])
        log(f"removed {path}")
        try:
            os.rmdir(os.path.dirname(path))  # only succeeds when empty
            log(f"removed empty {os.path.dirname(path)}")
        except OSError:
            pass


# --- reading the session's commands -----------------------------------------


def bash_commands(transcript):
    """Yield (cwd, command) for every Bash call in the session and its subagents."""
    files = [transcript]
    files += glob.glob(
        os.path.join(os.path.dirname(transcript), SESSION, "**", "*.jsonl"),
        recursive=True,
    )
    for path in files:
        try:
            with open(path) as f:
                for line in f:
                    if '"tool_use"' not in line:
                        continue
                    try:
                        entry = json.loads(line)
                    except ValueError:
                        continue
                    content = (entry.get("message") or {}).get("content")
                    if not isinstance(content, list):
                        continue
                    for block in content:
                        if (
                            isinstance(block, dict)
                            and block.get("type") == "tool_use"
                            and block.get("name") == "Bash"
                        ):
                            cmd = (block.get("input") or {}).get("command")
                            if cmd:
                                yield entry.get("cwd") or "", cmd
        except OSError:
            continue


def simple_commands(command):
    """Split a shell command into simple commands (lists of words).

    Splits on ; & | ( ) and newlines, and drops # comments. `#` inside a
    word (a flake reference like .#foo) is kept.
    """
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=SEPARATORS)
        lexer.whitespace = " \t\r"  # newlines separate commands
        lexer.whitespace_split = True
        lexer.commenters = ""
        tokens = list(lexer)
    except ValueError:
        return []
    simple, current, comment = [], [], False
    for t in tokens:
        if t and all(c in SEPARATORS for c in t):
            if current:
                simple.append(current)
            current = []
            if "\n" in t:
                comment = False
        elif comment:
            continue
        elif t.startswith("#"):
            comment = True
        else:
            current.append(t)
    if current:
        simple.append(current)
    return simple


def created_things(cwd, command):
    """Yield (kind, dir, name) for each branch, worktree or out-link a shell
    command creates. kind is "branch", "worktree" or "outlink"."""
    for words in simple_commands(command):
        while words and re.match(r"^[A-Za-z_][A-Za-z0-9_]*=", words[0]):
            words = words[1:]  # env assignments
        if not words:
            continue
        if words[0] == "cd" and len(words) > 1:
            cwd = os.path.join(cwd, os.path.expanduser(words[1]))
            continue
        link = nix_out_link(words)
        if link:
            yield "outlink", os.path.normpath(cwd), link
            continue
        if words[0] != "git":
            continue
        repo, args = cwd, words[1:]
        while args and args[0].startswith("-"):
            if args[0] == "-C" and len(args) > 1:
                repo = os.path.join(repo, os.path.expanduser(args[1]))
                args = args[2:]
            elif args[0] == "-c" and len(args) > 1:
                args = args[2:]
            else:
                args = args[1:]
        if not args:
            continue
        repo = os.path.normpath(repo)
        sub, rest = args[0], args[1:]
        name = None
        if sub == "checkout":
            name = value_after(rest, {"-b", "-B"})
        elif sub == "switch":
            name = value_after(rest, {"-c", "-C", "--create", "--force-create"})
        elif sub == "worktree" and rest[:1] == ["add"]:
            name, path = worktree_add(rest[1:])
            if path:
                yield "worktree", repo, path
        elif sub == "branch":
            positional = [a for a in rest if not a.startswith("-")]
            # Plain `git branch <name> [<start>]`; anything with flags is
            # listing, deleting, renaming or configuring.
            if positional and len(positional) == len(rest):
                name = positional[0]
        if name:
            yield "branch", repo, name


def nix_out_link(words):
    """The out-link name a Nix build command leaves, or None.

    `nix build`, `nix-build` and `darwin-rebuild build` create ./result
    (plus result-<output>, result-1, ...) unless told otherwise.
    """
    cmd, args = os.path.basename(words[0]), words[1:]
    if cmd in {"nix", "darwin-rebuild", "nixos-rebuild"}:
        if [a for a in args if not a.startswith("-")][:1] != ["build"]:
            return None
    elif cmd != "nix-build":
        return None
    if "--no-link" in args or "--no-out-link" in args:
        return None
    return value_after(args, {"-o", "--out-link"}) or "result"


def worktree_add(args):
    """(new branch or None, path) for `git worktree add [options] <path> [<commit-ish>]`.

    Without -b/-B/--detach and without a commit-ish, git creates a branch
    named after the path's last component.
    """
    branch = value_after(args, {"-b", "-B"})
    positional, i = [], 0
    while i < len(args):
        a = args[i]
        if a in {"-b", "-B", "--reason"}:
            i += 2
            continue
        if not a.startswith("-"):
            positional.append(os.path.expanduser(a))
        i += 1
    if not positional:
        return branch, None
    path = positional[0]
    detached = "--detach" in args or "-d" in args
    if branch is None and not detached and len(positional) == 1:
        branch = os.path.basename(os.path.normpath(path))
    return branch, path


def value_after(args, flags):
    for i, a in enumerate(args):
        if a in flags and i + 1 < len(args):
            return args[i + 1]
        for f in flags:
            if f.startswith("--") and a.startswith(f + "="):
                return a.split("=", 1)[1]
    return None


def created(transcript, kind):
    """Sorted (dir, name) pairs of the given kind from the whole session."""
    found = set()
    for cwd, command in bash_commands(transcript):
        for k, where, name in created_things(cwd, command):
            if k == kind:
                found.add((where, name))
    return sorted(found)


# --- git --------------------------------------------------------------------


def is_safe(repo, sha, exclude=None):
    """Refs other than `exclude` that contain sha: main/master, or pushed."""
    refs = git(
        repo,
        "for-each-ref",
        "--contains",
        sha,
        "--format=%(refname)",
        "refs/remotes",
        "refs/heads/main",
        "refs/heads/master",
    ).stdout.split()
    return [
        r.removeprefix("refs/heads/").removeprefix("refs/remotes/")
        for r in refs
        if r != exclude and not r.endswith("/HEAD")
    ]


def default_branches(repo):
    """main, master and the default branch of each remote."""
    names = set(PROTECTED_BRANCHES)
    heads = git(
        repo, "for-each-ref", "--format=%(symref)", "refs/remotes/*/HEAD"
    ).stdout.split()
    for target in heads:  # refs/remotes/origin/main
        names.add(target.split("/", 3)[-1])
    return names


def created_during_session(repo, branch, start):
    """Whether the branch's reflog starts with its creation after `start`."""
    out = git(
        repo, "log", "-g", "--date=unix", "--format=%gd%x09%gs",
        f"refs/heads/{branch}",
    ).stdout.strip().splitlines()
    if not out:
        return False  # no reflog: can't tell, so keep it
    selector, _, subject = out[-1].partition("\t")
    m = re.search(r"@\{(\d+)\}$", selector)
    return bool(m) and int(m.group(1)) >= start and subject.startswith("branch: Created")


def clean_out_links(transcript, start):
    """Remove Nix out-links (./result etc.) the session's builds created.

    Each one is a garbage-collector root that keeps its build in the store.
    Only symlinks into /nix/store, created after the session started and not
    tracked by git, are removed.
    """
    for cwd, name in created(transcript, "outlink"):
        base = os.path.join(cwd, os.path.expanduser(name))
        for path in [base] + glob.glob(glob.escape(base) + "-*"):
            if not os.path.islink(path):
                continue
            if not os.readlink(path).startswith("/nix/store/"):
                continue
            if os.lstat(path).st_mtime < start:
                continue  # made before this session
            tracked = git(
                os.path.dirname(path),
                "ls-files",
                "--error-unmatch",
                os.path.basename(path),
            )
            if tracked.returncode == 0:
                log(f"kept {path}: tracked by git")
                continue
            os.unlink(path)
            log(f"removed out-link {path}")


def unrebuildable_ignored(path):
    """Ignored files in a worktree that a build wouldn't recreate."""
    out = git(path, "status", "--porcelain", "--ignored").stdout
    found = []
    for line in out.splitlines():
        if not line.startswith("!! "):
            continue
        name = line[3:].rstrip("/")
        parts = name.split("/")
        if any(p in REBUILDABLE or p.startswith("result") for p in parts):
            continue
        found.append(name)
    return found


def clean_worktrees(transcript):
    """Remove worktrees made with `git worktree add` if nothing would be lost.

    Worktrees made by Claude Code's own worktree mode (EnterWorktree) are left
    to Claude Code, which asks about them on exit.
    """
    for repo, path in created(transcript, "worktree"):
        path = os.path.realpath(os.path.join(repo, path))
        if not os.path.isdir(path):
            continue  # already removed
        listed = git(repo, "worktree", "list", "--porcelain").stdout
        paths = [
            os.path.realpath(line[len("worktree "):])
            for line in listed.splitlines()
            if line.startswith("worktree ")
        ]
        if path not in paths[1:]:  # the first entry is the main worktree
            continue

        status = git(path, "status", "--porcelain")
        if status.returncode != 0:
            log(f"kept worktree {path}: git status failed")
            continue
        if status.stdout.strip():
            log(f"kept worktree {path}: uncommitted changes")
            continue
        ignored = unrebuildable_ignored(path)
        if ignored:
            log(f"kept worktree {path}: ignored files {', '.join(ignored[:5])}")
            continue
        sha = git(path, "rev-parse", "HEAD").stdout.strip()
        if not sha or not is_safe(repo, sha):
            log(f"kept worktree {path}: commits not merged or pushed")
            continue

        # No --force: git refuses locked worktrees, which is what we want.
        result = git(repo, "worktree", "remove", path)
        if result.returncode == 0:
            log(f"removed worktree {path}")
        else:
            log(f"failed to remove worktree {path}: {result.stderr.strip()}")


def clean_branches(transcript, start):
    for repo, branch in created(transcript, "branch"):
        top = git(repo, "rev-parse", "--show-toplevel")
        if top.returncode != 0:
            continue
        ref = f"refs/heads/{branch}"
        sha = git(repo, "rev-parse", "--verify", "--quiet", ref).stdout.strip()
        if not sha:
            continue  # already gone
        where = f"{branch} in {top.stdout.strip()}"

        if branch in default_branches(repo):
            log(f"kept branch {where}: default branch")
            continue
        if not created_during_session(repo, branch, start):
            log(f"kept branch {where}: not created during this session")
            continue
        worktrees = git(repo, "worktree", "list", "--porcelain").stdout
        if f"branch {ref}\n" in worktrees + "\n":
            log(f"kept branch {where}: checked out in a worktree")
            continue
        safe_in = is_safe(repo, sha, exclude=ref)
        if not safe_in:
            log(f"kept branch {where}: commits not merged or pushed")
            continue

        result = git(repo, "branch", "-D", branch)
        if result.returncode == 0:
            log(f"deleted branch {where} (at {sha[:7]}, also in {safe_in[0]})")
        else:
            log(f"failed to delete branch {where}: {result.stderr.strip()}")


# --- processes --------------------------------------------------------------


def protected(command):
    program = command.split(" ", 1)[0]
    return (
        os.path.basename(program) in PROTECTED_PROGRAMS
        or any(p in program for p in PROTECTED_PATHS)
    )


def session_processes():
    """{pid: (ppid, command)} for live processes started from this session,
    minus protected programs and everything running under them."""
    marker = re.compile(rf"(^|\s)CLAUDE_CODE_SESSION_ID={SESSION}(\s|$)")

    def ps(*flags):
        out = subprocess.run(
            ["/bin/ps", *flags, "-ww", "-A", "-o", "pid=,ppid=,command="],
            capture_output=True,
            text=True,
        ).stdout
        rows = {}
        for line in out.splitlines():
            parts = line.split(None, 2)
            if len(parts) == 3:
                rows[int(parts[0])] = (int(parts[1]), parts[2])
        return rows

    # ps -E appends the environment to the arguments; diff the two listings
    # so a command that merely mentions the session ID doesn't match.
    args = ps()

    def under_protected(pid):
        seen = set()
        while pid in args and pid not in seen and pid > 1:
            seen.add(pid)
            if protected(args[pid][1]):
                return True
            pid = args[pid][0]
        return False

    procs = {}
    for pid, (ppid, full) in ps("-E").items():
        if pid == os.getpid() or pid not in args:
            continue
        command = args[pid][1]
        if not full.startswith(command):
            continue
        if marker.search(full[len(command):]) and not under_protected(pid):
            procs[pid] = (ppid, command[:160])
    return procs


def stop_processes():
    # Give Claude Code a moment to exit and stop its own children (MCP servers,
    # background shells) first.
    time.sleep(3)
    procs = session_processes()
    if not procs:
        return
    # Signal the top of each tree first so supervisors (process-compose,
    # devenv, pg_ctl's postmaster) shut their children down cleanly.
    roots = [p for p, (ppid, _) in procs.items() if ppid not in procs]
    for pid in roots:
        try:
            os.kill(pid, signal.SIGTERM)
            log(f"SIGTERM {pid}: {procs[pid][1]}")
        except ProcessLookupError:
            pass

    deadline = time.time() + 15
    while time.time() < deadline and session_processes():
        time.sleep(1)

    for pid, (_, cmd) in session_processes().items():
        try:
            os.kill(pid, signal.SIGTERM)
            log(f"SIGTERM {pid} (still running after its parent stopped): {cmd}")
        except ProcessLookupError:
            pass
    time.sleep(5)
    for pid, (_, cmd) in session_processes().items():
        log(f"still running, left alone: {pid} {cmd}")


# --- main -------------------------------------------------------------------


def main():
    global SESSION
    data = json.load(sys.stdin)
    SESSION = data.get("session_id") or ""
    if not UUID.match(SESSION):
        return

    # The hook command already runs this in the background. Leave Claude
    # Code's session too, so nothing aimed at it reaches the cleanup. Fails
    # only when run in the foreground of an interactive shell; harmless then.
    try:
        os.setsid()
    except OSError:
        pass

    reason = data.get("reason")
    transcript = data.get("transcript_path") or ""
    start = session_start(transcript)
    log(f"session ended ({reason}), cwd {data.get('cwd')}")

    # Stop servers before deleting the scratchpad or worktrees they may run
    # from; remove worktrees before branches so those are no longer checked
    # out. Without a known start time, nothing in a repo can be attributed to
    # the session, so out-links and branches are left alone.
    steps = []
    if reason not in KEEP_PROCESSES_REASONS:
        steps.append(stop_processes)
    steps.append(clean_scratchpad)
    if start is not None:
        steps.append(lambda: clean_out_links(transcript, start))
    steps.append(lambda: clean_worktrees(transcript))
    if start is not None:
        steps.append(lambda: clean_branches(transcript, start))
    else:
        log("no session start time in the transcript; kept branches and out-links")

    for step in steps:
        try:
            step()
        except Exception as e:  # keep going with the other steps
            log(f"error: {e!r}")
    os._exit(0)


SESSION = ""
if __name__ == "__main__":
    main()
