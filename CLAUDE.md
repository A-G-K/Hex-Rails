# Hex Rails: project instructions for Claude

Real-time 2D rail tycoon on a pointy-top hex map. Godot **4.7.2** (`godot`), GDScript only.
Lay track, build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a rising tax every 4-minute "year".

## Docs

- `IMPLEMENTATION.md`: the design and architecture spec, and the source of truth (accurate as of 2026-12-08).
  It covers scenes, the node tree and build order, scripts, the per-frame loop, signals, flows, tests and
  **Recipes** (new tunable, resource, player action, build tool, info panel, cargo rules: read the recipe before
  adding one). Edit it only in step 3 below. This overrides the global "never modify IMPLEMENTATION.md" rule.
- `WORK.md`: a log of significant work (features, versions, bug fixes, balance and config changes, workflow
  changes), written in step 3. The agent decides whether a change deserves an entry; small tweaks can be left out
  or folded into a related entry. It is very large: **never read it whole**; search it with `grep -n` and
  append with `cat >>`. Headings of version work carry a tag, `## <date> [vX.Y.Z]: <title>`, so
  `grep -n '\[vX.Y.Z\]' WORK.md` finds everything a version did (`grep -n '^## .*\[v' WORK.md` lists all of them).
- `CLAUDE.md`: this file. Update it when the layout or workflow changes.
- `CHANGELOG.md`: player-facing summary per version (detail stays in WORK.md).
- `BUILDING.md`: exporting and the versioned build (`tools/build.sh`) rules.
- Skills (user-invoked): `/implement-game-version vX.Y.Z` implements a version file end to end (`.claude/skills/implement-game-version/`);
  `/test [suites]` checks whether the suites are stale, then runs them in a snapshot (`.claude/skills/test/`).

## Process for making changes

Follow these steps in order for every request.

1. **Plan first.** Read the affected parts of `IMPLEMENTATION.md` and the code, and search `WORK.md`
   (`grep -n` for the area being changed). Then draft a plan: the files and layers touched, config keys and doc
   updates. The main agent plans itself; a background planning fork is optional, for big plans or when the user
   wants to keep talking meanwhile (check its draft before presenting it).
   **Skip the plan only** when the request says so ("do this right now", "without plan"); then go straight to
   step 2 without waiting for confirmation.
2. **Execute only after explicit approval** ("proceed", "go ahead", "continue", "yes"). Anything else, such as a
   question, a comment or a changed request, means revise the plan and ask again.
   - **Implementation always runs on Opus at medium effort**: one background fork (`Agent`,
     `subagent_type: "fork"`) for a small task, or one Paseo agent per layer when the work splits (see "Agents").
     Give each the approved plan, its own files and the "Rules" section.
   - The checks are the **import check** (`godot --headless --path . --quit`, a parse check, always required),
     the build's smoke check (`tools/build.sh`), and **the user's playtest**. **Tests are optional:** never write
     or run test suites unless the user runs `/test`. The suites may lag behind the game; that's expected.
3. **Update the docs** (the main agent does this itself, after the forks finish):
   - `IMPLEMENTATION.md`: the Scripts table, node tree, flows, config and test table, whenever a change adds,
     removes, renames or moves something it describes.
   - `WORK.md`: for changes worth recording (the agent's call): what changed and why, the files, values changed
     (old → new), details IMPLEMENTATION.md doesn't cover. Append with `cat >> WORK.md <<'EOF'`; never read, open
     or Edit/Write the whole file. About 5–8 lines. When the work belongs to a version (a `feature/vX.Y.Z` branch or a
     version file), start the heading with its tag: `## <date> [vX.Y.Z]: <title>` (`[vX.Y.Z] follow-up <N>: ...`
     for feedback rounds).
   - `CLAUDE.md`: when the layout or workflow changed.
4. **Ask if any modifications are required, and if it's okay, ask for a git commit.** Once the user agrees, run
   `tools/build.sh` first: on `BUILD OK` commit/push and report the .exe path (always in the **main checkout's**
   `builds/<ver>/`); on `BUILD FAILED` don't commit, report and ask. Skip the build for docs/tooling-only commits.
   Never download export templates; ask the user. Details: `BUILDING.md`.

**Version files** (`design/versions/need-to-change-vX.Y.Z` or `needs-to-change-vX.Y.Z`) are the user's; never edit
them. **Never read the "Thoughts for later" section** of a need-to-change file. It holds the user's private notes,
not requirements. Don't open, `cat`, `grep`, `head` or `tail` the file, which would show it. Read the requirements
only with `.claude/skills/implement-game-version/scripts/version.sh requirements <ver>`, which stops before that
section. Never plan from it, implement it, quote it or mention it, even if you see it by accident. Agent briefs
carry the requirements text, never the file path. To implement a version the user runs `/implement-game-version vX.Y.Z`, which holds the whole process.

## Layout

```
data/config/*.json   every tunable number + the resource list, split by topic (economy, towns, upgrades, resources,
                     trains, ui, audio; read by Config, merged by top-level key, so paths stay "a.b")
data/difficulty.json casual / normal / challenging presets: config keys each overrides (Config.set_difficulty)
data/mapgen.json     map generation (Config "mapgen.*"): terrain, marsh, rivers, per-good product gradient maps
design/versions/     the user's need(s)-to-change-vX.Y.Z files (see "Version files" above)
design/cache/<ver>/  /implement-game-version plans, follow-ups and agent briefs (git-ignored)
scenes/main.tscn     single Node2D -> scripts/main.gd; everything else is built in code
scripts/
  main.gd            composition root, game loop, ALL player actions
  core/              config, settings (user://settings.cfg), game_data, hex, sfx   (pure static helpers)
  world/             world map, generation, gradient fields (+ debug heatmap), towns, town labels, quotas (contracts), upgrades
  rail/              track network, tiles (each bobs under a train), train lines + overlay, stations, trains, cargo, logistics
  economy/           economy
  ui/                HUD, UiKit and every panel/dialog (files listed in IMPLEMENTATION.md's Scripts table)
  input/             build_controller, line_preview, build_ghost (+ hologram.gdshader), camera_rig
  fx/                fx_layer, screen_bob (+ screen_bob.gdshader)
tests/               SceneTree tests, test_util.gd, traffic.sh (train traffic/routing cases), snapshot.sh, TEST_BRIEF.md (used by /test)
assets/              Kenney CC0 art/sound; licences in assets/licenses/
test-subagent/       /test runs on frozen copies of the project (git-ignored, .gdignore'd; never remove the .gdignore)
agent-logs/          briefs for non-version work, kept for reference (git-ignored, .gdignore'd)
builds/              exported games (git-ignored, .gdignore'd); builds/templates/4.7.2.stable/ = export templates
tools/               build.sh (versioned Windows build, run before commits)
.claude/skills/      user-invoked skills: implement-game-version/ (+ scripts/version.sh, references/), test/ (+ references/)
export_presets.cfg   export presets ("Windows Desktop")
paseo.json           Paseo scripts: play, editor, import-check (buttons in the Paseo UI)
```

It's a git repo, so commit only when the user agrees (step 4). `.godot/` is the import cache; never edit it.

## Architecture traps

The build order, node tree, per-frame loop and signals are in IMPLEMENTATION.md. These are the parts that are
easy to break:

- **All player actions are public methods on `main.gd`** (placing, bulldozing, lines, trains, selection, dialogs,
  choices, speed, settings). Input, panels and the tests all call them. Never put game rules in UI or input code.
- **Untyped back-references to Main** (`Train.world`, `BuildController.main`, `Hud.main`, `StationPanel.main`) aren't
  checked at parse time, so a renamed Main member fails only at runtime. Grep `scripts/` and `tests/` before
  renaming anything.
- **Game speed:** everything that simulates (town ticks, the economy and year clock, trains) uses
  `main.sim_delta(delta)` (0 while paused, ×2, ×4). The camera, input, UI and effects use real `delta`. Don't use
  `Engine.time_scale` (the tests' `U.run_until` sets it) or tree pause (the year dialog uses it).
- **Year end** pauses the tree. Only `PROCESS_MODE_ALWAYS` nodes run then: `Sfx`, `ScreenBob` and every
  `ModalDialog` (`YearDialog`, `WinDialog`, `QuotaFailedDialog`, confirms). The year-start banners are a showcase,
  not dialogs, and lock input via `Main.input_locked()`; so does the upgrade/contract `ChoicePanel` while shown, and
  `set_speed` refuses to unpause while a choice is pending. Every open `ModalDialog` also sets game speed to 0
  (`Main.push_modal_pause`/`pop_modal_pause`, counted).
- **Train lines (v0.2.5):** trains belong to a `TrainLine` and loop its waypoints; there are no signs, no Train
  tool and no stop picking. Trains are bought only from the Line panel (`buy_line_train`). `Main.stations` has one
  entry per platform tile (v0.2.10); use `Main.station_list()` for unique stations.
- **Train path:** trains go from anchor to shared edge midpoint to the next anchor (`network.anchor(c)`,
  `TrackNetwork.edge_mid`), not centre to centre, because chord tiles are drawn straight between edge midpoints.
  Stations and the hover outline stay at `Hex.center`. Trains plan each leg once with `network.find_path` (fastest,
  same both ways) and re-plan only when the track, line or stop changes.
- **Train collisions (v0.2.9):** with `train.passthrough` false (default, config only) trains never overlap.
  `Traffic` splits all track into blocks (station tiles, junction clusters, plain runs; one-way runs per tile); a
  train reserves every block up to its next safe stop or waits. A deadlock with no way out is a forced pair that
  drives on and collides (`State.COLLIDED`), pauses, then both back off. Deadlocks (a closing wait cycle, a predicted head-on, a blocker stuck for good;
  an open queue never is one; nor is a head-on either train has a way round, `_way_round`) are forced ahead of time by `Train._force_ahead`/`_doomed`, so trains don't stop first. Line edits
  call `Train.line_changed()` for every train of the line (`Main._line_changed`). Any change to tiles, stations, lines or
  train states must keep `Traffic._ensure_blocks` and the reservations in step.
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
  - Stations (v0.2.10): a station is a **building** (`Station.building`, `Main.station_buildings`, no track) plus
    **platforms** (track tiles next to it; `Station.tiles`, `Main.stations` = platform cell -> Station, the only
    tiles trains stop on). `Main.station_at(c)` finds either. A town may have several stations (shared inventory,
    named by direction). Platforms of one station never link (`TrackNetwork.can_link`). Call
    `Main._refresh_paved()` after any building or platform change (concrete ground).
  - Track mutations go through `TrackNetwork._touch()`, which invalidates the path cache.
  - Money moves only through `Economy.spend/refund/earn/pay_year_end`. `test_all` checks this every frame.

## Rules

1. **Gameplay numbers go in `data/config/*.json`** (the topic file holding their section) (map generation numbers in `data/mapgen.json`, read as `mapgen.*`),
   read with `Config.num/integer/value("a.b")`. Add the key before reading it, because a missing key errors and
   returns `null`. Don't copy the pre-existing hard-coded values: town random ranges, `world_gen.gd` constants,
   `CameraRig` pan and zoom, `Train.CARRIAGE_GAP`.
2. **Code goes in its layer's folder:** map and towns in `world/`, anything on track in `rail/`, money in
   `economy/`, screen UI in `ui/`, mouse and keyboard in `input/`. New scripts get a `class_name` and a `##` doc
   comment.
3. **UI is built in code with `UiKit`**, and world visuals use `_draw()`. Panels implement `refresh() -> bool`
   (`false` makes Main deselect). Defer rebuilds (`call_deferred`) when a panel's own button triggers them.
   - Every font size goes through `UiKit.size(n)`, in the UI and on the map. `UiKit.label/title/section/hint`
     already do it, and `add_theme_font_size_override` and `draw_string` calls must wrap their number. Check new
     text in screenshots, since bigger text needs room.
   - The Hud layer is scaled by `UiKit.ui_scale()` (config `ui.scale` 0.75 × the player's Settings "UI size", 100%
     by default): UI layout must use `UiKit.ui_size(node)` (screen size in Hud units), never the raw viewport size,
     and screen mouse positions are divided by `UiKit.ui_scale()`.
   - Every hand-set gap, separation or margin goes through `UiKit.gap(n)`. Tooltip text goes through `UiKit.tip()`.
   - Calls to action use `UiKit.big_button`. Pick up is always `UiKit.PICKUP_COLOR` (green) and drop off
     `UiKit.DROPOFF_COLOR` (orange).
   - Never `load()` a texture inside `_draw()` or a draw callback and keep it only in a local: it gets freed and
     renders as a white box. Keep it in a member or const.
   - Shaders are `.gdshader` files next to the script that preloads them, with their look exposed as uniforms.
4. **Control names are test API.** Before renaming or removing a control's `name` (buttons, rows, toggles,
   dialogs, toolbar `Tool_<Name>` from `Hud.tool_button_name`, speed buttons from `SpeedBar.button_name`), grep
   `tests/test_input.gd` and `tests/test_edge.gd` for it and update them to match.
5. **Assets are Kenney CC0** (plus a few user-added icons8 icons in `assets/icons/icons8/`, which need the "Icons by
   Icons8" credit kept in Settings). Add the licence to `assets/licenses/`, then run the import check to generate
   the `.import` files.
6. **Maps are random** (`randomize()`, no seed). Code and tests must search for suitable sites, never fixed cells.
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

## Agents

| Agent | Owns |
|---|---|
| World/economy (`layer:world`) | `scripts/world/`, `scripts/economy/`, `core/game_data.gd` |
| Rail (`layer:rail`) | `scripts/rail/` |
| UI/input (`layer:ui`) | `scripts/ui/`, `scripts/input/`, `scripts/fx/` |

- **Shared files:** `main.gd`, `data/config/*.json`, `test_util.gd`, `test_input.gd`, `IMPLEMENTATION.md` and `WORK.md`
  each have **one owner at a time**; use `isolation: "worktree"` or strictly non-overlapping file sets, because uncommitted work in shared
  files can't be recovered. The owner edits the file; any other agent returns its changes as a ready-to-paste
  snippet, which the main agent applies after the owner finishes.
- A small follow-up that touches a file a running agent owns goes to that agent (`SendMessage` for a fork,
  `send_agent_prompt` for a Paseo agent) instead of a new one.
- Never create a worktree (or a Paseo `worktree` workspace) while the working copy has uncommitted changes: a
  worktree starts from the last commit.
- **The main agent** coordinates and reviews; it doesn't edit game code itself. It checks each agent's result
  (reads the diff and re-runs the import check) before reporting it, and does steps 3 and 4. Subagents only work
  on an approved plan and don't ask the user for confirmation.
- **Paseo agents** (parallel layer work): small single-fork tasks stay as forks (a Paseo agent starts cold). Setup
  details (profiles, Opus medium, modes, labels, notifications, fallback to forks):
  `.claude/skills/implement-game-version/references/paseo-agents.md`.

## Known drift (as of 2026-12-08)

- The installed `godot` reports 4.4.stable, not 4.7.2 (seen 2026-12-13).
- `project.godot` has feature tag `"4.4"` but the engine is 4.7.2. It's harmless; leave it.
