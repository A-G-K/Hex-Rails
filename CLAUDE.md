# Hex Rails: project instructions for Claude

Real-time 2D rail tycoon on a pointy-top hex map. Godot **4.7.2** (`godot`), GDScript only.
Lay track, build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a rising tax every 4-minute "year".

## Docs

| File | Role | Edit? |
|---|---|---|
| `IMPLEMENTATION.md` | Design and architecture spec: scenes, scripts, flows, tests. Source of truth. Accurate as of 2026-12-08. | Yes, but **only in step 3** of the change process below, to keep it in sync with the code. |
| `WORK.md` | Log of work done and details not covered by IMPLEMENTATION.md. | Yes, in step 3: **record every change**, however small (features, bug fixes, visual tweaks, tuning values, test-only and doc-only changes), as a dated section. |
| `CLAUDE.md` | This file. | Yes, when layout or workflow changes. |

The global `~/.claude/CLAUDE.md` says "never modify IMPLEMENTATION.md". **In this project, the
process below overrides that:** update IMPLEMENTATION.md in step 3 whenever a change adds, removes,
renames or moves a scene, script, system, test or behaviour it describes.

## Process for making changes

Follow these steps for every change request, in this order.

1. **Plan first.** Before changing anything, write a plan from what was asked:
   - what needs to be done
   - what will be done: files and layers touched, config keys, IMPLEMENTATION.md and WORK.md updates,
     and new tests

   Read `IMPLEMENTATION.md`, `WORK.md` and the affected code first, so the plan is accurate.
   **Draft the plan in a forked subagent** (`Agent`, `subagent_type: "fork"`, background) that reads the docs
   and code and returns the plan. The main agent stays free to talk with the user; if another request
   arrives meanwhile, it starts a separate planning fork for it. The main agent checks each draft before
   presenting it.
   **Skip the plan only** when the request says so in words like "do this right now" or "do this without
   plan". In that case, go straight to step 2 without waiting for confirmation.
2. **Execute only after explicit approval.** Start once the user replies with words like "proceed",
   "go ahead", "continue" or "yes". Anything else, such as questions, comments or a changed request,
   means revise the plan and ask for confirmation again.
   - **Always do the work in forked subagents** (`Agent`, `subagent_type: "fork"`, which run in the
     background): one fork for a small task, or one per layer or feature when it splits (see "Parallel agents").
     Give each one the approved plan, its own files, and the "Rules" section. The shared-file ownership and
     non-overlap rules in "Parallel agents" still apply.
   - Implement in the right place (see "Rules"). Finish with the import check
     (`godot --headless --path . --quit`) so parse errors are caught. This is a parse check, not a test run.
3. **Update the docs.** Update `IMPLEMENTATION.md` (Scripts table, node tree, flows, config description,
   test table) and `WORK.md` (what was done, plus notable details IMPLEMENTATION.md doesn't cover). Also update
   this file if layout or workflow changed.
   **Every change gets a WORK.md entry, with no exceptions.** Record what changed and why, the files touched,
   any values changed (old → new), anything IMPLEMENTATION.md doesn't cover, and the tests added. If a change
   turns out to need no IMPLEMENTATION.md update, it still gets a WORK.md entry.
4. **Add tests for the new features**, where it makes sense: logic in the matching headless suite, anything
   the player clicks or sees in `tests/test_input.gd`. Pure refactors or doc-only changes may need none;
   say so.
5. **Ask if there are any modifications required, and if its okay then ask for a git commit**
6. **Ask before running tests.** Don't run the test suites on your own. Ask whether the user wants to run the
   tests, both the existing ones and any new ones, **now or later**. List the suites you'd run (see
   "Verify"). If they say now, run them **in a snapshot through a background test subagent** (see "Testing in
   snapshots"), so the user can keep editing. When it finishes, report the exact results and the changes that
   need to be made, then ask before applying any of them.

## Layout

```
data/config.json     every tunable number + the resource list (read by Config)
scenes/main.tscn     single Node2D -> scripts/main.gd; everything else is built in code
scripts/
  main.gd            composition root, game loop, ALL player actions
  core/              config, game_data, hex, sfx           (pure static helpers)
  world/             world_map, world_gen, town, town_label
  rail/              track_network (+ track_bob.gdshader), track_tile, track_sign, station, train, train_views, cargo, logistics
  economy/           economy
  ui/                hud, ui_kit, tool_icon, speed_bar, train_panel, cargo_list, pick_banner, route_cargo_dialog, cargo_icon_toggle, train_list, tool_cursor, station_panel, finance_panel, finance_chart, year_dialog, new_towns_dialog
  input/             build_controller, build_ghost (+ hologram.gdshader), camera_rig
  fx/                fx_layer, screen_bob (+ screen_bob.gdshader)
tests/               SceneTree tests + test_util.gd helpers + bot.gd scripted player + snapshot.sh
assets/              Kenney CC0 art/sound; licences in assets/licenses/
test-subagent/       test runs on frozen copies of the project (git-ignored, .gdignore'd; last 5 kept)
builds/              exported games, e.g. builds/windows/HexRails.exe (git-ignored, .gdignore'd)
export_presets.cfg   export presets ("Windows Desktop")
```

It's a git repo: commit only when the user agrees (step 5 of the process). `.godot/` is the import cache; never edit it.
The per-script responsibilities are in IMPLEMENTATION.md's Scripts table.

## Architecture essentials

- **Build order** in `main.gd::_ready` (later = drawn on top): WorldMap → TrackNetwork → station,
  label and train layers → BuildController (child BuildGhost) → FxLayer → CameraRig → Sfx →
  ScreenBob (CanvasLayer 1) → Hud (CanvasLayer 2). ScreenBob distorts everything below layer 2, so the UI
  stays still. `Economy`, `Logistics` and `Town` are `RefCounted`.
- **All player actions are methods on `main.gd`** (`place_track`, `place_station`, `place_train`,
  `place_sign`, `bulldoze`, `add_stop`, `remove_stop`, `cycle_stop_mode`, `toggle_stop_resource`,
  `sell_train`, `focus_train`, selection, `toggle_finances`, `continue_after_year`, `close_new_towns`, `cycle_speed`, `restart`). Input, panels, the bot and
  the tests all call them. Never put game rules in UI or input code.
- **Untyped back-references to Main** (`Train.world`, `BuildController.main`, `Hud.main`, `TrainPanel.main`,
  `StationPanel.main`) are not checked at parse time. Renaming a Main member fails only at runtime,
  so grep `scripts/` and `tests/` before renaming anything.
- **Per frame:**
  - `Main._process` ticks towns, refreshes labels every 0.5 s, advances the economy and ends the year, then
    updates the HUD and refreshes the info panel every 0.25 s.
  - Each `Train` re-plans with `network.find_path` at every tile, so track and sign edits apply immediately.
  - TrackNetwork sends the track bob shader every train's `car_points()` (via the `train_points` Callable
    Main injects) and the spring-back wakes. The rails sag in a shader; there is no per-tile bob any more.
- **Game speed:** anything that simulates (town ticks, economy and year clock, trains) must use
  `main.sim_delta(delta)` (0 while paused, ×2, ×4). Camera, input, UI and effects use real `delta`. Don't use
  `Engine.time_scale` (the tests' `U.run_until` sets it) or tree pause (the year dialog uses it) for game speed.
- **Train path:** trains go anchor → shared edge midpoint → next anchor (`network.anchor(c)`, `TrackNetwork.edge_mid`),
  not centre to centre, because chord tiles (two links 120° apart) are drawn straight between edge midpoints.
  Stations, signs and the hover outline stay at `Hex.center`.
- **Train pictures:** `TrainViews` bakes the 3D models in `assets/trains/models/` into 24 direction frames at
  start-up (in memory). Set a train sprite's art with `Train.set_art` and turn it with `Train.face`; never set
  its `texture` or `flip_h` directly. Headless there's no renderer, so tests there see the 2D fallback (mirror
  rule); 3D frames are only checked in `test_input`. A new train or carriage sprite needs a `.glb` of the
  same name in `assets/trains/models/`.
- **Year end** pauses the tree. Only `PROCESS_MODE_ALWAYS` nodes (`Sfx`, `YearDialog`, `NewTownsDialog`, `ScreenBob`) run while paused.
- **Signals:**
  - `Town.changed` → TownLabel
  - `Town.grew` → WorldMap (adds buildings where `is_tile_free`) and Main (toast, sound)
  - `CameraRig.zoom_changed` → Main

  Everything else is a direct call.
- **Data model:**
  - Cells are `Vector2i` in odd-r offset coordinates. Use `Hex.*`; direction order is E, NE, NW, W, SW, SE,
    and the opposite direction is `(d+3)%6`.
  - A resource is its **index** in the config `resources` array.
  - A cargo lot is `{res, n, origin}`, always handled through `Cargo.*`. `origin` drives the distance bonus
    across interchanges.
  - A train stop is `{station, mode STOP|PASS, pickup:{res:true}, dropoff:{res:true}}`. Read it via
    `train.stop_resources(i, Train.PICKUP|DROPOFF)` (PASS stops' lists are active too).
  - Track mutations must go through `TrackNetwork._touch()`, which invalidates the path cache.
  - Money only moves through `Economy.spend/refund/earn/pay_year_end`, which keeps stats and the graph
    consistent. `test_all` checks this every frame.

## Rules

1. **Gameplay numbers go in `data/config.json`**, read with `Config.num/integer/value("a.b")`. Add the key
   before reading it, because a missing key errors and returns `null`. Don't copy the pre-existing hard-coded values:
   town random ranges, `world_gen.gd` constants, `CameraRig` pan and zoom, `Train.CARRIAGE_GAP`.
2. **Code goes in the folder for its layer:**
   - map and towns in `world/`
   - anything on track in `rail/`
   - money in `economy/`
   - screen UI in `ui/`
   - mouse and keyboard in `input/`

   New scripts get a `class_name` and a `##` doc comment.
3. **UI is built in code with `UiKit`**, and world visuals use `_draw()`. Panels implement `refresh() -> bool`
   (`false` makes Main deselect). Defer rebuilds (`call_deferred`) when a panel's own button triggers them.
   - Every font size goes through `UiKit.size(n)` (design size + `TEXT_BOOST` 6), in the UI and on the map.
     `UiKit.label/title/section/hint` already do it; `add_theme_font_size_override` and `draw_string` calls
     must wrap their number. Check new text in screenshots: bigger text needs room.
   - Every hand-set gap, separation or margin goes through `UiKit.gap(n)` (adds `UiKit.PAD`, 4 px); the Hud's
     `UiKit.theme()` already pads buttons, boxes and tooltips. Tooltip text goes through `UiKit.tip()`.
   - Calls to action use `UiKit.big_button`. Pick up is always `UiKit.PICKUP_COLOR` (green), drop off
     `UiKit.DROPOFF_COLOR` (orange).
   - Never `load()` a texture inside `_draw()` or a draw callback and keep it only in a local: draw calls
     hold no reference, so the texture is freed and renders as a flat white box. Keep it in a member or const.
   - Shaders are `.gdshader` files next to the script that preloads them, with their look exposed as uniforms.
4. **Don't rename these control names without updating `test_input.gd`:** `FinancesButton`, `CloseFinances`,
   `AddStop`, `OpenSetup` (temporary), `TrainList`, `TrainListToggle`, `TrainRow<n>`, `CancelPickBanner`, `SetupAddStop`, `SetupDone`, `SetupRow<i>`, `Sell`, `Mode<i>`, `Cargo<i>`, `Delete<i>`, `<pickup|dropoff>_<stop>_<res>`,
   `DialogButton`, `NewTownsOK`, `ControlsHelp`, the toolbar buttons `Tool_<Name>` (from `Hud.tool_button_name`; they have no text), and the
   speed buttons `Speed0`, `Speed1`, `Speed2`, `Speed4` (from `SpeedBar.button_name`; `Speed0` is pause).
5. **Assets are Kenney CC0.** Add the licence to `assets/licenses/`, then run the import check to generate `.import` files.
6. **Maps are random** (`randomize()`, no seed). Tests must search for suitable sites (`U.find_trade_route`,
   `U.straight_land`, `U.find_ring`), never use fixed cells.
7. **Never generate art, images or other media.** Only write text and code. Don't create, paint, synthesise,
   edit or convert image, sprite, icon, texture, model, audio or font files. Use the existing assets in `assets/`,
   or draw with code (`_draw()`, shaders). (Test screenshots and contact sheets used for checking are not art.)
   - **Downloading existing assets is allowed, unmodified, but only after the user approves it.** For example,
     a Kenney pack from kenney.nl. First tell the user what you want to download, from where and why, then wait
     for an explicit yes. Telling them isn't enough. After approval, download into the scratchpad first, look at it, then copy only the files you need into `assets/` byte for byte (no
     resizing, recolouring, re-exporting or renaming inside the files). Add the pack's licence to
     `assets/licenses/` (rule 5), list the files in WORK.md, and run the import check.
   - If a feature needs art that doesn't exist anywhere to download, say so and ask the user.

## Verify

Run these when the user agrees in step 6 of the process, inside a snapshot (see "Testing in snapshots"):
replace `--path .` with `--path <run>/project`, and send each suite's output to `<run>/results/<suite>.log`.
Use the table below to pick the suites. The commands are shown for the working copy.

```bash
godot --headless --path . --quit                                   # import / parse check
godot --headless --fixed-fps 60 --path . -s tests/test_game.gd     # config, hex, generation, tax/upkeep, growth
godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd     # track, signs, routes, cargo, interchange, passing
godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd     # invalid actions, route edits, bulldoze, year end
godot --headless --fixed-fps 60 --path . -s tests/test_all.gd      # bot plays 3 years, per-frame invariants (~10 s)

# Real input + screenshots: look at the PNGs afterwards
SHOT=<run>/results/shots xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . \
  --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd    # same for tests/test_all.gd

BOT=greedy YEARS=8 godot --headless --fixed-fps 60 --path . -s tests/playtest.gd  # balance; BOT=greedy|steady|one|idle
```

`ERROR: N resources still in use at exit` is shutdown noise, not a failure. Xvfb and Pillow are not installed
by default; see "Container setup" in the global CLAUDE.md, and `mkdir -p` the `SHOT` directory first.

| Changed | Must run | Also |
|---|---|---|
| `core/`, `config.json` | `test_game` | all headless suites |
| `world/` | `test_game` | `test_edge`, `test_all` |
| `rail/` | `test_rail`, `test_edge` | `test_all` |
| `economy/` | `test_game`, `test_edge` | `test_all` |
| `ui/`, `input/`, `fx/` | `test_input` under Xvfb + screenshots | `test_edge` |
| `main.gd` | everything | |
| balance numbers | `playtest.gd` (several `BOT` styles) | `test_all` |

**Writing tests:**
- Use `extends SceneTree`, `const U := preload("res://tests/test_util.gd")`, then `main = U.start_game(self)`
  and `await process_frame` (always, before touching `main`: Main's `_ready` runs only once the main loop starts). `start_game` starts the year clock (pass `clock_waits = true` as its third argument to keep the real wait-for-first-train start) and fills the map up to `map.town_count` towns (the real game starts with 3
  and adds more each year); use `U.start_game(self, 0)` to test the real start.
- Check with `U.check(cond, "msg")` and end with `U.finish(self)`.
- Set `main.economy.money = 1000000` and `main.economy.year_time = -1.0e6` to keep the year dialog away.
- Advance time with `await U.run_until(self, func(): return cond, max_frames)`.
- In input tests, use `click_cell`, `click_button`, `key`, `mouse_move` and `shot(label)`.
- Add new test files to IMPLEMENTATION.md's test table and to WORK.md.

## Recipes

- **New tunable:** add a key to `config.json` (with `_notes` if unclear) → read it via `Config` → add it to
  `test_game.gd::_config_checks` if it's essential.
- **New resource:** append to `resources` (`id, name, tier, rarity, price, production_per_minute, icon, tint`)
  → put the icon in `assets/icons/` → run the import check. `test_game` checks that icons exist and that tier prices rise.
- **New player action:** a method on `main.gd` with this shape:
  1. validate; on failure, `hud.toast` + `sfx.play("error")`
  2. `try_spend(cost, where)`
  3. mutate state
  4. play the sound
  5. call `_after_route_change()` if routes changed

  Then wire it from input or a panel, test it headlessly by calling it directly, and add an input test.
- **New build tool:** update all of these:
  - the `BuildController.Tool` enum (same order as `Hud.TOOL_NAMES`)
  - the key in `_unhandled_input` (keys call `toggle_tool`; number = enum value, since `Tool.SELECT` = 0 is the
    no-tool state with no button)
  - `_on_press`, `_hover_valid` and the overlay text in `_draw`
  - `Hud.TOOL_NAMES` and `tool_hint`, and the icon in `ToolIcon` (texture loaded in `_init`, drawn in `_draw`)
  - a `BuildGhost.Kind` and its case in `update_for` / `_draw_shape` (the hologram preview)
  - the action in `main.gd`
  - a `test_input` step
- **New info panel:** a `VBoxContainer` in `ui/` built with `UiKit`, with `refresh() -> bool`, shown via
  `hud.show_info(...)`. Check its top-right placement in screenshots.
- **Cargo rules:** they live entirely in `Logistics.handle_stop`, in the order drop off → stash unwanted → pick up. Unsold drop-offs go into the station's storage (up to the cap) at every station. STOP stops run it on arrival and wait; PASS stops run it instantly as the train passes, without stopping.
  Behaviour is pinned by `test_rail` (`_drop_semantics_checks`, `_interchange_checks`) and `test_edge`.

## Parallel agents

| Agent | Owns | Tests |
|---|---|---|
| World/economy | `scripts/world/`, `scripts/economy/`, `core/game_data.gd` | `test_game` |
| Rail | `scripts/rail/` | `test_rail`, `test_edge` |
| UI/input | `scripts/ui/`, `scripts/input/`, `scripts/fx/` | `test_input` + screenshots |
| QA/balance | runs tests and `playtest.gd` in a snapshot via `tests/snapshot.sh`; doesn't edit the working copy | all |
| Test subagent | one snapshot run folder in `test-subagent/`; may fix bugs there only (see "Test subagent brief") | the suites it's given |

Each of these shared files gets **one owner at a time**: `main.gd`, `config.json`, `test_util.gd`,
`test_input.gd`, `IMPLEMENTATION.md`, `WORK.md`. Use `isolation: "worktree"` or strictly non-overlapping file
sets, because uncommitted work in shared files can't be recovered.

- **Shared files don't block parallel work.** If two tasks need the same shared file (e.g. `test_input.gd`),
  they can still run at the same time: the fork that owns the file edits it; the other fork edits only its
  own files and returns its changes to the shared file as a ready-to-paste snippet, which the main agent
  applies after the owner finishes. A small follow-up request that touches a file a running fork owns is
  sent to that fork (`SendMessage`) instead of starting a second one. Worktrees aren't a fallback while the
  working copy has uncommitted changes, since a worktree starts from the last commit and would miss them.

- Every task is forked (steps 1 and 2). The main agent coordinates and reviews; it doesn't edit game code
  itself.
- Subagents only work on an already-approved plan (step 2). They don't ask the user for confirmation.
- Check a fork's result (read the diff, re-run the import check) before reporting it; don't relay its
  message blindly.
- The main agent does step 3 (docs) itself after the subagents finish, so the doc edits don't collide.
- The main agent also does steps 5 and 6: it asks about modifications and a commit, then about tests.

## Testing in snapshots (`test-subagent/`)

Tests never run in the working copy. The user may be editing it, and each run's copy is kept as a record
to compare against.

1. **Snapshot.** From the project root run `tests/snapshot.sh`. It prints the run folder,
   `test-subagent/<date>_<time>_<git hash>[-dirty]/`, which holds:
   - `project/`: a copy of the project as it is right now, committed or not, minus `.git/`, `test-subagent/`
     and `*.swp`. The copy is its own small git repo with a commit tagged `snapshot`, the baseline for fixes.
   - `results/`: `VERSION.txt` (git hash, uncommitted files), and later the logs, `shots/`, `REPORT.md` and
     `fixes.patch`.

   It then deletes all but the **5 newest** runs.
2. **Test.** Start one test subagent in the background (`Agent`, `run_in_background`) with the run path, the
   suites to run (from the Verify table) and the brief below, word for word. Tell the user it's running and that
   they can keep working.
3. **Report back.** When it finishes, read `results/fixes.patch` and recount the logs yourself; don't relay
   the subagent's message blindly. Subagents here can't write report files, so the report arrives as the
   subagent's final message: after checking it, the main agent saves it to `results/REPORT.md`. Tell the user:
   - pass/fail per suite
   - **the changes that need to be made**: for each one the cause, the fix, the files, and game fix or test fix
   - what's unfixed or needs a decision
   - which fixes touch files changed in the working copy since the snapshot (compare with `VERSION.txt` and
     `git status`)
4. **Apply only with approval.** Applying fixes is a change like any other: ask first. Then
   `git apply --3way <run>/results/fixes.patch` in the working copy, resolving conflicts with the user's newer
   edits by hand, and add a WORK.md entry.

Rules for the folder:
- `test-subagent/` is in `.gitignore`. It has a `.gdignore` so Godot never imports the copies into the real
  project: duplicate `class_name`s would break it. Don't remove that file.
- Never edit a run folder by hand, and never run Godot from inside `test-subagent/` without `--path <run>/project`.

### Test subagent brief

Give this to the test subagent word for word, with the run path and the suites to run.

> **Goal:** find out whether this snapshot of Hex Rails works, and fix what doesn't, without touching anything
> outside your run folder.
>
> 1. **Stay in your run folder.** Work only in `test-subagent/<run>/`. Never read from or write to the working
>    copy, since it may be changing under you. Use `--path <run>/project` for every Godot command. Read
>    `<run>/project/CLAUDE.md` (Rules, Verify) and `<run>/project/IMPLEMENTATION.md` first.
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

## Building

Export the Windows game (one self-contained .exe, the game data embedded):

```bash
godot --headless --path . --export-release "Windows Desktop" builds/windows/HexRails.exe
```

- Needs the Godot 4.7.2 export templates in `~/.local/share/godot/export_templates/4.7.2.stable/`
  (from the official `Godot_v4.7.2-stable_export_templates.tpz` on the Godot GitHub releases page; only
  `version.txt` and `windows_*_x86_64*.exe` are needed). They're outside `/workspace`, so they're lost when
  the container is rebuilt; ask before downloading them again (about 1.3 GB).
- The preset includes `*.json` (for `data/config.json`) and excludes `tests/*`.
- From Linux the .exe keeps Godot's default icon and version info (`application/modify_resources=false`;
  changing them needs rcedit on Windows).
- Quick check without Windows: `godot --headless --main-pack builds/windows/HexRails.exe --quit-after 300`.

## Known drift (as of 2026-12-08)

Fix these in IMPLEMENTATION.md during step 3 of a change that touches the related area.

- `project.godot` has feature tag `"4.4"` but the engine is 4.7.2. It's harmless; leave it.
- (The undocumented-helper items, `Main.try_spend`/`give_refund`/`_refund_of`, `WorldMap.is_tile_free`,
  `WorldMap.clear_forest` and `BuildController.add_drag_cost`/`flush_drag_cost`, are now in IMPLEMENTATION.md.)
