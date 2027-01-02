# /test reference: commands, suites, writing tests

Read when running or writing suites. Loaded on demand from SKILL.md.

Commands (in a snapshot replace `--path .` with `--path <run>/project`; send each suite's output to
`<run>/results/<suite>.log`):

```bash
godot --headless --path . --quit                                   # import / parse check
godot --headless --fixed-fps 60 --path . -s tests/test_game.gd     # config, hex, generation, tax/upkeep, growth
godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd     # track, linking, chords (train checks removed in v0.2.5)
godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd     # invalid actions, route edits, bulldoze, year end
godot --headless --fixed-fps 60 --path . -s tests/test_all.gd      # bot plays 3 years, per-frame invariants (~10 s)
tests/traffic.sh [--path <run>/project] [--out <run>/results/traffic]   # train traffic + routing cases, 48 jobs, ~2.5 min
CASE=R1 godot --headless --path . -s tests/test_traffic.gd          # one traffic case (N8: EDIT=..., N9: EDIT=... PHASE=...)

# Real input + screenshots: look at the PNGs afterwards
SHOT=<run>/results/shots xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . \
  --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd    # same for tests/test_all.gd
```

`ERROR: N resources still in use at exit` is shutdown noise, not a failure. Xvfb and Pillow aren't installed by
default (see "Container setup" in the global CLAUDE.md); `mkdir -p` the `SHOT` directory first.

| Changed | Run | Also |
|---|---|---|
| `core/`, `data/config/*.json` | `test_game` | all headless suites |
| `world/` | `test_game` | `test_edge`, `test_all` |
| `rail/` | `test_rail`, `test_edge`, `traffic.sh` | `test_all` |
| `economy/` | `test_game`, `test_edge` | `test_all` |
| `ui/`, `input/`, `fx/` | `test_input` under Xvfb + screenshots | `test_edge` |
| `main.gd` | everything | |
| balance numbers | `test_all` (no balance bot since v0.2.5) | |

Agents: the test agent (Paseo, label `test`) owns one run folder and may fix bugs there only; a QA/balance agent
(label `playtest`) runs suites in a snapshot and doesn't edit the working copy.

**Writing tests:**
- `extends SceneTree` and `const U := preload("res://tests/test_util.gd")`, then `main = U.start_game(self)` and
  **always** `await process_frame` before touching `main` (Main's `_ready` runs only once the main loop starts).
- `start_game` starts the year clock and fills the map up to `map.town_count` towns (the real game starts with 3).
  Pass `clock_waits = true` as the third argument to keep the real wait-for-first-train start; `U.start_game(self, 0)`
  tests the real start.
- Check with `U.check(cond, "msg")`, end with `U.finish(self)`.
- `main.economy.money = 1000000` and `main.economy.year_time = -1.0e6` keep the year dialog away.
- Advance time with `await U.run_until(self, func(): return cond, max_frames)`.
- Input tests use `click_cell`, `click_button`, `key`, `mouse_move` and `shot(label)`.
- Maps are random: search for sites (`U.find_trade_route`, `U.straight_land`, `U.find_ring`), never fixed cells.
- Add new test files to IMPLEMENTATION.md's test table and to WORK.md.
