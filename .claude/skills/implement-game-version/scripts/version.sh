#!/usr/bin/env bash
# Hex Rails: helper for the /implement-game-version skill (.claude/skills/implement-game-version/SKILL.md).
# Runs inside the Paseo worktree that implements one design/versions/need-to-change-vX.Y.Z file
# (needs-to-change-vX.Y.Z is accepted too).
# Usage (from the repo root): .claude/skills/implement-game-version/scripts/version.sh <command> [args]
#   info <ver>                        print the main checkout, worktree, branch, requirements file, cache folder, builds (read-only)
#   requirements <ver>                print ONLY the file's Requirements section, without the file path (stops before
#                                     "Thoughts for later", the user's private notes, which are never printed)
#   latest                            print the version to implement: this branch's feature/<ver>, else the newest
#                                     need(s)-to-change-v* file without a local or origin feature/<ver> branch
#   init <ver>                        rename this worktree's branch to feature/<ver>, import assets, restore .import churn,
#                                     create the cache folder <main>/design/cache/<ver>/ (plans and briefs, git-ignored)
#   build                             tools/build.sh, then restore the .import files the 4.4 binary rewrote
#   stage                             restore .import churn, print git status and the explicit paths to commit
#   commit <ver> <msg-file> <path>... git add the paths, commit with the message file, push -u origin feature/<ver>
# Never merges or pushes dev/main. Paths are relative to the repo root.
set -euo pipefail
SELF=$(cd "$(dirname "$0")" && pwd)/$(basename "$0")
# Work from the repo (worktree) root that holds this skill.
cd "$(git -C "$(dirname "$SELF")" rev-parse --show-toplevel)"

die() { echo "version.sh: $*" >&2; exit 1; }
usage() { awk 'NR == 1 { next } /^#/ { sub(/^# ?/, ""); print; next } { exit }' "$SELF"; }

# The main checkout (the parent of the shared .git dir); same as . when not in a worktree.
MAIN=$(cd "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")" && pwd)
HERE=$(pwd)
BRANCH=$(git rev-parse --abbrev-ref HEAD)
LOG=""
trap 'rm -f "$LOG"' EXIT

check_ver() {
  [[ ${1:-} =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "version must look like v0.2.9 (got '${1:-}')"
}

# The requirements file under <dir>/design/versions/: need-to-change-<ver> or needs-to-change-<ver>; "" if none.
req_in() {
  local f
  for f in "$1/design/versions/need-to-change-$2" "$1/design/versions/needs-to-change-$2"; do
    [[ -f $f ]] && { echo "$f"; return; }
  done
  echo ""
}

# Requirements file: the worktree copy when it exists and matches the main checkout's (or main has none),
# else the main checkout's (it is often untracked there, so missing from a fresh worktree).
req_path() {
  local wt mn
  wt=$(req_in "$HERE" "$1"); mn=$(req_in "$MAIN" "$1")
  if [[ -n $wt ]] && { [[ -z $mn ]] || cmp -s "$wt" "$mn"; }; then echo "$wt"
  elif [[ -n $mn ]]; then echo "$mn"
  else echo ""; fi
}

# Print only the Requirements section: the lines after a "Requirements" heading (or from the top when there is
# none), stopping BEFORE a "Thoughts for later" heading. Headings match case-insensitively, with optional leading
# '#'s/spaces and an optional trailing ':'. awk exits at the Thoughts heading, so nothing after it is ever read
# into the output. Leading and trailing blank lines are trimmed.
requirements_text() {
  awk '
    function norm(t) { t = tolower(t); sub(/^[ \t#]+/, "", t); sub(/[ \t]*:?[ \t]*$/, "", t); return t }
    { h = norm($0) }
    h == "thoughts for later" { exit }
    h == "requirements" && !start { start = NR; next }
    { line[NR] = $0; last = NR }
    END {
      first = start ? start + 1 : 1
      while (first <= last && line[first] ~ /^[ \t]*$/) first++
      while (last >= first && line[last] ~ /^[ \t]*$/) last--
      for (i = first; i <= last; i++) print line[i]
    }' "$1"
}

# Restore tracked .import files the installed Godot 4.4 rewrote (new, untracked .import files are kept).
restore_imports() {
  local files=()
  mapfile -d '' -t files < <(git diff -z --name-only -- '*.import')
  if ((${#files[@]})); then
    git checkout -- "${files[@]}"
    echo "restored ${#files[@]} rewritten .import file(s)"
  else
    echo "no rewritten .import files"
  fi
}

project_godot_changed() { ! git diff --quiet -- project.godot; }

cmd_info() {
  check_ver "${1:-}"
  local ver=$1 req
  req=$(req_path "$ver")
  echo "main checkout: $MAIN"
  echo "worktree:      $HERE$([[ $HERE == "$MAIN" ]] && echo "  (this IS the main checkout)")"
  echo "branch:        $BRANCH"
  echo "requirements:  ${req:-MISSING (design/versions/need-to-change-$ver or needs-to-change-$ver)}"
  echo "               (read it only with: .claude/skills/implement-game-version/scripts/version.sh requirements $ver)"
  local wt mn
  wt=$(req_in "$HERE" "$ver"); mn=$(req_in "$MAIN" "$ver")
  if [[ -n $wt && -n $mn ]] && ! cmp -s "$wt" "$mn"; then
    echo "               note: the worktree copy differs from the main checkout's; using the main checkout's"
  fi
  local cache=$MAIN/design/cache/$ver f found=no
  echo "cache folder:  $cache/"
  if [[ -d $cache ]]; then
    for f in "$cache"/*; do
      [[ -e $f ]] || continue
      echo "               $(basename "$f")"; found=yes
    done
  fi
  [[ $found == yes ]] || echo "               (none yet)"
  local d
  for d in "$MAIN/builds/$ver" "$MAIN/builds/$ver-dirty"; do
    [[ -f $d/BUILD.txt ]] && echo "build:         $d ($(grep '^date:' "$d/BUILD.txt" | cut -d' ' -f2))"
  done
  return 0
}

cmd_init() {
  check_ver "${1:-}"
  local ver=$1 target=feature/$1 req
  [[ $HERE != "$MAIN" ]] || die "this is the main checkout ($MAIN); run init inside the version's Paseo worktree"
  case $BRANCH in
    dev|main|master) die "current branch is '$BRANCH'; refusing to rename it" ;;
    HEAD) die "detached HEAD; check out the worktree's branch first" ;;
  esac
  req=$(req_path "$ver")
  [[ -n $req ]] || die "requirements file missing: $MAIN/design/versions/need-to-change-$ver (or needs-to-change-$ver)"
  if [[ $BRANCH != "$target" ]]; then
    if git show-ref --verify --quiet "refs/heads/$target"; then
      die "branch $target already exists (another worktree or an old run?); rename or delete it, or use that worktree"
    fi
    git branch -m "$BRANCH" "$target"
    echo "renamed branch $BRANCH -> $target"
    BRANCH=$target
  else
    echo "branch is already $target"
  fi

  LOG=$(mktemp)
  echo "== import (fresh worktree has no .godot cache)"
  godot --headless --path . --import >"$LOG" 2>&1 || true
  if grep -qE "SCRIPT ERROR|Parse Error" "$LOG"; then cat "$LOG"; die "import found script errors"; fi
  restore_imports
  if project_godot_changed; then git checkout -- project.godot; echo "restored project.godot (rewritten by the import)"; fi
  mkdir -p "$MAIN/design/cache/$ver"
  echo "cache folder: $MAIN/design/cache/$ver/"
  echo "requirements: $req"
  echo "INIT OK $target"
}

cmd_build() {
  [[ $BRANCH =~ ^feature/v[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "branch '$BRANCH' is not feature/vX.Y.Z; run init first"
  local status=0; LOG=$(mktemp)
  tools/build.sh 2>&1 | tee "$LOG" || status=$?
  echo "== after build"
  restore_imports
  if project_godot_changed; then echo "WARNING: project.godot is modified; check whether the import rewrote it (not restored)"; fi
  tail -n 1 "$LOG"
  return "$status"
}

# Paths worth committing: changed tracked files (minus .import churn) and untracked, non-ignored files.
proposed_paths() {
  {
    git diff -z --name-only HEAD | while IFS= read -r -d '' p; do [[ $p == *.import ]] || printf '%s\0' "$p"; done
    git ls-files -z --others --exclude-standard
  } | while IFS= read -r -d '' p; do
    case $p in
      builds/*|test-subagent/*|agent-logs/*|.godot/*|.claude/settings.local.json|*.swp) ;;
      *) echo "$p" ;;
    esac
  done | sort -u
}

cmd_stage() {
  restore_imports
  if project_godot_changed; then echo "WARNING: project.godot is modified; include it only if the change is intended"; fi
  echo "== git status"
  git status --porcelain
  echo "== proposed paths (pass these to: .claude/skills/implement-game-version/scripts/version.sh commit <ver> <msg-file> <path>...)"
  proposed_paths
}

cmd_commit() {
  check_ver "${1:-}"
  (($# >= 2)) || die "usage: commit <ver> <msg-file> <path>..."
  local ver=$1 msg=$2
  shift 2
  [[ $BRANCH == "feature/$ver" ]] || die "branch is '$BRANCH', expected feature/$ver"
  [[ -f $msg ]] || die "message file not found: $msg"
  (($#)) || die "no paths given; list them explicitly (see .claude/skills/implement-game-version/scripts/version.sh stage)"
  git add -- "$@"
  git diff --cached --quiet && die "nothing staged"
  echo "== staged"
  git diff --cached --stat
  git commit -F "$msg"
  git push -u origin "feature/$ver:feature/$ver"
  echo "COMMIT OK $(git rev-parse --short HEAD) feature/$ver"
}

cmd_requirements() {
  check_ver "${1:-}"
  local req text
  req=$(req_path "$1")
  [[ -n $req ]] || die "requirements file missing: design/versions/need-to-change-$1 (or needs-to-change-$1)"
  text=$(requirements_text "$req")
  [[ -n $text ]] || die "no requirements found in $req"
  # No path line: this output goes into agent briefs, which must never carry the file path.
  printf '%s\n' "$text"
}

has_feature_branch() {
  git show-ref --verify --quiet "refs/heads/feature/$1" || git show-ref --verify --quiet "refs/remotes/origin/feature/$1"
}

cmd_latest() {
  # This worktree already on feature/<ver> with a requirements file: that is the version.
  if [[ $BRANCH =~ ^feature/(v[0-9]+\.[0-9]+\.[0-9]+)$ && -n $(req_path "${BASH_REMATCH[1]}") ]]; then
    echo "${BASH_REMATCH[1]}"; return 0
  fi
  local f v
  for v in $(
    for f in "$HERE"/design/versions/need-to-change-v* "$HERE"/design/versions/needs-to-change-v* \
             "$MAIN"/design/versions/need-to-change-v* "$MAIN"/design/versions/needs-to-change-v*; do
      [[ -f $f ]] || continue
      f=$(basename "$f"); f=${f#needs-to-change-}; f=${f#need-to-change-}
      [[ $f =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] && echo "$f"
    done | sort -u -V -r
  ); do
    has_feature_branch "$v" || { echo "$v"; return 0; }
  done
  die "no design/versions/need(s)-to-change-vX.Y.Z file without a feature/vX.Y.Z branch"
}

# Accept a version without the leading "v" (0.2.9 -> v0.2.9).
if [[ ${2:-} =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then set -- "$1" "v$2" "${@:3}"; fi

case ${1:-} in
  info)   shift; cmd_info "$@" ;;
  requirements) shift; cmd_requirements "$@" ;;
  latest) shift; cmd_latest ;;
  init)   shift; cmd_init "$@" ;;
  build)  shift; cmd_build ;;
  stage)  shift; cmd_stage ;;
  commit) shift; cmd_commit "$@" ;;
  ""|-h|--help|help) usage ;;
  *) usage; die "unknown command '$1'" ;;
esac
