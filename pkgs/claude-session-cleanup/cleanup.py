"""Claude Code SessionEnd hook: clean up what the ending session left behind.

1. Deletes the session's scratchpad directory, and its project directory
   under /private/tmp/claude-<uid> when that is left empty.
2. Removes git worktrees the session created with `git worktree add`, but only
   when they have no uncommitted changes and their commits are safe elsewhere
   (merged into main/master or contained in a remote-tracking branch).
3. Deletes local git branches the session created, on the same condition, and
   only when they are not checked out in any worktree. Remote branches are
   never touched.
4. Removes ./result-style out-links left by the session's Nix builds, so
   garbage collection can free those builds. Links git tracks are kept.
5. Stops processes started from the session. Claude Code puts
   CLAUDE_CODE_SESSION_ID in the environment of every command it runs, and
   servers and databases started from those commands inherit it, including
   daemonized ones (pg_ctl, devenv up, nohup ... &).

The hook detaches and does the work in the background, so exiting Claude Code
isn't held up. Everything it does is logged to ~/.claude/session-cleanup.log.

Usage: python3 cleanup.py <path-to-git>   (hook input JSON on stdin)
"""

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
# /clear and /resume end one conversation and continue in the same window;
# servers started earlier are usually still wanted.
SKIP_REASONS = {"clear", "resume"}


def log(msg):
    with open(LOG, "a") as f:
        f.write(f"{time.strftime('%Y-%m-%d %H:%M:%S')} [{SESSION}] {msg}\n")


def git(repo, *args):
    return subprocess.run(
        [GIT, "-C", repo, *args], capture_output=True, text=True, timeout=30
    )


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


# --- branches ---------------------------------------------------------------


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


def created_branches(cwd, command):
    """Yield (repo_dir, branch) for each branch a shell command creates."""
    try:
        lexer = shlex.shlex(command, posix=True, punctuation_chars=";&|()")
        lexer.whitespace_split = True
        tokens = list(lexer)
    except ValueError:
        return
    # Split into simple commands, tracking `cd` so the repo dir is right.
    simple, current = [], []
    for t in tokens:
        if t and all(c in ";&|()" for c in t):
            if current:
                simple.append(current)
            current = []
        else:
            current.append(t)
    if current:
        simple.append(current)

    for words in simple:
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
        sub, rest = args[0], args[1:]
        name = None
        if sub == "checkout":
            name = value_after(rest, {"-b", "-B"})
        elif sub == "switch":
            name = value_after(rest, {"-c", "-C", "--create", "--force-create"})
        elif sub == "worktree" and rest[:1] == ["add"]:
            name = value_after(rest[1:], {"-b", "-B"})
            path = worktree_add_path(rest[1:])
            if path:
                yield "worktree", os.path.normpath(repo), path
        elif sub == "branch":
            positional = [a for a in rest if not a.startswith("-")]
            # Plain `git branch <name> [<start>]`; anything with flags is
            # listing, deleting, renaming or configuring.
            if positional and len(positional) == len(rest):
                name = positional[0]
        if name:
            yield "branch", os.path.normpath(repo), name


def nix_out_link(words):
    """The out-link name a Nix build command leaves, or None.

    `nix build`, `nix-build` and `darwin-rebuild build` create ./result
    (plus result-<output>, result-1, ...) unless told otherwise.
    """
    cmd, args = os.path.basename(words[0]), words[1:]
    if cmd == "nix":
        positional = [a for a in args if not a.startswith("-")]
        if positional[:1] != ["build"]:
            return None
    elif cmd in {"darwin-rebuild", "nixos-rebuild"}:
        if [a for a in args if not a.startswith("-")][:1] != ["build"]:
            return None
    elif cmd != "nix-build":
        return None
    if "--no-link" in args or "--no-out-link" in args:
        return None
    return value_after(args, {"-o", "--out-link"}) or "result"


def worktree_add_path(args):
    """The <path> of `git worktree add [options] <path> [<commit-ish>]`."""
    i = 0
    while i < len(args):
        a = args[i]
        if a in {"-b", "-B", "--reason"}:
            i += 2
        elif a.startswith("-"):
            i += 1
        else:
            return os.path.expanduser(a)
    return None


def value_after(args, flags):
    for i, a in enumerate(args):
        if a in flags and i + 1 < len(args):
            return args[i + 1]
        for f in flags:
            if f.startswith("--") and a.startswith(f + "="):
                return a.split("=", 1)[1]
    return None


def created(transcript, kind):
    """(repo, name) pairs of the given kind ("branch" or "worktree")."""
    found = set()
    for cwd, command in bash_commands(transcript):
        for k, repo, name in created_branches(cwd, command):
            if k == kind:
                found.add((repo, name))
    return sorted(found)


def is_safe(repo, sha):
    """Refs that already contain sha: merged into main/master, or pushed."""
    return git(
        repo,
        "for-each-ref",
        "--contains",
        sha,
        "--format=%(refname:short)",
        "refs/remotes",
        "refs/heads/main",
        "refs/heads/master",
    ).stdout.split()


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


def clean_out_links(transcript):
    """Remove Nix out-links (./result etc.) the session's builds left behind.

    Each one is a garbage-collector root that keeps its build in the store.
    Only symlinks into /nix/store that git doesn't track are removed.
    """
    for cwd, name in created(transcript, "outlink"):
        base = os.path.join(cwd, os.path.expanduser(name))
        for path in [base] + glob.glob(glob.escape(base) + "-*"):
            if not os.path.islink(path):
                continue
            if not os.readlink(path).startswith("/nix/store/"):
                continue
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


def clean_branches(transcript):
    for repo, branch in created(transcript, "branch"):
        top = git(repo, "rev-parse", "--show-toplevel")
        if top.returncode != 0:
            continue
        ref = f"refs/heads/{branch}"
        sha = git(repo, "rev-parse", "--verify", "--quiet", ref).stdout.strip()
        if not sha:
            continue  # already gone
        where = f"{branch} in {top.stdout.strip()}"

        worktrees = git(repo, "worktree", "list", "--porcelain").stdout
        if f"branch {ref}\n" in worktrees + "\n":
            log(f"kept branch {where}: checked out in a worktree")
            continue

        safe_in = is_safe(repo, sha)
        if not safe_in:
            log(f"kept branch {where}: commits not merged or pushed")
            continue

        result = git(repo, "branch", "-D", branch)
        if result.returncode == 0:
            log(f"deleted branch {where} (at {sha[:7]}, also in {safe_in[0]})")
        else:
            log(f"failed to delete branch {where}: {result.stderr.strip()}")


# --- processes --------------------------------------------------------------


def session_processes():
    """{pid: (ppid, command)} for live processes started from this session."""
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
    procs = {}
    for pid, (ppid, full) in ps("-E").items():
        if pid == os.getpid() or pid not in args:
            continue
        command = args[pid][1]
        if not full.startswith(command):
            continue
        if marker.search(full[len(command):]):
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
    if data.get("reason") in SKIP_REASONS:
        return

    # Detach: Claude Code gives SessionEnd hooks only a short time to finish.
    if os.fork() > 0:
        return
    os.setsid()
    if os.fork() > 0:
        os._exit(0)
    devnull = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        os.dup2(devnull, fd)

    log(f"session ended ({data.get('reason')}), cwd {data.get('cwd')}")
    transcript = data.get("transcript_path") or ""
    # Stop servers before removing worktrees they may run from, and remove
    # worktrees before branches so their branches are no longer checked out.
    for step in (
        clean_scratchpad,
        stop_processes,
        lambda: clean_out_links(transcript),
        lambda: clean_worktrees(transcript),
        lambda: clean_branches(transcript),
    ):
        try:
            step()
        except Exception as e:  # keep going with the other steps
            log(f"error: {e!r}")
    os._exit(0)


SESSION = ""
if __name__ == "__main__":
    main()
