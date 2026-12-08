# Hex Rails: project instructions for Claude

Real-time 2D rail tycoon on a pointy-top hex map. Godot **4.7.2** (`godot`), GDScript only.
Lay track, build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a rising tax every 4-minute "year".

## Docs

| File | Role | Edit? |
|---|---|---|
| `IMPLEMENTATION.md` | Design and architecture spec: scenes, scripts, flows, tests. Source of truth. Accurate as of 2026-12-08. | Yes, but **only in step 3** of the change process below, to keep it in sync with the code. |
| `WORK.md` | Log of work done and details not covered by IMPLEMENTATION.md. | Yes, in step 3. **Doesn't exist yet**: create it from the existing code the first time step 3 runs. |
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
   **Skip the plan only** when the request says so in words like "do this right now" or "do this without
   plan". In that case, go straight to step 2 without waiting for confirmation.
2. **Execute only after explicit approval.** Start once the user replies with words like "proceed",
   "go ahead", "continue" or "yes". Anything else, such as questions, comments or a changed request,
   means revise the plan and ask for confirmation again.
   - Split the task across subagents when it divides cleanly, for example by layer (see "Parallel agents").
     Give each one the approved plan, its own files, and the "Rules" section. Don't split small tasks.
   - Implement in the right place (see "Rules"). Finish with the import check
     (`godot --headless --path . --quit`) so parse errors are caught. This is a parse check, not a test run.
3. **Update the docs.** Update `IMPLEMENTATION.md` (Scripts table, node tree, flows, config description,
   test table) and `WORK.md` (what was done, plus notable details IMPLEMENTATION.md doesn't cover). Also update
   this file if layout or workflow changed.
4. **Add tests for the new features**, where it makes sense: logic in the matching headless suite, anything
   the player clicks or sees in `tests/test_input.gd`. Pure refactors or doc-only changes may need none;
   say so.
5. **Ask before running tests.** Don't run the test suites on your own. Ask whether the user wants to run the
   tests, both the existing ones and any new ones, **now or later**. List the suites you'd run (see
   "Verify"). If they say now, run them and report the exact results.

## Layout

```
data/config.json     every tunable number + the resource list (read by Config)
scenes/main.tscn     single Node2D -> scripts/main.gd; everything else is built in code
scripts/
  main.gd            composition root, game loop, ALL player actions
  core/              config, game_data, hex, sfx           (pure static helpers)
  world/             world_map, world_gen, town, town_label
  rail/              track_network, track_tile, track_sign, station, train, cargo, logistics
  economy/           economy
  ui/                hud, ui_kit, train_panel, station_panel, finance_panel, finance_chart, year_dialog
  input/             build_controller, camera_rig
  fx/                fx_layer
tests/               SceneTree tests + test_util.gd helpers + bot.gd scripted player
assets/              Kenney CC0 art/sound; licences in assets/licenses/
```

It's not a git repo, so there's no history to recover from. `.godot/` is the import cache; never edit it.
The per-script responsibilities are in IMPLEMENTATION.md's Scripts table.

## Architecture essentials

- **Build order** in `main.gd::_ready` (later = drawn on top): WorldMap → TrackNetwork → station,
  label and train layers → BuildController → FxLayer → CameraRig → Sfx → Hud. `Economy`, `Logistics` and
  `Town` are `RefCounted`.
- **All player actions are methods on `main.gd`** (`place_track`, `place_station`, `place_train`,
  `place_sign`, `bulldoze`, `add_stop`, `remove_stop`, `cycle_stop_mode`, `toggle_stop_resource`,
  `sell_train`, selection, `toggle_finances`, `continue_after_year`, `restart`). Input, panels, the bot and
  the tests all call them. Never put game rules in UI or input code.
- **Untyped back-references to Main** (`Train.world`, `BuildController.main`, `Hud.main`, `TrainPanel.main`,
  `StationPanel.main`) are not checked at parse time. Renaming a Main member fails only at runtime,
  so grep `scripts/` and `tests/` before renaming anything.
- **Per frame:**
  - `Main._process` ticks towns, refreshes labels every 0.5 s, advances the economy and ends the year, then
    updates the HUD and refreshes the info panel every 0.25 s.
  - Each `Train` re-plans with `network.find_path` at every tile, so track and sign edits apply immediately.
- **Year end** pauses the tree. Only `PROCESS_MODE_ALWAYS` nodes (`Sfx`, `YearDialog`) run while paused.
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
    `train.stop_resources(i, Train.PICKUP|DROPOFF)`.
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
4. **Don't rename these control names without updating `test_input.gd`:** `FinancesButton`, `CloseFinances`,
   `AddRoute`, `CancelPick`, `Sell`, `Mode<i>`, `Cargo<i>`, `Delete<i>`, `<pickup|dropoff>_<stop>_<res>`,
   `DialogButton`, and the toolbar texts (`"2 Track"`...).
5. **Assets are Kenney CC0.** Add the licence to `assets/licenses/`, then run the import check to generate `.import` files.
6. **Maps are random** (`randomize()`, no seed). Tests must search for suitable sites (`U.find_trade_route`,
   `U.straight_land`, `U.find_ring`), never use fixed cells.

## Verify

Run these when the user agrees in step 5 of the process. Use the table below to pick the suites.

```bash
godot --headless --path . --quit                                   # import / parse check
godot --headless --fixed-fps 60 --path . -s tests/test_game.gd     # config, hex, generation, tax/upkeep, growth
godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd     # track, signs, routes, cargo, interchange, passing
godot --headless --fixed-fps 60 --path . -s tests/test_edge.gd     # invalid actions, route edits, bulldoze, year end
godot --headless --fixed-fps 60 --path . -s tests/test_all.gd      # bot plays 3 years, per-frame invariants (~10 s)

# Real input + screenshots: look at the PNGs afterwards
SHOT=/tmp/shots xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . \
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
  and `await process_frame`.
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
  - the key in `_unhandled_input`
  - `_on_press`, `_hover_valid` and the overlay text in `_draw`
  - `Hud.TOOL_NAMES` and `tool_hint`
  - the action in `main.gd`
  - a `test_input` step
- **New info panel:** a `VBoxContainer` in `ui/` built with `UiKit`, with `refresh() -> bool`, shown via
  `hud.show_info(...)`. Check its top-right placement in screenshots.
- **Cargo rules:** they live entirely in `Logistics.handle_stop`, in the order drop off → stash unwanted → pick up.
  Behaviour is pinned by `test_rail` (`_drop_semantics_checks`, `_interchange_checks`) and `test_edge`.

## Parallel agents

| Agent | Owns | Tests |
|---|---|---|
| World/economy | `scripts/world/`, `scripts/economy/`, `core/game_data.gd` | `test_game` |
| Rail | `scripts/rail/` | `test_rail`, `test_edge` |
| UI/input | `scripts/ui/`, `scripts/input/`, `scripts/fx/` | `test_input` + screenshots |
| QA/balance | runs tests and `playtest.gd`; doesn't edit `scripts/` | all |

Each of these shared files gets **one owner at a time**: `main.gd`, `config.json`, `test_util.gd`,
`test_input.gd`, `IMPLEMENTATION.md`, `WORK.md`. Use `isolation: "worktree"` or strictly non-overlapping file
sets, because there's no git to recover from.

- Subagents only work on an already-approved plan (step 2). They don't ask the user for confirmation.
- The main agent does step 3 (docs) itself after the subagents finish, so the doc edits don't collide.
- The main agent also does step 5: it asks the user about tests.

## Known drift (as of 2026-12-08)

Fix these in IMPLEMENTATION.md during step 3 of a change that touches the related area.

- The comment at `scripts/rail/train.gd:21` names `train_near()`; the real method is `nearest_train_distance()`.
- IMPLEMENTATION.md's Xvfb command omits `--fixed-fps 60`. Include it.
- `project.godot` has feature tag `"4.4"` but the engine is 4.7.2. It's harmless; leave it.
- Undocumented helpers worth knowing:
  - `Main.try_spend`, `give_refund` and `_refund_of`
  - `WorldMap.is_tile_free`, a Callable injected by Main
  - `WorldMap.clear_forest`, called by `TrackNetwork.add_tile`
  - `BuildController.add_drag_cost` and `flush_drag_cost`, which batch the cost bubble while sweeping track
