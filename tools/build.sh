#!/usr/bin/env bash
# Hex Rails: versioned Windows build.
# Usage: tools/build.sh [version]
#   version: the argument; else vX.Y.Z from the branch name; else the latest git tag.
#   "-dirty" is appended when tracked files have uncommitted changes.
# Output: <main checkout>/builds/<ver>/HexRails-<ver>.exe and BUILD.txt, even when run in a worktree
#   (templates are read from, and the build is moved to, the main checkout's builds/). Last line: "BUILD OK <path>" or "BUILD FAILED: <reason>".
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "BUILD FAILED: $*"; exit 1; }

# The main checkout (the parent of the shared .git dir); same as . when not in a worktree.
MAIN=$(cd "$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")" && pwd)
TEMPLATE=$MAIN/builds/templates/4.7.2.stable/windows_release_x86_64.exe
BRANCH=$(git rev-parse --abbrev-ref HEAD)
HASH=$(git rev-parse --short HEAD)

if [[ $# -ge 1 && -n "$1" ]]; then
  VER=$1
elif [[ $BRANCH =~ (v[0-9]+\.[0-9]+\.[0-9]+) ]]; then
  VER=${BASH_REMATCH[1]}
else
  VER=$(git describe --tags --abbrev=0 2>/dev/null) || fail "no version argument, branch version or git tag"
fi
DIRTY=no
if [[ -n "$(git status --porcelain -uno)" ]]; then DIRTY=yes; VER="$VER-dirty"; fi

if [[ ! -f $TEMPLATE ]]; then
  echo "Missing export template: $TEMPLATE" >&2
  echo "Put the Godot 4.7.2 Windows templates in builds/templates/4.7.2.stable/ (see BUILDING.md)." >&2
  echo "Ask the user before downloading them (~1.3 GB)." >&2
  fail "export templates missing"
fi

# In a worktree, export_presets.cfg's res://builds/templates/ doesn't exist: link the main checkout's
# templates in for the export and remove the link (and an empty builds/) when the script exits.
LINKED=no
if [[ "$MAIN" != "$(pwd)" && ! -e builds/templates ]]; then
  mkdir -p builds
  ln -s "$MAIN/builds/templates" builds/templates
  LINKED=yes
fi
cleanup_link() {
  if [[ $LINKED == yes ]]; then rm -f builds/templates; rmdir builds 2>/dev/null || true; fi
}

LOG=$(mktemp); trap 'rm -f "$LOG"; cleanup_link' EXIT
echo "== import check"
godot --headless --path . --quit >"$LOG" 2>&1 || true
if grep -qE "SCRIPT ERROR|Parse Error" "$LOG"; then cat "$LOG"; fail "import check found script errors"; fi

OUT=builds/$VER  # built here, moved to $MAIN/builds/$VER at the end
EXE=$OUT/HexRails-$VER.exe
mkdir -p "$OUT"
rm -f "$EXE"
echo "== export $EXE"
godot --headless --path . --export-release "Windows Desktop" "$EXE" >"$LOG" 2>&1 || true
[[ -f $EXE ]] || { cat "$LOG"; fail "export produced no $EXE"; }

echo "== smoke check"
godot --headless --main-pack "$EXE" --quit-after 300 >"$LOG" 2>&1 || true
if grep -q "SCRIPT ERROR" "$LOG"; then cat "$LOG"; fail "smoke check found script errors"; fi

cat >"$OUT/BUILD.txt" <<INFO
version: $VER
git hash: $(git rev-parse HEAD)
branch: $BRANCH
dirty: $DIRTY
date: $(date -u +%Y-%m-%dT%H:%M:%SZ)
godot: $(godot --version)
INFO

if [[ "$MAIN" != "$(pwd)" ]]; then
  DEST=$MAIN/builds/$VER
  mkdir -p "$DEST"
  mv -f "$EXE" "$OUT/BUILD.txt" "$DEST/"
  rmdir "$OUT" 2>/dev/null || true
  EXE=$DEST/HexRails-$VER.exe
fi

echo "BUILD OK $EXE"
