# devclean: free disk space by removing caches and project build output that
# tools regenerate on their own. Trimmed from
# https://github.com/dz0ny/dotfiles/blob/main/files/devclean.sh
# Nix store garbage is collected by nixgc, not here.

usage() {
  cat <<EOF
Usage: devclean [-n] [-y] [DIR...]

Removes:
  - unused entries in the uv cache (uv cache prune)
  - project build output under DIR (default: \$HOME): node_modules, .next,
    .turbo, .parcel-cache, .svelte-kit, .astro, .venv, .direnv, Python tool
    caches and Rust target/. App bundles (*.app) are always skipped, and so
    are ~/Library, ~/Applications and dot folders in \$HOME when DIR
    contains your home folder.

Options:
  -n, --dry-run   show what would go and how big it is; delete nothing
  -y, --yes       delete project folders without asking
  -h, --help      show this help

Projects need reinstalling afterwards (npm install, uv sync, cargo build, ...).
Run nixgc afterwards to collect store paths that deleted .direnv folders kept alive.
EOF
}

dry_run=0
assume_yes=0
roots=()

while (($#)); do
  case "$1" in
    -n | --dry-run) dry_run=1 ;;
    -y | --yes) assume_yes=1 ;;
    -h | --help)
      usage
      exit 0
      ;;
    -*)
      echo "devclean: unknown option $1" >&2
      usage >&2
      exit 2
      ;;
    *) roots+=("$1") ;;
  esac
  shift
done
((${#roots[@]})) || roots=("$HOME")

# Resolve each DIR so the home-folder checks below see real paths
# (".", "~/..", symlinks).
for i in "${!roots[@]}"; do
  if ! resolved=$(cd -- "${roots[i]}" 2>/dev/null && pwd -P); then
    echo "devclean: ${roots[i]}: no such directory" >&2
    exit 2
  fi
  roots[i]=$resolved
done
# On macOS, / reaches home folders as /System/Volumes/Data/Users/..., where
# the home-folder skips below don't match. Scan /Users instead and skip
# /System/Volumes (see the find below).
for root in "${roots[@]}"; do
  if [[ "$root" == / && -d /System/Volumes/Data/Users ]]; then
    roots+=(/Users)
    break
  fi
done
home=$(cd -- "$HOME" && pwd -P)

step() { printf '\n\033[1m== %s\033[0m\n' "$*"; }

# Free space on each volume holding $HOME (the uv cache) or a DIR.
free_space() {
  { df -Ph "$HOME" "${roots[@]}" 2>/dev/null || true; } |
    awk 'NR > 1 && !seen[$1]++ {
      mount = $6; for (i = 7; i <= NF; i++) mount = mount " " $i
      printf "%s%s on %s", sep, $4, mount; sep = ", "
    } END { print "" }'
}
before=$(free_space)

step "uv cache"
du -sh "$(uv cache dir)" 2>/dev/null || true
if ((dry_run)); then
  echo "(whole cache; prune removes only entries nothing uses)"
else
  # Running uvx processes (MCP servers) hold the cache lock.
  UV_LOCK_TIMEOUT=10 uv cache prune 2>&1 | tail -n 1 ||
    echo "devclean: uv cache is in use; skipped" >&2
fi

step "Project build output under ${roots[*]}"
list=$(mktemp)
trap 'rm -f "$list"' EXIT
# -path takes a glob; escape glob characters in folder names.
glob_escape() { printf '%s' "$1" | sed 's/[][*?\\]/\\&/g'; }
for root in "${roots[@]}"; do
  # App bundles ship their own node_modules and __pycache__; deleting them
  # breaks the app.
  skip=(-name '*.app')
  [[ "$root" == / ]] && skip+=(-o -path /System/Volumes)
  # ~/Library, ~/Applications and dot folders in $HOME hold app data, not
  # project output. Skip them whenever the scan reaches $HOME.
  if [[ "$root" == / || "$home" == "$root" || "$home" == "$root"/* ]]; then
    h=$(glob_escape "$home")
    skip+=(-o -path "$h/Library" -o -path "$h/Applications" -o -path "$h/.*")
  fi
  find "$root" -xdev -type d \( "${skip[@]}" \) -prune -o \
    -type d \( \
    -name node_modules -o -name .next -o -name .turbo -o -name .parcel-cache \
    -o -name .svelte-kit -o -name .astro -o -name .venv -o -name .direnv \
    -o -name .pytest_cache -o -name .mypy_cache -o -name .ruff_cache \
    -o -name __pycache__ \
    -o \( -name target -execdir test -f Cargo.toml \; \) \
    \) -prune -print0 2>/dev/null || true # unreadable folders make find exit 1
done | sort -zu >"$list"

if [[ ! -s "$list" ]]; then
  echo "nothing to clean"
else
  count=$(tr -cd '\0' <"$list" | wc -c | tr -d ' ')
  { xargs -0 du -sk <"$list" 2>/dev/null || true; } | sort -nr |
    awk -v n="$count" '
      { total += $1 }
      NR <= 15 { kb = $1; sub(/^[0-9]+\t/, ""); printf "%7.1fG  %s\n", kb / 1048576, $0 }
      END {
        printf "%d folders, %.1fG in total\n", n, total / 1048576
        print "(files hardlinked or cloned from elsewhere, e.g. by pnpm or uv, free less)"
      }'

  if ((!dry_run)); then
    answer=y
    if ((!assume_yes)); then
      read -r -p "Delete these folders? [y/N] " answer || answer=n
    fi
    if [[ "$answer" == [yY]* ]]; then
      if xargs -0 rm -rf <"$list"; then
        echo "deleted"
      else
        echo "devclean: some folders could not be deleted" >&2
      fi
    else
      echo "kept"
    fi
  fi
fi

step "Free space"
if ((dry_run)); then
  echo "$before (dry run: nothing deleted)"
else
  echo "before: $before"
  echo "now:    $(free_space)"
fi
