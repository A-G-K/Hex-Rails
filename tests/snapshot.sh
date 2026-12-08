#!/usr/bin/env bash
# Make a frozen copy of the project for a test run, so tests (and a test subagent's fixes)
# never touch the working copy while it is being edited.
#
#   tests/snapshot.sh            -> prints the new run folder, e.g. test-subagent/2026-12-08_143210_a1b2c3d-dirty
#
# Creates test-subagent/<date>_<time>_<git hash>[-dirty]/ with:
#   project/   copy of the project (no .git, no test-subagent/, no *.swp), made into its own
#              small git repo with a commit tagged "snapshot", so fixes can be diffed later
#   results/   VERSION.txt (hash, dirty state, uncommitted files); logs, shots/ and REPORT.md
#              are written there by the test run
# Then deletes all but the KEEP (5) newest runs. test-subagent/ has a .gdignore so Godot
# never imports the copies into the real project (duplicate class_names would break it).
set -euo pipefail

KEEP=5
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DEST="$ROOT/test-subagent"
mkdir -p "$DEST"
touch "$DEST/.gdignore"

hash="nogit"
dirty=""
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
	hash="$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || echo nocommit)"
	if [ -n "$(git -C "$ROOT" status --porcelain)" ]; then
		dirty="-dirty"
	fi
fi

name="$(date +%Y-%m-%d_%H%M%S)_${hash}${dirty}"
run="$DEST/$name"
n=2
while [ -e "$run" ]; do
	run="$DEST/${name}_$n"
	n=$((n + 1))
done
mkdir -p "$run/project" "$run/results/shots"

# Copy the project as it is right now (tracked or not), minus VCS, runs and editor swap files.
tar -C "$ROOT" --exclude=./test-subagent --exclude=./.git --exclude='*.swp' -cf - . \
	| tar -C "$run/project" -xf -

{
	echo "snapshot: $(basename "$run")"
	echo "made: $(date -Iseconds)"
	echo "source: $ROOT"
	echo "git commit: $hash"
	if [ -n "$dirty" ]; then
		echo "uncommitted changes: yes"
		git -C "$ROOT" status --short
	else
		echo "uncommitted changes: no"
	fi
} > "$run/results/VERSION.txt"

# Baseline for the subagent's fixes: git -C project add -A && git -C project diff --cached snapshot
git -C "$run/project" init -q
git -C "$run/project" -c user.name=snapshot -c user.email=snapshot@localhost add -A
git -C "$run/project" -c user.name=snapshot -c user.email=snapshot@localhost commit -q -m snapshot
git -C "$run/project" tag snapshot

# Keep only the newest KEEP runs (names start with the date, so they sort by age).
mapfile -t runs < <(find "$DEST" -mindepth 1 -maxdepth 1 -type d -name '20??-??-??_*' | sort)
if [ "${#runs[@]}" -gt "$KEEP" ]; then
	for old in "${runs[@]:0:${#runs[@]}-KEEP}"; do
		rm -rf -- "$old"
	done
fi

echo "$run"
