# Test subagent brief

Used by the `/test` skill (`.claude/skills/test/SKILL.md`).

Give this to the test subagent word for word, with the run path and the suites to run.

> **Goal:** find out whether this snapshot of Hex Rails works, and fix what doesn't, without touching anything
> outside your run folder.
>
> 1. **Stay in your run folder.** Work only in `test-subagent/<run>/`. Never read from or write to the working
>    copy, since it may be changing under you. Use `--path <run>/project` for every Godot command. Read
>    `<run>/project/CLAUDE.md` (Rules), `<run>/project/.claude/skills/test/references/reference.md` and
>    `<run>/project/IMPLEMENTATION.md` first.
> 2. **Run and record.** Run the import check, then each suite you were given. Save each full output to
>    `results/<suite>.log` and screenshots to `results/shots/` (`SHOT=<run>/results/shots`). A suite passes only
>    if it prints no `FAIL:` lines and no script errors. `resources still in use at exit` doesn't count.
> 3. **Look at every screenshot.** Check for things tests miss: overlapping or off-screen UI, missing or white-box
>    textures, wrong highlights, unreadable text, holograms in the wrong place.
> 4. **Find the cause before fixing.** For each failure, find the cause in the code. Don't guess from the symptom.
> 5. **Fix only what's broken.** Make the smallest fix that follows the CLAUDE.md **Rules**: the layer folders,
>    config for gameplay numbers, actions on `main.gd`, no generated art. No refactors, no new features, no
>    balance changes, no style clean-up.
> 6. **Don't weaken tests.** Never change a test just to make it pass. If a test itself is wrong (for example a
>    fixed cell, a timing assumption, or a stale name), you may fix it, but mark it **"test fix"** and say why the
>    test was wrong rather than the game.
> 7. **Re-verify each fix.** Re-run the affected suites after each fix. Keep the logs from before and after
>    (`<suite>.log`, `<suite>.after-fix.log`).
> 8. **Know when to stop.** If something can't be fixed within the rules in about 3 attempts, or the fix would be
>    a design decision, leave it unfixed and describe it under "Needs a decision".
> 9. **Hand back.** Write `results/fixes.patch` (`git -C <run>/project add -A && git -C <run>/project diff
>    --cached snapshot > <run>/results/fixes.patch`; empty if nothing was fixed). Then give the report as your
>    final message (the main agent saves it as `results/REPORT.md`; try writing it yourself first), containing:
>    - the version: git hash, and whether there were uncommitted changes
>    - the suites run, with pass/fail counts before and after fixes
>    - each problem: symptom, the evidence (a log line or screenshot), the cause, the fix, the files touched,
>      and whether it's a game fix or a test fix
>    - unfixed problems and "Needs a decision" items
>    - screenshot notes
>    - the exact commands used
>
>    End with the patch path.

