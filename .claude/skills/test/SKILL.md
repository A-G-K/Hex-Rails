---
name: test
description: Run (and optionally update) the Hex Rails test suites in a frozen snapshot - first checks whether the suites are out of date, then runs them through a Paseo test agent and reports. User-invoked only.
argument-hint: "[suites | area, e.g. rail, ui, all]"
disable-model-invocation: true
allowed-tools: Bash(tests/snapshot.sh), Bash(git log *), Bash(godot --headless --path . --quit)
---

# /test $ARGUMENTS

Tests are optional in this project: the normal check is the import check plus the user's playtest, and the suites
are allowed to fall behind the game. This skill runs only because the user typed `/test`. Suites or area asked
for: `$ARGUMENTS` (empty = pick from the suite table in `references/reference.md` for what changed since the last
commit, and say which).
Every phase ends at a **STOP** where you wait for the user.

## 1. Are the suites out of date? (always first)

Start one read-only agent (a background fork, or a Paseo agent labelled `test`, mode `auto`) that changes nothing.
Why: the suites are allowed to lag behind the game, and a run on stale tests mostly reports stale tests, not bugs;
knowing that first lets the user decide whether a run is worth it.
It reports, per suite in scope:
- **Since when:** the last commit touching `tests/` (`git log -1 -- tests/`), and what changed in `scripts/` and
  `data/` since then (`git log <that>..HEAD --stat -- scripts data`, plus uncommitted changes).
- **Stale checks:** test lines that use config keys, methods, nodes, control names, signals or files that no
  longer exist or changed meaning (grep the tests for names, check them against `scripts/` and `data/`). Read the
  "(vX.Y.Z note)" rows in IMPLEMENTATION.md's test table: they list known stale spots.
- **Missing coverage:** features added since the last test update that no suite checks.
- A verdict per suite: up to date / stale (lines + why) / missing coverage, and a recommendation.

Present it short. **STOP** and let the user choose:
- **Update the tests first:** plan the test changes (files, checks to fix, coverage to add) as in CLAUDE.md
  steps 1-2, STOP for explicit approval, have a fork (Opus, medium) edit `tests/` (`test_util.gd` and
  `test_input.gd` have one owner at a time), import check, a WORK.md entry, then go to 2.
- **Run as is:** go to 2; known-stale failures get labelled "stale test" in the report.
- **Cancel.**

Never edit or run the suites before this choice: tests are optional in this project and the user decides.

## 2. Snapshot and run

Tests never run in the working copy (the user may be editing it; each run is kept as a record).
1. From the project root run `tests/snapshot.sh`. It prints the run folder
   `test-subagent/<date>_<time>_<git hash>[-dirty]/`: `project/` (a copy of the project as it is now, minus `.git/`,
   `test-subagent/` and `*.swp`, its own git repo with a commit tagged `snapshot` as the fix baseline) and `results/`
   (`VERSION.txt` with the git hash and uncommitted files; later the logs, `shots/`, `REPORT.md`, `fixes.patch`).
   It keeps only the 5 newest runs.
2. `create_workspace` with `isolation: "local"`, `path: <run>/project`, title `test <run name>`, `metadata: {run,
   suites}`. Then `create_agent` in it (label `test`, mode `auto`, `notifyOnFinish: true`) with the run path, the
   suites, the stale list from phase 1, and `tests/TEST_BRIEF.md` **word for word** (it already holds the rules the
   agent needs; paraphrasing drops some). Tell the user it's running and
   they can keep working; wait for the notification, don't poll. Without Paseo, use a background fork.

`test-subagent/` is git-ignored and has a `.gdignore` so Godot never imports the copies (duplicate `class_name`s
would break the project). **Don't remove that file.** Never edit a run folder by hand, and never run Godot inside
`test-subagent/` without `--path <run>/project`.

## 3. Report back

Read `results/fixes.patch` and recount the logs yourself. The test agent can't write report files: after checking
its final message, save it to `results/REPORT.md`. Tell the user:
- pass/fail per suite, each failure labelled **real bug**, **stale test** or **flaky**
- the changes needed: cause, fix, files, game fix or test fix
- what's unfixed or needs a decision
- which fixes touch files changed in the working copy since the snapshot (compare `VERSION.txt` with `git status`)

Then `archive_workspace` the run's workspace (the folder stays on disk). **STOP.**

## 4. Apply only with approval

Fixes touch the user's working copy, so apply them only after an explicit yes: `git apply --3way
<run>/results/fixes.patch`, resolve conflicts with the user's newer edits by hand, add a WORK.md entry.


## Reference

`references/reference.md` holds the suite commands, the "which suites for which change" table, the agent roles and
how to write tests. Read it when picking suites (none were given), briefing the test agent, or writing or updating
tests; skip it otherwise.
