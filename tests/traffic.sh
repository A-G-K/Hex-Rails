#!/usr/bin/env bash
# Runs the train traffic and routing cases of tests/test_traffic.gd, one headless Godot process per
# job, 6 at a time, and prints one row per job. Exit 1 if any job failed.
#
#   tests/traffic.sh [--path <project>] [--out <dir>] [--repeat N] [--jobs N] [case ...]
#
# Cases: F1 F1t F2 F3 F3b F4 F5 N1 N2 N3 N3d N4 N5 N6 N7 N8 N8loop N9 N11 PT_F1 PT_N1 PERF R1 R2 R3 R4.
# N8 runs its 4 line-edit variants (N8.none N8.redraw N8.add N8.move) and N9 its 5 x 4 matrix
# (N9.<redraw|add|move|reorder|remove>.<forced|collided|backing|after>); a single variant can be named
# directly. No case = all of them (48 jobs, about 2-3 minutes).
# Logs: <out>/<job>[.<k>].log; default <out> = <project>/test-subagent/traffic_<date>_<time>
# (git-ignored and .gdignore'd).
# Row: job, forces F, collisions C, longest wait LW (s), stations worked S, then PASS (all checks ok),
# INFO (no hard checks, see the INFO lines) or FAIL (a FAIL: line, a script error, or no finish).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT"
OUT=""
REPEAT=1
PAR=6
CASES=()
while [ $# -gt 0 ]; do
	case "$1" in
		--path) PROJECT="$(cd "$2" && pwd)"; shift 2 ;;
		--out) OUT="$2"; shift 2 ;;
		--repeat) REPEAT="$2"; shift 2 ;;
		--jobs) PAR="$2"; shift 2 ;;
		-h|--help) sed -n '2,16p' "$0"; exit 0 ;;
		*) CASES+=("$1"); shift ;;
	esac
done
if [ -z "$OUT" ]; then
	mkdir -p "$PROJECT/test-subagent"
	touch "$PROJECT/test-subagent/.gdignore"
	OUT="$PROJECT/test-subagent/traffic_$(date +%Y-%m-%d_%H%M%S)"
fi
mkdir -p "$OUT"

ALL=(F1 F1t F2 F3 F3b F4 F5 N1 N2 N3 N3d N4 N5 N6 N7 N8 N8loop N9 N11 PT_F1 PT_N1 PERF R1 R2 R3 R4)
[ ${#CASES[@]} -eq 0 ] && CASES=("${ALL[@]}")

# Expand a case name into job names.
jobs=()
for c in "${CASES[@]}"; do
	case "$c" in
		N8) for e in none redraw add move; do jobs+=("N8.$e"); done ;;
		N9) for e in redraw add move reorder remove; do for p in forced collided backing after; do jobs+=("N9.$e.$p"); done; done ;;
		*) jobs+=("$c") ;;
	esac
done

# Drop repeats (use --repeat instead): each job needs its own log name.
mapfile -t jobs < <(printf '%s\n' "${jobs[@]}" | awk '!seen[$0]++')

list="$OUT/jobs.txt"
: > "$list"
for j in "${jobs[@]}"; do
	for k in $(seq 1 "$REPEAT"); do
		if [ "$REPEAT" -gt 1 ]; then echo "$j $j.$k" >> "$list"; else echo "$j $j" >> "$list"; fi
	done
done

echo "traffic: $(wc -l < "$list") job(s), $PAR at a time, project $PROJECT"
echo "logs: $OUT"
start=$(date +%s)

run_job() {
	local job=$1 tag=$2
	IFS=. read -r case edit phase <<< "$job"
	env CASE="$case" EDIT="${edit:-}" PHASE="${phase:-}" timeout 400 \
		godot --headless --path "$PROJECT" -s tests/test_traffic.gd > "$OUT/$tag.log" 2>&1
}
export -f run_job
export PROJECT OUT
xargs -P "$PAR" -L 1 bash -c 'run_job "$0" "$1"' < "$list"

fail=0
printf '%-22s %4s %4s %7s %5s  %s\n' job F C LW S result
while read -r job tag; do
	log="$OUT/$tag.log"
	sum=$(grep -m1 '^SUMMARY' "$log" | awk '{print $3, $4, $5, $6}')
	read -r f c lw s <<< "${sum:-- - - -}"
	if grep -q 'FAIL:\|SCRIPT ERROR' "$log" || ! grep -q '^FAILS: 0' "$log"; then
		res=FAIL; fail=$((fail + 1))
	elif grep -q '^KIND INFO' "$log"; then
		res=INFO
	else
		res=PASS
	fi
	printf '%-22s %4s %4s %7s %5s  %s\n' "$tag" "${f#F}" "${c#C}" "${lw#LW}" "${s#S}" "$res"
	[ "$res" = FAIL ] && grep -h 'FAIL:\|SCRIPT ERROR' "$log" | head -5 | sed 's/^/    /'
done < "$list"
echo "done in $(( $(date +%s) - start ))s; $fail failed; logs in $OUT"
[ "$fail" -eq 0 ]
