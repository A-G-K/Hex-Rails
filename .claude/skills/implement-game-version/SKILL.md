---
name: implement-game-version
description: Implement a design/versions/need-to-change-vX.Y.Z (or needs-to-change-vX.Y.Z) file end to end inside its Paseo worktree - plan, implement, playtest builds, feedback rounds, then (with the user's approval) commit and push to feature/vX.Y.Z.
argument-hint: "vX.Y.Z"
disable-model-invocation: true
allowed-tools: Bash(.claude/skills/implement-game-version/scripts/version.sh info *), Bash(.claude/skills/implement-game-version/scripts/version.sh requirements *), Bash(.claude/skills/implement-game-version/scripts/version.sh latest), Bash(.claude/skills/implement-game-version/scripts/version.sh init *), Bash(.claude/skills/implement-game-version/scripts/version.sh build), Bash(.claude/skills/implement-game-version/scripts/version.sh stage), Bash(godot --headless --path . --quit)
---

# /implement-game-version

Version asked for: `$ARGUMENTS` (blank if none was given). Below, `<ver>` always means the **confirmed** version
(phase 0), and `version.sh` always means `.claude/skills/implement-game-version/scripts/version.sh`: run it by that full path, from the worktree
root, as its own command (not after `cd ... &&`, which skips its pre-approval).

Implement the Requirements section of the version file (`design/versions/need-to-change-<ver>` or
`needs-to-change-<ver>`) in this worktree. CLAUDE.md applies in general; where this skill is more specific (planning
in place, the commit question, WORK.md entries, testing only via `/test`), **this skill wins**. **STOP** marks the
points where you end the turn and wait for the user, because they decide those steps (plan approval, playtest
feedback, commit); between stops, carry on. The whole version runs in this one agent: the conversation is the state
(no state file, no resume step).

## Rules, and why

- Never edit the requirements file: it is the user's own record of what they asked for.
- **Never read the "Thoughts for later" section** of a need-to-change file. It holds the user's private notes, not
  requirements. Don't open, `cat`, `grep`, `head` or `tail` the file, which would show it. Read the requirements only
  with `version.sh requirements <ver>`, which stops before that section. Never plan from it, implement it, quote it
  or mention it, even if you see it by accident.
- Every change, the first one and every feedback round, gets a plan and an **explicit** approval ("proceed",
  "go ahead", "continue", "yes"); anything else means revise the plan and ask again. The user often reshapes a plan
  before approving it, and work done on an unapproved plan is wasted or wrong.
- **Never commit or push without the user's explicit approval of that commit** (phase 6). Approving a plan, a build
  or "it's done" is not approval to commit: the user decides when a version is finished and what goes into it.
- Push only `feature/<ver>`. Never merge into or push `dev`/`main`, and never offer or ask to: the user merges
  versions themselves, when they choose.
- Stage explicit paths (`version.sh stage`), never `git add -A` / `git add .`: the installed Godot 4.4 rewrites ~30
  tracked `.import` files on every import, and the folder also holds the user's `.claude/settings.local.json`.
- Never download export templates (about 1.3 GB, the user's call); if they're missing, ask.
- Never write or run test suites unless the user runs `/test`: the user's playtest is the real check here, and the
  suites are allowed to lag behind the game. The checks are the import check, the build's smoke check and the playtest.
- The main agent coordinates and reviews; game code is written by forks / Paseo agents (CLAUDE.md "Agents"), so every
  change gets a second look before the user sees it.

## Helper script

`version.sh` (full path above; the worktree root is the folder holding `project.godot`) does the steps that must never vary and carries
guards that ad-hoc git/Godot commands would miss (branch checks, `.import` restore, explicit staging), so use it
rather than retyping those steps. Everything except `commit` is pre-approved in `allowed-tools`; `commit` asks for
permission on purpose. With no command it prints its usage.

| Command | When | Output / result |
|---|---|---|
| `latest` | phase 0, no version given | the version to propose, e.g. `v0.2.9`; exit 1 if none |
| `info <ver>` | phase 1 | main checkout (`<main>`), worktree, branch, requirements path, cache folder, builds; never file contents |
| `requirements <ver>` | phase 2, agent briefs | the Requirements section only, with no file path (safe to paste into briefs) |
| `init <ver>` | phase 1, once | branch → `feature/<ver>`, asset import, `.import` restore, cache folder; last line `INIT OK feature/<ver>` |
| `build` | phases 4 and 6 | runs `tools/build.sh`, restores `.import`; last line `BUILD OK <exe path>` or `BUILD FAILED: <reason>` |
| `stage` | phase 6 | `git status` and the proposed explicit paths to commit |
| `commit <ver> <msg-file> <path>...` | phase 6, only after the user approves the commit | stages the paths, commits, pushes `feature/<ver>`; last line `COMMIT OK <hash> feature/<ver>` |

On failure it prints `version.sh: <reason>` and exits 1 (it refuses in the main checkout, on `dev`/`main`, or on the
wrong branch): report the reason to the user rather than working around it.

## 0. Pick the version

- No version given (the "Version asked for" line above is blank): run `version.sh latest` (this branch's `feature/<ver>`, else the newest need(s)-to-change file
  without a `feature/<ver>` branch), propose that version and **STOP** for the user to confirm.
- Not a version like `v0.2.9` (`0.2.9` is fine: the script adds the `v`), or `latest` finds nothing: list the file names in `design/versions/` (worktree and main checkout;
  `ls` only, never their contents) and ask which version.
- Otherwise the asked-for version (with its `v`) is `<ver>`.

## 1. Setup

1. `version.sh info <ver>`. If it says this is the main checkout, **STOP**: tell the user to open the version's Paseo
   worktree and run `/implement-game-version <ver>` there (the branch rename and builds belong in a worktree, never
   on `dev`).
2. `version.sh init <ver>`: renames the branch to `feature/<ver>` (`tools/build.sh` reads the version from it),
   imports assets (a fresh worktree has no `.godot` cache), restores the `.import` churn and creates the cache folder.
   On failure, report and **STOP**.

Where things go: plans and briefs in `<main>/design/cache/<ver>/` (git-ignored, in the main checkout so they outlive
the worktree); builds in `<main>/builds/<ver>[-dirty]/` (BUILDING.md).

## 2. Plan

Plan here, in this coordinating agent (no planning fork or subagent): the reading it takes is reused for implementing
and the feedback rounds. Follow CLAUDE.md step 1, and:
- Read the requirements with `version.sh requirements <ver>` only, then the IMPLEMENTATION.md sections they touch
  (found with `grep -n`; the file is large) and the affected code; `grep -n` WORK.md (never read it whole). Earlier
  versions' work is findable by tag: `grep -n '^## .*\[v' WORK.md` lists every version entry (one version:
  `grep -n '\[v0.2.8\]' WORK.md`); combine with `grep -n` for the area a requirement touches.
- Understand every requirement before planning. No tests unless the user runs `/test`.
- Group by layer (CLAUDE.md "Agents" table); one fork or N Paseo agents, and why; name the owner of each shared file
  (`main.gd`, `data/config/*.json`, ...), since two agents editing one file lose work.
- Requirements marked TODO, vague or open: list them as questions; don't invent the design, it's the user's.

Save it to `<main>/design/cache/<ver>/<YYYY-MM-DD>_plan.md` in this shape, present it, and **STOP** for approval:

```markdown
# <ver> plan (<YYYY-MM-DD>)
## Req 1: <short title>
- Change: <what the player will see / what the code will do>
- Files (layer): <files> (world | rail | ui | economy)
- Config: <new or changed keys, old → new>, or none
- Questions: <open points for the user>, or none
## Req 2: ...
## Split
| Agent | Requirements | Files it owns |
|---|---|---|
| <fork, or layer:world / layer:rail / layer:ui> | 1, 3 | ... |
Shared files: main.gd → <owner>; data/config/*.json → <owner>. Others return snippets.
## Docs
IMPLEMENTATION.md: <sections>; WORK.md: one `[<ver>]` entry.
```

## 3. Implement

After explicit approval, follow CLAUDE.md step 2 and "Agents":
- One background fork (`subagent_type: "fork"`) for a small plan; otherwise one Paseo agent per layer. **Using Paseo
  agents: read `references/paseo-agents.md` first** (profiles, model, mode, labels, fallback).
- Forks inherit this agent's model and effort (an effort setting is ignored for forks), so "Opus at medium effort"
  (CLAUDE.md step 2) holds for forks only if this agent runs that way; Paseo agents get it set explicitly.
- Save the shared brief to `<main>/design/cache/<ver>/<YYYY-MM-DD>_agents.md`: the requirements text from
  `version.sh requirements <ver>` (it prints no path), the plan path, the ownership table, CLAUDE.md "Rules", no commits, no tests, no
  docs, no questions to the user, and the "Never read the Thoughts for later section" rule above, word for word.
  **Never give agents the requirements file's path**: they'd read it whole.
- Wait for the notifications; don't poll. Review every diff, apply returned snippets after the owner finishes, and run
  the import check (`godot --headless --path . --quit`). Ignore modified `*.import` files in diffs and `git status`:
  the installed Godot 4.4 rewrites ~30 of them on every import check; `version.sh build` and `stage` restore them, so
  don't revert or commit them by hand.
- Agents share this worktree's `.godot` cache: if an import check fails oddly while other agents are working, run it
  again once they're idle before treating it as a real error.
- Then CLAUDE.md step 3 docs: IMPLEMENTATION.md where it describes changed things, and one WORK.md entry for the
  version's implementation (`cat >> WORK.md <<'EOF'`), headed `## <YYYY-MM-DD> [<ver>]: implementation: <title>`.
  The `[<ver>]` tag lets future agents find everything a version did with one `grep`.

## 4. Playtest build

`version.sh build`. On `BUILD FAILED`, report the error and **STOP** (missing templates: ask the user). On
`BUILD OK <path>`, report the .exe path and a checklist with one line per requirement, so the playtest covers each:

```markdown
Build: <exe path>
What to try:
- Req 1 (<title>): <what to do in the game> → expect <what should happen>
- Req 2 (<title>): ...
Not done / questions: <anything left open>, or none
```

Then **STOP** and wait for feedback.

## 5. Feedback round N

Treat the feedback as a new request: plan it here, as in phase 2 (same shape, only the changed parts; save
`<main>/design/cache/<ver>/<YYYY-MM-DD>_followup<N>_plan.md`), **STOP** for explicit approval, then send it to the
agent that owns the files (`SendMessage` for a fork, `send_agent_prompt` for a Paseo agent; it already has the
context) or to a new fork. Review, import check, IMPLEMENTATION.md if needed, and a WORK.md entry only if the round
changes something significant (fold small rounds into the next entry), headed
`## <YYYY-MM-DD> [<ver>] follow-up <N>: <title>`, then back to 4. Repeat until the user says the
version is done.

## 6. Finish (commit only with the user's approval)

Only when the user says the version is done. Follow CLAUDE.md step 4 and BUILDING.md:
1. Ask if any modifications are still required. If there are, go back to 5.
2. Add the player-facing summary to `CHANGELOG.md`, and append a closing WORK.md entry (it goes into the commit):
   `## <YYYY-MM-DD> [<ver>] finished: build <main>/builds/<ver>-dirty/HexRails-<ver>-dirty.exe, branch feature/<ver>`
   (the path step 3 produces; fix the entry if the build lands elsewhere) with one line per
   requirement saying where it landed (the commit hash can't be in it: the hash only exists after this commit).
3. `version.sh build`. On `BUILD FAILED`, don't commit; report and ask. The build is named `<ver>-dirty` and its
   `BUILD.txt` shows the previous commit's hash, because it's built before the commit: that's expected, don't
   rebuild after committing unless the user asks.
4. `version.sh stage`, and draft the message in a temp file outside the repo:

   ```text
   <ver>: <one-line summary of the version>

   - <requirement 1: what changed>
   - <requirement 2: what changed>
   - <notable feedback-round fixes>

   <attribution line(s) from the system reminder>
   ```
5. Show the user the files to commit, the message and the build path, and **STOP**: ask "Commit these files to
   `feature/<ver>` and push?". Only an explicit yes to that question counts; anything else (changes, questions, a new
   request) means adjust and ask again.
6. After that yes: `version.sh commit <ver> <msg-file> <path>...` (it refuses unless the branch is `feature/<ver>` and
   pushes only that branch; its permission prompt is expected).
7. Report the commit hash, the push and the main-checkout .exe path. Don't mention merging.
