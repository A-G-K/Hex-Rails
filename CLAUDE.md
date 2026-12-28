# Hex Rails: project instructions for Claude

Real-time 2D rail tycoon on a pointy-top hex map. Godot **4.7.2** (`godot`), GDScript only.
Lay track, build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a rising tax every 4-minute "year".

## Docs

- `IMPLEMENTATION.md`: the design and architecture spec, and the source of truth (accurate as of 2026-12-08).
  It covers scenes, the node tree and build order, scripts, the per-frame loop, signals, flows and tests.
  Edit it only in step 3 below. This overrides the global "never modify IMPLEMENTATION.md" rule.
- `WORK.md`: a log of the work. **Every change** gets a dated section in step 3, however small.
- `CLAUDE.md`: this file. Update it when the layout or workflow changes.
- `CHANGELOG.md`: player-facing summary per version (detail stays in WORK.md).
- `BUILDING.md` covers exporting the Windows build. `tests/TEST_BRIEF.md` is the test subagent brief.

## Process for making changes

Follow these steps in order for every request. Small implementation tasks run in forked subagents (`Agent`,
`subagent_type: "fork"`, in the background). Parallel layer work, and test or playtest runs, run as Paseo
agents so they show in the Paseo UI; see "Agents and snapshots".

1. **Plan first.** Read `IMPLEMENTATION.md` and the affected code, and search `WORK.md`
   (`grep -n` for the area being changed); never read WORK.md whole (~23k tokens, growing). Then draft a plan
   covering what needs doing and what will be done: the files and layers touched, config keys, doc updates and
   any tests the user asked for. The main agent plans itself; a background planning fork is optional, for big
   plans or when the user wants to keep talking meanwhile (check its draft before presenting it).
   **Skip the plan only** when the request says so ("do this right now", "without plan"). Then go straight to
   step 2 without waiting for confirmation.
2. **Execute only after explicit approval** ("proceed", "go ahead", "continue", "yes"). Anything else, such as a
   question, a comment or a changed request, means revise the plan and ask again.
   - **Implementation always runs on Opus at medium effort**, in a fork or in a Paseo agent (see
     "Paseo agents").
   - Use one fork for a small task. When the work splits by layer or feature, start one Paseo agent per part
     (see "Paseo agents"). Give each the approved plan, its own files and the "Rules" section.
   - Put code in the right place (see "Rules"). Finish with the import check
     (`godot --headless --path . --quit`), which is a parse check, not a test run.
3. **Update the docs** (the main agent does this itself, after the forks finish):
   - `IMPLEMENTATION.md`: the Scripts table, node tree, flows, config and test table, whenever a change adds,
     removes, renames or moves something it describes.
   - `WORK.md`: **no exceptions.** Record what changed and why, the files touched, values changed
     (old → new), details IMPLEMENTATION.md doesn't cover, and any tests added.
     Append the entry with the shell (`cat >> WORK.md <<'EOF'`); never read, open or Edit/Write the whole file.
     Keep entries short (about 5–8 lines).
   - `CLAUDE.md`: when the layout or workflow changed.
4. **Ask if there are any modifications required, and if its okay then ask for a git commit**
   - Once the user says the changes are done and agrees to a commit, run `tools/build.sh` first. On `BUILD OK`,
     commit/push and report the .exe path. On `BUILD FAILED`, don't commit; report the error and ask.
   - Builds always go to the **main checkout's** `builds/<ver>/` (the checkout holding the shared `.git`), even
     from a worktree: `tools/build.sh` reads the templates from there and moves the .exe + `BUILD.txt` there.
     Never leave a build inside a worktree; report the main-checkout path.
   - Skip the build for commits that touch nothing under `scripts/`, `scenes/`, `data/` or `assets/` (docs/tooling).
   - Agents never download export templates themselves; ask the user.

**Implementing a `need-to-change-vX.Y.Z` file.** When the user asks to implement one of these version files:
1. **Read it; never edit it.** The file is the user's own list of requirements for that version and must
   stay exactly as they wrote it. Read it in full and understand every requirement before planning.
2. **Plan, and decide how to split it.** Draft the step 1 plan from those requirements. Group them by layer
   (see "Agents and snapshots") and decide whether to use one fork or several Paseo agents, and how many.
   Give the reason, and say which agent owns any shared files (`main.gd`, `config.json`, ...).
3. **Then follow the normal process** from step 2: approval, implementation, docs, and asking about a commit.

**Tests are optional.** Write or run tests only when the user asks. Never run the suites on your own. When asked,
run them in a snapshot through a Paseo test agent (see "Verify" and "Agents and snapshots"), report the exact
results and the changes needed, and ask before applying any of them. The import check in step 2 is still
required.

## Layout

```
data/config.json     every tunable number + the resource list (read by Config)
data/difficulty.json casual / normal / challenging presets: config keys each overrides (Config.set_difficulty)
data/mapgen.json     map generation (Config "mapgen.*"): terrain, marsh, rivers, per-good product gradient maps
scenes/main.tscn     single Node2D -> scripts/main.gd; everything else is built in code
scripts/
  main.gd            composition root, game loop, ALL player actions
  core/              config, settings (user://settings.cfg), game_data, hex, sfx   (pure static helpers)
  world/             world map, generation, gradient fields (+ debug heatmap), towns, town labels, quotas (contracts), upgrades
  rail/              track network, tiles (each bobs under a train), train lines + overlay, stations, trains, cargo, logistics
  economy/           economy
  ui/                HUD, UiKit and every panel/dialog (files listed in IMPLEMENTATION.md's Scripts table)
  input/             build_controller, build_ghost (+ hologram.gdshader), camera_rig
  fx/                fx_layer, screen_bob (+ screen_bob.gdshader)
tests/               SceneTree tests, test_util.gd, snapshot.sh, TEST_BRIEF.md (no train/line tests since v0.2.5)
assets/              Kenney CC0 art/sound; licences in assets/licenses/
test-subagent/       test runs on frozen copies of the project (git-ignored, .gdignore'd; last 5 kept)
agent-logs/          subagent plans and prompts, kept for reference (git-ignored, .gdignore'd);
                     save each implementation brief here as <date>_<version>_plan.md / _agents.md
builds/              exported games (git-ignored, .gdignore'd); see BUILDING.md
                     builds/templates/4.7.2.stable/ holds the Windows export templates
tools/               dev scripts (build.sh: versioned Windows build into the main checkout's builds/, run before commits;
                     in a worktree it links the main checkout's builds/templates in for the export)
export_presets.cfg   export presets ("Windows Desktop")
paseo.json           Paseo scripts: play, editor, import-check (buttons in the Paseo UI)
```

It's a git repo, so commit only when the user agrees (step 4). `.godot/` is the import cache; never edit it.

## Architecture traps

The build order, node tree, per-frame loop and signals are in IMPLEMENTATION.md. These are the parts that are
easy to break:

- **All player actions are methods on `main.gd`** (`place_track`, `place_station`, `bulldoze`, `create_line`,
  `delete_line`, `redraw_line`, `reorder_waypoint`, `set_line_color`, `focus_line`, `focus_cell`, `buy_line_train`, `sell_line_train`,
  `toggle_stop_resource(line, i, kind, r)`, `open_line_setup`, `select_line`, `select_line_at`, selection, `toggle_finances`, `continue_after_year`, `close_new_towns` (ends the new-town showcase), `choose_upgrade(i)`, `choose_contract(i)`, `set_choices_hidden`, `focus_choice`, `show_debug_map`,
  `cycle_speed`, `restart`, `open_train_setup`, `confirm_sell_train`, `continue_endless`, `set_difficulty`,
  `close_resource_changes`, `toggle_settings`, `set_ui_size`, `set_volume`). Input, panels, the bot and the tests all call them. Never put game rules in UI or
  input code.
- **Untyped back-references to Main** (`Train.world`, `BuildController.main`, `Hud.main`, `StationPanel.main`) aren't checked at parse time, so a renamed Main member fails only at runtime. Grep
  `scripts/` and `tests/` before renaming anything.
- **Game speed:** everything that simulates (town ticks, the economy and year clock, trains) uses
  `main.sim_delta(delta)` (0 while paused, ×2, ×4). The camera, input, UI and effects use real `delta`. Don't use
  `Engine.time_scale` (the tests' `U.run_until` sets it) or tree pause (the year dialog uses it).
- **Year end** pauses the tree. Only `PROCESS_MODE_ALWAYS` nodes run then: `Sfx`, `ScreenBob` and every
  `ModalDialog` (`YearDialog`, `WinDialog`, `QuotaFailedDialog`, confirms; the year-start banners are a showcase, not dialogs, and lock input via `Main.input_locked()`; so does the upgrade/contract `ChoicePanel` while shown, and `set_speed` refuses to unpause while a choice is pending). Every open `ModalDialog` also sets game speed
  to 0 (`Main.push_modal_pause`/`pop_modal_pause`, counted).
- **Train lines (v0.2.5):** trains belong to a `TrainLine` and loop its waypoints; there are no signs, no Train
  tool and no stop picking. Trains are bought only from the Line panel (`buy_line_train`). `Main.stations` has one
  entry per station TILE (a town's station has any number of tiles); use `Main.station_list()` for unique stations.
- **Train path:** trains go from anchor to shared edge midpoint to the next anchor (`network.anchor(c)`,
  `TrackNetwork.edge_mid`), not centre to centre, because chord tiles are drawn straight between edge midpoints.
  Stations and the hover outline stay at `Hex.center`. Trains plan each leg once with `network.find_path` (fastest, same both ways) and re-plan
  only when the track, line or stop changes.
- **Train pictures:** set a train sprite's art with `Train.set_art` and turn it with `Train.face`; never set
  `texture` or `flip_h` directly. `TrainViews` bakes the `.glb` files in `assets/trains/models/` into 24 frames at
  start-up. Headless tests see the 2D fallback, so 3D frames are only checked in `test_input`. A new train or
  carriage sprite needs a `.glb` with the same name.
- **Data model:**
  - Cells are `Vector2i` in odd-r offset coordinates. Use `Hex.*`. The direction order is E, NE, NW, W, SW, SE,
    and the opposite direction is `(d+3)%6`.
  - A resource is its **index** in the config `resources` array.
  - A cargo lot is `{res, n, origin}`, always handled through `Cargo.*`. `origin` drives the distance bonus.
  - A line stop is `{station (null = plain waypoint), pickup:{res:true}, dropoff:{res:true}}`, parallel to
    `line.waypoints`. Read it via `line.stop_resources(i, TrainLine.PICKUP|DROPOFF)`.
  - Station tiles: a town has one station whose tiles need not touch (no cap, v0.2.8); join rules live in
    `Main.station_extend_target`. Call `Main._refresh_paved()` after any station tile change (concrete ground).
  - Track mutations go through `TrackNetwork._touch()`, which invalidates the path cache.
  - Money moves only through `Economy.spend/refund/earn/pay_year_end`. `test_all` checks this every frame.

## Rules

1. **Gameplay numbers go in `data/config.json`** (map generation numbers in `data/mapgen.json`, read as `mapgen.*`), read with `Config.num/integer/value("a.b")`. Add the key
   before reading it, because a missing key errors and returns `null`. Don't copy the pre-existing hard-coded
   values: town random ranges, `world_gen.gd` constants, `CameraRig` pan and zoom, `Train.CARRIAGE_GAP`.
2. **Code goes in its layer's folder:** map and towns in `world/`, anything on track in `rail/`, money in
   `economy/`, screen UI in `ui/`, mouse and keyboard in `input/`. New scripts get a `class_name` and a `##` doc
   comment.
3. **UI is built in code with `UiKit`**, and world visuals use `_draw()`. Panels implement `refresh() -> bool`
   (`false` makes Main deselect). Defer rebuilds (`call_deferred`) when a panel's own button triggers them.
   - Every font size goes through `UiKit.size(n)`, in the UI and on the map. `UiKit.label/title/section/hint`
     already do it, and `add_theme_font_size_override` and `draw_string` calls must wrap their number. Check new
     text in screenshots, since bigger text needs room.
   - The Hud layer is scaled by `UiKit.ui_scale()` (config `ui.scale` 0.75 × the player's Settings "UI size", 100% by default): UI layout must use `UiKit.ui_size(node)` (screen size in
     Hud units), never the raw viewport size, and screen mouse positions are divided by `UiKit.ui_scale()`.
   - Every hand-set gap, separation or margin goes through `UiKit.gap(n)`. Tooltip text goes through
     `UiKit.tip()`.
   - Calls to action use `UiKit.big_button`. Pick up is always `UiKit.PICKUP_COLOR` (green) and drop off
     `UiKit.DROPOFF_COLOR` (orange).
   - Never `load()` a texture inside `_draw()` or a draw callback and keep it only in a local: it gets freed and
     renders as a white box. Keep it in a member or const.
   - Shaders are `.gdshader` files next to the script that preloads them, with their look exposed as uniforms.
4. **Don't rename these control names without updating `test_input.gd` and `test_edge.gd`:** `FinancesButton`,
   `CloseFinances`, `LineList`, `LineListToggle`, `LineRow<n>`, `LineBuyTrain`, `LineSellTrain`, `LineRedraw`,
   `LineDelete`, `LineFocus`, `LineColor`, `LineStop<i>`, `LineStopUp<i>`, `LineStopDown<i>`, `LineTrainsToggle`,
   `LineConfigureCargo`, `LineStopRemove<i>`, `LineAddStop`, `LineStatsTable`, `LineExpenses`, `LineTrain<n>`, `LineWarning`, `LineWarnBuy`, `LineAddStopFirst`, `LineInsertStop<i>`, `StationLine<n>`, `ModeHintCancel`, `ModeHintDone`, `SetupDone`, `SetupRow<i>`,
   `MoreGoods_<kind>_<stop>`, `<pickup|dropoff>_<stop>_<res>`, `DialogButton`, `NewTownBanner`, `ConfirmYes`, `ConfirmNo`, `WinRestart`,
   `WinContinue`, `TownChangeBanner`, `Difficulty_<preset>` (`casual`, `normal`, `challenging`), `QuotaRestart`, `ChoiceCard<i>`, `ChoiceAccept<i>`, `ChoiceHide`, `ChoiceShow`, `LinePickupWarning`, `PickupWarning`, `SettingsButton`, `DebugMapsButton`, `DebugFps`, `DebugMapValue` (debug builds only),
   `SettingsUiScale`, `SettingsVolume`, `CloseSettings`, `Icons8Credit`, `ControlsHelp`, the toolbar buttons
   `Tool_<Name>` (from `Hud.tool_button_name`; they have no text), and the speed buttons `Speed0`, `Speed1`,
   `Speed2`, `Speed4` (from `SpeedBar.button_name`; `Speed0` is pause).
5. **Assets are Kenney CC0** (plus a few user-added icons8 icons in `assets/icons/icons8/`, which need the "Icons by Icons8" credit kept in Settings). Add the licence to `assets/licenses/`, then run the import check to generate the
   `.import` files.
6. **Maps are random** (`randomize()`, no seed). Tests must search for suitable sites (`U.find_trade_route`,
   `U.straight_land`, `U.find_ring`) and never use fixed cells.
7. **Never generate art, images or other media.** Only write text and code. Don't create, paint, synthesise,
   edit or convert image, sprite, icon, texture, model, audio or font files. Use the existing assets in
   `assets/`, or draw with code (`_draw()`, shaders). Test screenshots and contact sheets used for checking are
   not art.
   - **Downloading existing assets is allowed, unmodified, but only after the user approves it.** First tell
     the user what you want to download, from where and why, then wait for an explicit yes; telling them isn't
     enough.
   - After approval, download into the scratchpad, look at the files, and copy only the ones you need into
     `assets/` byte for byte (no resizing, recolouring, re-exporting or renaming inside the files).
   - Add the pack's licence (rule 5), list the files in WORK.md, and run the import check.
   - If a feature needs art that doesn't exist anywhere to download, say so and ask the user.

## Verify

Run these only when the user asks for tests, inside a snapshot: replace `--path .` with
`--path <run>/project`, and send each suite's output to `<run>/results/<suite>.log`.

```bash
godot --headless --path . --quit                                   # import / parse check
godot --headless --fixed-fps 60 --path . -s tests/test_game.gd     # config, hex, generation, tax/upkeep, growth
godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd     # track, linking, chords (train checks removed in v0.2.5)
godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd     # invalid actions, route edits, bulldoze, year end
godot --headless --fixed-fps 60 --path . -s tests/test_all.gd      # bot plays 3 years, per-frame invariants (~10 s)

# Real input + screenshots: look at the PNGs afterwards
SHOT=<run>/results/shots xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . \
  --display-driver x11 --rendering-driver opengl3 -s tests/test_input.gd    # same for tests/test_all.gd

```

`ERROR: N resources still in use at exit` is shutdown noise, not a failure. Xvfb and Pillow aren't installed by
default (see "Container setup" in the global CLAUDE.md), and `mkdir -p` the `SHOT` directory first.

Which suites to pick when the user asks:

| Changed | Run | Also |
|---|---|---|
| `core/`, `config.json` | `test_game` | all headless suites |
| `world/` | `test_game` | `test_edge`, `test_all` |
| `rail/` | `test_rail`, `test_edge` | `test_all` |
| `economy/` | `test_game`, `test_edge` | `test_all` |
| `ui/`, `input/`, `fx/` | `test_input` under Xvfb + screenshots | `test_edge` |
| `main.gd` | everything | |
| balance numbers | `test_all` (`playtest.gd`/`bot.gd` were removed in v0.2.5; no balance bot yet) | |

**Writing tests** (only when the user asks for them):
- Use `extends SceneTree` and `const U := preload("res://tests/test_util.gd")`, then `main = U.start_game(self)`
  and **always** `await process_frame` before touching `main`, since Main's `_ready` runs only once the main loop
  starts.
- `start_game` starts the year clock and fills the map up to `map.town_count` towns (the real game starts with
  3). Pass `clock_waits = true` as its third argument to keep the real wait-for-first-train start, and use
  `U.start_game(self, 0)` to test the real start.
- Check with `U.check(cond, "msg")` and end with `U.finish(self)`.
- Set `main.economy.money = 1000000` and `main.economy.year_time = -1.0e6` to keep the year dialog away.
- Advance time with `await U.run_until(self, func(): return cond, max_frames)`.
- Input tests use `click_cell`, `click_button`, `key`, `mouse_move` and `shot(label)`.
- Add new test files to IMPLEMENTATION.md's test table and to WORK.md.

## Recipes

- **New tunable:** add a key to `config.json` (with `_notes` if unclear) and read it via `Config`. Optionally
  add it to `test_game.gd::_config_checks`.
- **New resource:** append it to `resources` (`id, name, tier, rarity, price, production_per_year, icon,
  tint`), put the icon in `assets/icons/`, and run the import check. `test_game` checks that icons exist and
  that tier prices rise.
- **New player action:** a method on `main.gd` with this shape:
  1. validate; on failure, `hud.toast` + `sfx.play("error")`
  2. `try_spend(cost, where)`
  3. mutate state
  4. play the sound
  5. call `_after_route_change()` if routes changed

  Then wire it from input or a panel. Tests (optional, when asked): call it directly headlessly, plus an input
  test.
- **New build tool:** update all of these:
  - the `BuildController.Tool` enum (same order as `Hud.TOOL_NAMES`)
  - the key in `_unhandled_input` (keys call `toggle_tool`; number = enum value, since `Tool.SELECT` = 0 is the
    no-tool state with no button)
  - `_on_press`, `_hover_valid` and the overlay text in `_draw`
  - `Hud.TOOL_NAMES` and `tool_hint`, and the icon in `ToolIcon` (texture loaded in `_init`, drawn in `_draw`)
  - a `BuildGhost.Kind` and its case in `update_for` / `_draw_shape` (the hologram preview)
  - the action in `main.gd`
  - optionally, a `test_input` step
- **New info panel:** a `VBoxContainer` in `ui/` built with `UiKit`, with `refresh() -> bool`, shown via
  `hud.show_info(...)`. Check its top-right placement in screenshots.
- **Cargo rules** live entirely in `Logistics.handle_stop` (drop off → stash unwanted → pick up; unsold
  drop-offs go into station storage up to the cap; STOP stops run it on arrival and wait, PASS stops run it
  instantly while passing). They're pinned by `test_rail` (`_drop_semantics_checks`, `_interchange_checks`) and
  `test_edge`.

## Agents and snapshots

| Agent | Owns | Suites (when tests are asked for) |
|---|---|---|
| World/economy | `scripts/world/`, `scripts/economy/`, `core/game_data.gd` | `test_game` |
| Rail | `scripts/rail/` | `test_rail`, `test_edge` |
| UI/input | `scripts/ui/`, `scripts/input/`, `scripts/fx/` | `test_input` + screenshots |
| QA/balance (Paseo, label `playtest`) | runs tests in a snapshot via `tests/snapshot.sh`; doesn't edit the working copy | all |
| Test agent (Paseo, label `test`) | one snapshot run folder in `test-subagent/`; may fix bugs there only | the suites it's given |

- **Shared files:** `main.gd`, `config.json`, `test_util.gd`, `test_input.gd`, `IMPLEMENTATION.md` and `WORK.md`
  each have **one owner at a time**. Use `isolation: "worktree"` or strictly non-overlapping file sets, because
  uncommitted work in shared files can't be recovered.
  - Shared files don't block parallel work. The fork that owns the file edits it; any other fork returns its
    changes as a ready-to-paste snippet, which the main agent applies after the owner finishes.
  - A small follow-up that touches a file a running agent owns goes to that agent (`SendMessage` for a fork,
    `send_agent_prompt` for a Paseo agent) instead of a new one.
  - Worktrees aren't a fallback while the working copy has uncommitted changes, since a worktree starts from
    the last commit.
- **The main agent** coordinates and reviews; it doesn't edit game code itself. It checks each fork's result
  (reads the diff and re-runs the import check) before reporting it. It does steps 3 and 4, and reports tests.
  Subagents only work on an approved plan and don't ask the user for confirmation.

**Paseo agents.** Use these for parallel layer work and for test and playtest runs. Small single-fork
tasks stay as forks (they need this conversation; a Paseo agent starts cold).
- Call `list_profiles` first and use the profile the user names or whose notes fit. If there are none, use
  `claude/opus` and tell the user.
- Implementation agents run on Opus at medium effort: `claude/opus` with the medium thinking option
  (`settings.thinkingOptionId`; check the exact id with `inspect_provider` if unsure).
- Mode: `acceptEdits` for implementation agents, `auto` for test and playtest agents. Never `bypassPermissions`
  unless the user asks for it.
- The prompt must stand alone: the approved plan (or run path and suites), the files it owns, the "Rules"
  section, and "don't ask the user for confirmation".
- Keep `notifyOnFinish: true`, then end the turn and wait for the notification; don't poll.
- Follow-ups go through `send_agent_prompt` (use `queue` when the message must arrive).
- Label agents `layer:world`, `layer:rail`, `layer:ui`, `test` or `playtest`.
- Never create a `worktree` workspace while the working copy has uncommitted changes.
- If the Paseo tools are missing or `claude` isn't available, fall back to `Agent` forks and tell the user.
  Never block on Paseo.

**Testing in snapshots** (only when the user asks for tests). Tests never run in the working copy: the user may be editing it, and each run is
kept as a record.

1. **Snapshot:** from the project root run `tests/snapshot.sh`. It prints the run folder,
   `test-subagent/<date>_<time>_<git hash>[-dirty]/`, which holds:
   - `project/`: a copy of the project as it is now, committed or not, minus `.git/`, `test-subagent/` and
     `*.swp`. The copy is its own git repo, with a commit tagged `snapshot` as the baseline for fixes.
   - `results/`: `VERSION.txt` (git hash and uncommitted files), and later the logs, `shots/`, `REPORT.md` and
     `fixes.patch`.

   It keeps only the **5 newest** runs.
2. **Test:** `create_workspace` with `isolation: "local"`, `path: <run>/project`, title `test <run name>` and
   `metadata: {run, suites}`. Then `create_agent` in it (label `test`, mode `auto`) with the run path, the suites
   (from Verify) and the brief in `tests/TEST_BRIEF.md`, **word for word**. Tell the user it's running and that
   they can keep working. Without Paseo, use a background fork instead.
3. **Report back:** read `results/fixes.patch` and recount the logs yourself. The subagent can't write report
   files, so after checking its final message, save it to `results/REPORT.md`. Tell the user:
   - pass/fail per suite
   - the changes needed: the cause, the fix, the files, and whether it's a game fix or a test fix
   - what's unfixed or needs a decision
   - which fixes touch files changed in the working copy since the snapshot (compare `VERSION.txt` with
     `git status`)

   Then `archive_workspace` the run's workspace; the folder stays on disk.
4. **Apply only with approval:** `git apply --3way <run>/results/fixes.patch`, resolve conflicts with the
   user's newer edits by hand, and add a WORK.md entry.

`test-subagent/` is git-ignored and has a `.gdignore`, so Godot never imports the copies (duplicate
`class_name`s would break the project). **Don't remove that file.** Never edit a run folder by hand, and never
run Godot from inside `test-subagent/` without `--path <run>/project`.

## Known drift (as of 2026-12-08)

- The installed `godot` reports 4.4.stable, not 4.7.2 (seen 2026-12-13).
- `project.godot` has feature tag `"4.4"` but the engine is 4.7.2. It's harmless; leave it.
