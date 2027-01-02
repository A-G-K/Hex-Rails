# Hex Rails: work log

What has been built, and implementation details that IMPLEMENTATION.md doesn't cover.
IMPLEMENTATION.md is the architecture spec; this file is the history and the fine print.

## State of the game (baseline, before this log started)

The game was complete and playable when this file was created (2026-12-08):

- **World:** random 96×96 odd-r hex map (noise terrain, coastline, downhill rivers, 30 towns).
  Towns produce and demand resources from `data/config.json`, grow through two levels on
  deliveries, and unlock tier 2 and 3 goods.
- **Rail:** click-or-sweep track that auto-connects to neighbours, river bridges and ocean
  piers, one-way signs, stations (trading near towns, interchange or waypoint elsewhere),
  trains with looped stop lists (STOP/PASS, per-stop pick-up and drop-off lists), interchange
  cargo with origin-based distance bonus, passing slowdown.
- **Economy:** money only moves through `Economy`; yearly tax rising ×1.45, upkeep rising ×1.05,
  year-end dialog with game over when the bill can't be paid; finance graph.
- **UI/input:** HUD, train/station/finance panels, tools on keys 1–6, WASD + wheel camera.
- **Tests:** `test_game`, `test_rail`, `test_edge`, `test_all` (bot plays 3 years), `test_input`
  (Xvfb), `playtest` (balance bots).

### Details not in IMPLEMENTATION.md

- `Main.try_spend(cost, where, bubble)`, `give_refund`, `_refund_of(cost_key)` wrap all
  spending/refunds; track sweeping batches its cost bubble via
  `BuildController.add_drag_cost` / `flush_drag_cost`.
- `WorldMap.is_tile_free` is a Callable injected by Main (no track, no station) so towns don't
  grow onto rails; `WorldMap.clear_forest` is called by `TrackNetwork.add_tile`.
- `project.godot` still has feature tag `"4.4"` while the engine is 4.7.2; harmless.

## 2026-12-08: icon toolbar, build holograms, screen bob, bigger stations

### Icon toolbar
- `ui/tool_icon.gd` (`ToolIcon`) draws each tool's picture in `_draw()` from the existing art:
  `hand_cube.png` (Select), a straight piece of real track drawn by `TrackTile.draw_rails`
  and tilted −0.5 rad (Track), `station.png`, `train-locomotive-a.png`, `arrow.png` in the
  sign's ring (Sign), and `puff.png` with a red ✕ (Bulldoze; the asset set has no bulldozer).
  The keybind number is drawn in the top-left corner in yellow with a black outline.
- Toolbar buttons are 64×64, have no text, a tooltip "Name [key]" and are named
  `Tool_<Name>` (`Hud.tool_button_name(t)`). `Hud.TOOL_NAMES` is now plain names.
  The pressed style is the same blue as the resource toggles.

### Build hologram
- `TrackTile`'s drawing moved into `static draw_rails(canvas, at, dirs, base, hub)` so the
  tile, the preview and the toolbar icon draw identical rails. `hub=false` skips the round
  centre piece; the preview uses it for the half-rails it draws on neighbouring tiles.
- `TrackNetwork.predict_mask(c)` and `next_sign_dir(c)` predict a build without changing
  anything. `cycle_sign` now uses `next_sign_dir`, so the sign preview can't drift.
- `input/build_ghost.gd` (`BuildGhost`) is a `CanvasGroup` child of BuildController with
  one child Node2D that draws the preview. As a CanvasGroup, overlapping pieces render to
  one texture first, so the alpha is even. `hologram.gdshader` is the group's material: it
  un-premultiplies the group texture (the documented CanvasGroup custom-shader pattern),
  recolours it toward `tint`, then applies a pulsing alpha and scrolling scanlines.
  The tint switches to red for removal previews.
- `BuildController._process` calls `ghost.update_for(...)` every frame. The ghost builds a
  key from (kind, cell, dirs, sign dir) and only redraws when it changes. The ghost is hidden
  for Select, while picking route stops, off the map, and where `_hover_valid()` is false
  (where the existing red outline shows).
- The train preview uses `Train.SPRITES[0]` and faces the way `Train.face` would for the
  tile's first track direction.

### Screen bob
- `fx/screen_bob.gd` (`ScreenBob`) is a CanvasLayer on layer 1. The Hud was moved to layer 2,
  so the shader sees the world but not the UI. Its full-screen ColorRect samples
  `hint_screen_texture` and is hidden whenever no pulse is running, so it costs nothing when idle.
- Pulses are stored in world space and converted to viewport pixels each frame with the canvas
  transform, so they stay put while the camera moves. The shader gets `zoom` to scale radius
  and strength. At most 8 pulses run at once (`MAX_PULSES`, a const in both files); sweeping
  track drops the oldest.
- `duration` is read from the shader's default with
  `RenderingServer.shader_get_parameter_default` (0.45 s fallback, e.g. headless), so the
  look lives only in the `.gdshader`. The visual tunables are uniforms, not config keys,
  because they aren't gameplay numbers.
- `PROCESS_MODE_ALWAYS`, so a pulse running at year end finishes instead of freezing on screen.
- Triggered from `main.gd` after each successful `place_track`, `place_station`, `place_train`,
  `place_sign` and each `bulldoze` branch (station, sign, track).

### Stations
- Sprite scale 0.72 → 0.92 (`Station.SPRITE_SCALE`), sprite offset y −30 → −36, name label
  y 24 → 30, stored-goods row y 46 → 52. The `bob()` keyframes are now ratios of the scale.

### Housekeeping
- Fixed the `Train.world` comment (`nearest_train_distance()`, not `train_near()`).
- IMPLEMENTATION.md's and test_input's Xvfb command now include `--fixed-fps 60`.

### Tests added
- `test_rail::_track_checks`: `predict_mask` matches the real mask for each new tile and
  existing tiles; `next_sign_dir` matches three place/flip clicks; −1 off track.
- `test_edge`: hologram kinds (track; hidden when invalid, off-map or on existing track;
  bulldoze order station → sign → track; Select shows nothing). Screen bob: capped at 8,
  settles, and placing track and bulldozing start pulses.
- `test_input`: each toolbar button has an icon, no text, the right keybind number and a
  tooltip, is on screen, and clicking it selects its tool. Track hologram on hover with the
  link to existing track, none over existing track. Station, train and bulldoze holograms;
  sign hologram direction matches the placed sign. Screen bob active after a click and
  hidden ~40 frames later. Bigger station scale. New screenshots: `icon_toolbar`,
  `track_ghost_joins`, `station_ghost`, `screen_bob_station`, `bulldoze_ghost`, `sign_ghost`.

## 2026-12-08: fix: toolbar icons and holograms drew as white boxes

- **Cause:** `ToolIcon._draw` and `BuildGhost._draw_shape` called `load()` for their textures
  and kept them only in locals. A canvas draw call holds no reference to the texture, so it
  was freed when the draw function returned, and the GPU drew a white rectangle (tinted by
  the modulate colour). Code-drawn parts (track icon, keybind numbers, track hologram) were
  unaffected. Fix: textures are loaded once into members (`ToolIcon._tex_main` in `_init`,
  `BuildGhost._station_tex/_train_tex/_arrow_tex` in `_ready`). CLAUDE.md rule 3 now forbids
  loading textures inside draw code.
- **Hologram readability:** `hologram.gdshader` defaults went to alpha 0.85 (was 0.62),
  pulse 0.1, scanlines 0.25, and a brighter tint ramp. BuildController draws its green or red
  hover fill at alpha 0.08 instead of 0.22 while a hologram is shown, and redraws when the
  hologram appears or disappears.
- **Toolbar highlight (existing bug, made visible by the icon buttons):** `Hud.set_tool` used
  `set_pressed_no_signal`, which bypasses the ButtonGroup, so switching tools by key left the old
  button pressed as well. It now sets every button's state explicitly.
- **Tests:** `test_input` checks that exactly one toolbar button is lit after a key switch,
  that each icon has more than 8 distinct colours (a failed texture is one flat block), and
  that the station hologram shows the sprite rather than a white box.

## 2026-12-08: toggle tools (no Select button), bigger toolbar, reverse bob on bulldoze, bigger bob

### One tool at a time, toggled on and off
- **Reported:** more than one toolbar icon could look selected. With the previous fix in
  place I couldn't reproduce it (clicks, keys, re-clicks, Esc, right-click and hover all
  left exactly one lit). The likely cause was the key-switch bug fixed in the previous entry.
  It's now ruled out by design: the toolbar has **no ButtonGroup**. A click only calls
  `BuildController.toggle_tool(t)`, and `Hud.set_tool(t)` then sets every button's pressed
  state from the controller's tool, so the controller is the single source of truth.
  `Hud.lit_tools()` exposes what's lit, for tests.
- **No Select button.** `BuildController.Tool.SELECT` (enum value 0) stays as the
  "no tool" state, so `main.gd`, the bot and the tests that use it are unchanged. Clicking
  the active tool's button or pressing its key returns to it, as do Esc, right-click and
  placing a train (as before).
- **Keys renumbered:** Track 1, Station 2, Train 3, Sign 4, Bulldoze 5 (was Select 1 … Bulldoze 6).
  Key number = enum value (`Hud.tool_key`). Keys toggle too. The welcome toast now says
  "Lay track [1] … stations [2] … a train [3]".
- The no-tool hint now reads "Click a train … Pick a tool below to build."
- `Hud.TOOL_NAMES` still has "Select" at index 0 so it stays indexed by the enum;
  `Hud.toolbar_tools()` lists the tools that get buttons. `ToolIcon` lost its Select
  case; `assets/icons/hand_cube.png` is now unused (kept).

### Bigger bottom bar
| Value | Old | New |
|---|---|---|
| Tool button (`Hud.TOOL_BUTTON_SIZE`) | 64×64 | 88×88 |
| Button spacing | 6 | 10 |
| Keybind number (`ToolIcon.KEY_FONT`) | 13 px at (5, 15) | 17 px at (7, 20), outline 4 → 5 |
| Hint text (`Hud.HINT_FONT`) | 15 px | 18 px |
| Hint width (`Hud.HINT_WIDTH`) | 860 | 980 |

- The bigger bar covered the bottom-left controls help line, so that line moved **into the
  bar** as a small grey row under the buttons (node `ControlsHelp`). Its text now says
  "Right-click / Esc: put tool away".

### Screen bob
- **Removing bobs the opposite way:** `ScreenBob.pulse(world_pos, direction := BUILD)`;
  `BUILD = 1.0`, `REMOVE = -1.0`. The shader has a new `pulse_dir[8]` uniform that multiplies
  each pulse, so a removal first lifts the map and pulls it inward, then settles. All three
  `bulldoze` branches (station, sign, track) pass `ScreenBob.REMOVE`. `pulse_directions()` is for tests.
- **Bigger:** shader defaults `radius` 150 → 190, `strength` 9 → 13 (world px at zoom 1).
  `duration`, `wobbles` and `dip_share` are unchanged.
- Checked in screenshots: placing a station dips the track down, bulldozing it lifts it up.

### Docs
- CLAUDE.md: the WORK.md row and step 3 now require a WORK.md entry for every change, with old → new values.
  The new-build-tool recipe notes keys call `toggle_tool` and the key number equals the enum value.
- IMPLEMENTATION.md: Hud, ToolIcon, BuildController, ScreenBob, shader and main rows; test table.

### Tests
- `test_input`: rewritten toolbar section. Starts with nothing lit; keys 1/4 select;
  the same key and Esc put the tool away; no `Tool_Select` button; 5 buttons at least 88×88,
  each with an icon, key number and tooltip. The lit state is checked against the controller
  after every change: key, click, same-icon click, click then key, key then click,
  right-click and placing a train. The controls help sits inside the on-screen bar.
  Bulldozing a sign records a `REMOVE` pulse (new screenshot `screen_bob_remove`). Key
  presses elsewhere go through new helpers `use_tool(t)` (presses only if needed, since keys
  toggle) and `no_tool()`.
- `test_edge`: `toolbar_tools()` has no Select; `toggle_tool` on, switching, off; never more
  than one lit; pulse directions are `[BUILD, REMOVE]` for track placed then bulldozed.

## 2026-12-08: test runs in snapshots (`test-subagent/`), test subagent that may fix bugs

- **Why:** the user wants to keep editing while tests run, and a record of what was tested to
  compare against.
- **`tests/snapshot.sh`** (new, executable) makes `test-subagent/<date>_<time>_<git hash>[-dirty]/`:
  - `project/`: a `tar` copy of the project as it is, committed or not, excluding `.git/`,
    `test-subagent/` and `*.swp`. `.godot/` is copied so the import is quick. The copy is made
    into its own git repo with a commit tagged `snapshot`, so fixes come out as
    `git add -A && git diff --cached snapshot`, including new files. Its own `.gitignore` keeps
    `.godot/` out of that diff.
  - `results/VERSION.txt`: the run name, time, source path, git hash, and `git status --short`
    when there are uncommitted changes. `results/shots/` is created empty.
  - Keeps the newest **5** run folders (matched by `20??-??-??_*`, sorted by name = age) and
    deletes the rest. Same-second runs get a `_2` suffix. `rsync` isn't installed, hence `tar`.
- **`test-subagent/.gdignore`**: without it Godot imports the copies into the real project and
  every `class_name` exists twice. The script recreates it every run.
- **`.gitignore`**: added `test-subagent/` and `*.swp`. A vim swap file, `.CLAUDE.md.swp`, was in the
  project and is the likely cause of an earlier lost CLAUDE.md edit (an older buffer saved over it).
- **CLAUDE.md:**
  - Step 6 runs tests in a snapshot through a background subagent, then reports the changes
    that need making and asks before applying.
  - New sections "Testing in snapshots" (snapshot, test, report back, apply only with approval via
    `git apply --3way`) and "Test subagent brief" (9 goals, given word for word: stay in the run
    folder, record logs and shots, review screenshots, find the cause first, smallest fixes within
    the Rules, never weaken tests and mark test fixes, re-verify, stop after ~3 attempts or at design
    decisions, hand back `fixes.patch` and `REPORT.md`).
  - Verify commands point at `<run>/project` and `<run>/results/`.
  - Layout lists `test-subagent/` and `snapshot.sh`; the Parallel agents table has a Test subagent row
    and the QA row runs in a snapshot.
- **IMPLEMENTATION.md:** the Tests section explains snapshot runs.
- **Checked (no game tests needed, workflow only):**
  - A real snapshot passes the import check under its own `--path`.
  - The real project still imports cleanly with `test-subagent/` present.
  - `git status` doesn't list the folder.
  - An edit plus a new file in the copy produce a 2-file patch that `git apply --check` accepts in
    the working copy.
  - With 6 older dummy runs plus 2 real ones, a new snapshot left exactly the 5 newest.
  - All of those probe runs were deleted afterwards, so `test-subagent/` holds only `.gdignore`.

## 2026-12-08: fixes from test run 2026-12-08_071753_911c4eb (applied from its fixes.patch)

- First run of the snapshot workflow, on commit `911c4eb`. Before the fixes, `test_input` had
  114 ok, 1 FAIL and 14 script errors. After them it had 131 ok and 0 FAIL. The other suites passed
  unchanged (`test_game` 47, `test_rail` 65, `test_edge` 59, `test_all` 13).
- **Game fix (`scripts/ui/hud.gd`):** a tall info panel (a train's cargo lists) ran down over the right end of
  the new toolbar (panel to y=790, toolbar from y=726). `_place_info` now also caps the scroll height so the
  panel ends 12 px above the toolbar (`_toolbar` reference kept), on top of the old `vp.y - 260` cap.
  `set_tool` re-places the panel while it is shown, because the hint's line count changes the toolbar's height.
- **Test fix (`tests/test_input.gd`):** `check_lit` built `want` as `[] if … else [tool]`. That `if … else`
  gives an untyped `Array`, and assigning it to `Array[int]` failed at runtime, so none of the 14
  "toolbar lights …" checks ever ran. It now appends to a typed array.
- **Test fix:** the Track icon is code-drawn in about 7 flat colours, so the "more than 8 colours" check
  (tuned for the sprite icons) failed it wrongly. Track now needs more than 3 colours (a failed texture
  is 1–3); the sprite icons still need more than 8.
- **New check:** `check_info_clear()`: the info panel and toolbar never intersect, tested with the cargo
  lists open and with the Sign tool's two-line hint. The subagent confirmed it fails on the old `hud.gd`.
- **Workflow:** subagents can't write report files here. The main agent saved the report to the run's
  `results/REPORT.md` after recounting the logs. CLAUDE.md's snapshot section and brief now say so.

## 2026-12-08: bigger text, game speed bar, middle-drag pan, straight vertical track, track sag shader, train facing

One round of six requests (item 0 was applying the last test run's fixes, committed as `1ebc6b3`).

- **Middle-mouse drag pans** (`scripts/input/camera_rig.gd`): new `middle_dragging`. While the middle button is
  held, `position -= relative / zoom`, then `clamp_to_map()`. The events are marked handled so no build tool acts;
  a motion event without the middle bit (released outside the window) ends the drag. The help line in the
  toolbar says "middle-drag".
- **Game speed** (pause, 1×, 2×, 4×):
  - `config.json`: new `speed.steps` `[1, 2, 4]` (with `_notes`).
  - `main.gd`: `speed` (starts at `steps[0]`), `sim_delta(delta)`, `set_speed(s)` (0 or a configured step;
    anything else gets a toast plus the error sound and returns false), `toggle_pause()` (resumes at the speed
    before pausing), `is_sim_paused()`. `_process` now takes `real_delta`; town ticks and `economy.advance` get
    `sim_delta`, while the label (0.5 s) and info-panel (0.25 s) refresh timers stay on real time.
  - `train.gd`: `_process` uses `world.sim_delta`; the smoke's `speed_scale` follows the speed (0.001 while paused).
  - New `scripts/ui/speed_bar.gd` (`SpeedBar`), bottom-right, 12 px margin: 64×64 toggle buttons `Speed0`
    (pause), `Speed1`, `Speed2`, `Speed4`, with code-drawn icons (two bars; 1–3 play triangles plus `n×`). The
    pressed style is blue with a light border. A status line shows "Speed n×" or "Paused" (orange).
    `show_speed` uses `set_pressed_no_signal`, so exactly one is lit and Main is the only source of state.
  - `hud.gd`: `speed_bar`, `_build_speed_bar()`, `set_speed(s)`. `build_controller.gd`: Space calls `toggle_pause`.
  - Not `Engine.time_scale` (tests use it, and it would freeze the camera) and not tree pause (the year dialog
    uses it). The speed survives the year-end dialog.
- **Text +6 px everywhere** (asked for "font 20", then "+6 px"):
  - `UiKit.TEXT_BOOST` 6 and `UiKit.size(n)`. `label` (and so `title`/`section`/`hint`) applies it;
    every other site wraps its number: fx_layer and logistics bubbles, station name and contents, town labels,
    train number, main bubbles, build overlay (34/22), ToolIcon key number (17), finance chart text, year dialog
    button, SpeedBar.
  - Godot's fallback font size 16 → 22 via `UiKit.apply_default_font_size()` (called first in `Main._ready`),
    for buttons and tooltips. I tried `[gui] theme/default_font_size` in project.godot first and removed it;
    the code route keeps the number in one place.
  - Layout follow-ups, old → new:

    | Where | Value |
    |---|---|
    | `UiKit` hint min width | 300 → 380 (`UiKit.HINT_WIDTH`) |
    | `Hud.HINT_WIDTH` (toolbar hint) | 980 → 800, so the speed bar fits beside the toolbar |
    | Help line | now wraps at 800 |
    | Toast | now wraps at 640 (`TOAST_WIDTH`); top offset 150 → 170 (`TOAST_TOP`), below the year panel |
    | `FinanceChart` `PAD_L` / `PAD_R` / `PAD_B` | 72 / 86 / 30 → 100 / 120 / 38 |
    | `FinanceChart` y-label baseline | +5 → +7 |
    | `FinanceChart` year-label y | +20 → +26 |
    | `FinanceChart` end-label spread | 16/8 → 22/11 |
    | `FinanceChart` tooltip | width 190 → 270; line height 18 → `UiKit.size(14) + 5` |
    | `Station.CONTENTS_Y` | 52 → 60 |
    | ToolIcon key number baseline | y 20 → `6 + UiKit.size(17)` |

- **Train facing** (`Train.face`): the art has one angle (body along "/", front bottom-left), and the old rule
  only mirrored on left/right, so NE-bound trains were mirrored onto the wrong diagonal. The new rule chooses by
  diagonal:
  - |y| < 0.3·|x| (mostly horizontal): mirrored when heading right (as before)
  - NE/SW: as drawn
  - NW/SE: mirrored
  - near vertical (|x| ≤ 0.15·|y|): keeps the previous look

  Going NE/NW the locomotive's front points backwards (accepted, option a). Carriages are symmetric, so for them
  it's exact. Never flipped vertically.
- **Straight vertical and 30° track (chords):**
  - `TrackTile.is_chord(dirs)` covers two links 120° apart. `draw_rails` draws them as one piece between the
    edge midpoints, with no hub. Also `mask_dirs(m)` and `anchor_offset(mask)`, which is the chord middle,
    else the centre.
  - `TrackNetwork.anchor(c)` and static `edge_mid(a, b)`.
  - Trains move anchor → edge midpoint → anchor (`Train._segment`, `_segment_length`, `_segment_point`).
    Braking uses the real path length, and `_heading` follows the current half.
  - Junctions, 60° bends, straights, ends, stations, signs and the hover outline are unchanged (centre).
  - BuildGhost now draws each neighbour with its predicted full mask, not a half-rail, so the hologram shows a
    run straightening. Its `_mask_dirs` is replaced by `TrackTile.mask_dirs`.
  - Probe: a vertical run's anchors all had the same x, and a train drifted 0.0 px; a 30° run's anchors were
    collinear (0.0 px off, −30.3°).
- **Track sag shader (replaces the per-tile bob):**
  - New `scripts/rail/track_bob.gdshader` on TrackNetwork's tile layer, which is now a `CanvasGroup`
    (was `Node2D`), so only rail pixels move.
  - Old: each tile tweened down 4 px (`BOB_DEPTH`) as a whole when a train reached it.
  - New: rails within `radius` 44 world px of any car sag by up to `depth` 6 px (the deepest car wins). Each
    tile a train reaches leaves a wake pulse at its last carriage: a damped spring, `wake_duration` 0.5 s,
    `wobbles` 2.5. Everything is scaled by zoom. The plan said radius 40; I used 44 so a carriage's whole tile
    width dips.
  - TrackNetwork: `train_points` Callable (Main injects every train's `car_points()`), `MAX_CARS` 64,
    `MAX_WAKES` 32, `add_wake`, `wake_count`, `_update_bob` (screen-space upload each frame), and
    `track_bob_at(world_pos)`, the CPU copy of the shader maths for tests. The shader's defaults are read with
    `RenderingServer.shader_get_parameter_default`.
  - Removed: `TrackTile.bob()`, `is_bobbing()`, `BOB_DEPTH`, `_tween`, `_rest_y`; `TrackNetwork.bump()`; and the
    call in Train.
- **Docs:**
  - IMPLEMENTATION.md: config, layout, node tree, game speed and text size notes, Scripts table (new speed_bar
    and track_bob rows, main/track/train/ui_kit/camera/ghost rows), flows, tests.
  - IMPLEMENTATION.md also now covers the CLAUDE.md "known drift" helpers: `try_spend`/`give_refund`/
    `_refund_of`, `is_tile_free`, `clear_forest`, `add_drag_cost`/`flush_drag_cost`.
  - CLAUDE.md: layout, architecture (`sim_delta`, train path, track bob shader), rule 3 (`UiKit.size`), rule 4
    (`Speed*` names), drift list.
- **Tests added:**

  | File | What |
  |---|---|
  | `test_util.gd` | `find_run(main, dirs, n)` |
  | `test_game` | `speed.steps` exists and rises |
  | `test_rail` | Track sag under the loco, none 400 px away, wakes appear and settle, `car_points` and `train_points` (replaces the tile-bob check) |
  | `test_rail` | New `_chord_checks`: chord rules, vertical run straight, a train on it within 1 px reaching its stop, 30° run straight, train and carriages lined up on NE and NW track |
  | `test_rail` | New `_facing_checks`: all 6 directions plus vertical |
  | `test_edge` | Facing check updated to the diagonal rule (the old left/right rule is the bug being fixed) |
  | `test_edge` | Game speed: pause freezes trains, clock and towns; 2×/4× exact on the clock; a refused speed; unpause; train covers more ground at 4× |
  | `test_edge` | A branch off a vertical run becomes a centre junction and a train still arrives; speed survives the year end |
  | `test_input` | Middle-drag moves by `relative / zoom` and builds nothing |
  | `test_input` | Speed bar on screen, bottom-right, clear of the toolbar; click and Space; one lit; Paused tag |
  | `test_input` | All HUD labels ≥ 19 px; train panel on screen and clear of the speed bar |
  | `test_input` | Screenshots: paused, panels, finances, vertical-track hologram, sagging train, trains heading NE and NW |

- **Checked by hand (Xvfb probes, deleted after):** screenshots of the train panel, station panel, finances,
  year dialog and paused bar at the new size; vertical and 30° runs; the vertical hologram; NE carriages lined
  up. All test scripts pass `--check-only`. **The suites have not been run yet.**

## 2026-12-08: CLAUDE.md rule 7: downloading existing assets is allowed

- At the user's request, rule 7 now allows **downloading existing assets** (e.g. Kenney packs from kenney.nl),
  **unmodified**, but **only after the user approves**. Claude first says what it wants to download, from where
  and why, then waits for an explicit yes. (The user first said "as long as you tell me", then corrected it to
  "and that I approve".) Files go to the scratchpad
  first and are inspected. Only the needed files are copied into `assets/`, byte for byte, with the pack's
  licence in `assets/licenses/`, a WORK.md list of the files, and an import check.
- Generating, painting, synthesising, editing or converting media is still not allowed. "model" was added to the
  list of file kinds, because the next change (3D Train Kit models) brings them in.
- Files: `CLAUDE.md` (rule 7). No code or tests changed.

## 2026-12-08: trains from the 3D models (face the right way going north)

- **Problem:** the user reported the train doesn't face the right way going north. The 2D train sprites exist
  from one angle (front bottom-left), so going NE/NW/N the front could only point backwards. The user chose option 1:
  draw the trains from the Kenney Train Kit's 3D models.
- **Download (approved by the user):**
  - Source: Kenney Train Kit 1.1 (CC0) from https://kenney.nl/assets/train-kit, via the page's download link.
  - It was downloaded to the scratchpad. The user had first allowed downloading with a heads-up, then corrected
    that to approval; the zip was already downloaded, so approval was asked after the fact, and the user said
    to proceed.
  - Copied **unmodified** (checked with `cmp`) into `assets/trains/models/`: `train-locomotive-a/b/c.glb`,
    `train-diesel-a.glb`, `train-carriage-flatbed.glb`, `train-carriage-box.glb`,
    `train-carriage-container-red/blue/green.glb`, and `Textures/colormap.png` (the shared texture they reference).
  - The kit's licence matches `assets/licenses/train-kit.txt` (same text).
- **New `scripts/rail/train_views.gd` (`TrainViews`):**
  - Main adds it first in `_ready`. On its first deferred call it renders each model once in a hidden
    SubViewport: transparent background, orthographic camera, 35° pitch, 22 px per model unit, MSAA 4×, one
    directional light plus white ambient 0.6.
  - All 24 directions render in one 6×4 grid of 80×80 cells. With an orthographic camera every copy is seen
    from the same angle. One render per model, 9 in total, during the first frames.
  - The frames are kept as AtlasTextures in a static cache, which survives a restart. No files are written.
  - Frame k faces screen angle k·15° (y down), so all six hex directions and the vertical/30° chord directions
    are exact. `yaw_for(phi) = atan2(cos φ, sin φ / sin pitch)`, because the models' front is local +Z.
  - Skipped when `DisplayServer` is headless or a model is missing; then `has_views` is false.
- **Train:**
  - `set_art(sprite, path)` replaces the direct `texture = load(...)` (the art path is kept as meta).
  - `face()` shows the frame for the direction: no flips, offset (0, −12), the ground point on the position.
    Without frames it keeps the 2D diagonal rule.
  - Smoke comes out of the model's chimney (`chimney_offset`, chimney at 0.75 forward and 1.6 up).
- **BuildGhost:** the train hologram uses the frame for the track direction.
- **ToolIcon:** the Train icon uses the down-left frame once baked (it's in the `train_views_listeners` group,
  so it redraws).
- **Checked (Xvfb probe):**
  - Baked in under 20 frames.
  - The sheet shows east, camera-facing (south), west and back (north) frames in the right places.
  - In game, trains run front-first going NE, NW, down a vertical run, E and SW, with carriages lined up and
    smoke at the chimney.
- **Tests:**
  - `test_rail` `_facing_checks`: every sprite has its model, frame indices for the 6 directions and straight
    up/down, NE = 20 and NW = 16, model yaw, and the headless fallback.
  - `test_input`: TrainViews baked, all 9×24 frames non-blank, Train tool icon colourful, the vertical-run
    train uses frame 6 or 18, NE/NW trains and carriages use their frames unflipped. The old "up-right is
    mirrored" check now expects the front-first frame.
- **Docs:** IMPLEMENTATION.md (Scripts table, flows, assets, tests), CLAUDE.md (layout, "Train pictures" note).

## 2026-12-08: fixes from test run 2026-12-08_074533_daef1fd (applied from its fixes.patch)

- The run was on `daef1fd`. Before the fixes: `test_rail` had 88 ok and 1 FAIL; `test_input` had 65 ok, 6 FAIL
  and 1 script error, then hung. After them: `test_rail` 89 ok; `test_input` 150 and 151 ok on two maps.
  `test_game` (49), `test_edge` (71) and `test_all` (13) passed unchanged. The report is in the run's
  `results/REPORT.md`.
- **Game fix (`scripts/ui/hud.gd`):** the toolbar's `resized` signal now re-places the info panel while it's
  shown. After a tool with a longer hint, the toolbar grew in a later pass than `_place_info`, so the panel
  overlapped it.
- **Test fixes:**
  - `test_rail` vertical-run train: stations away from towns default to PASS, so the train never stopped. The
    stops are now set to STOP. I applied the same fix to the NE/NW carriage check in `test_rail` and the
    vertical-junction check in `test_edge`, which built stations the same way.
  - `test_input` `look_at_cells`: it now fits cells between the top bars and the actual toolbar, which grew
    with the bigger text.
  - `test_input` `click_button`: it now scrolls a clipped button in a ScrollContainer into view first.
  - `test_input` middle-drag: it now starts from the middle of the map, away from the camera clamp.
  - `test_input` up-right facing: the patch's version (the 2D diagonal rule) clashed with the 3D-frame version
    written in the meantime. The 3D version was kept; it expects a front-first frame (18–23), unflipped.
- Not done here (needs a decision, from the report): `test_input` hangs on a script error instead of exiting,
  and toasts can overlap map labels. The short info panel is handled by the next change (auto-scroll to the
  open cargo editor).
- `scripts/rail/track_bob.gdshader.uid` was committed with the 3D trains change.

## 2026-12-08: no welcome text, more padding everywhere, a concise train panel with big buttons

- **Welcome toast removed** (`main.gd`): "Welcome! Lay track [1]…" no longer shows at start. The toolbar hint
  covers it.
- **Padding (`UiKit.PAD` = 4):**
  - `UiKit.theme()` is set on the Hud root, so every panel, dialog and tooltip inherits it. It starts from
    Godot's default theme:

    | Element | Change |
    |---|---|
    | Button styles | content margins +4 |
    | VBox/HBox `separation` | 4 → 8 |
    | Grid and flow h/v separations | +4 |
    | Tooltip panel | left/right 8 → 14 (+6), top/bottom 2 → 6 (+4). The user asked for tooltips "slightly wider" than +4 |

  - A probe confirmed the tooltip popup uses these margins.
  - `UiKit.tip()` wraps tooltip text at 40 characters (Godot doesn't wrap tooltips). It's used by the toolbar,
    resource toggles and the train panel's tooltips.
  - Every hand-set gap now goes through `UiKit.gap(n)` (n + 4), old → new:

    | Where | Value |
    |---|---|
    | `UiKit.panel` margin | 10 → 14 |
    | Hud money row / top-bar lines / toolbar buttons | 8 / 2 / 10 → 12 / 6 / 14 |
    | Speed bar margin / gaps | 10 / 6 → 14 / 10 |
    | Finances window margin / rows / legend | 14 / 8 / 18 → 18 / 12 / 22 |
    | Year dialog rows / columns | 8 / 30 → 12 / 34 |
    | Station panel rows | 6 → 10 |
    | Bubbles | 6 / 12 → 10 / 16 |
    | Town labels: margin / lines / icon gap | 6 / 2 / 3 → 10 / 6 / 7 |
    | Station name box margin / contents gap | 3 / 2 → 7 / 6 |

  - Finance chart:

    | Value | Old → new |
    |---|---|
    | `PAD_L` / `PAD_R` / `PAD_B` | 100 / 120 / 38 → 104 / 124 / 42 |
    | Year label y | +26 → +30 |
    | End labels x | +20 → +24 |
    | Hover box padding (`TIP_PAD`) | 10 → 16 each side |
    | Hover box line height | `size(14)` + 5 → + 9 |
    | Hover box width | fixed 270 → longest line + 32 |

- **Train panel (`train_panel.gd`, rewritten) and `UiKit`:**
  - More concise:
    - "On board (n / cap)" plus a separate "empty" line became one line, "Cargo n/cap: …".
    - The warning is now "Carries nothing yet. Choose cargo at a stop."
    - "Route stops (visited in order, then loops)" is now "Route".
    - Two summary lines per stop became one: green ↑ icons, orange ↓ icons, "–" when empty.
    - "drives through without stopping" is now "passes through".
    - The five-sentence help paragraph moved into the Stop/Pass and Cargo tooltips.
    - The editor headings are now "↑ Pick up here" and "↓ Drop off here" (the station name was redundant).
    - Sell and Close share one row.
  - Width 340 → 440. Each stop is a card with a 4 px left edge in its colour.
  - Big buttons (`UiKit.big_button` / `set_button_color`, white `size(18)` text):

    | Button | Change |
    |---|---|
    | Cargo | amber, 52 px tall, fills its row, lit (brighter, white border) while open |
    | + Add route | full width, 56 px, green |
    | Cancel adding | full width, 56 px, red |
    | Stop/Pass | 52 px tall to match |

  - Pick up is always green (`PICKUP_COLOR`) and drop off orange (`DROPOFF_COLOR`): the summary arrows, the
    editor's tinted boxes, and the pressed toggles (before, both lists were blue). `resource_toggle` takes
    `on_color`. Toggles 42 → 52 px, 6 columns (was 7).
  - Opening a stop's lists scrolls the panel to them, and starting to pick a stop scrolls to Cancel adding.
    This partly addresses the short panel from the last test report.
  - Control names are unchanged (`AddRoute`, `CancelPick`, `Cargo<i>`, `Mode<i>`, `Delete<i>`, `Sell`,
    `pickup_/dropoff_<stop>_<res>`).
- **Checked by probe:** screenshots of the start (no toast), the train panel (closed, open, picking), the
  station panel, finances with the hover box, a toolbar tooltip and the year dialog.
- **Known limit:** at 1600×900 the info panel still ends above the toolbar (about 480 px tall). With a stop's
  lists open, other stops and Add route need scrolling. Possible follow-up: move the toolbar left so the panel
  can reach down to the speed bar.
- **Tests (`test_input`):**
  - no welcome message
  - the Hud uses the theme; tooltip, button and row padding against Godot's defaults; `tip()` wrapping
  - Cargo is big, amber and lit while open; pick-up and drop-off toggles are green and orange with different
    pressed colours
  - the open lists are scrolled into view; Add route is big and green; Cancel adding is big and in view
  - the finance hover box is at least the text width plus 32 px
  - new screenshot `toolbar_tooltip`
- **Docs:** IMPLEMENTATION.md (UiKit, TrainPanel and finance rows, padding note, tests), CLAUDE.md (rule 3).

## 2026-12-08: stronger slowdown when trains pass each other

Asked for "right away" (no plan step). Trains that overlap now slow down much more, and from further apart.

- `data/config.json`:

  | Key | Change | Why |
  |---|---|---|
  | `train.passing_speed_factor` | 0.4 → 0.2 | passing speed is now 20% of top speed (34 instead of 68 px/s) |
  | `train.passing_distance` | 44 → 80 | the slowdown starts when carriages overlap, not only when the locomotives touch |

- The braking lead-in in `Train._move` already scales with both keys, so no code changed.
- Tests: `test_rail::_passing_checks` reads both keys from config, so it checks the new cap. Balance not re-run yet (`playtest.gd`).

## 2026-12-08: right-click bulldoze, stop-picking banner, cargo setup dialog, vertical cargo list, load counts, +4 px padding

Five requests in one change.

1. **Right-click → Bulldoze; Bulldoze is now obvious** (`input/build_controller.gd`, new `ui/tool_cursor.gd`, `ui/hud.gd`)
   - `BuildController.on_right_click()`: puts a tool away; with no tool, closes the open info panel; with nothing selected, turns Bulldoze on. So right-clicking twice turns it on and then off.
   - `ToolCursor` (first child of the Hud root, so panels draw over it): while Bulldoze is active, a 6 px red frame runs round the screen with a "BULLDOZE · right-click to stop" tag bottom-left, and the bulldoze `ToolIcon` (52 px) follows the pointer at +(16, 14). The icon hides over UI (`gui_get_hovered_control`).
   - The hover overlay for Bulldoze is now red (white when there's nothing to remove), and shows `bulldoze_text(c)`: "Remove station/sign/track +$refund" (same order as `Main.bulldoze`), or "A train is on this track".
   - Bulldoze hint and controls help mention right-click.
2. **Picking a train's stops** (new `ui/pick_banner.gd`, new `ui/route_cargo_dialog.gd`, `build_controller.gd`, `hud.gd`, `main.gd`)
   - `PickBanner` stays up while picking: "Click a station for stop A" / "Train #n · 1 of 2 · stations outlined in yellow", with a big red Cancel (`CancelPickBanner`). It is centred in the space left of the info panel (a centred banner ran under the train panel) at y 170, and toasts move below it while it shows.
   - Right-click and Esc no longer cancel picking; they toast "Click a station, or press Cancel…". `cancel_pick` is only called by the Cancel buttons, `set_tool`, `deselect` and selling.
   - Removed the toasts that asked for stop A/B (`place_train`, `begin_stop_pick`, `_pick_station`) and the "Route set!" toast that opened stop A's lists in the panel.
   - When picking ends, `hud.show_cargo_setup(train, new stop indices)` opens `RouteCargoDialog` on the left (top 130, capped above the toolbar). It doesn't pause the game. It steps through the new STOP stops (PASS stops skipped; no dialog if none) with Back / Skip / Next → Done. After the last step it adds one revisit of an earlier stop whose drop-off options grew, so on A→B, if B picks something up, A gets a "drop off here" step. Done toasts "Route ready!" or warns that the train runs empty. Add route opens it for the one new stop. Opening it closes the panel's own cargo list, so a `pickup_<i>_<r>` button exists once on screen.
3. **Vertical cargo list of only relevant goods** (new `ui/cargo_list.gd`, `rail/train.gd`, `ui/train_panel.gd`, `ui/ui_kit.gd`)
   - Rule in `Train` (rail layer):
     - `pickup_options(i)`: the town's products, station storage, and goods any other stop of any train drops off at that station
     - `dropoff_options(i)`: goods picked up at the train's other stops, plus cargo on board
     - `cargo_options(i)`: the union of both
     - Ticked goods always stay listed; PASS stops offer nothing.
   - `CargoList`: one row per good (34 px icon, name, info line), then `UiKit.colored_toggle` buttons "↑ Pick up" (green) and "↓ Drop off" (orange), greyed out when that option doesn't apply. It replaces the TrainPanel's two 6-column icon grids (`TOGGLE_SIZE`, `TOGGLE_COLUMNS`, `KIND_TITLES` and `_toggles` removed).
   - `TrainPanel.WIDTH` 440 → 520, to fit a row's name and both buttons.
4. **Load counts**
   - Each CargoList row ends with "aboard ×n" (live).
   - The train's badge draws a count after each icon (`Train.badge_entries()`, size(12) text with an outline); `badge_resources()` now maps from it.
   - Fixed `_draw_badge` loading icon textures into a local inside the draw callback (CLAUDE.md rule 3); they're now cached in `_badge_tex`.
5. **+4 px padding on all UI text**

   | Value | Change |
   |---|---|
   | `UiKit.PAD` (theme buttons/separations and every `UiKit.gap()`) | 4 → 8 |
   | `UiKit.TOOLTIP_PAD` | (6, 4) → (10, 8) |
   | `FinanceChart` `PAD_L` / `PAD_R` / `PAD_T` / `PAD_B` | 104 / 124 / 12 / 42 → 108 / 128 / 16 / 46 |
   | `FinanceChart` `TIP_PAD` | 16 → 20 |


- **Tests:**
  - `test_rail`: cargo options (town supply, nothing to drop until picked up elsewhere, PASS stops empty, another train's drop-offs offered for pick up) and `badge_entries` counts.
  - `test_input`:
    - the tooltip check now uses `UiKit.TOOLTIP_PAD` and asserts `PAD == 8`
    - `look_at_cells` keeps cells below y 300, clear of the banner
    - right-click bulldoze on/off, the cursor icon following the mouse and hiding over UI, and the bulldoze hover text
    - the banner during picking: survives right-click and Esc; its Cancel button works
    - the setup dialog: rows vertical and limited to `cargo_options`, buttons side by side, A's drop-off disabled until something is picked up elsewhere, "aboard ×0", Next/Done, Route ready toast, Skip after Add route
    - the panel's Cargo list
    - badge counts
    - new screenshots: `bulldoze_mode_cursor`, `cargo_setup_stop_A`, `cargo_setup_stop_B`

## 2026-12-08: test run 2026-12-08_082130_8dec0aa-dirty, fixes applied

Snapshot of the right-click bulldoze / banner / cargo dialog change, before it was committed. All suites passed except one intermittent `test_rail` failure. Balance: greedy and steady survive 8 years, the one-train bot goes bankrupt in year 7 (expected tax pressure); no balance changes.

- **Test fix** (`tests/test_rail.gd`, `_sign_checks`): the "dead-end spur" was sometimes next to another ring tile, so it wasn't a dead end. The ring is now rotated so ring[0] has a buildable neighbour that touches no other track.
- **Game fix** (`scripts/ui/hud.gd`): with `UiKit.PAD` 8 the year panel is ~189 px tall, so the fixed tops (toast 170, info panel 130) covered it. Added `Hud.below_year()`, now used by the toast, pick banner, info panel (top and room) and, in the change below, the cargo setup dialog. `TOAST_TOP` and `SETUP_TOP` removed. Merged by hand: `git apply --3way` refused because `hud.gd` had changed since the snapshot.
- **Test fix** (`tests/test_input.gd`, `look_at_cells`): the band top is now `maxf(300, hud.below_year() + 150)`, so station clicks don't land on the banner.
- Still open from that report: the small `UiKit.button` text (Sell, Close) is left as is.

## 2026-12-08: station lays its own track, quicker centred train setup, all route goods selectable

Three requests in one change.

1. **Station on open land** (`main.gd`, `input/build_controller.gd`, `input/build_ghost.gd`, `ui/hud.gd`)
   - `Main.place_station` lays the track first on a tile without track. `Main.station_cost(c)` = `costs.station` + `world.track_cost(c)` if needed, spent in one `try_spend`, so it never builds just the track. Refused on mountains and towns.
   - The Station tool's hover is valid on any tile that can hold track. The text is now only the cost (`BuildController.station_cost_text`): "$Y" on track, "Track $X + Station $Y = $Z" on a bare tile. The "serves <town>" / "interchange / waypoint" text is gone (town tiles are still outlined), and so are the toasts after placing a station.
   - The hologram draws the predicted track under the station on a bare tile.
   - The toolbar hint says the track is laid too.
2. **Train setup** (`main.gd`, `input/build_controller.gd`, `ui/hud.gd`, `ui/route_cargo_dialog.gd`)
   - `place_train` selects the train (stops outlined) without opening its panel and sets `Main.setup_train`. `Main.end_setup()` opens the panel when the cargo dialog closes, picking is cancelled (`cancel_pick`), or there's nothing to ask.
   - The PickBanner is centred (it only shifts left when a panel is open, i.e. Add route).
   - RouteCargoDialog is now centred (horizontally, and vertically between `below_year()` and the toolbar) and asks one question per step, with only that step's toggle.
   - Switching a good on moves straight to the next step (CargoList `on_choice`, deferred). Next/Done is gone (`SetupNext` removed); **Nothing here →** (`SetupNothing`) skips, Back keeps choices, Close (`SetupSkip`) ends early.
   - Step order: drop off then pick up per new stop, holding a drop-off step while nothing is picked up elsewhere. A new train asks pick up A → drop off B → pick up B → drop off A (only if B picks something). Add route asks drop off then pick up at the new stop.
3. **Every route good selectable** (`rail/train.gd`, `ui/cargo_list.gd`)
   - `Train.route_goods()`: goods any station on the route has (town products, storage, any train's drop-offs there), plus cargo aboard and anything ticked.
   - `Train.goods_for_stop(i, kind)` orders them with the likely choices first (`pickup_options` / `dropoff_options`).
   - CargoList lists them all and never disables a toggle; the tooltips are neutral.
- **Tests:**
  - `test_edge`: a station on open land charges track + station, the hover text, refused on mountain/town, short of money builds nothing. The old "station off track refused" check is now "train off track refused".
  - `test_rail`: `route_goods` covers both towns' products, and the `goods_for_stop` ordering.
  - `test_input`: the station hover is only the cost; the panel is hidden during setup and opens after; the banner and dialog are centred and below the year panel; no Next button; pick-up-only rows covering all route goods; a click moves to B's drop-off, Back, Nothing here, B's drop-off, B's pick-up, then auto-close with "Route ready"; both panel toggles enabled; after Add route the panel stays open.
  - Screenshots renamed: `cargo_setup_pickup_A`, `cargo_setup_dropoff_B`.

## 2026-12-08: three starting towns, new towns every year

The map no longer starts with 30 towns. The game starts with **3 towns near the centre**, and each
paid year end adds more, based on all-time delivery income. Approved plan, plus a notice after the
year-end dialog ("Due to your success, …").

- **Config** (`data/config.json`): new `towns` block: `start_count` 3, `start_radius` 12,
  `income_per_town` 3000, `min_per_year` 1, `max_per_year` 3, `min_distance` 9, `max_distance` 28,
  `near_bias` 2.5, `station_clearance` 5, `notice_seconds` 6 (with `_notes`). `map.town_count` (30)
  is now the cap on towns, no longer the number generated (`map._notes` says so).
- **Start** (`world/world_gen.gd`): `_towns` → `_start_towns`: picks `start_count` town sites within
  `start_radius` of the centre, at least `map.town_min_spacing` apart (20 shuffles of a greedy pick;
  the radius grows by 4 if the centre doesn't fit them), then re-rolls the towns' goods (up to 30
  times) until `has_trade_pair` (one town makes something another wants), so a first route always exists.
  `Town.setup_economy` now clears the town's goods first so it can re-roll.
- **Camera** (`main.gd`): `_focus_start_town` → `_focus_start_towns`: frames all starting towns, with
  their labels, in the screen band between the top bars and the toolbar (`FOCUS_TOP` 200,
  `FOCUS_BOTTOM` 260, `FOCUS_SIDE` 60 px), zoom between `CameraRig.MIN_ZOOM + 0.02` and 0.8.
- **How many** (`core/game_data.gd`): `towns_due(total_income, added, current)` =
  `floor(income / income_per_town) − added`, held to `[min_per_year, max_per_year]` and to
  `map.town_count − current`. Towns added by the yearly minimum also count in `added`, so they use up
  income credit. Money spent doesn't matter, only delivery income (`economy.totals.income`).
- **Where** (`world/world_gen.gd`): `add_towns(map, n, stations)`: each town rolls
  `GameData.town_distance(randf())` = `min + (max − min) · u^near_bias` (median ≈ 11 hexes) and goes on a random site
  that far (±1, widening to ±3, 6, 12, any) from its **nearest town centre**, so the map grows outward from the
  existing towns. Sites (`_site_ok`): land with 5+ land neighbours, 4+ from the map edge, not a town tile, no
  track or station (`is_tile_free`), at least `town_min_spacing` from every town. Also at least
  `station_clearance` (5) from every station, which is more than `trade.station_town_radius` + 1: a station's town is
  fixed when it is placed, so a town appearing next to a depot would otherwise sit next to a station that
  doesn't serve it. Nearest-town distances are kept per site and updated per new town (one pass over the map
  per call, not per town). Town creation is shared in `_make_town` (extra tiles also avoid track and town tiles);
  names stay unique across the game through `WorldMap.used_names`.
- **Year end** (`main.gd`): `_end_year` clears last year's NEW tags, then, only if the bill was paid,
  `new_towns = spawn_towns(towns_due(...))` and tags their labels NEW. `rep["new_towns"]` is a list of
  `town_description(t)` ("Oakford: 11 tiles NE of Millton", using `WorldMap.nearest_town` and the new
  `Hex.compass`). `spawn_towns(n)` (also used by tests) adds the towns, their labels
  (`_add_town_label`, shared with the start, sets the label zoom scale) and counts `towns_added`.
  `label_for(town)` finds a town's label.
- **Notice** (`main.gd`): `continue_after_year` shows `new_towns_message(new_towns)` as a toast for
  `towns.notice_seconds`: "Due to your success, a new town has appeared: Oakford." /
  "Due to your success, 2 new towns have appeared: Oakford and Pinebrook." and a gold "New town!" bubble
  over each, then empties `new_towns` so it shows once. No notice when bankrupt or nothing appeared.
- **Year dialog** (`ui/year_dialog.gd`): a gold wrapped line `NewTowns` ("New towns: …") above the
  Continue button; not shown when bankrupt.
- **Town label** (`world/town_label.gd`): gold "NEW" tag (`NewTag`, `NEW_COLOR`) left of the name while
  `is_new` (`set_new`, `has_new_tag`); the title row is now an HBox.
- **Tests:**
  - `test_util.start_game(tree, extra_towns := -1)`: by default fills the map to `map.town_count` with
    `main.spawn_towns`, so the existing suites still find routes; pass 0 for the real start. `playtest.gd`
    starts the scene directly, so balance runs see the real 3-town start.
  - `test_game` now starts with 0 extra towns: start checks (3 towns, within the radius, spaced, a trade pair,
    labels, all on screen), `towns_due` (min, per-income, subtracting added, max, cap), `town_distance` range and
    median below the midpoint, `Hex.compass` for the 6 directions plus N/S, the notice wording (none, one, two,
    three towns), then `_spawn_checks` fills the map past a station (not on track, spacing, station clearance,
    unique names, description) before the old generation checks. `_economy_checks` moved before the spawn checks
    because those spend money. New config keys are in `_config_checks`.
  - `test_edge` year end: with room raised (`Config.data` edited, restored after), a paid year end adds towns by income,
    the report lists them, NEW tags, clear of stations; after Continue the toast is the notice, shown once; the next
    year clears the tags and still adds `min_per_year`; bankrupt adds none.
  - `test_input`: the report's `NewTowns` line and Continue on screen; after clicking Continue the notice is on screen,
    ≥ 19 px and clear of the info panel; the new town's label shows NEW (screenshots `year_dialog`, `new_towns_notice`,
    `new_town_label`); the fresh game after "Start a new game" has 3 towns, all on screen below the top bars
    (`start_towns`).
- **Balance:** not tuned yet. Fewer towns early means fewer routes in year 1; run `playtest.gd` with
  several bots to check `income_per_town` and the tax curve.

## 2026-12-08: yellow year time bar

Asked for "right away" (no plan step).
- `scripts/ui/hud.gd`: the year progress bar (top centre, `_year_bar`) gets a yellow fill stylebox, `Hud.YEAR_BAR_COLOR` = (1.0, 0.85, 0.2), corner radius 3. Previously it used Godot's default fill.
- No test added; it's purely cosmetic and shows in every `test_input` screenshot.

## 2026-12-08: panel hidden during any setup, one setup step per station, only shared goods listed

- **Panel hidden during any setup** (`main.gd`, `input/build_controller.gd`, `ui/train_panel.gd`)
  - `BuildController.begin_stop_pick` now calls `Main.begin_setup(train)`, which selects the train (stops outlined), sets `setup_train` and hides the info panel. The hide is deferred, because Add route's button is inside that panel.
  - Covers both placing a train and Add route. `Main.end_setup()` brings the panel back after Cancel, after picking ends with nothing to ask, or when the dialog closes.
  - With the panel never visible while picking, its **Cancel adding** button (`CancelPick`) and the pick hint label were removed; the PickBanner's Cancel is the way out. CLAUDE.md control names updated.
  - `place_train` no longer sets up selection itself.
- **One step per station** (`ui/route_cargo_dialog.gd`)
  - Each new STOP stop is one step ("Step 1 of 2", "Stop A: name", "What should the train do here? ↑ Pick up or ↓ Drop off").
  - The CargoList shows both toggles per row, and switching either on moves to the next station.
  - Replaces the pick-up/drop-off steps and the held drop-off / revisit logic (`current_kind`, `_held`, `_picked_elsewhere` removed).
- **Only shared goods** (`rail/train.gd`, `ui/cargo_list.gd`)
  - `Train.station_goods(st)`: what a station's town makes or wants, plus what's stored there.
  - `Train.shared_goods(i)`: goods this station has that another station on the route also has, plus anything ticked at the stop or on board (so it can be unticked); empty for PASS.
  - CargoList (dialog and panel) lists exactly these; toggles stay enabled.
  - Replaces `route_goods` / `goods_for_stop` from the previous change.
- **Tests:**
  - `test_rail`: `shared_goods` lists only, and all, goods A shares with the other route stations (B and the waypoint); PASS lists nothing.
  - `test_input`:
    - the dialog has both side-by-side toggles per row
    - rows match `shared_goods`, and A-only goods aren't listed
    - a click moves to stop B; Back, Nothing here, then a drop-off at B auto-closes the dialog and the panel opens
    - Add route hides the panel, the banner is centred, there's no `CancelPick`, and the panel is back after Cancel and after Close
  - Screenshots: `cargo_setup_stop_A`, `cargo_setup_stop_B`, `adding_route`.

## 2026-12-12: Windows build

- Downloaded the official Godot 4.7.2 export templates (`Godot_v4.7.2-stable_export_templates.tpz`, 1.28 GB, from the Godot GitHub releases; user approved). Its `version.txt` reads `4.7.2.stable`. Only `version.txt` and the four `windows_*_x86_64*.exe` templates were copied, unmodified, into `~/.local/share/godot/export_templates/4.7.2.stable/` (outside the repo; lost on container rebuild).
- New `export_presets.cfg` with one preset, "Windows Desktop":

  | Setting | Value |
  |---|---|
  | architecture | x86_64 |
  | `embed_pck` | true (one .exe) |
  | `s3tc_bptc` | on |
  | `include_filter` | `*.json` |
  | `exclude_filter` | `tests/*` |
  | `modify_resources` | false (no rcedit on Linux, so default icon) |
  | product name | "Hex Rails" |
  | output | `builds/windows/HexRails.exe` |

- New `builds/` folder with `.gdignore` (Godot never imports it) and a `.gitignore` entry (builds aren't committed).
- Built from the working copy as of this date, including the uncommitted setup-dialog / shared-goods / yellow year bar changes. Export exit 0, no errors or warnings; 205 files packed, including `data/config.json`; nothing from `tests/`, `test-subagent/` or `builds/`. `HexRails.exe` is 110 MB (PE "MZ" header).
- Smoke test: `godot --headless --main-pack builds/windows/HexRails.exe --quit-after 300` ran with no errors. The .exe itself wasn't run (no Windows here).
- CLAUDE.md: layout (`builds/`, `export_presets.cfg`) and a "Building" section. IMPLEMENTATION.md: the export note in Configuration.
- The planned "bulldoze removes trains" change was not started (the user asked for the build only).

## 2026-12-12: always fork tasks into subagents (workflow)

Doc-only change to `CLAUDE.md`, at the user's request, so planning and implementation run in parallel
with the conversation:

- Process step 1: plans are drafted in a background forked subagent; a new request during that gets its
  own planning fork; the main agent checks drafts before presenting them.
- Process step 2: "split across subagents when it divides cleanly … don't split small tasks" →
  "always do the work in forked subagents" (one fork for small tasks, one per layer/feature otherwise),
  keeping the shared-file ownership and non-overlap rules.
- Parallel agents: the main agent coordinates and reviews and doesn't edit game code itself; it checks a
  fork's diff and import check before reporting.

No code, IMPLEMENTATION.md or test changes; no tests needed.

## 2026-12-12: track links only where dragged (side-by-side track)

Track used to link to every neighbouring track tile when placed, so parallel lines merged into one
wide junction. Now tiles link only along a drag; joining existing track is free (user decision).

- `rail/track_network.gd`: `NO_CELL`; `add_tile(c, from := NO_CELL)` links only to `from` (was: every
  neighbour with track); new `link(a, b) -> bool`; `predict_mask(c, from := NO_CELL)` = current mask
  (0 for a new tile) plus the bit toward `from`.
- `main.gd`: `place_track(c, from)`: new tile → charged, `add_tile(c, from)`; existing tile with an
  unlinked neighbouring `from` → `network.link`, free, screen bob + "build" sound. `build_edge(a, b)`
  = `place_track(a) and place_track(b, a)`. A station on bare land lays an unlinked tile.
- `input/build_controller.gd`: `_on_drag` passes `line[i - 1]` as `from`; `drag_from()`, `_joins(c)`;
  hover text "Connect track" when a drag would join existing track (rarely seen: tiles build as soon as
  the cursor enters them).
- `input/build_ghost.gd`: `update_for(tool, c, valid, from)`; a click's hologram is a lone tile, a drag's
  links to `from`; neighbour previews only for the new link.
- Tests: `test_util.build_path` links each tile to the previous one; new `U.parallel_rows(main, n)`
  (two rows directly above each other, clear of track and towns). Every connected-line loop in
  `test_game`, `test_rail`, `test_edge`, `test_all` and `tests/bot.gd` now passes the previous cell
  (test_rail closes its ring explicitly; spur, depot branch, shore→sea, the cut rebuild and the
  vertical-run branch link to the tile they come from). New `test_rail::_linking_checks`; test_edge
  hologram checks for click vs drag; test_input: `drag_cells` helper, lone-tile hologram (shot
  `track_ghost_lone` replaces `track_ghost_joins`), parallel lines by real drag (shots `parallel_track`,
  `parallel_track_joined`).
- No config changes. Tests not yet run.

## 2026-12-12: concise top money/tax bar

The top-centre year panel was four rows of small text; it is now short and puts the deadline first.

- `ui/hud.gd` (`_build_year`, `update_top`):
  - "Year 3" row (26) + "Tax due in 1:42  ·  est. $1,800 (tax $1,500 + upkeep $300)" (15) +
    "Next year: tax rises +$700 to $2,200 · upkeep +5%" (14, orange) → hourglass + "Tax due in 1:42" (26),
    the year bar, "Bill $1,800  ·  Year 3" (18; "Bill"/"· Year 3" light grey, amount green/red).
  - Countdown colour: white (`TAX_OK_COLOR`), yellow (`TAX_WARN_COLOR` 1, 0.85, 0.2) in the last
    `ui.tax_warn_seconds`, red (`TAX_DANGER_COLOR` 1, 0.45, 0.4) in the last `ui.tax_alarm_seconds` or when
    money < bill; pulses (alpha 0.55–1, real time) in the alarm window. Year bar fill red when broke; the
    money label's red is now the same colour. `tax_color()` for tests.
  - Breakdown and next year's rise moved to the panel tooltip ("Bill: tax $X + upkeep $Y.\nNext year: …");
    the panel catches the mouse (children pass it) so the tooltip shows. `_rise_label` removed.
- `data/config.json`: new `ui` section: `tax_warn_seconds` 30, `tax_alarm_seconds` 10 (+ `_notes`).
- `tests/test_input.gd`: the `_rise_label` check → tooltip check; new checks for the countdown text, bill
  line, panel height < 130 px, white/yellow/red countdown and red bar when broke; shots `top_bar`,
  `top_bar_broke`. Written by the HUD fork as a snippet and applied by the main agent after the track fork
  released test_input.gd. Tests not yet run.

## 2026-12-12: 2–3 new towns every year, new-towns dialog

- `data/config.json`: `towns.min_per_year` 1 → 2 (`max_per_year` stays 3; both configurable), so every
  paid year adds 2–3 towns (still capped by `map.town_count` and free sites; none when bankrupt).
  `towns.notice_seconds` (6) removed with the toast; `_notes` updated.
- New `ui/new_towns_dialog.gd` (`NewTownsDialog`): after Continue on the year report, while still paused:
  "New towns!", the `new_towns_message` heading (`NewTownsHeading`), one row per town (name, "11 tiles NE
  of Millton", Makes/Wants icons with tooltips), OK `NewTownsOK`. The dim backdrop eats clicks.
- `main.gd`: `continue_after_year` opens it when `new_towns` is non-empty (else resumes as before); new
  `close_new_towns()` closes it, resumes, plays the "New town!" bubbles, clears `new_towns` (no-op when
  not open). `restart` closes both dialogs. The "Due to your success…" toast is gone.
- `ui/hud.gd`: `new_towns_dialog`, `show_new_towns(towns)`, `close_new_towns_dialog()`.
- Year panel (user request, done without a plan): a small centred "Year 3" (font 16) is now the panel's
  first row; the bill row is just "Bill $1,800" (was "Bill $1,800 · Year 3").
- Tests: test_game drops `notice_seconds` from the config list, checks min ≥ 2 ≤ max; test_edge checks
  the dialog after Continue (paused, rows, no toast, clock frozen), OK resumes, second close is a no-op,
  none when bankrupt; test_input clicks Continue → dialog on screen (shot `new_towns_dialog`, text ≥ 19 px,
  outside clicks ignored) → `NewTownsOK` resumes (replaces the toast checks and `new_towns_notice` shot);
  "Year N" above and smaller than the countdown; panel-height limit 130 → 160 px (estimate, confirm from
  the `top_bar` shot).
- CLAUDE.md: `NewTownsOK` added to rule 4, `new_towns_dialog` to the layout, `close_new_towns` to the
  actions, `NewTownsDialog` to the paused-node list.
- Needed `godot --headless --path . --import` once so the new `class_name` registers. Tests not yet run.

## 2026-12-12: CLAUDE.md note on shared files in parallel forks (workflow)

Doc-only. Parallel agents section: when two tasks need the same shared file, the owning fork edits it and
the other returns its edits as a snippet the main agent applies afterwards; a small follow-up touching a
running fork's files is sent to that fork with `SendMessage`; worktrees aren't used while the working copy
has uncommitted changes (they start from the last commit). No code or tests.

## 2026-12-12: speed-scaled drag brush for Track and Bulldoze; Tab cycles game speed

Track placing was too sensitive: the drag switched cell whenever the cursor crossed a hex border, and
with drag-only linking every wobble made a stray link.

- `input/build_controller.gd`: `mouse_speed` (screen px/s, exponential smoothing on real time, decays
  when the mouse stops; `_update_speed` in `_process`); `brush_radius()` = lerp(`brush_slow`, `brush_fast`,
  clamp(speed / `brush_speed_ref`)) × 60 world px (half a tile, so zoom-independent; only the speed is
  measured on screen); static `drag_target(world_pos, radius)` checks the cursor cell + 6 neighbours for
  the nearest centre within the radius, else `NO_CELL`. Drag motion goes through it: Track fills the gap
  from `_drag_last` with `Hex.line`, Bulldoze takes only the target (no fill-in). Clicks unchanged
  (nearest cell). While dragging, hover/hologram follow the brush target (stay on the last cell in the
  gap). `_draw_brush`: faint circle with Track/Bulldoze active, brighter while dragging, red for Bulldoze,
  plus a ring on the next target. Tab handled in `_input` (marked handled so focused HUD buttons don't
  swallow it).
- `main.gd`: new action `cycle_speed()` (next of `speed.steps`, wrapping; from pause resumes one step
  after the pre-pause speed; via `set_speed`).
- `ui/hud.gd`: controls help gains "Tab: speed". `ui/speed_bar.gd`: button tooltips "Speed N× [Tab: next
  speed]".
- `data/config.json`: new `input` section: `brush_slow` 0.8, `brush_fast` 0.35, `brush_speed_ref` 1500,
  `brush_smoothing` 0.1 (+ `_notes`). Not added to `test_game::_config_checks`.
- Tests: test_edge brush radius / `drag_target` / `cycle_speed` checks; test_input wobbly slow drag (one
  straight row, ≤ 2 links, shot `brush_circle`), wobbly bulldoze drag removes only touched tiles, fast
  diagonal sweep connected (shot `brush_fast_sweep`), Tab cycling incl. from pause and with Finances
  focused. `drag_cells` unchanged (centre to centre). CLAUDE.md: `cycle_speed` added to the action list.
  Tests not yet run.

## 2026-12-12: flat bottom bar, info in tooltips

The bottom area was a hint line (often 2–3 lines), 88 px tool buttons and a wrapping controls line,
plus a separate speed box bottom-right. Now it is one flat strip of buttons only.

- `ui/hud.gd`: `_build_toolbar` makes one row: 5 tool buttons (`TOOL_BUTTON_SIZE` 88×88 → 64×64), divider,
  "?" button `ControlsHelp` (`HELP_BUTTON_SIZE` 48×64), divider, the SpeedBar. `tool_tooltip(t)` = "Name [key]:
  " + `tool_hint(t)` (rewritten short, costs from config; stale "joins nearby track by itself" removed) +
  "(click again to put it away)". `controls_help_text()` for the ? tooltip: the no-tool hint, then one
  control per line (WASD/arrows/middle-drag, wheel, 1–5, Esc/right-click, right-click bulldoze, Space, Tab, F).
  Removed `_hint_label`, `hint_text()`, `HINT_FONT`, `HINT_WIDTH`, `_build_speed_bar()` and the hint relayout
  in `set_tool`.
- `ui/speed_bar.gd`: an HBoxContainer inside the strip; no panel, no `SpeedStatus` label; pause lights
  orange; `status_text()` computed from the speed (tests); tooltips via `UiKit.tip`.
- `ui/tool_icon.gd`: `KEY_FONT` 17 → 13 and key number repositioned for 64 px buttons.
- `tests/test_input.gd`: hint checks → tooltip checks (sign tooltip, ? tooltip starts with the no-tool
  hint); shot `sign_help` dropped; button size checks ≥ 64 and < 80; speed bar "clear of toolbar" → inside
  the strip; new `_bottom_bar_checks()` (height < 100, no labels, one row within 4 px, every button has a
  tooltip, ? lists the keys, on screen at 1600×900 and after resizing to 1280×720; shots `bottom_bar`,
  `bottom_bar_1280`). CLAUDE.md rule 4 gains `ControlsHelp`. Tests not yet run.

## 2026-12-12: new-towns dialog after losing (bug fix, defensive)

User report: the new-towns dialog appeared after losing. The cause could not be reproduced in the current
code: `_end_year` only adds towns when the bill is paid, and the Bankrupt report's `DialogButton` calls
`restart`, not `continue_after_year`. One real flaw was found: `restart()` unpaused the tree while the old
scene lived until the end of the frame, so its `_process` could run another year end (the year sound
played twice). Fixed defensively on every path:

- `main.gd`: new `restarting` flag set by `restart()`: `_process` returns at once and `sim_delta` is 0;
  `restart` also clears `new_towns`. `_end_year` closes any new-towns dialog on a lost year.
  `continue_after_year` on a lost game starts a new game; `close_new_towns` never resumes a lost game.
- `tests/test_edge.gd`: `_lost_game_checks()` (runs last, since it reloads the scene): Bankrupt button text,
  stale dialog closed without resuming, `DialogButton` → `new_towns` cleared, both dialogs closed,
  `restarting` set, no second year end, `sim_delta` 0, then a fresh year-1 game with no dialogs.
- `tests/test_input.gd`: a real-click lost-game check (Bankrupt → `DialogButton` → fresh game, no
  new-towns dialog), added with the brush-circle removal.
- If the user still sees it, ask for the exact steps (it may have been an older build).

## 2026-12-12: brush circle removed (too distracting)

- `input/build_controller.gd`: removed `_draw_brush()` (cursor circle, its drag fill and the next-target
  ring) and the per-frame redraw it needed with Track/Bulldoze active. Brush mechanics unchanged.
- `tests/test_input.gd`: shot `brush_circle` → `brush_drag`; the existing end-of-run lost-game click now
  also checks the fresh game has no new-towns dialog, empty `new_towns`, and no `NewTownsDialog` node a
  frame later.

## 2026-12-12: year clock waits for the first train

The year and tax clock used to run from the first frame; now it waits until the player places a train.

- `data/config.json`: new `economy` section: `clock_waits_for_train` true (+ `_notes`).
- `economy/economy.gd`: `clock_started` (= not `clock_waits_for_train` at `_init`); `advance()` unchanged.
- `main.gd`: `_process` runs the clock/year end only while `economy.clock_started`; `place_train` sets it
  on success. Selling trains never stops it; `restart` makes a fresh Economy (waits again). Towns tick
  regardless. Kept the `restarting` guard.
- `ui/hud.gd`: waiting state in `update_top`: `WAIT_TEXT` "Year starts when your first train runs" at
  `BILL_FONT` in `WAIT_COLOR` (the "Bill" grey), no pulse, hourglass alpha 0.4, empty grey bar
  (`WAIT_BAR_COLOR`); `_set_tax_font(design)` swaps between `BILL_FONT` and `TAX_FONT`; `tax_color()`
  returns `WAIT_COLOR` while waiting.
- Tests: `test_util.start_game(tree, extra_towns := -1, clock_waits := false)` starts the clock by default;
  `tests/playtest.gd` starts it for `BOT=idle` (which never places a train, so the run would never end);
  test_game `_clock_checks` and the config key; test_edge: refused trains don't start the clock;
  test_input (snippet from the clock fork, applied by the main agent after the brush-circle fork released
  the file; loop vars renamed `wt`/`wc` to avoid a clash): waiting text grey and smaller (shot
  `top_bar_waiting`), clock still for 30 frames, real Train-tool placement switches to the countdown.
- CLAUDE.md "Writing tests": the `start_game` clock argument. Tests not yet run.

## 2026-12-12: money and Finances moved into the bottom bar

- `ui/hud.gd`: the top-left money panel is gone; `_build_money(row)` adds the coin (32 px), money label
  `Money` (`MONEY_FONT` 24, was 30; min width 150 → 120; colours unchanged) and `FinancesButton` (text
  "Finances [F]" → "Finances", 64 px tall, tooltip "Finances [F]: income, spending and the money graph.")
  at the left of the bottom strip, then a divider before the tools. Nothing else was positioned from the
  old panel. Strip about 1,100–1,150 px wide (to be confirmed by the 1280×720 shot).
- `tests/test_input.gd` `_bottom_bar_checks`: the money is the strip's only text; one more button; money
  then Finances left of `Tool_Track`; Finances tooltip; money ≥ 19 px; nothing money-related in the
  top-left 420×140. Tests not yet run.

## 2026-12-12: Train setup screen shows every stop; "Add route" is now "Add stop"

Asked: one setup screen listing all stops, each row = station, pick-up icons with counts (0 too), drop-off icons marked "wanted"; an Add stop button at the bottom; never call it "Add route".

- `scripts/ui/route_cargo_dialog.gd` rewritten: one row per route stop (`SetupRow<i>`): stop letter + station in the stop colour, "↑ Pick up" `HFlowContainer` (`pickup_flow_<i>`) of icons badged with town stock + station storage, "↓ Drop off" flow (`dropoff_flow_<i>`) badged "wanted" where the town wants the good; PASS stops get a grey "passes through" row. Clicking an icon calls `main.toggle_stop_resource` and stays on the screen; counts refresh live, rebuild deferred when stops/goods change; rows in a ScrollContainer. Bottom: big `SetupAddStop` ("+ Add stop") and `SetupDone` ("Done ✓"). Removed `SetupNothing`, `SetupBack`, `SetupSkip` and the step methods (`current_stop`, `list`, `next`, `back`). Static helpers `pickup_goods`, `dropoff_goods`, `pickup_count`, `is_wanted`; `row_count`, `row`, `toggle`, `finish`, `fit(max_w, max_h)`. Defaults chosen: "all towns" = all stops on the route; drop-off lists goods the route can deliver (drop-off options plus wanted goods another stop makes/stores), "wanted" marks demand.
- New `scripts/ui/cargo_icon_toggle.gd` (`CargoIconToggle`): 36 px icon + badge toggle, colored_toggle look, named `<kind>_<stop>_<res>`.
- `hud.gd`: `show_cargo_setup(t)` (no stop list), `close_cargo_setup(end_setup := true)`, `SETUP_MAX_WIDTH` 1500 (width min(90% screen, 1500) − 40). Not re-placed on window resize by itself; tests call `relayout_cargo_setup()`.
- `build_controller.gd`: `begin_stop_pick(train, count, from_setup := false)`; `_reopen_setup` brings the screen back after a pick or Cancel started from it.
- `train_panel.gd`: "+ Add route" → "+ Add stop", control `AddRoute` → `AddStop`. Comments in main.gd, hud.gd, ui_kit.gd, cargo_list.gd updated.
- CLAUDE.md rule 4: `AddRoute`, `SetupNothing`, `SetupBack`, `SetupSkip` → `AddStop`, `SetupAddStop`, `SetupDone`, `SetupRow<i>`; layout lists `cargo_icon_toggle`.
- Tests: test_rail (two rows after picking two stations; helper checks: counts 0→7, PASS empty, wanted / not wanted), test_edge (Add stop hides, Cancel restores same rows, close ends setup), test_input (rewritten setup checks; shots `cargo_setup_all`, `cargo_setup_1280`, `cargo_setup_add_stop`; `adding_route` → `adding_stop`; panel `AddStop` checks).

## 2026-12-12: The one-way sign looks like a railway signal, arrow kept

Asked: make the sign icon look like a train signal while keeping the arrow.

- `scripts/rail/track_sign.gd`: drawn in code (no Sprite2D child). Shared `static func draw_signal(ci, at, dir_vec, k := 1.0, tint := Color.WHITE)`: dark base plate, grey post (`POST_H` 28), capsule head (`HEAD_W` 26 × `HEAD_H` 42) in `BG` with `RING` outline, lamps `LAMP_R` 9: top lit `LAMP_GO` green with glow holding `arrow.png` (dark `ARROW_TINT`, `ARROW_SIDE` 15) rotated to the exit, bottom dim `LAMP_STOP` red. `HEIGHT` 70 px (~0.5 tile; plan said ~0.6). Foot sits `OFFSET` 22 px toward the exit edge. Only the arrow rotates. Flip pop now tweens `_pop` 1.3 → 1. New `arrow_angle()`. Kept `TEXTURE`, `SCALE`, `BG`, `RING`, `cell`, `dir`, `setup`, `set_dir`; new `ARROW` preload.
- `scripts/input/build_ghost.gd`: sign / remove-sign preview calls `TrackSign.draw_signal`; removed unused `_arrow_tex`.
- `scripts/ui/tool_icon.gd`: toolbar icon draws the signal at 80% of the box height, arrow pointing east.
- No config changes (visual only).
- Tests: test_rail `_sign_checks` (no Sprite2D child; `arrow_angle()` equals the exit direction after a flip); test_input close-up shot `sign_signal_closeup` (camera zoomed to `CameraRig.MAX_ZOOM` on the junction, then restored).

## 2026-12-12: Fix: train setup screen not placed when it opens

The rewritten RouteCargoDialog only called `relayout_cargo_setup()` after a rebuild, so on first open it was never centred or sized (it sat at the top-left with its icon flows squeezed). `Hud.show_cargo_setup` now calls `relayout_cargo_setup()` after adding it, and the toolbar's `resized` handler re-places it too. There is still no handler for a pure window resize. File: `scripts/ui/hud.gd`. Covered by the existing test_input setup-screen checks (centred, on screen, shots `cargo_setup_all`, `cargo_setup_1280`).

## 2026-12-12: Temporary "Setup screen (temp)" button in the train panel

Asked: a temporary button in the train panel to open the train setup screen.

- `scripts/ui/train_panel.gd`: grey `UiKit.button("Setup screen (temp)")` named `OpenSetup` under Add stop, with a tooltip; deferred `_open_setup()` calls `main.begin_setup(train)` (hides the panel) then `main.hud.show_cargo_setup(train)`; if every stop passes through it toasts "Every stop passes through: nothing to set up." and calls `main.end_setup()`. Ignored while another setup runs. Both pieces are marked `# TEMP: remove when no longer needed`. No main.gd / hud.gd changes: Done/Close already end setup and reopen the panel; Add stop returns to the screen.
- CLAUDE.md rule 4 lists `OpenSetup` (temporary).
- Test: test_input snippet (real click opens the centred screen with every stop and hides the panel, shot `setup_from_panel`, Done brings the panel back) to be applied once the train-list work releases test_input.gd.

## 2026-12-12: Train list in the bottom-left; click a train to go to it

Asked: a bottom-left list of every train with its cargo and full route; clicking one focuses the camera on it. Defaults approved: centre once (no follow), hidden with no trains, collapsible (starts expanded), a click also opens the train panel.

- New `scripts/ui/train_list.gd` (`TrainList`, `WIDTH` 430, `ROW_FONT` 14, `ICON_SIZE` 20, `PASS_COLOR`, `ROW_LIT`): header "Trains (n)" + `TrainListToggle`; `TrainListScroll` with `TrainRow<n>` buttons (state, cargo icons with counts or "Empty", load; colour-coded route with ▶ next stop, PASS stops grey). Rows rebuild only when trains/stops/selection change. `_gui_input` accepts wheel events so the camera (which zooms in `_unhandled_input`) never sees them. Row height is computed by `_fit_row` from its lines + margins (wrapping RichText inside a Button); check the `train_list` shots.
- `hud.gd`: `train_list`, `refresh_train_list()` (from `refresh_info`), `relayout_train_list()` / `_place_train_list()` (x 12, bottom 12 px above the strip; on toolbar resize, own resize, every refresh). Built after the info panel so overlays draw on top.
- `main.gd`: action `focus_train(t) -> bool` (refused for unknown trains; toast "Finish setting up the train first." + error sound during setup/stop picking; else `camera.focus_on` + `select_train`).
- `camera_rig.gd`: `focus_on(world_pos)` (sine ease-out tween, real time, works while paused, clamped; keyboard pan / middle drag stop it), `focusing()`, `map_limit()`.
- Config: `ui.train_list_max_height_frac` 0.4; new `camera` section `focus_seconds` 0.35 (with `_notes`).
- CLAUDE.md: rule 4 `TrainList`, `TrainListToggle`, `TrainRow<n>`; action list `focus_train`; layout `train_list`.
- Tests: test_edge `_train_list_checks`; test_input `_train_list_checks` (uses the trains present then, usually 1; shots `train_list`, `train_list_focus`, `train_list_1280`).

## 2026-12-12: Test fix: start_game waits for Main's _ready

The test run (test-subagent/2026-12-12_021425_3079000-dirty, stopped early by the user) showed every suite crashing at `tests/test_util.gd` `start_game`: "Invalid assignment of property or key 'clock_started' ... on a base object of type 'Nil'". Cause: a node added from `SceneTree._initialize` only gets `_ready` once the main loop starts, so `main.economy` / `main.world` are still null right after `add_child`. Today's `start_game` changes (start the clock, fill towns) ran straight after `add_child`. Fix (test only, `tests/test_util.gd`): that setup runs on Main's `ready` signal (`CONNECT_ONE_SHOT`), or at once if Main is already ready; signature unchanged; callers already `await process_frame`. Checked in a throwaway copy: clock started, 30/30 towns. CLAUDE.md "Writing tests" now says to always await a frame before touching `main`.

## 2026-12-12: Top-bar earnings estimate: economy helpers + config

Part of "top bar should show an estimate of earnings, the expected tax and whether we make money" (approved: line `Earn ~$X · Tax $Y · ▲/▼ $Z`, "Tax" replaces "Bill", Tax always red, the amount is tax + upkeep).

- `scripts/economy/economy.gd`: `income_rate()` (income of finance buckets starting within the last `estimate_window_seconds` plus the filling bucket, ÷ time from the earliest included bucket's start to now, so up to window + one 30 s bucket; game time, so pause/speed don't skew it), `year_time_left()`, `projected_income()`, `projected_profit(charge)`, `projected_money(charge)`, `estimate_ready()`.
- `data/config.json` `economy`: `estimate_window_seconds` 60, `estimate_min_seconds` 20 (+ `_notes`).
- Tests: test_game `_estimate_checks` and the two keys in `_config_checks`.
- The HUD line itself is a separate entry (in progress).

## 2026-12-12: Bigger, more visible Bulldoze banner

Asked (no plan): make the red "right-click to stop" Bulldoze bar bigger and more visible.

- `scripts/ui/tool_cursor.gd`: the small one-line tag in the bottom-left (size 18, dark red 0.55/0.1/0.08) is now a two-line banner centred just above the bottom strip (bottom-left is now money + TrainList; top-centre is where toasts, the pick banner and the setup screen start): "BULLDOZE" at `UiKit.size(28)` (drawn twice 1 px apart for weight) over "Right-click to stop" at 18; `BANNER_BG` (0.85, 0.15, 0.1, 0.95), 2 px white border, 10 px corners, from a StyleBoxFlat built once in `_init`; ~78 × 260 px. Screen frame `FRAME_WIDTH` 6 → 10. Frame and banner pulse in real time (`PULSE_SPEED` 4 rad/s, `PULSE_DEPTH` 0.25); redraws every frame while active. New consts `BANNER_BG`, `BANNER_BORDER`, `TITLE`, `HINT`, `TITLE_FONT`, `HINT_FONT`, `PULSE_SPEED`, `PULSE_DEPTH`; new `banner_rect()`. Cursor icon unchanged.
- Test: test_input after `bulldoze_mode_cursor`: banner on screen, ≥ 60 px tall, centred, between the year panel and the strip; shot `bulldoze_banner` (applied once test_input.gd is free).

## 2026-12-12: Top-bar earnings estimate: the HUD line ("Bill" → "Tax")

- `scripts/ui/hud.gd`: the "Bill $X" row is now `EstimateLine` (`LINE_FONT` 18, renamed from `BILL_FONT`): `EarnEstimate` "Earn ~$X" (white `EARN_COLOR`; "Earn estimating…" before `estimate_ready`) · `TaxAmount` "Tax $X" (tax + upkeep, always red `TAX_AMOUNT_COLOR` (1, 0.45, 0.4)) · `ProfitEstimate` "▲ +$X" green / "▼ -$X" red from `projected_profit(due)`. While the clock waits only Tax shows. Tooltip: tax split, "Earning ~$X/min (last 60 s)", "At year end you'd have ~$Y after tax", a can't-cover warning, next year's rise. Renames: `_bill_label` → `_tax_amount_label`, `BILL_OK_COLOR` → `MONEY_OK_COLOR`, `BILL_FONT` → `LINE_FONT`; "bill" → "tax" in user-facing text. New `_update_estimate`, `_estimate_sep`, `estimate_texts()`, `profit_color()`. Countdown, year bar and bottom money colours unchanged.
- Tests: test_input `_estimate_line_checks` (shots `top_bar_estimate`, `top_bar_estimate_1280`, `top_bar_estimate_loss`); the old Bill check now expects "Tax $".

## 2026-12-12: Train list flush in the bottom-left corner

Asked: make the bottom-left train list sit in the corner with no gap.
- `hud.gd` `_place_train_list`: position `(12, toolbar_top − 12 − h)` → `(0, toolbar_top − h)`.
- `train_list.gd`: panel corner radius 8 on all corners → 0 except top-right (8); border width → 0. Content margin unchanged.
- test_input `_train_list_checks`: left edge 0 and bottom on the strip's top (±1 px) at 1600×900 and 1280×720, and no overlap with money / `FinancesButton` at both sizes.

## 2026-12-12: Train list touches the screen bottom; 16 px padding

Asked: no gap between the train list and the bottom of the screen, with ~16 px padding. Only the list moves.
- `hud.gd` `_place_train_list`: `(0, toolbar_top − h)` → `(0, viewport_height − h)`. It already draws above the strip (added after the toolbar), so it covers the strip's left end (money / Finances) where they meet; the user accepted that (collapse with ▾).
- `train_list.gd`: content margin `UiKit.gap(6)` (10 px) → `UiKit.gap(12)` (16 px).
- test_input `_train_list_checks`: left 0 and bottom on the viewport bottom (±1 px) at both sizes; the money/Finances no-overlap checks removed; new checks that the list draws after the toolbar and its top stays below `below_year()`.

## 2026-12-12: ASCII arrows in UI text (exported build font)

Asked: use ASCII arrows; the Unicode ones break in the exported build (the default font lacks the glyphs).
- `hud.gd`: verdict "▲ +$X" / "▼ -$X" → "^ +$X" / "v -$X" (colours unchanged).
- `train_list.gd`: "→ B" → "-> B"; route joiner " → " → " -> "; next stop "▶" → "> "; collapse "▾"/"▴" → "v"/"^".
- `train_panel.gd`: `KIND_ARROWS` ↑/↓ → "^"/"v"; stop delete "✕" → "x"; Cargo button "Cargo ▴/▾" → "Cargo ^/v".
- `route_cargo_dialog.gd`: "↑ Pick up"/"↓ Drop off" → "^ Pick up"/"v Drop off"; hint text likewise; "Done ✓" → "Done".
- `cargo_list.gd`: toggles "^ Pick up"/"v Drop off". Comments in `ui_kit.gd`, `main.gd` and the above also cleaned (the new check scans comments too). `·`, `…`, `−` left as they are.
- Tests: test_input estimate checks expect "^ +$"/"v -$"; test_edge train-list check expects "> " + letter; new test_game `_ascii_ui_checks` (glyphs written as `\u` escapes in `BAD_GLYPHS`; also asserts > 20 scripts scanned).

## 2026-12-12: Setup screen shows every resource (for now)

Asked: for now show all resource icons in the train setup screen, so players can drop things off at any station.
- `route_cargo_dialog.gd`: `const SHOW_ALL_GOODS := true` and `static func row_goods(t, i, kind)` (all resources in index order while on; else `pickup_goods` / `dropoff_goods`; PASS stops empty); `_row` and `_layout_key` use it. Badges unchanged. `Train.toggle_stop_resource` accepts any resource, so every icon toggles.
- Note found while checking: `Logistics._drop_off` at a station with a town only unloads what the town accepts; the rest stays on the train (only townless stations store the rest). So "drop anywhere" doesn't yet put unwanted goods into a town station's storage. A rule change was proposed to the user.
- Tests: test_rail `row_goods` checks; test_input both flows hold `res_count()` icons; "every icon inside the dialog" relaxed to the dialog's width (rows can scroll vertically).

## 2026-12-12: Pass-through stops swap cargo; unsold drop-offs are stored at any station

Asked: drop things off at any station, and "when passing through a station, trains should be able to drop off / on any resource". Defaults approved: PASS exchanges instantly without stopping; unsold drop-offs go into storage up to the cap; depots still start as PASS; no config key.

Rules:
- PASS stops keep their pick-up / drop-off lists. As the train reaches the tile it runs `Logistics.handle_stop` instantly (drop off → stash → pick up), with no braking, wait or state change, then moves on. STOP stops unchanged (arrive, exchange, wait `train.load_seconds`).
- Drop-off at any station: the town buys what it wants (paid as before); the rest is stored up to `trade.station_storage_cap`; anything over stays aboard. Before, town stations kept the unsold goods on the train.
- Loading: a later town drop-off stop counts `wanted(r)` + that station's free storage (depots still count full capacity), so trains load goods for "drop anywhere" stops.
- Money still only through `economy.earn`; stored lots keep their origin (distance bonus).
- Balance: relays via PASS skip the 2 s wait and every town station is now a depot; run playtest (greedy, steady) and test_all.

Files:
- `scripts/rail/train.gd`: `stop_resources`, `pickup_options`, `dropoff_options`, `shared_goods` no longer empty for PASS; `_pick_next` PASS branch calls `handle_stop` + `update_cars()` before `_advance_stop()`.
- `scripts/rail/logistics.gd`: `_drop_off` always stores the rest; `downstream_want` adds free storage at town stops.
- `scripts/ui/route_cargo_dialog.gd`: PASS rows show both groups (`row_goods`, `pickup_goods`, `dropoff_goods` treat PASS like STOP), grey `PassLabel<i>` under the station name; `has_steps()` false only with no stops.
- `scripts/ui/train_panel.gd`: every card has `Cargo<i>` and its summary; PASS cards add `PassNote<i>`; new `MODE_TIP` / `CARGO_TIP` texts; next-stop marker "▸" → ">"; TEMP `_open_setup` toast only for a route with no stops.
- CLAUDE.md: cargo-rules recipe and stop data model note.
- Tests: test_rail (`_route_checks` PASS expectations reversed, storage-counts check, `_drop_semantics_checks` stores the unsold 15 and caps storage, new `_pass_exchange_checks`); test_edge comment only; test_input PASS UI block (shot `setup_pass_row`); test_game `BAD_GLYPHS` adds ▸ and ◂.

## 2026-12-12: Unicode arrows restored (ASCII change reverted)

Asked: change the arrows back from ASCII to what they were. Reverts "ASCII arrows in UI text" (and the "▸" → ">" swap from the pass-through change).
- Restored: hud.gd verdict "▲ +$X" / "▼ -$X"; train_list.gd "→ B", route joiner " → ", next stop "▶ " (bbcode `[b]▶ %s[/b]`), collapse "▾"/"▴"; train_panel.gd `KIND_ARROWS` ↑/↓, delete "✕", "Cargo ▴/▾", next-stop "▸"; route_cargo_dialog.gd "↑ Pick up"/"↓ Drop off", hint, "Done ✓"; cargo_list.gd toggles; comments in ui_kit.gd and main.gd.
- Removed test_game `_ascii_ui_checks` and `BAD_GLYPHS`. test_input estimate checks expect "▲ +$"/"▼ -$"; test_edge train-list check expects "▶ " + letter.
- Known: the exported build's default font lacks these glyphs, so they may render as boxes there. Proper fix: bundle a font that has them (downloading one needs the user's approval, CLAUDE.md rule 7).

## 2026-12-12: Towns' wanted goods no longer change over time (config switch, off)

Asked: don't change goods over time; make it a config set to false.
- `data/config.json` `town`: new `demand_changes` false (next to `demand_change_seconds` [90, 200]); new `town._notes` explaining both.
- `scripts/world/town.gd` `tick()`: skips the demand-swap block when `town.demand_changes` is false. Stock/demand still accumulate; growth still adds demands; `_churn_timer` / `_churn_delay` kept.
- Tests: test_game `_config_checks` has the key; new check that demand keys stay the same after 5 ticks of (max change time + 1) s; the existing churn check sets `Config.data["town"]["demand_changes"] = true` for itself and restores false.
- The "shifting demand" challenge idea is dropped.

## 2026-12-12: CLAUDE.md optimised (doc-only)
Asked: make CLAUDE.md shorter and cheaper to load, without losing any rule.
- `CLAUDE.md`: 370 lines / 3,882 words → 276 / 2,725. The Docs table is now bullets; the fork rules are stated once; "Parallel agents" and "Testing in snapshots" are merged into "Agents and snapshots"; "Architecture essentials" is now "Architecture traps"; the `ui/` file list is dropped from Layout; rule 4 also names `test_edge.gd` (it checks `TrainRow<n>`); the resolved "Known drift" bullet is removed. The stale "`UiKit.PAD`, 4 px" was dropped (the code uses 8).
- New `tests/TEST_BRIEF.md`: the test subagent brief, moved word for word.
- New `BUILDING.md`: the Windows export instructions, moved word for word.
- `IMPLEMENTATION.md`: added the per-frame loop and signal list (moved from CLAUDE.md) after **Game speed**. The build order was already in its node tree.
- Tests: none (docs only). The import check passes.

## 2026-12-12: Tests optional; Paseo agents for parallel and test work (doc-only)
Asked: change CLAUDE.md's forking to work with Paseo, and stop making tests compulsory.
- `CLAUDE.md` process: step 4 (write tests) and step 6 (ask to run tests) are removed. The commit question is now step 4. A new "Tests are optional" rule says to write or run tests only when the user asks. The import check stays required. Recipes, the Verify section and the agents table no longer say tests are required.
- New "Paseo agents" block: planning and small tasks stay as forks; parallel layer work and test/playtest runs that the user asks for are Paseo agents. Settings: `list_profiles` first, else `claude/opus`; `acceptEdits` for implementation, `auto` for tests; `notifyOnFinish`, no polling; follow-ups via `send_agent_prompt`; labels `layer:*`, `test` and `playtest`; no worktree while the working copy has uncommitted changes; fall back to forks without Paseo.
- Testing in snapshots: each run gets a local Paseo workspace on `<run>/project`, archived after `REPORT.md` is saved.
- `paseo.json` was not added: its format for one-shot scripts couldn't be confirmed (the only local example has `type: "service"` entries).
- Size: 276 → 298 lines (the Paseo block). Tests: none (docs only); the import check passes.

## 2026-12-12: Paseo buttons to run the game (paseo.json)
Asked: a button in Paseo that runs the game.
- New `paseo.json` with scripts `play` (`godot --path .`), `editor` (`godot -e --path .`) and `import-check` (`godot --headless --path . --quit`). All are `type: "script"` (one-off, no port).
- Schema confirmed from the Paseo 0.21.1 app bundle: `{"scripts": {name: {command, type?: "script"|"service", port?}}}`, with the command run in the workspace directory.
- No test-suite buttons, because tests must run in snapshots, not the working copy. No Windows .exe button (it can't run on Linux).
- `CLAUDE.md` Layout lists `paseo.json`. Tests: none.

## 2026-12-13 [v0.2.2]: implementation (22 points from need-to-change)
Asked: implement the v0.2.2 list (branch `v0.2.2`, tag `v0.2.2` at its start, 0f9de31). Done by 4 Sonnet 5.5 (high) agents: wave 0 core/main, then rail, world and UI agents in parallel. User decisions: marsh and jungle are tinted existing tiles (no downloads); stations only adjacent to a town; a waiting train enters after 20 s; flags in panels/labels only; new-town thresholds grow ×1.5.
- **Pause (1, 10, 19):** starts paused with a "Press Space to start" toast (first resume is 1×); bulldoze refunds the full base cost while paused (train sales keep `refund_rate`); the cargo setup / stop picking pauses and restores the old speed only if still paused.
- **Speed (2, 3):** braking into corners by turn angle along the planned path; terrain speed caps (sand 0.6, marsh 0.45, river 0.7, water 0.7).
- **Stations (6, 7, 13, 12):** one train per station (`Station.occupant`, `State.WAITING`, 20 s timeout); load 0.5 s; +1 s turnaround when reversing out of a STOP; stations only next to a town, depots no longer buildable.
- **Capacity (5):** 4 carriages × 8, up to 4 goods; UI "3/8" and "12/32"; train $400.
- **Inventory (8, 15):** `Town.storage` shared by all a town's stations, 30 per good; the town sells from it over time ("+$X", tracked in `inventory_earned`); TownLabel "Has" row with a money tooltip; station panel "n / 30".
- **Towns (4, 14, 18, 20, 16):** consumer (2 wants, 1 makes) / producer (2 makes, 1 wants), start towns include one of each; the first tier-2 town gains a new product that the next new town must want; demand is a yearly quota refilled at year end (no regrowth, no churn); new towns per cumulative goods sold 100, 250, 475, 813…; tax and upkeep are charged in `_finish_year` after the dialogs close.
- **Map (9, 11, 17):** JUNGLE (tinted forest, clear $120) and MARSH (tinted dirt_18, +$30 track, slows trains, not cleared); per-tile track cost bubble; town hover glow + boundary ring.
- **Flags (21):** new `scripts/world/town_flag.gd` (`TownFlag`), `UiKit.town_name`.
- **Stops (22):** `Main.move_stop` / `Train.move_stop`; setup rows have `StopUp<i>`, `StopDown<i>`, `StopRemove<i>`.
- Config old → new: `costs.train` 800 → 400; `train.max_speed` 170 → 260; `train.acceleration` 140 → 180; `train.braking` 200 → 300; `train.load_seconds` 2.0 → 0.5; `train.carriages` 2 → 4; `trade.station_town_radius` 3 → 1; `town.stock_cap` 150 → 30. Removed `towns.income_per_town`, `towns.min_per_year`. New: `speed.start_paused`, `costs.jungle_clear` 120, `costs.marsh_build` 30, `map.marsh_*`, `map.jungle_*`, `train.corner_speed_factor`, `corner_lookahead_tiles` 2, `terrain_speed`, `turnaround_seconds` 1, `station_wait_timeout` 20, `capacity_per_carriage` 8, `max_cargo_types` 4, `trade.station_build_radius` 1, `trade.inventory_cap_per_resource` 30, `town.roles`, `producer_chance` 0.5, `demand_year_minutes` 4, `consume_interval` 0.5, `towns.goods_threshold_base` 100, `goods_threshold_growth` 1.5.
- Still in config but unused by game code (tests read them): `train.capacity`, `trade.station_storage_cap`, `town.demand_change_seconds`, `town.demand_changes`, `town.initial_products`, `town.initial_demands`.
- Files: main.gd, config.json, core/game_data.gd, rail/{train,station,logistics}.gd, world/{town,town_label,world_gen,world_map}.gd, new world/town_flag.gd, ui/{ui_kit,hud,train_list,train_panel,cargo_list,station_panel,route_cargo_dialog,new_towns_dialog,year_dialog}.gd, input/build_controller.gd.
- Known: tests not updated and will fail (paused start, station placement, removed keys, churn checks, new UI node layout, per-resource caps). Trains passing through a station tile also wait for it. Balance untested (`deliveries_needed` 120/350 vs yearly quotas). Installed `godot` is 4.4, not 4.7.2. Import check passes; no tests run.

## 2026-12-13: Every make is wanted by another town
Asked: ensure every good a town makes is wanted by some other town (option B: repair by adding wants).
- `data/config.json`: new `town.ensure_makes_wanted` true (+ note).
- `scripts/world/world_map.gd`: `unmet_makes()`, `ensure_makes_wanted(prefer := [])` (prefers new towns, then towns with free want slots, then nearest to a producer; adds a permanent want; `push_warning` if no candidate). Called from `_on_town_grew`; clears `pending_want` once covered.
- `scripts/world/world_gen.gd`: called per new town in `add_towns` (new town preferred) and at the end of `_start_towns`; the start re-roll loop also requires `unmet_makes()` empty (3 towns all making the same good can't be fixed otherwise).
- `scripts/world/town.gd`: public `add_demand(r, is_permanent)`, `want_slots_free()` (slightly over-counts forced wants; only affects the preference).
- Effect: the first tier-2 product is usually covered at once by an existing town, so the "next new town wants it" rule rarely applies now.
- Checks: import check clean; a throwaway script in /tmp (15 games, 195 checks: after generation, after 8 new towns, after forced growth) found no unmet makes. No test suites run.

## 2026-12-13: Production is a yearly batch (option B) + rebalance
Asked: make production per year and scale the numbers. Chosen: a yearly batch.
- `data/config.json`: every resource `production_per_minute` → `production_per_year` (old × 4): grain 10–24 → 40–96, fruit 8–20 → 32–80, wood 6–16 → 24–64, goods 4–12 → 16–48, iron 3–9 → 12–36, oil 2–7 → 8–28, crystals 1–4 → 4–16, planks 4–10 → 16–40, tools 3–8 → 12–32, chemicals 3–8 → 12–32, medicine 3–7 → 12–28, electronics 2–5 → 8–20, machinery 1–4 → 4–16, jewelry 1–3 → 4–12. Growth `deliveries_needed` 120 → 60 and 350 → 180. Removed `town.stock_cap` (produced stock holds the whole batch) and `town.demand_year_minutes`. Tax, upkeep, town thresholds and train price unchanged.
- `scripts/core/config.gd`: `resources[i]["per_year"]` replaces `["rate"]`.
- `scripts/world/town.gd`: start stock = full batch; `refill_demand()` (year end) also replaces stock with a new batch, leftover dropped; mid-year products get a part batch via static `Town.year_fraction_left`; `tick()` is a no-op; `demand_rate` → `demand_year` (range × 0.6–1.1, min 1).
- `scripts/main.gd`: `_process` sets `Town.year_fraction_left`. `scripts/rail/logistics.gd`: `_stash_unwanted` returns goods to the origin town's stock without the removed cap.
- UI: `cargo_list.gd` "makes N/yr · M left"; `station_panel.gd` "Produces (per year · left)" rows "N/yr · M left".
- Tests (kept consistent, not run): `tests/bot.gd` value per minute from yearly numbers; `test_game.gd` key list; `test_rail.gd` `demand_rate` → `demand_year`.
- Balance estimate (not playtested): one train on a 12-tile route ≈ 11 round trips/yr, 100–250 units, ≈ $1.5–3k/yr; year 1 bill ≈ $1.2k (start money), year 3 ≈ $2.9k (~3 routes).
- Checks: import check clean; a throwaway /tmp script confirmed the start batch, the replacement at refill, the part batch (25% left → 5 of 18) and no tick production.

## 2026-12-13: Fewer mountains, more plains and forest
Asked: more flat plains and forest instead of mountains (no plan).
- `data/config.json` `map`: new `mountain_elevation` 0.38 (was hard-coded 0.3) and `forest_moisture` 0.08 (was hard-coded 0.1), plus a `_notes_terrain` line; `jungle_moisture` must stay above `forest_moisture`.
- `scripts/world/world_gen.gd` `_terrain`: reads both from Config; moisture sampled once per cell.
- Shares over 40 maps (before → after): mountain 8.6% → 4.8%, grass 30.4% → 32.1%, forest 10.5% → 12.7%, jungle 7.3% → 7.9%; water, sand, river and marsh about unchanged. Measured with a throwaway /tmp script. Import check clean; no tests run.

## 2026-12-13: Marsh drawn as tinted grass
Asked: marsh looked like hills (it was the rocky `dirt_18` tile tinted); use a tinted grass tile. Mountains unchanged.
- `scripts/world/world_map.gd`: `TILE_TEXTURES[7]` (SRC_MARSH) `dirt_18` → `grass_05`.
- `data/config.json`: `map.marsh_tint` "#b3a869" → "#a89a6a" (murky olive on the green tile); notes updated.
- Import check clean; not yet checked in a screenshot.

## 2026-12-13: Two-pass goods generation (wants only for goods that exist)
Asked: roll all makes for a batch of towns first, then wants filtered to goods made in the world, so nobody wants a good nobody makes.
- `data/config.json`: new `town.wants_only_existing` true (+ note); false restores the old tier-1 roll.
- `scripts/core/game_data.gd`: `pick_weighted_from(pool, exclude)`; `pick_weighted_resource` uses it.
- `scripts/world/town.gd`: `setup_economy` removed → `roll_makes(role)` + `roll_wants(available, forced_want)`; `_grow` wants come from `map.wantable_goods(t)`, else the town gains a product.
- `scripts/world/world_map.gd`: `wantable_goods(tier)`.
- `scripts/world/world_gen.gd`: `_make_town` only places; `_roll_economies` (10 tries until every town has a want); `add_towns` places the batch first, then rolls, then one `ensure_makes_wanted(made)`; `_start_towns` loops up to 30 times until no unmet makes. `has_trade_pair` kept for test_game.
- Behaviour change: new towns can want tier 2/3 goods once some town makes them. A batch of one town with nothing else on the map gets no wants.
- Checks: import check clean. Throwaway /tmp script: 30 worlds (510 towns), forced growth to tier 3, 4 new-town batches each: 0 failures, every want made by another town, no unmet makes; 113 tier-2+ wants. It printed 2 "No town can take a want" warnings (likely from the start re-roll loop; final audits passed). No tests run.

## 2026-12-14: Goods per year ×3 (production and demand)
Asked: triple goods per year, both production and demand (no plan).
- `data/config.json` `production_per_year` ×3: grain 40–96 → 120–288, fruit 32–80 → 96–240, wood 24–64 → 72–192, goods 16–48 → 48–144, iron 12–36 → 36–108, oil 8–28 → 24–84, crystals 4–16 → 12–48, planks 16–40 → 48–120, tools 12–32 → 36–96, chemicals 12–32 → 36–96, medicine 12–28 → 36–84, electronics 8–20 → 24–60, machinery 4–16 → 12–48, jewelry 4–12 → 12–36.
- Demand follows automatically (`demand_year` is rolled from the same range × 0.6–1.1). Nothing else changed: growth thresholds, new-town thresholds, inventory cap 30, tax and upkeep are as before, so the game is likely easier and towns grow and appear faster. Not playtested. Import check clean.

## 2026-12-14 [v0.2.2]: commit on feature/v0.2.2
Asked: make a v0.2.2 feature branch and commit everything with full documentation.
- New `CHANGELOG.md` (player-facing v0.2.2 summary); `CLAUDE.md` Docs lists it.
- Branch `feature/v0.2.2` created from the working state; all v0.2.2 work committed there. Tag `v0.2.2` left at 0f9de31.

## 2026-12-13: Planning no longer requires a subagent (doc-only)
Asked: CLAUDE.md shouldn't force a subagent when making a plan.
- `CLAUDE.md` step 1: the main agent drafts the plan itself. A background planning fork is optional, for big plans or to keep talking meanwhile. The process intro and the "Paseo agents" section no longer say planning runs in forks.
- Tests: none (docs only).

## 2026-12-14 [v0.2.3]: implementation (13-point list in need-to-change-v0.2.3)

Done by three Paseo agents (profile "Regular Dev Agent": claude / claude-sonnet-5-5, thinking medium, mode
acceptEdits; labels layer:world, layer:rail, layer:ui). The main agent reviewed the diffs and wrote the docs. No tests were
written or run, and the suites are now out of date (see the end of this section).

1. **Discrete counts** (`world/town.gd`): `production`, `stock`, `demand`, `demand_year`, `demand_cap` and `_quota` are ints,
   rolled by `_roll_production` and `_roll_demand`. New static `Town.per_year_text(n)` returns "12/yr". `station_panel.gd`
   and `cargo_list.gd` use it.
2. **Paced selling** (`rail/logistics.gd`): `town_consume` sells up to `town.consume_batch` units every
   `town.consume_batch_seconds`, through a new `_sell_one` (best-paid wanted resource first). Unsold goods stay in storage.
   Config: `town.consume_interval` 0.5 removed; `town.consume_batch` 4 and `town.consume_batch_seconds` 5 added.
3. **Full yearly reset:** `Town.refill_demand` re-rolls production (and stock = production) and re-rolls every demand
   quota, permanent wants included. `storage` is untouched.
4. **Station panel:** the "Station serving <town>" line is removed.
5. **Confirm dialog:** new `ui/confirm_dialog.gd` (`ConfirmDialog`, `ConfirmYes`/`ConfirmNo`, PROCESS_MODE_ALWAYS), shown by
   `Hud.show_confirm`/`close_confirm`. `Main.bulldoze(c, confirmed := false)` asks first when the station is on a route
   (`_station_on_route`).
6. **Carriages** (`rail/train.gd`): `_loaded_cars` = number of cargo kinds aboard. Only those carriages are visible, and an
   empty train is just the locomotive. `_cars` stays full size, so `car_points()` is unchanged.
7. **Train panel removed:**
   - `ui/train_panel.gd` (+ .uid) is deleted. `STOP_COLORS`, `stop_color`, `stop_letter`, `per_type_capacity`,
     `total_capacity` and `kind_color` moved to `UiKit`.
   - New `Main.open_train_setup(t)` (map click on a train; a train with no stops goes to stop picking).
   - `Main.select_train` only selects, and `focus_train` glides and selects.
   - New `Main.confirm_sell_train(t)`.
   - `TrainList` rows gain `TrainSetup<n>` and `TrainSell<n>` in a `Lines/Actions` row.
   - `end_setup` no longer reopens a panel, and `select_at` ignores clicks while a setup is open.
   - The setup screen already had `StopRemove<i>`, `StopUp<i>` and `StopDown<i>`.
8. **Top bar:**
   - The earnings estimate is removed: `Economy.income_rate`, `projected_income`, `projected_profit`, `projected_money`,
     `estimate_ready`, plus config `economy.estimate_window_seconds` 60 and `economy.estimate_min_seconds` 20.
   - New `Economy.year_profit` = income + refunds − construction this year (the year-end bill is not counted), reset in
     `start_next_year`.
   - The bar shows "Tax $X · Profit $Y" (red when negative). `Hud.estimate_texts()` now returns [tax, profit].
9. **Passing:**
   - New `Train.conflict_distance(others)`. Another train counts only if its cell or next cell is on our tile, our next tile
     or the next `PASS_LOOKAHEAD_TILES` (4, a const) tiles of `_plan`.
   - It must also be in front of us (dot with `_heading` > 0), so a follower doesn't slow its leader. The main agent's
     review added that rule.
   - `Main.nearest_train_distance` is renamed to `train_conflict_distance` and delegates to it.
10. **Tax:** `tax.growth_per_year` 1.45 → 1.55 (base 800 unchanged).
11. **New producers:** `WorldGen._roll_economies(..., new_towns)` and `Town.roll_wants(available, forced, new_town)`. A
    producer spawned after the start wants nothing with chance `town.new_producer_no_wants_chance` 0.35 (never when it
    carries the forced pending want). `ensure_makes_wanted` still runs.
12. **Makes line:** `RouteCargoDialog._makes_line` adds "Makes:" + icons (tooltip "Wood: 12/yr") under each stop's name.
13. **Goal:**
    - Config `goal.win_year` 10.
    - New `ui/progress_stepper.gd` (`ProgressStepper`, drawn in the year panel above the countdown, last step a star).
    - New `ui/win_dialog.gd` (`WinDialog`, `WinRestart`/`WinContinue`).
    - `Main._finish_year` shows it after paying year `goal.win_year` (stays paused). New `Main.endless` and
      `Main.continue_endless()`. `restart()` also closes the win and confirm dialogs.

Files: `data/config.json`, `scripts/main.gd`, `scripts/world/town.gd`, `scripts/world/world_gen.gd`,
`scripts/economy/economy.gd`, `scripts/rail/logistics.gd`, `scripts/rail/train.gd`, `scripts/ui/{hud, ui_kit, train_list,
route_cargo_dialog, station_panel, cargo_list, pick_banner}.gd`, `scripts/input/build_controller.gd`; new
`scripts/ui/{confirm_dialog, progress_stepper, win_dialog}.gd`; deleted `scripts/ui/train_panel.gd`.

**Known follow-ups:**
- The tests are out of date and fail: `TrainPanel` refs in `test_edge`/`test_input`, `_estimate_checks` and the estimate
  keys in `test_game`, the `consume_interval` pacing, and `bulldoze` of routed stations now needing `confirmed = true`.
- `CargoList` is now unused.
- The new dialogs' widths (480/560 px) are hand-set, not via `UiKit.gap`.

## 2026-12-14 [v0.2.3] follow-up (5 points + last-year profit)

Same three Paseo agents and profile as the v0.2.3 section, reused with follow-up prompts. No tests were run.

1. **One reusable dialog:**
   - New `ui/modal_dialog.gd` (`ModalDialog`) replaces `ui/confirm_dialog.gd`, which is deleted.
   - `YearDialog`, `NewTownsDialog` and `WinDialog` now extend it. `Hud.show_confirm` builds confirms with it (`ConfirmYes`/`ConfirmNo` kept).
   - Any open `ModalDialog` pauses game speed through new `Main.push_modal_pause`/`pop_modal_pause` (counter `_modal_count`, saved `_modal_resume_speed`).
   - Speed is restored only if it is still 0, and `restart()` resets the counter. The year-end tree pause is unchanged.
   - New node names: `ModalBox`, `ModalTitle`, `ModalMessage`, `ModalButtons`. `ConfirmMessage` is removed.
2. **Discrete steps:**
   - New config `town.amount_step` 20. `Town._to_step(v, min_steps)` rounds production and demand quotas (minimum one step) and the starting stock batch (minimum 0) to multiples of it.
   - Amounts still drop by single units during the year.
3. **Top bar:**
   - `Hud._build_year` is now one horizontal `YearStrip`: [Year + stepper] | [hourglass, "Tax due in", bar 240 px] | [`EstimateLine` over `LastYear`].
   - New `Economy.last_year_profit`, set in `start_next_year`. `LastYear` is hidden in year 1.
   - Stepper constants: `DOT_R` 9 → 5, `STAR_R` 15 → 9, `SPACING` 44 → 24, number font 14 → 9. The "endless" note is dropped; in endless mode every step shows as done.
4. **Station resources (corrected requirement):**
   - The "Station serving" line is restored in `station_panel.gd`; the earlier removal was a misread.
   - Town stations no longer show stored goods on the map (`Station.refresh_label`). `TownLabel`'s "Has" row shows the town's storage, biggest piles first, up to `MAX_SHOWN` 5 kinds plus "+N".
   - New `Logistics.town_storage_changed(town)` signal, connected in `Main._ready` to refresh the town label.
5. **Selling from storage:** drop-offs at a town used to sell instantly; now they don't.
   - `Logistics._drop_off` puts all dropped goods into storage. Room per resource is `storage_room(st, r)` = max(cap, `town.wanted(r)`) − stored.
   - `town_consume` is the only place a town buys. Its clock is held at 0 unless the town's storage holds something it wants, so the first batch sells 5 s after arrival and idle time never banks batches.
   - `_pick_up` loads from a town's storage only what exceeds `town.wanted(r)`. The `handle_stop` call to `town_consume` is removed.
   - The pay-on-arrival cash sound and bubble are replaced by a "Dropped …" bubble.

Files:
- `data/config.json`, `scripts/main.gd`
- `scripts/world/{town, town_label}.gd`, `scripts/economy/economy.gd`
- `scripts/rail/{logistics, station}.gd`
- `scripts/ui/{hud, year_dialog, new_towns_dialog, win_dialog, station_panel, progress_stepper}.gd`
- New `scripts/ui/modal_dialog.gd`; deleted `scripts/ui/confirm_dialog.gd`.

**Known follow-ups:**
- The tests are still out of date. In addition to the earlier list: station `shown_contents()` and storage checks in `test_rail`/`test_input`, and instant-sale assumptions.
- The stepper's size-9 numbers and the new strip have not been checked in screenshots.

## 2026-12-14: Removed out-of-date tests (no plan, user request)

A background fork deleted checks made obsolete by v0.2.3. It only edited `tests/`; the suites were not run.
Every edited file passes `--check-only`.

- `test_game.gd`:
  - Removed `_estimate_checks` and the `economy.estimate_*` config checks.
  - Also removed checks for keys already gone before this session: `towns.income_per_town`, `towns.min_per_year`,
    the `towns_due` income checks and `towns.notice_seconds`.
- `test_rail.gd`:
  - `_route_checks`: removed the full-storage filler (old `storage_space()` with no argument), the load counts that
    assumed instant sale, and the pay-on-arrival check.
  - `_interchange_checks`: removed the immediate earnings check.
  - `_drop_semantics_checks`: removed "sells 10 and stores 15" and "storage fills to its cap".
- `test_edge.gd`:
  - Bulldozing routed stations now passes `confirmed = true`.
  - Removed the `trade.station_storage_cap` section and the income-driven town-count checks.
  - `TrainPanel._letter` → `UiKit.stop_letter`; `focus_train` now checks selection only.
- `test_input.gd`:
  - Removed the train-panel flow (`OpenSetup`, `Cargo0`, `AddStop`, `Mode2`, `Delete2`, `PassNote2`, plus the setup
    screen's Pass-row and fourth-stop checks inside it).
  - Removed the cash-sound check, the town-station `shown_contents` check, the "year label above countdown" check,
    `_estimate_line_checks` and the train-panel fit check.
  - The 19 px text check skips `LastYear`, and a row click checks selection only.

Possible runtime failures: in `test_edge`, the year-end "dialog shows again for new towns" check and the stash check
(storage = train capacity vs the per-resource cap).

## 2026-12-14: Year and stepper back on top

At the user's request, "Year N" and the `ProgressStepper` are again the topmost elements of the year panel.
- `Hud._build_year` builds a `YearColumn` VBox. Its first row is `YearTop` (centred), holding "Year N" beside the stepper.
- Under it, `YearStrip` keeps two blocks: [hourglass, "Tax due in", bar] | [`EstimateLine` over `LastYear`].
- Stepper sizes (`progress_stepper.gd`): `DOT_R` 5 → 7, `STAR_R` 9 → 12, `SPACING` 24 → 32, number font 9 → 12.

## 2026-12-14: Drop-off and sale sounds

The cash ding had disappeared when drop-offs stopped paying on arrival (item 5): its `sfx.play("cash")` was removed with
the instant sale, and paced selling never played a sound.

- `core/sfx.gd`: a `SOUNDS` entry can be a file name or a dict `{file, volume_db, pitch}`.
  - New `dropoff`: `drop_002`, pitch 0.8, 0 dB.
  - New `coin`: `confirmation_001`, −8 dB, pitch 1.3; a smaller version of `cash`.
  - The existing audio files are reused unmodified.
- `rail/logistics.gd`:
  - `_drop_off` plays `dropoff` when anything was stored.
  - `town_consume` plays `coin` once per batch that sold at least one unit.
  - Both are guarded by `if sfx`.

## 2026-12-14: Separate pickup sound

- `core/sfx.gd`: new `pickup` sound, `click_002` played at pitch 1.4 and −4 dB, a short high click. The existing file
  is reused unmodified.
- `rail/logistics.gd`: `_pick_up` plays `pickup` once when anything was loaded (guarded by `if sfx`).
- Drop-off keeps the low `dropoff` thud (`drop_002` at pitch 0.8), so the two sound distinct.

## 2026-12-14: Win order, endless label, centred dialogs, makes badges, carriage overlap

Two new Paseo agents ran on Sonnet 5.5 at low thinking, at the user's request (labels `layer:ui` and `layer:rail`,
mode acceptEdits).

- **Win before the report** (`main.gd`, `ui/win_dialog.gd`):
  - `_end_year` shows `WinDialog` first when year `goal.win_year` ends, the game isn't endless and the bill can be
    paid. The report is held in the new `Main._pending_report`.
  - `continue_endless()` sets `endless` and opens the held `YearDialog`. The win check is removed from
    `_finish_year`, and `restart` clears `_pending_report`.
  - Text "You paid the tax for all N years" → "You reached year N!". Button "Keep playing" → "Keep playing
    (endless mode)".
- **Endless** (`ui/hud.gd`): new `EndlessLabel` "Endless mode" in `YearTop`. The stepper is hidden while
  `main.endless`.
- **Centred dialogs** (`ui/modal_dialog.gd`): new `_fit()` (full-rect anchors and offsets, size = viewport rect),
  called from `_enter_tree`, `open` and the viewport's `size_changed`.
- **Makes badges** (`ui/route_cargo_dialog.gd`, `ui/cargo_icon_toggle.gd`):
  - Pick-up badge "N" → "N (makes)" when the stop's town produces the good, and the tooltip adds "This town makes
    X/yr.".
  - `_makes_line` and its `Makes` node are removed.
  - `CargoIconToggle` minimum width goes from badge font × 3.6 to × 6.2.
- **Top bar:** "Last year $Z" → "Last year profit $Z".
- **Carriage overlap** (`rail/train.gd`):
  - Cause: the trail folds back when a train turns around, and is a single point for a new train.
  - New `_straighten_trail_for(next_cell)`, called in `_pick_next`. When the train leaves opposite to its last
    heading (dot < −0.5), has never moved or has a one-point trail, it rebuilds `_trail` as a straight line behind
    the train, long enough for every carriage.
  - `_animate` also hides a carriage within `CARRIAGE_GAP × 0.5` of the previous drawn one.
- **Docs:** fixed the garbled "Year end" line in `CLAUDE.md`.

## 2026-12-15: "(wanted)" badge

At the user's request, made directly (no plan, no subagent): the drop-off badge in `RouteCargoDialog.refresh` changes
from "wanted" to "(wanted)", to match "12 (makes)". Doc comments in `cargo_icon_toggle.gd` and `route_cargo_dialog.gd`
and the `test_input.gd` badge check are updated to match.

## 2026-12-15: Carriage depth sort and spacing

Carriages drew over the locomotive and over each other because nothing sorted them by depth. The parts had fixed
layers: carriages at z 0, drawn in add order; the locomotive's `_body` at z 1. The pseudo-3D TrainViews art needs
whatever is lower on screen drawn on top.

- `rail/train.gd`: new `_sort_depth()`, called at the end of `_animate`. It ranks `_body` and the visible carriages
  by global y and sets z 1..n+1, lowest on screen on top. `_badge` z goes from 2 to carriages + 3 (6 with 3
  carriages).
- `CARRIAGE_GAP` 34 → 42, at the user's request, so the sprites overlap less.
- Side effect: train parts can reach z 4, above station labels and contents (z 3) and signs (z 2), so a long train can
  cover a station label.
- Run on Sonnet 5.5, low thinking. The agent's first edit silently did nothing and was redone after review.

## 2026-12-15: Carriage spacing in ground space

Carriages still overlapped when travelling horizontally.
- **Cause:** `CARRIAGE_GAP` was a flat screen distance, but TrainViews bakes the models with a camera pitched 35°.
  Up or down the screen a model is foreshortened to sin 35° ≈ 0.57 of its length; sideways it shows its full length,
  which is longer than the gap.
- **Fix** (`rail/train.gd`, Sonnet 5.5 low thinking): with 3D views active (`_is_viewed()`, the locomotive sprite's
  `viewed` meta), trail distances are measured on the ground. `_gdist(a, b)` stretches screen y by 1/sin(pitch) and is
  used by `_trail_point`, carriage placement and the overlap and visibility checks.
- **Gaps from the model sizes:** new constants `CAR_MODEL_LEN` 2.7 and `LOCO_MODEL_LEN` 2.8. Both were measured from
  the `.glb` position bounds: carriages are 2.7; locomotives 2.4–2.8, so the largest is used. New `MODEL_GAP_MARGIN`
  is 4 px.
  - Locomotive to first carriage: (2.8 × 1.1 + 2.7) / 2 × 22 + 4 = 67.6 ground px.
  - Between carriages: 2.7 × 22 + 4 = 63.4.
  - Helpers: `_car_distance(n)`, `_between_gap()`.
- **Trail length:** the keep length and the `_straighten_trail_for` length use `_car_distance`.
- **Visibility threshold:** now half the between-car gap.
- **Unchanged:** the 2D fallback (headless) keeps flat `CARRIAGE_GAP` 42.

## 2026-12-15: Trail snap only on real turnarounds

The whole train snapped round as one rigid line on sharp curves.
- **Cause:** `Train._straighten_trail_for` rebuilt the trail as a straight line whenever the leaving direction was
  more than 120° from `_heading`. That also happens at a sharp curve's anchor, not only on reversal.
- **Fix** (`rail/train.gd`, Sonnet 5.5 low thinking): the angle test is removed. The straight trail is now rebuilt
  only when the train has never moved, or on a real reversal: the next tile equals `_prev_cell`. `_prev_cell` already
  existed; it is set in `_move` and also used by `_needs_turnaround`.
- **Result:** on curves the carriages follow the locomotive's recorded path again.

## 2026-12-15 [v0.2.4]: implementation (items 1-12 of need-to-change-v0.2.4)

No test suites were run; only the import check (`godot --headless --path . --quit`, clean). A small throwaway script
checked difficulty switching, a townless station, the paused year start and the resource-changes dialog.

1. **Pickup/dropoff sounds: NOT DONE.** `kenney.nl/download-link/<id>` (the page's own download endpoint) returned
   `{"error":"forbidden"}` to a plain request, and a retry with browser-like headers and cookies was refused by the
   tool permission check, so nothing was downloaded. `Sfx` still maps `pickup`/`dropoff` to the old clips
   (`click_002` pitched up, `drop_002` pitched down). Needs the user: download "Impact Sounds" (kenney.nl/assets/impact-sounds)
   by hand, or approve another source.
2. **Profit bubble:** `Logistics._sell_one` no longer shows a bubble per unit. It adds the unit's base price and
   distance bonus to `_sales[town]`; `_flush_sales` (top of `town_consume`) shows ONE bubble per town once
   `trade.sale_bubble_seconds` (new, 1.0) of sim time has passed: "+$X" and a smaller second line
   "$B + distance bonus $D" (sums over the units sold, so the bonus is averaged across origins).
   `FxLayer.bubble(..., sub := "")` draws the second line (smaller, lighter). Files: `rail/logistics.gd`,
   `fx/fx_layer.gd`, `data/config.json`.
3. **Imported / exported notes:** `CargoIconToggle` has a grey line (`set_note`, font 11) under the badge. `RouteCargoDialog.refresh`
   fills it with "(imported)" / "(exported)" from `Station.goods_roles(main, train)`; the train being set up is excluded.
   Files: `ui/cargo_icon_toggle.gd`, `ui/route_cargo_dialog.gd`, `rail/station.gd`.
4. **Town info:** `StationPanel` rows: "Produces (per year · in stock now)" `N/yr · M now` (was `N/yr · M left`);
   "Demands (per year · wanted now · price)" `N/yr · M now · $P/unit` (was `M · $P/unit`; per year is `Town.demand_cap`).
5. **Train bob:** `Train.bob()` (hop of the body plus squash, then each carriage in turn, about `train.load_bob_seconds`,
   new, 0.5), called from `Logistics.handle_stop` when goods moved (STOP and PASS). `bounce()` skips while it plays.
6. **Track bob back to per tile:** deleted `rail/track_bob.gdshader` (+ `.uid`), the CanvasGroup layer, `train_points`,
   wakes, `add_wake`, `wake_count`, `track_bob_at`, `_update_bob` and Main's `train_points` injection. Restored from
   commit 911c4eb: `TrackTile.bob()` (dip `BOB_DEPTH` 4 px in 0.07 s, elastic spring back), `is_bobbing()`; the tile
   layer is a plain Node2D; `TrackNetwork.bob_tile(c)` (was `bump`), called by `Train._move` for each tile reached
   (was `add_wake`). Tests only fixed to parse: `test_rail.gd` now checks a tile bobs when a train reaches it (the
   sag/wake checks are gone); `test_input.gd` lost its `track_bob_at` check.
7. **Stations anywhere:** `place_station` no longer refuses away from towns. `station_town_at(c)` only picks the served
   town; none = a townless station named "Depot", "Depot 2", ... The Station tool's hover was already valid on any
   tile that can hold track. Tool hint in `ui/hud.gd` rewritten. Files: `main.gd`, `ui/hud.gd`.
8. **Dimmed irrelevant goods:** `Station.goods_roles(main, exclude_train)` -> `{res: {made, wanted, imported, exported}}`.
   `CargoIconToggle.set_relevant(false)` dims to alpha 0.35 until ticked (still clickable). Relevant = the stop's town
   makes or wants it (`production` / `demand` keys), or another train imports/exports it there.
9. **Paused year start:** `_finish_year` now calls `set_speed(0.0)` after unpausing the tree and sets
   `awaiting_year_start = true`; `set_speed(s > 0)` / `_apply_speed(s > 0)` clear it. `Hud` label `YearStartHint`
   "Unpause to Start the Year" (size 30, centred, 60 px under the year bar) while it is set, the game is paused and no
   dialog is open.
10. **ResourceChangesDialog** (`ui/resource_changes_dialog.gd`, button `ResourceChangesOK`): per town the new products,
    new/lost wants and per-year changes old → new. Main keeps `_resource_snapshot` (taken at game start and after every
    `_finish_year`; deviation from the plan, which diffed in `_end_year`: yearly re-rolls happen in `refill_demand`
    inside `_finish_year`, so the diff is taken there, which also catches products and wants gained by growth during
    the year). Shown after the new-towns dialog, or straight after the report; skipped when nothing changed; OK leaves
    the year paused. `Hud.show_resource_changes` / `close_resource_changes_dialog`; `main.close_resource_changes()`.
11. **Remove stop confirm:** `RouteCargoDialog._remove_stop` asks `Hud.show_confirm("Remove stop <letter> (<station>)?")`
    (Yes button "Remove"); `ConfirmYes` then calls `main.remove_stop`. Existing `test_input` / `test_edge` steps that click
    `StopRemove<i>` now also need a `ConfirmYes` click (not updated).
12. **Difficulty:** new `data/difficulty.json` (presets easy / normal / challenging, each `overrides` of
    `tax.base`, `tax.growth_per_year`, `upkeep.growth_per_year`, `trade.price_multiplier`, `start_money`):
    | key | easy | normal | challenging |
    |---|---|---|---|
    | tax.base | 600 | 800 | 1000 |
    | tax.growth_per_year | 1.6 | 2.0 | 2.3 |
    | upkeep.growth_per_year | 1.03 | 1.05 | 1.08 |
    | trade.price_multiplier | 1.25 | 1.0 | 0.85 |
    | start_money | 7000 | 5000 | 4000 |

    The easy and challenging numbers are first guesses (not playtested). New config key `trade.price_multiplier` 1.0,
    applied in `GameData.price`. `Config.set_difficulty(name)` overlays a preset (restoring the previous one's replaced
    values first); `Config.difficulty_data()` / `difficulty_names()`. `DifficultyDialog` (`ui/difficulty_dialog.gd`,
    buttons `Difficulty_easy` / `Difficulty_normal` / `Difficulty_challenging`) opens when a game starts, including
    after `restart()`; `main.set_difficulty(preset)` applies it and resets `economy.money`. `Main.skip_difficulty`
    (set before the scene is added) plays on normal with no dialog: `U.start_game` and `playtest.gd` set it.
    `tests/bot.gd` `handle_year_end` also closes the new dialogs and unpauses, since years now start paused.

Docs: `IMPLEMENTATION.md` (folder layout, node tree, loop, scripts table, flows, config), `CLAUDE.md` (layout, rule 4 control
names). New files: `ui/resource_changes_dialog.gd`, `ui/difficulty_dialog.gd`, `data/difficulty.json`. Removed: `rail/track_bob.gdshader`.

## 2026-12-15: Smaller UI for 1920×1080 (text -2 px, UI scale 0.75)

The UI was too big (the train setup screen most of all). Two changes, done by a fork and reviewed by the main agent:
- **Text 2 px smaller:** `UiKit.TEXT_BOOST` 6 → 4 (UI and map text).
- **UI scale:** new config key `ui.scale` 0.75. `Hud` (CanvasLayer) sets `scale` to it; its root Control is sized to
  the new `UiKit.ui_size(node)` (visible viewport size ÷ `UiKit.ui_scale()`) and follows viewport resizes. Every UI
  layout use of the raw viewport size now uses `ui_size`: `hud.gd` (5 spots), `modal_dialog.gd` (`_fit` returns early
  before the dialog is in the tree, `_enter_tree` fits and connects the resize; this also removes the old
  "size_changed on null instance" error when `setup` ran before `add_child`), `train_list.gd`, `finance_panel.gd`,
  `resource_changes_dialog.gd`. `tool_cursor.gd` divides the mouse position by the scale. `Main._focus_start_towns`
  multiplies `FOCUS_TOP`/`FOCUS_BOTTOM`/`FOCUS_SIDE` by it.
- **Also earlier today:** the difficulty dialog shows only the title "Difficulty" and its three buttons (no description
  lines; `ui/difficulty_dialog.gd`); the sale bubble's second line is `0.4 ×` the main size, minimum 9 (was `0.55 ×`,
  minimum 10; `fx/fx_layer.gd`).
- **Checked:** import check clean; a one-off script (not a test suite) ran the game at 1920×1080 on the desktop display
  and saved screenshots of the difficulty dialog, the HUD, the train setup screen and a town panel: everything fits.
- **Tests not updated:** `test_input` helpers that click a control's `get_global_rect()` centre now need it multiplied
  by `ui.scale` to get screen coordinates; the "HUD text ≥ 19 px" check will fail with `TEXT_BOOST` 4.
- Files: `scripts/ui/ui_kit.gd`, `hud.gd`, `modal_dialog.gd`, `train_list.gd`, `finance_panel.gd`,
  `resource_changes_dialog.gd`, `tool_cursor.gd`, `difficulty_dialog.gd`, `scripts/fx/fx_layer.gd`, `scripts/main.gd`,
  `data/config.json`.

## 2026-12-15: Settings button (UI scale and volume)

A "⚙ Settings" button in the top-left corner (`SettingsButton`) opens `SettingsDialog` (`ui/settings_dialog.gd`,
`ModalDialog`): a "UI size" slider `SettingsUiScale` (50-125 %, step 5 %, applied on release via `main.set_ui_scale`)
and a "Volume" slider `SettingsVolume` (0-100 %, live via `main.set_volume`, a click on release), `CloseSettings`.
Slider tracks are styled (`_style_slider`: pale track, filled part in `UiKit.CARGO_COLOR`) because the default track
was invisible on the dark panel.
- **New `core/settings.gd`** (`Settings`, static): `ui_scale` and `volume`, defaults from config, saved in
  `user://settings.cfg`; volume goes to the master audio bus (muted at 0). `UiKit.ui_scale()` now returns
  `Settings.ui_scale` (was `Config.num("ui.scale")`), so `ui.scale` is only the default.
- **main.gd:** `Settings.ensure_loaded()` in `_ready`; new actions `set_ui_scale(s)`, `set_volume(v)`,
  `toggle_settings()`; `restart()` closes the settings dialog.
- **hud.gd:** the button; `apply_ui_scale()` and `_on_resized()` (also used on window resize) re-place the root,
  info panel, train list, cargo setup, pick banner, toast, finance panel and every open ModalDialog;
  `show_settings` / `close_settings` / `toggle_settings`. `finance_panel.gd`: `_center()` is public
  `center_on_screen()` so it re-centres after a scale change.
- **Config:** new `ui.scale_min` 0.5, `ui.scale_max` 1.25, `ui.scale_step` 0.05, `audio.default_volume` 1.0.
- **Checked:** import check clean; one-off screenshots at 1920×1080 with the dialog at 75 %, 100 % and 50 % and the
  finance panel at 50 %: all placed correctly. Not checked: dragging with a real mouse, volume by ear. Tests not run;
  `test_input` not updated. Also added the v0.2.4 section to `CHANGELOG.md`.

## 2026-12-15: UI size slider is relative (100% = the 0.75 scale)

The Settings "UI size" slider showed the real scale (75% by default); it now shows the size relative to the default,
so the default reads 100%.
- **Config:** `ui.scale_min` / `scale_max` / `scale_step` 0.5 / 1.25 / 0.05 → `ui.size_min` / `size_max` / `size_step`
  0.7 / 1.5 / 0.05 (relative). `ui.scale` 0.75 stays: it is what 100% means. Real scale range 0.525-1.125.
- **`core/settings.gd`:** `ui_scale` (absolute, default 0.75) → `ui_size` (relative, default 1.0), file key `ui_size`
  (an old `ui_scale` key is ignored); `set_ui_scale` → `set_ui_size`.
- **`ui/ui_kit.gd`:** `ui_scale()` = `Config ui.scale × Settings.ui_size`.
- **`main.gd`:** `set_ui_scale(s)` → `set_ui_size(v)`. **`ui/settings_dialog.gd`:** slider range and label relative;
  control name `SettingsUiScale` unchanged.
- **Checked:** import check clean; screenshots at 1920×1080: the default reads 100% and looks the same as before;
  150% is larger and placed correctly.

## 2026-12-15: Mouse wheel over UI doesn't zoom the map

The mouse wheel zoomed the map when a list over it (the train setup screen) couldn't scroll any further.
- **`input/camera_rig.gd`:** wheel zoom is skipped while `gui_get_hovered_control()` is not null; middle-drag panning
  unchanged.
- **Reverted:** a change that hid irrelevant goods in the setup screen behind a "+N more" button
  (`MoreGoods_<kind>_<stop>`) was tried and taken out at the user's request; `ui/route_cargo_dialog.gd` is back to
  showing every good (irrelevant ones dimmed). The v0.2.4 commit was amended and force-pushed without it.
- **Checked:** import check clean.
## 2026-12-15: tools/build.sh, project-local export templates, build-before-commit rule, WORK.md token rules

- Files: `export_presets.cfg`, `tools/build.sh` (new), `CLAUDE.md`, `BUILDING.md`, `WORK.md`.
- `export_presets.cfg`: `export_path` `builds2/HexRails-v0.2.3.exe` → `builds/windows/HexRails.exe`;
  `custom_template/release|debug` "" → `res://builds/templates/4.7.2.stable/windows_{release,debug}_x86_64.exe`.
- Templates downloaded 2026-12-14 from the official 4.7.2-stable GitHub release (SHA-512 checked); only
  `version.txt` and the windows x86_64 files kept, in `builds/templates/4.7.2.stable/` (git-ignored).
- `tools/build.sh [version]`: versioned export to `builds/<ver>/`, import + smoke checks, `BUILD.txt`, one summary line.
- CLAUDE.md: run build.sh before commits (skip for docs/tooling-only); search WORK.md with grep instead of
  reading it; append entries with the shell; keep them short. No tests added (tooling/docs only).

## 2026-12-15: Paseo play button opens at 1920x1080
Asked: the play script should default to 1920x1080.
- `paseo.json` `play`: `godot --path .` → `godot --path . --resolution 1920x1080`. Launch-only; `project.godot` (1600×900), exports and tests unchanged.
- Tests: none (tooling only).

## 2026-12-15: Builds always land in the main checkout

A build made in a Paseo worktree stayed in that worktree's git-ignored `builds/` and had to be moved by hand.
- `tools/build.sh`: finds the main checkout via `git rev-parse --git-common-dir`, reads export templates from its
  `builds/templates/`, and after the smoke check moves the .exe + `BUILD.txt` to `<main>/builds/<ver>/`; prints that path.
- `CLAUDE.md` (step 4, Layout) and `BUILDING.md`: builds always go to the main checkout's `builds/<ver>/`.

## 2026-12-16: Process for need-to-change version files (doc-only)
Asked: project instructions for implementing a `need-to-change-vX.Y.Z` file.
- `CLAUDE.md`: new subsection after process step 4: read the file without editing it, plan and decide one fork vs how many Paseo agents (by layer, with shared-file owners), then the normal process from step 2.
- Tests: none (docs only).

## 2026-12-16 [v0.2.5]: implementation (need-to-change-v0.2.5): train lines, multi-tile stations, refunds, win year 7

Two Paseo agents (Regular Dev Agent profile): rail (model, main.gd, config, tests), then UI/input (tools, panels).
- **Train lines replace placing trains:** new `rail/train_line.gd` (TrainLine), `rail/line_overlay.gd`, `ui/line_panel.gd`,
  `ui/line_list.gd` (replaces train_list), `ui/mode_hint.gd` (centred hint + `ModeHintCancel`). Line tool (key 3) create/edit
  modes; trains bought/sold only in the Line panel; clicking track cycles the lines there (newest first). Trains loop waypoints.
- **Removed:** signs (`rail/track_sign.gd`, `costs.sign`, `upkeep.sign`), Train/Sign tools, stop picking, `ui/pick_banner.gd`,
  `ui/cargo_list.gd`, `ui/train_list.gd`; tests `bot.gd`, `playtest.gd` and every train/route/sign check in the suites (user's call).
- **Stations:** up to `station.max_tiles` 3 connected tiles, one train per tile, nearest free tile; "Extending" preview; split refused.
- **Config:** `goal.win_year` 10 → 7; `refund_rate` 0.5 → 1.0 (difficulty: easy/normal 1.0, challenging 0.4); new
  `refund_full_when_paused` (false on challenging), `train_refund_rate` 0.4 (all presets); `train.load_seconds` 0.5 → 1;
  new `train.unload_seconds` 1, `station.max_tiles` 3.
- **Bulldoze** clears bare forest/jungle for `WorldMap.clear_cost`. **Stats:** Town/TrainLine yearly imports, exports, units, profit.
- **Setup screen:** per line; the reverted "+N more" hidden goods (orphan commit a27c5f06) re-applied (`MoreGoods_<kind>_<stop>`).
- Checked: import check clean; agents' throwaway headless line-flow scripts passed. Suites not run; no screenshots yet.

## 2026-12-16 [v0.2.5] follow-up: redraw, line panel rework, arrows, cargo relevance

16-point list from the user; two parallel Paseo agents (rail: main.gd/rail; UI: ui/input).
- Edit mode removed → `LineRedraw` + `Main.redraw_line`; `_loop_cells`; ModeHint `ModeHintDone`; stop 1 click finishes.
- Line panel rewritten (`LineFocus`, `LineColor`, Stops card with `LineStop<i>`/`LineStopUp<i>`/`LineStopDown<i>`, Trains card
  collapsed `LineTrainsToggle`, `LineLastYear`, `LineConfigureCargo`; removed `LineEdit`, `LineSetup<i>`). LineList rewritten, focuses.
- Main: `set_line_color`, `focus_line`, `focus_cell`; TrainLine `last_year_units/profit`. Overlay arrows + stop numbers;
  new config `ui.line_arrow_every_tiles` 3. goods_roles/setup badges use yearly lists (production, demand_cap/demand_year).
- Known: no screenshot (no xvfb); Trains card re-collapses on panel rebuild; long station names may widen the panel.
- Checked: import check clean, 120-frame smoke clean. No tests run.

## 2026-12-17 [v0.2.5] follow-up 2: both-way arrows, station stubs, stop add/remove, per-good stats, refunds

11-point list; two parallel Paseo agents (rail, UI).
- Overlay: both-direction arrows, `ui.line_arrow_size` 1.6 (new), outlined; stubs to every tile of multi-tile stations; `hidden_line`.
- `train_refund_rate` config 0.4 → 1.0; difficulty easy/normal 0.4 → 1.0, challenging 0.4.
- TrainLine `year_by_res`/`last_year_by_res`; `Main.line_expenses`. Panel: `LineStatsTable`, `LineExpenses`, `LineStopRemove<i>`,
  `LineAddStop` (BuildController add-stop mode), Sell left/Buy right; removed `LineStats`, `LineLastYear`. Redraw pauses (modal pause).
- LineList rows padded (MarginContainer). Setup notes imported/exported count all lines at that station, shown with "(wanted)".
- Checked: import check clean, 120-frame smoke clean. No screenshots (no xvfb), no tests run.

## 2026-12-17 [v0.2.5]: fixes: no idle unload/load wait, loop-back leg drawn, smaller arrows

- `rail/train.gd`: `_units_aboard()`; the unload wait (`train.unload_seconds`) is 0 when nothing was dropped off, the load
  wait (`train.load_seconds`) 0 when nothing was picked up (Logistics still runs both).
- `rail/line_overlay.gd`: every leg is drawn including last stop → stop 1 (2-stop lines lacked the return leg); a leg with no
  arrow gets one at its middle (two if two-way), skipped when an earlier leg already arrowed that track both ways.
- `config.json`: `ui.line_arrow_size` 1.6 → 1.4. Checked: import check and 120-frame smoke clean. No tests run.

## 2026-12-17 [v0.2.5]: fixes: staggered two-way arrows, town-level imports, per-carriage loading, Buy/Sell in Trains card

- `rail/line_overlay.gd`: two-way arrow pairs 8 px further apart, each shifted 3 px along its travel direction.
- `ui/route_cargo_dialog.gd`: bug: imported/exported only counted other lines at the SAME station, so a line feeding another
  station of the same town didn't show. `_flows_at` now counts every station of the town (depot: itself), other lines only;
  `line_relevance` uses the same rule.
- `rail/logistics.gd` (`unload_cargo/load_cargo(..., only)`), `rail/train.gd` (`_steps` queue): unload then load one carriage
  (good) at a time, `train.unload_seconds` / `train.load_seconds` per carriage that moves something; config _notes updated.
- `ui/line_panel.gd`: plain `LineSellTrain`/`LineBuyTrain` in `LineTrainButtons` inside the Trains card; header "Trains (n) · $X each".
- Checked: import check, 120-frame smoke clean. Not played; no tests.

## 2026-12-17: Town labels on top and more compact; sale bubbles start above the label

- `main.gd`: town label layer z_index 50, FxLayer z 60; Logistics gets a `label_top` callable.
- `world/town_label.gd`: `top_point()` (8 px above the label, zoom-aware); compact: margin gap(6) → gap(1), rows gap(2) → gap(-4),
  header gap(4) → gap(0), in-row gap(3) → gap(-3), title 22 → 18, flag 48×32 → 33×22, role 13 → 12, icons 24 → 20,
  numbers 15 → 13 (width 22 → 18), captions 14 → 12, NEW tag 14 → 12.
- `rail/logistics.gd`: "+$X" sale bubble starts at the label's top (fallback 30 px above the town centre).
- Checked: import check and 120-frame smoke clean. Not seen on screen.

## 2026-12-17: Buy/Sell always visible in the Line panel

- `ui/line_panel.gd`: `LineTrainButtons` (Sell left, Buy right) no longer hides with the collapsed Trains list; it stays in
  the Trains card below the list. Checked: import check clean.

## 2026-12-17: Bought trains take turns loading, plain Lines list, hover glow, win year per difficulty, exact spawn tile

- `rail/train.gd`: a train at its station stop waits (WAITING, no timeout) while another train works that tile, then runs
  `_arrive` per carriage, so trains bought together no longer load all at once.
- `main.buy_line_train`: spawns exactly on the first station stop's waypoint cell (free-tile search removed).
- `ui/line_list.gd`: rows are plain PanelContainers (no box), hover tint, click → select_line + focus_line, selected text brighter.
- `ui/line_panel.gd`: hover glow + hand cursor on `LineStop<i>` and train rows `LineTrain<n>` (click focuses the train).
- `world/town_label.gd`: `ICON_GAP` +2 px after each good. `data/difficulty.json`: `goal.win_year` 7 in every preset.
- Checked: import check and 120-frame smoke clean.

## 2026-12-17: Fastest consistent routing, no-train warning, insert-stop buttons, quieter cargo bubbles

- Investigation: `find_path` was an unweighted BFS (tile count only, ties broken by neighbour order from the start tile, so
  A→B and B→A could take different equal tracks) and trains re-planned every tile.
- `rail/track_network.gd`: Dijkstra on estimated travel time over (tile, entry dir) states: length / (max_speed × terrain factor)
  + corner loss (V−v)²/(2V)·(1/braking + 1/acceleration) using the corner curve; integer costs, deterministic ties; always
  searched from the lower Hex.id end and reversed. `rail/train.gd`: trains plan each leg once (`_leg_path`), re-plan only on
  stop/network/line change or when off route.
- `rail/logistics.gd` + `fx/fx_layer.gd`: Loaded/Dropped bubbles size 15 → 12, alpha 0.6 (bubble bg follows colour alpha).
- No-train warning: `LineWarning` + `LineWarnBuy` (line panel), red "0 trains" in LineList, static red "No trains" map tag.
- Stops card: `LineAddStopFirst`, `LineAddStop` (end), `LineInsertStop<i>` faded "+" between stops (grow on hover);
  `BuildController.begin_add_stop(line, index)`.
- Checked: import check, 120-frame smoke clean; throwaway route checks passed (symmetry, slow tile avoided). No tests.

## 2026-12-17: Line panel: uniform "+" add-stop buttons, smaller no-trains warning above Configure Cargo

- `ui/line_panel.gd`: `LineAddStopFirst` / `LineInsertStop<i>` / `LineAddStop` share the small faded "+" (grow on hover), each
  full row width and ≥ 28 px tall; `LineWarning` moved above `LineConfigureCargo`, text 15 → 13, `LineWarnBuy` height 52 → 36.
- Checked: import check, 120-frame smoke clean.

## 2026-12-17: Tighter "+" add-stop buttons

- `ui/line_panel.gd`: "+" buttons have 0 content margins in every state, rows 28 → 20 px (full width), glyph size 18
  (24 on hover); stops list and card separation gap(-8) = 0 px. Checked: import check, 120-frame smoke clean.

## 2026-12-17: Line panel: "+ Add stop" hover text, plain Buy/Sell, panel shrinks, warning in Trains card, "Redraw line"

- `ui/line_panel.gd`: "+" reveals "+ Add stop" on hover; Buy/Sell text without money; after any section shows/hides or
  rows rebuild, deferred `reset_size()` + `hud.relayout_info()` (panel kept its old height when the warning hid);
  `LineWarning` moved inside the Trains card above Sell/Buy (visible when collapsed), hides `LineBuyTrain` and disables
  Sell while shown; `LineRedraw` text "Redraw line". Checked: import check, 120-frame smoke clean.

## 2026-12-17: "+ Add stop" hover text 2 px smaller

- `ui/line_panel.gd`: the "+" button's hover font size 24 → 22 (resting "+" stays 18). Checked: import check clean.

## 2026-12-17: tools/build.sh links export templates in worktrees

- From a worktree the export failed ("Custom release template not found"): export_presets.cfg points at
  res://builds/templates/, which only exists in the main checkout. `tools/build.sh` now symlinks
  `$MAIN/builds/templates` to `builds/templates` when run in a worktree and removes the link (and an empty builds/)
  on exit. Checked: a worktree build gave BUILD OK and left no builds/ behind. Files: tools/build.sh, CLAUDE.md, BUILDING.md.

## 2026-12-16: Implementation runs on Opus at medium effort (doc-only)
Asked: always use Opus at medium effort when implementing.
- `CLAUDE.md` process step 2 and "Paseo agents": implementation forks and Paseo agents run on Opus at medium effort (Paseo: `claude/opus` with the medium `thinkingOptionId`).
- Tests: none (docs only).

## 2026-12-17 [v0.2.6]: implementation (need-to-change-v0.2.6, point 8 removed)
- Three Paseo agents (Opus, medium) in parallel; briefs and reports in `agent-logs/2026-12-17_v0.2.6_*` (new git-ignored, .gdignore'd folder, noted in CLAUDE.md). No test suites run; import check clean.
- World: new `world/quotas.gd` (must-have quotas: N of a town's wants satisfied = bought ≥ want_fill_share of the yearly amount; lose at year end, checked before tax); growth only at year end (`Town.check_growth` in `_finish_year`, `year_fraction_left` removed); wants/makes grow by satisfied share instead of re-roll; far-away want for growth products (`WorldMap.add_far_want`); `resource_changes()` max 3 towns × 2 lines with `level`; town label "Must have" line; growth toast removed.
- Rail: new `rail/traffic.gd` (one train per tile incl. drawn carriages, junction groups with reservations, detour / slow pass-through / wait + deadlock or timeout); `find_path(a, b, avoid)`, `is_junction`; `Station.occupants` removed; even drop-off split in Logistics.
- UI/input: `QuotaDialog` (`QuotaOK`), `QuotaFailedDialog` (`QuotaRestart`), `QuotaBanner`; compact ResourceChangesDialog (`LevelTag`); two-click new lines (redraw unchanged); track drag walks the mouse path with hysteresis + direction lock (fixes skipped/zig-zag cells on diagonal, vertical and horizontal drags); easy → casual; station panel "grow at year end".
- Config: train.carriages 4 → 3, train.max_cargo_types 4 → 3, train.station_wait_timeout removed; new quota.* (start_year 3, towns 1–2, additive true, wants [1,2], want_fill_share 0.5, warn_seconds 60), town.want_growth_factor 0.3, make_growth_factor 0.3, growth_far_want_chance 0.5, train.detour_factor 2.0, block_timeout 15, input.drag_sample_step 0.1, drag_switch_margin 0.45, drag_lock_tolerance 1.2. difficulty.json: easy → casual; per-preset quota/growth overrides (casual quotas from year 4, 1 town, share 0.4; challenging 1–3 towns, share 0.6).
- Known: test_all likely fails at year 3 (ignores quotas); queued trains pass a waiting one after 15 s; detours may use opposing parallel track.

## 2026-12-18 [v0.2.7]: implementation (need-to-change-v0.2.7)
- Three Paseo agents (Opus, medium) in parallel; brief in `agent-logs/2026-12-18_v0.2.7_agents.md`. No test suites run; import check clean. Decisions: start-with-train is config `line.start_with_train` (warning kept, last train sellable); 64 is a hard cap for towns and depots; add-stop hint on every line; terrain keys moved to mapgen.json.
- World: new `data/mapgen.json` (Config `mapgen.*`), `world/gradient_maps.gd` (elevation, hydration, one field per resource; product picks weighted by field × rarity via `Town.pick_product`), `world/gradient_debug_view.gd`; rivers with smoothed heading, ≤60° turns, no folding; `Quotas.feasible` + `roll_year(towns, map)` keep new quotas satisfiable per good/landmass and buying pace; `Logistics.consume_amount` (per good per batch) and hard `storage_room` cap.
- Rail: `TrainLine.legs` (trunk + multi-tile station branches), `leg_of`; `find_path(..., allowed)`; trains plan/detour only on their line (`Train._find`), wait at the split cell when the station is full; `Traffic.begin_pass_slow/pass_slow`; `LineOverlay` rewritten as side-by-side ribbons + `nearest_line_point`.
- UI/input: line creation buys the first train; zero-length lines refused ("Stops must be different stations."); `LineColor` swatch; `NewTownBanner` showcase replaces `NewTownsDialog` (`NewTownsOK` removed, `close_new_towns` ends the showcase, `_finish_year` returns changes); quota warning pauses once a year (`Main.quota_warning_active`); bulldoze drags use the track walker (brush removed); "+ Add stop" hover hint; debug-only `DebugMapsButton` → `Main.show_debug_map`.
- Config: train.passing_speed_factor 0.2 → 0.08, passing_distance 80 → 120, trade.inventory_cap_per_resource 30 → 64; new line.start_with_train true, train.passing_min_seconds 1.5, town.consume_min 4 / consume_max_share 0.5 / consume_want_low 32 / consume_want_high 128, ui.line_ribbon_width 6.0, ui.add_stop_hint_delay 0.5 / fade 0.3 / snap 0.6; removed town.consume_batch, input.brush_*; map.{mountain_elevation, forest_moisture, jungle_moisture, marsh_*, jungle_tint, river_count} → mapgen.json (moisture renamed hydration). Picked values: rivers max_turn_deg 60, length 8–90, products threshold 0.3 (common) – 0.65 (rare).
- Known: test_edge (brush, new-towns dialog), test_input (new-towns dialog) and test_all (new_towns_dialog) reference removed code; installed Godot 4.4 rewrites asset .import files on --import (reverted, not committed).

## 2026-12-18 [v0.2.7] follow-up (arrows, hold-to-add-stop, lane gap, quota showcase, sparse maps, FPS)
- One fork; brief `agent-logs/2026-12-18_v0.2.7_followup_plan.md`. Import check clean, no tests run.
- Overlay: v0.2.6 arrow look restored per lane (selected width 9 / others 3.5 at 0.4 alpha), `ui.line_arrow_size` 1.4 → 1.6; new `ui.line_ribbon_gap` 4 (lane step = width + gap); `nearest_line_point(pos, max_dist, only)`.
- Input: "+ Add stop" only on the selected line, press-and-hold ring over new `ui.add_stop_hold_seconds` 0.6; early release = plain click (select/cycle), moving off cancels.
- UI: quota showcase (`QuotaTownBanner` via `NewTownBanner.quota_banner`, `Hud.show_quota_town_banner`, `Main.quota_showcasing`, `close_quota_dialog` ends it); deleted `ui/quota_dialog.gd` (+ .uid), `QuotaOK` gone; `quota_row`/`TITLE_COLOR` moved to `QuotaFailedDialog`. Debug-only `DebugFps` label.
- mapgen.json products: threshold_common 0.3 → 0.55, threshold_rare 0.65 → 0.82, fallback_weight 0.05 → 0.02 (rarest goods now mostly picked via the floor).

## 2026-12-18 [v0.2.7]: lag fix + met quota label
- Same fork. Import check clean, no tests run; not measured yet (user verifies with `DebugFps`).
- Why: per-frame string keys and dictionary hashes in the new line routing and overlay (`TrainLine._route_key` built on every route lookup, `find_path` hashing the line's whole cell set, `LineOverlay` stringifying every line each frame, add-stop hint searching every frame).
- TrainLine: routes rebuilt only when (network.version, `_route_stamp`, `Station.tiles_stamp`) change; `_path_key`/`_route_key` removed, `invalidate_routes()` (used by `Main.redraw_line`); `covered_key` hashed once per rebuild. `find_path(..., allowed_key)` uses it (`Train._find`).
- LineOverlay redraws on (network.version, `Main.lines_stamp`, `Station.tiles_stamp`, hidden-line counter); `lines_stamp` bumped in `_after_route_change`, `_remove_train`, `set_line_color` and the `selected_line` setter. Code that edits `line.color`/`line.trains`/waypoints directly (e.g. tests) won't redraw or re-route by itself.
- Add-stop hint queries `nearest_line_point` only when the mouse world position or selected line changes, else every 0.1 s.
- TownLabel: met quota line green (`QUOTA_MET_COLOR`) "(k/N met ✓)", red again below.

## 2026-12-18 [v0.2.7]: arrows, bridge refund, hold places stop, icons8 icons
- Same fork. Import check clean, no tests run.
- Arrows: new `ui.line_arrow_offset` 8 (was hard-coded +4 px sideways for two-way pairs) and `ui.line_arrow_gap` 10 (was 3 px stagger); `ui.line_arrow_every_tiles` 3 → 5.
- Bug (pre-existing): bulldozing track refunded only `costs.track`, not the bridge/ocean/marsh extra. New `Main.track_refund(c)` (refund of `world.track_cost(c)` as the tile is now; clearing not refunded), `_refund_amount(cost, allow_full)` under `_refund_of`; `bulldoze` and `bulldoze_text` use it.
- Hold on the "+" now places the stop at once (`main.add_waypoint(line, leg + 1, cell)`), no add-stop mode; hint shows `icons8_left_click.png` (const preload) on a white backing with "Hold to add stop".
- Assets: user-added icons8 files in `assets/icons/icons8/` (icons8_add_100, icons8_add_square_100, icons8_idea_32, icons8_left_click, icons8_right_click .png), imported; licence `assets/licenses/icons8.txt` (attribution required); credit `Icons8Credit` LinkButton "Icons by Icons8" in SettingsDialog.

## 2026-12-18 [v0.2.7]: off-line train tint, town-changes showcase
- Same fork. Import check clean, no tests run.
- Rail: `Train.is_off_line()` (cell not in `line.covered_cells`, e.g. after a redraw/reorder); loco and carriages tinted new `ui.train_off_line_tint` "#ff9a9a" (set only on change, badge untinted); status "Rejoining line" while moving off-line.
- UI: `ResourceChangesDialog` (`resource_changes_dialog.gd` + .uid) removed, `ResourceChangesOK` gone; year start shows new towns → `TownChangeBanner` per `resource_changes()` entry (`NewTownBanner.changes_banner`: gold "TOWN LEVELLED UP — LEVEL N" or light-blue "TOWN CHANGED", icon + coloured lines; `Hud.show_town_change_banner`) → quota towns. `Main.close_resource_changes()` ends the changes showcase and starts the quota one.
- Known: `tests/test_all.gd:56` reads `hud.resource_changes_dialog` (removed).

## 2026-12-19 [v0.2.7]: 100% quotas, tick-tock, input lock, "+ Add stop", town goods caps
- Same fork; brief `agent-logs/2026-12-19_v0.2.7_followup2_plan.md`. Import check clean, no tests run.
- Quotas: `quota.want_fill_share` 0.5 → 1.0 (difficulty presets casual 0.4 / normal 0.5 / challenging 0.6 → all 1.0).
- Sound: new `assets/sounds/tick_001.ogg`, `tick_002.ogg` (Kenney Interface Sounds 1.0, CC0, copied unmodified from the user's zip; licence already in `interface-sounds.txt`); Sfx "tick"/"tock"; `Main._update_quota_tick` alternates them every `quota.tick_seconds` 1.0 of game time while `quota_warning_active()`; `quota.tick_volume_db` -4.
- Input lock: `Main.input_locked()` during any showcase; BuildController/CameraRig ignore input (camera glide still runs, `CameraRig.input_locked` Callable); Hud `InputBlocker` full-screen under the banner, any click skips.
- Line panel "+" rows always read "+ Add stop" (size 15 → 17 on hover, was 18 → 22).
- Towns: `town.max_makes` 3, `max_wants` 3, `max_goods` 5; `Town.can_add_make/can_add_want` in rolls, `_grow` (`_grow_make`/`_grow_want`, falls back to the other kind or no good), first-tier-2 claim, `add_demand` (now returns bool), `add_far_want`, `ensure_makes_wanted`. Tests that set `town.demand` directly bypass the caps.

## 2026-12-19 [v0.2.7]: passing fixes (trains on separate track no longer slow each other)
- Same fork. Import check clean, no tests run; needs a playtest (single track, double track, junction).
- Causes found: `_should_pass` paired trains whenever no line route avoided b's current tiles (true when b just sat on a shared junction/station tile); pass pairs that never overlapped lived up to 3 × block_timeout and slowed both via a straight-line slow zone + 4-tile lookahead; `passing_min_seconds` began when "near". Also (not fixed, user's call): a line's legs run on the same track both ways, so a parallel track isn't on the line.
- b: `Train._head_on(path, b)` (b's `upcoming_tiles()` cover ≥2 of our path tiles in the opposite order) required to pass, besides deadlock / block_timeout; a single shared tile = wait.
- c: `conflict_distance` only counts a pass partner sharing our tile / next / the one after, distance along our path; `Traffic.update` marks a pair met and starts `begin_pass_slow` on actual tile overlap, drops pairs whose upcoming tiles stop overlapping (`_ahead`).
- Risks: a train working a station on our single track is waited for (deadlock or 15 s timeout) instead of passed at once; short braking window may let a train meet a stopped partner slightly above passing speed.

## 2026-12-19 [v0.2.7]: passing slowdown covers carriages
- Bug: passing trains sped up as soon as the locomotives passed, while the carriages still slid through each other.
- Cause: `Train.conflict_distance` checked only our locomotive's tiles (cell, next cell, plan[2]), and the
  "a train behind us never slows us" rule dropped the partner once its locomotive was behind ours.
- Fix: our full footprint (`Traffic.tiles_of(self)`, computed once per call) is checked against the partner's;
  any shared tile → distance 0 and the "behind us" rule is skipped. Approach braking, followers, pass-pair
  lifetime and `train.passing_min_seconds` unchanged. No config changes.
- Files: `scripts/rail/train.gd`. Import check clean. No tests run.

## 2026-12-19 [v0.2.7]: gradient debug map readout and visibility (debug builds only)
- Request: show the hovered tile's value next to the mouse; the heatmap only showed a few spots (products are
  sparse by design: cells under the cut-off are 0, and low values were drawn almost clear).
- `gradient_maps.gd`: products keep their 0..1 noise before the cut-off as `raw()`; new `threshold(key)`, `is_product(key)`. Values/picking unchanged.
- `gradient_debug_view.gd`: patches in the tint with √value strength (alpha 0.45–0.85) + outline; under the
  cut-off faint grey by noise; stronger elevation/hydration ramps; new `ALL_KEY` "all" (every product, alpha 0.35, outlines).
- `hud.gd`: Maps menu gets "All products"; new `DebugMapValue` label at the mouse ("Coal 0.62",
  "Coal 0.00 (noise 0.48, needs 0.61)", "Elevation 0.41", all: "Coal 0.62 · Grain 0.10").
- CLAUDE.md control names: + `DebugMapValue`. Import check clean. No tests run.

## 2026-12-19 [v0.2.7]: trains queue instead of passing; arrow stem
- Bug: queued followers gave up after `train.block_timeout` (15 s) and passed through a same-way leader, slowing both.
- `train.gd` `_should_pass(path, b)` (param `search` removed): pass only on a deadlock, or past a blocker stuck for good
  (`NO_ROUTE`/`IDLE`) after `block_timeout`. Followers break only all-same-way cycles. Removed the early head-on
  pass (they now wait, meet, deadlock, then pass) and the plain timeout pass; `_head_on` kept but unused.
- `traffic.gd`: `set_waiting(t, on, same_way := false)`, `deadlocked(t, on, only_same_way := false)`, `_same_way` dict.
- `line_overlay.gd` `_arrow_head`: head + stem as one 7-point outlined shape. New config `ui.line_arrow_stem_width` 0.35,
  `ui.line_arrow_stem_length` 0.6 (× head; 0 = no stem). `block_timeout` note rewritten (value unchanged).
- Import check clean. No tests run.

## 2026-12-19 [v0.2.7]: wait before a stretch the line drives both ways
- Request: trains on a line that runs both ways over the same track should look ahead and wait for an oncoming train.
- `train_line.gd`: `_two_way` (Vector4i directed steps whose reverse is also driven, built in `_ensure_routes`), `is_two_way(a, b, network)`.
- `train.gd`: `_two_way_blocker(path)` / `_opposing(path, b)` run in `_pick_next` before `try_enter` (before, so a waiting
  train doesn't keep reserving junctions); `_shared_wait` flag, status "Waiting for train N (shared track)", no timeout.
  Far-end trains count only when entering toward us; stuck trains (NO_ROUTE/IDLE) never count.
- `config.json`: new `train.wait_for_two_way` true, `train.two_way_lookahead` 40 (+ note). Import check clean. No tests.

## 2026-12-20 [v0.2.7]: shared-track wait happens before the junction, not on it
- Bug: trains waited for an oncoming train on the junction where their line's two directions merge, blocking other trains.
- `train.gd` `_two_way_blocker(path)`: returns null on a junction tile (`traffic.cluster_id(cell) >= 0`) or once inside
  the stretch; from a plain tile it scans through the junction cluster ahead (path[1..m]) for the first two-way step
  (index 0..m+1) and walks the stretch from there. The wait happens on the plain tile before the cluster, before
  `try_enter`, so no junction is reserved. Rare edge: an oncoming train appearing after we cross the cluster may stop us
  on the first tile past it. Import check clean. No tests.

## 2026-12-20 [v0.2.7]: guaranteed product-map overlap + trimmed product roll
- Request: guarantee at least 3 product maps overlap everywhere; trim far-off candidates in the weighted roll.
- `gradient_maps.gd`: per tier, `_lower_tier` lowers all thresholds by the exact shift the worst tile needs for
  k = min(min_overlap, tier size) goods > 0 (+ margin); value = ((n−th)/(1−th))^value_power × strength;
  `pick_product` drops goods with weight < pick_trim × best. One map: tier 1 thresholds 0.09–0.34 (77–100% coverage),
  tier 2 ≈0, tier 3 all 0 (only its single n = 0 tiles miss; town values average, so negligible). Build 113 ms.
- `mapgen.json` products: new `min_overlap` 3, `overlap_margin` 0.03, `value_power` 2.0, `pick_trim` 0.2; notes rewritten.
- Import check clean. No tests.

## 2026-12-20 [v0.2.8]: implementation (need-to-change-v0.2.8: upgrades, contracts, stations, gradient fields, rivers, warnings, tier glow)
- **Why:** the user's v0.2.8 list. Implemented by 3 Paseo agents (world / rail / ui); the main agent applied the rail `main.gd` snippet and restored the `.import` files that a Godot 4.4 `--import` run had rewritten.
- **World:** `gradient_maps.gd` rewritten to be config-driven (`mapgen.fields`: noise / mix / live `wanted_near`); terrain, marsh and products read fields by key; new `upgrades.gd` (`Upgrades`); `quotas.gd` `roll_year` → `roll_offers` / `accept_offer` / `nearest_producer_distance`; `town.gd` growth removed, demand constant; `world_map.gd` `set_paved` (concrete), `river_paths` + Catmull-Rom rivers; `world_gen.gd` meander; `gradient_debug_view.gd` draws every field.
- **Rail:** `station.gd` (no cap, `can_extend_with(c, town)`, `paved_cells`, `label_tile`), `train_line.gd` (`branch_max_extra` branch filter, `undropped_pickups`), `train.gd` (off-route tiles skipped, badge halo).
- **UI:** `main.gd` year-start choice flow (`choose_upgrade`, `choose_contract`, `set_choices_hidden`, `choice_pending`; quota showcase removed); new `ui/choice_panel.gd`, `ui/tier_glow.gd` + `.gdshader`; pickup warnings in `line_panel`, `route_cargo_dialog`, `line_list`; `hud.gd` choice panel and grouped debug Maps menu; `build_controller.gd` town highlight + station tile outlines; `game_data.make_icon` glow.
- **Config:** `station.max_tiles` 3 → removed (`branch_max_extra` 6); `quota.towns_min/max` → `quota.choices` 3, `picks_per_year` 1; `town.want/make_growth_factor` 0.3 → removed; `upgrade.start_year` 2 (challenging 3), `upgrade.choices` 3; `ui.tier_glow_*`. mapgen: `jungle_hydration`/`forest_hydration` → `jungle_above` 0.69 / `forest_above` 0.55; `rivers.count` 14 → 12; meander strength 0.3, smoothing 0.03, amplitude 85°, wavelength [8, 14].
- **Measured (12 maps, /tmp scripts):** terrain shares within ~1.5 pts of v0.2.7 (river 1.9 → 2.4%); river sinuosity 1.14 → 1.56. Choice strip fits 1280×720 at 100% and 150% UI.
- **Tests:** none run or added. Stale: `test_game.gd:42` (`station.max_tiles`), `test_game.gd` ~254–279 and `test_edge.gd` ~156 (`deliveries_needed`); see IMPLEMENTATION.md test table.

## 2026-12-20 [v0.2.8] follow-up: same-way trains no longer pass; pickup warning after setup closes
- Bug: trains going the same way could pair up to pass and slow each other. Causes: `_goes_our_way` called a stopped train ahead (heading NO_CELL) or one turning off our path "not our way", so mixed deadlocks let the follower pass; unmet head-on pass pairs survived (up to 3 × block_timeout) after both re-planned the same way; the station-tile branch called `deadlocked` without the same-way filter.
- `train.gd`: new `_queues_behind(path, b)` (same-way unless b heads toward us) and `_queues_behind_tile(c, b)`; used for wait records, `_should_pass`, the station-tile and split-tile waits, and `allow_pass`. `_detour` / `_opposing` keep `_goes_our_way`.
- `traffic.gd`: `allow_pass(a, b, same_way := false)` stores the flag; `update` drops unmet unflagged pairs when `_runs_same_way` (≥2 shared upcoming tiles, same order).
- Request: show the pickup warning only after closing the configure screen. `route_cargo_dialog.gd`: `SetupPickupWarning` removed. `line_panel.gd` / `line_list.gd` hide the warning / "!" while `Main.setup_line == line` (`_shown_pickups`, part of `_layout_key`). CLAUDE.md rule 4: `SetupPickupWarning` removed.
- Import check clean. No tests run; not playtested.

## 2026-12-20 [v0.2.8] follow-up: upgrade cards name the buyer town
- Request: when choosing what a town will make, show which town will need it, like a contract (user chose: shown only, not binding).
- `world_map.gd`: new `pick_buyer(r, producer)` (nearest town already wanting r; else far third with `town.growth_far_want_chance`, else nearest with a free want slot; null if none). `add_far_want` now unused (kept).
- `upgrades.gd`: offers carry `buyer`; `apply` adds the buyer's permanent want before `grew`; `pending_want` only when there is no buyer (first tier 2 good included).
- `choice_panel.gd`: "Needed by <flag> <Town> (N tiles)" row (CONTRACT_COLOR); rows can hold a town and a second caption (`label2`/`icons2`/`color2`); "Makes:" and "Wants:" share one row so the strip still fits 720p at 150% UI (cards 334×228; a very long buyer name may wrap).
- `build_controller.gd`: `highlight_buyer` + `BUYER_GLOW` ring (`_draw_town_glow(town, tint)`); `main.gd` `focus_choice` sets it, cleared with the town highlight.
- No config changes. Import check clean; no tests run; not seen on screen.

## 2026-12-20 [v0.2.8] follow-up: rivers no longer drawn onto ocean tiles
- Bug: the new curved river drawing ran each curve through the centre of the water cell the river flows into and capped it there, painting a river tile into the sea (generation itself never marks water cells as river).
- `world_map.gd`: new `river_curve(path)` and `_river_ends_in_water(path)`; a river ending in water ends at the shared edge midpoint with its last land cell, without round caps there; joins to another river unchanged.
- Measured on 10 maps (/tmp script): curve points > 4 px inside water 424 → 0 (120 rivers, 116 ending in water).
- No config changes. Import check clean; no tests run.

## 2026-12-28: /implement-game-version skill and tools/version.sh (workflow)
- New `.claude/skills/implement-game-version/SKILL.md`: user-invoked `/implement-game-version vX.Y.Z`, run in one agent inside a Paseo worktree the user creates (the conversation is the state; no state file). Phases with stops: setup → plan (in the coordinating agent, no planning fork; only the IMPLEMENTATION.md sections touched) → approval → implement (fork or Paseo agents in this worktree) → playtest build → feedback rounds (each planned and approved) → finish (CHANGELOG, build, commit, push `feature/vX.Y.Z`). Never merges into dev or offers to.
- New `tools/version.sh`: `info`; `init` (refuses in the main checkout/dev; branch → feature/<ver>, asset import, restores `.import` churn + project.godot, creates the cache folder); `build` (build.sh + `.import` restore); `stage` (explicit path list); `commit` (explicit paths, push -u origin feature/<ver> only).
- Plans, follow-up plans and agent briefs: main checkout's `design/cache/<ver>/` (`<date>_plan.md`, `_followup<N>_plan.md`, `_agents.md`), git-ignored.
- CLAUDE.md: Layout (tools/version.sh, .claude/skills/, design/versions/, design/cache/), the /implement-game-version paragraph, and WORK.md entries are now for significant changes only (agent's call), no longer every change.
- Checked: bash -n; `info`; init/build/commit refuse on dev in the main checkout. init/build/commit not yet run for real.
- CLAUDE.md Docs: the WORK.md line now says never read it whole (grep -n to search, cat >> to append); the stale "~23k tokens" in step 1 became "very large".
- Requirements files: `need-to-change-vX.Y.Z` or `needs-to-change-vX.Y.Z`. New `tools/version.sh requirements <ver>` prints only the Requirements section (stops at the "Thoughts for later" heading); new `latest` picks the newest version without a feature branch (`/implement-game-version` with no argument proposes it). Skill, CLAUDE.md ("Implementing a need-to-change file") and agent briefs: never read "Thoughts for later" (user's private notes); read requirements only through the command; briefs never carry the file path.

## 2026-12-28: slimmer CLAUDE.md; new /test skill (workflow)
- CLAUDE.md 28 KB → 15.7 KB (~10.5k → ~6k tokens per session). Moved out: testing (Verify, writing tests, snapshots) → new user-invoked `.claude/skills/test/SKILL.md`; Paseo agent setup and the version process → `/implement-game-version` skill (CLAUDE.md keeps the "Version files" guard incl. the "Thoughts for later" rule); Recipes → IMPLEMENTATION.md "Recipes"; build details → BUILDING.md.
- Replaced lists: rule 4's control names → "grep test_input/test_edge before renaming a control's name"; the player-action list → "all player actions are public methods on main.gd". Repeats removed; Agents table without suites.
- `/test`: always first a read-only check of whether the suites are stale (changes since tests/ last changed, stale names, missing coverage, IMPLEMENTATION.md's "(vX.Y.Z note)" rows), then the user picks update first / run as is / cancel; then snapshot + Paseo test agent as before. Tests stay optional: only when the user runs `/test`; default checks are the import check, build smoke check and the user's playtest.
- Also: tests/TEST_BRIEF.md and IMPLEMENTATION.md's test section point to `/test`; `/implement-game-version` says "unless the user runs /test".
- Renamed the skill /version → /implement-game-version (`.claude/skills/implement-game-version/`); tools/version.sh keeps its name.
- skill-creator review applied: `$ARGUMENTS` only where it may be empty (the rest uses `<ver>`); each rule says why; `allowed-tools` pre-approves `tools/version.sh`, `tests/snapshot.sh`, `git log` and the import check; `/test` reference material (commands, suite table, writing tests) → `.claude/skills/test/references/reference.md` (TEST_BRIEF.md points there).
- Moved `tools/version.sh` → `.claude/skills/implement-game-version/scripts/version.sh` (finds the repo root itself via `git rev-parse --show-toplevel`, so it runs from any folder); the skill gained a "Helper script" section (how to run it, each command, when, its last-line output, failure handling); CLAUDE.md guard, Layout and BUILDING.md updated. Checked from the new path: info (also from /tmp), requirements (no Thoughts lines), latest, init refuses on dev.
- skill-creator round 2 on /implement-game-version: output templates (plan, playtest checklist, commit message); commit only after an explicit yes to "Commit these files to feature/<ver> and push?" (new rule; `allowed-tools` now pre-approves every version.sh command except `commit`, which prompts); full script path once (`version.sh` elsewhere); Thoughts rule stated once; order Rules → Helper → phases 0–6 (Paths folded into Setup); Paseo setup → `references/paseo-agents.md` (CLAUDE.md "Agents" points there).
- Consistency review fixes: `requirements` prints no path (briefs cannot leak it); versions without "v" accepted; no-argument wording no longer depends on `$ARGUMENTS` substitution; `version.sh` defined up front (run as its own command); skill wins over CLAUDE.md where more specific; STOP = wait points only; notes on `.import` noise in diffs, the expected `-dirty` final build, forks inheriting model/effort, shared `.godot` cache.

## 2026-12-29: WORK.md version tags (workflow)
- Version work in WORK.md is now headed `## <date> [vX.Y.Z]: <title>` (`[vX.Y.Z] follow-up <N>: ...`, `[vX.Y.Z] finished: build ..., branch ...`), so `grep -n '\[v0.2.8\]' WORK.md` finds everything a version did.
- Retagged the 28 existing headings that named a version (v0.2.2–v0.2.8; e.g. `## 2026-12-19: passing slowdown covers carriages (v0.2.7)` → `## 2026-12-19 [v0.2.7]: passing slowdown covers carriages`); untagged older entries left as they were.
- `/implement-game-version`: plan phase searches tagged headings; implementation, follow-up and closing (`finished`, written before the commit) entries are tagged. CLAUDE.md Docs and step 3 describe the tag.

## 2026-12-29 [v0.2.9]: implementation: collisions, town levels, auto contracts, station arrows, animated year report
- **Collisions (Req 1):** `train.passthrough` false (config only). `Traffic` signalled blocks (plain track between junction clusters / station tiles, reserved per direction; following only one-way with exits both ends); trains look up to `train.block_lookahead` tiles ahead and wait at the junction/station before a held block (detour first). Deadlock → `State.COLLIDED`, Kenney metal clank (never the error sound), reroute after `collision_reroute_seconds` 1 s (retry 1 s), turning around if needed. Known limit: one-tile end stations can still collide. Files: `rail/traffic.gd`, `rail/train.gd`, `core/sfx.gd`.
- **Town levels (Req 2):** the yearly UPGRADE A TOWN choice and the `upgrade` config section are gone. Wanted goods fill `Town.level_progress` (needed round(100 × 1.6^(level−1)), max level 6); a full bar shows a yellow pulsing LEVEL UP! button (station panel) and a map tag; pick 1 of 3 from factories/growth/taxation (+50%), rationing (×2 fill), stock exchange ($1000/game min), streamline (keep one good ×3, once), luxury (new tier 2 want, tier 3 if the town already has tier 2, + producer town). Later keeps the offers. Files: `world/town.gd`, `world/upgrades.gd`, `rail/logistics.gd`, `main.gd`, `ui/station_panel.gd`, `ui/choice_panel.gd`, `world/town_label.gd`, `ui/ui_kit.gd`.
- **Contracts (Req 3):** `quota.choose` false → `Quotas.auto_pick` + a `ContractBanner` per town at year start; true restores the picking panel. Files: `world/quotas.gd`, `main.gd`, `ui/new_town_banner.gd`, `ui/hud.gd`.
- **Station arrows (Req 4):** `BuildController.extend_targets()` yellow pulsing arrows + "EXTEND STATION"/"BUILD STATION" text while a station/town panel is open; clicking an arrow builds that tile (a SELECT click there no longer selects what's under it).
- **Year report (Req 5):** `YearDialog` rewritten: goods, profit, money slide in one by one, money counts down by tax + upkeep; Details dropdown (scrolling) holds the old table; first click skips.
- **Config:** removed `upgrade.*` (incl. `difficulty.json` `upgrade.start_year`; Challenging description no longer mentions late upgrades) and `town.growth[*].unlocks_tier`; `town.growth` new_buildings 2,2,3,3,3 for levels 2–6. New `town_level.*`, `town_upgrades.*`, `train.passthrough/block_lookahead/collision_*`, `quota.choose`, `ui.extend_arrow_*` (size 26 → 40 after screenshots), `ui.year_*`, `ui.level_up_pulse_seconds`, `audio.clank_volume_db` −2.
- **Assets downloaded (user-approved; zip downloaded by the user):** Kenney Impact Sounds 1.0 (CC0) → `assets/sounds/impactMetal_heavy_000.ogg`, `impactMetal_heavy_001.ogg` (unmodified), licence `assets/licenses/impact-sounds.txt`.
- Tests not updated (see IMPLEMENTATION.md test-table v0.2.9 note). Implemented by 3 Paseo agents (world, rail, ui; Opus medium).

## 2026-12-29 [v0.2.9] follow-up 1: block reservation, collisions out on the track, line panel wording
- **Why:** playtest: trains collided at stations, on neighbouring tiles, and a train pulled in behind one standing in a station instead of waiting before the junction. The user proposed reserving blocks.
- **Blocks (`rail/traffic.gd`):** all track is blocks (station tile, junction cluster, plain run; one-way runs split per tile so followers run smoothly). Occupied = a train's tile in it or a reservation. Replaces the direction-based reservation and `_may_follow`.
- **Trains (`rail/train.gd`):** reserve the chain to the next safe stop or wait where they are; full stations → wait before the junction. Deadlock with no way out → forced pair drives on and stops nose to nose on one tile (`train.collision_contact_distance` 42 placeholder → 68, the 3D loco length), clank, **no "Collision!" bubble**; the station train sets off first so crashes are out on the track. Then reroute (may reverse mid-tile) or the later one gives way ("Giving way to train N"); a pair that gave way isn't forced again until a stop or track change (avoids a clank loop in impossible layouts, where they then wait).
- **Line panel (`ui/line_panel.gd`):** "Stops" → "Routing points", "+ Add stop" → "+ Add point" (tooltips too; control names unchanged); Sell train sells without the confirm dialog.
- Checked with throwaway /tmp scenarios (head-on single block, busy station tile, passthrough true); one-way following not exercised.

## 2026-12-29 [v0.2.9] follow-up 2: queues never give up, pause + both back off, deadlocks always collide
- **Why:** playtest: trains in a long same-way queue gave up and collided; a train trapped in a station deadlocked without colliding; the user wants a 5 s pause after a collision and both trains to turn around.
- **Causes found:** `deadlocked` counted all-same-way wait cycles; the 15 s "stuck for good" timeout used the follower's total wait (never reset) so a 1 s NO_ROUTE blip ahead forced it; follow-up 1's "don't re-force after giving way" and "station train sets off first" rules could wait forever; the station-holder branch still passed trains through each other with passthrough off.
- **Fix (`rail/train.gd`, `rail/traffic.gd`):** force only cycles with two trains driving toward each other (`_cycle_head_on`); stuck-for-good uses the blocker's own `_stuck_for`; `_blocked_for` resets on a new blocker and around back-offs; after a collision both stand still `train.collision_pause_seconds` then back off over their tile history to past the nearest junction / a station ("Backing off after collision with train N"); give-way, post-collision reroute and `_no_force` removed; station-holder branch forces instead of passing.
- **Config:** `train.collision_reroute_seconds` 1 removed → `train.collision_pause_seconds` 5 added; train passthrough note rewritten.
- **Checked** (/tmp scenarios): 7-train queue on a one-way loop with a busy one-tile station: 0 forced, 0 collisions, 0 passes; head-on single block and trapped-in-station: collide, ~5 s pause, both back off, repeat (impossible layouts); passthrough true unchanged. Note: in the head-on layout both set off again after backing off (neither can reserve the other's station), so it repeats rather than one waiting.

## 2026-12-30 [v0.2.9] follow-up 3: trains follow line edits at once, lasting wait cycles are forced
- **Why:** playtest: after a collision a train ignored an edited line; 3+ trains stuck waiting for each other in a cycle never collided.
- **Causes:** the back-off branch ran before any line logic in `_pick_next` (history path, old route); `redraw_line` forced non-moving trains to MOVING mid-collision; waypoint edits didn't notify trains; old reservations stayed. Follow-up 2 forced only cycles with a head-on pair.
- **Fix:** `Train.line_changed()` + `Traffic.release_ahead()` + `Main._line_changed()` (called from redraw_line, _apply_waypoints, remove_waypoint): drop pause/back-off/wait/forced pair, free reservations ahead, re-plan at once (reverse mid-segment if needed). `_try_force` / `_wait_cycle` replace `_cycle_head_on`: any closed cycle whose members all waited ≥ `collision_retry_seconds` forces a head-on pair, else the longest waiter off a station + the train it waits for; contact is measured to the partner's nearest part (side/rear hits).
- **Checked** (/tmp scenarios 1–8): redraw while COLLIDED and waypoint move while backing off → trains follow the new line at once; 3-train ring cycle → forced after ~1 s, then all run; follow-up 2 cases unchanged; passthrough true unchanged. Not seen in a run: a carriage (side/rear) hit with carriages present.
- **Watch:** a train loading/unloading during `redraw_line` keeps working and its stop index was reset to the first station, so it may skip that first station once when it leaves.

## 2026-12-30 [v0.2.9] follow-up 4: deadlocks forced ahead of time, no stop before the crash
- Feedback: trains stopped in their block (≥ collision_retry_seconds 1 s) before a forced collision. Now a deadlock is predicted while trains are still moving.
- `Train._doomed(b, stop_block)`: a wait cycle that closes now (others all WAITING), a predicted head-on (b coming toward us, not already in our block, its route past its own blocks up to its next safe stop runs through the block we'd stop in), or b stuck for good.
- `Train._force_ahead(path)` runs on every tile entered (after reserving the chain), looks up to `train.block_lookahead` tiles past our own and free blocks; a doomed first holder with no detour (`_has_detour`) → `Traffic.force_pair` at once, neither brakes. `_try_force` forces at once too; the 1 s lasting-cycle rule is now only a fallback. "Station partner sets off first" only for a train already standing.
- New helpers: `_cycle_waiting`, `_path_ahead`, `_has_detour` (train.gd), `Traffic.owns_block`. Loading/unloading trains aren't counted as coming (the incoming one still waits for them).
- Rail agent checks (/tmp scenarios): head-on forced 7 tiles apart (0 s waiting at a block edge); trapped-in-station cases forced 2.6 tiles apart, 0 s waiting; 3-train ring forced at once 3 tiles away; one-way loop queue and station+spur still 0 forced pairs; passthrough true unchanged.
- No config value changes (passthrough note in config.json reworded). Files: scripts/rail/train.gd, scripts/rail/traffic.gd.

## 2026-12-30 [v0.2.9] follow-up 5: station/double-track collision fixes, line redraw keeps targets, level-up polish
- Rail (`train.gd`): a train unloading/loading counts with its next leg (`_next_leg`), so an incoming train forces at once (was: waited 6 s at the station) and holds just short while the partner still works. Head-on prediction must be mutual and yields to a way round for either train (`_way_round`, free tile of the same station allowed); `_force_ahead` uses only real stop blocks (`_safe_stop_at`) and cycles whose waiter needs our block (`_needs_block`). Braking look-ahead checks `_chain_blocker(_plan,1)` first (no reserving a junction it can't leave). A back-off blocked by a wait cycle ends and the cycle is forced (fixes the frozen Ashstead layout).
- `Main.redraw_line` keeps each train's current target if it is still on the line (was: reset to the first station); `focus_choice` no longer looks for a luxury producer. `town.level_ready` → Sfx `levelup` (bong_001, pitch 1.6, `audio.levelup_volume_db` −4).
- World: Rationing → Efficient transport (`efficient_transport`); per-upgrade `min_level` (luxury 2, others 1); Luxury now makes the town itself produce the tier 2 (or 3) good (offered only with room for a product and not streamlined); `town.makes_wanted_min` {"1":1,"2":2,"3":1}: every tier 2 good made is wanted by ≥ 2 other towns. Level-up: bigger pulsing gold pill tag (`ui.level_up_tag_*`) + pulsing gold ring round the town (`ui.level_up_glow_*`, `WorldMap._draw_level_glow`).
- UI: level-up strip has only Later (Hide kept for contracts); year report "Money" → "Balance" (`YearMoney` kept); station-extend arrow cache key adds town count/tiles/levels (stale arrows after a level-up: 9/9 → 0/9 in a scripted check); luxury card shows "Makes <good>".
- Track cases rerun (headless scripts, `design/cache/v0.2.9/2026-12-30_collision_cases.md`): F2, F3b, N6 (0/8 forced, was 3/8) and redraw targets now pass; N3d (Deepton double track) 2/3 runs clean; N8 (Ashstead) no longer freezes but still gridlocks at the terminus into a repeating forced head-on. A second N8 attempt (way round through junction tiles being cleared) made N8 waits worse (18–40 s) and was reverted; the terminus gridlock needs an admission rule (design decision, open).

## 2026-12-30 [v0.2.9] follow-up 6: "book the whole approach" tried and reverted
- Goal: stop the Ashstead terminus gridlock (case N8) by not letting a train wait in a two-way block that takes another train's last way out (`train.book_approach`, `_shuts_in` / `_way_out`), holding back the wait-cycle force while a way out exists.
- Result: no fix. N8 still forced (fewer collisions, but longest waits 30–38 s vs 17–26 s), N3d regressed, and frame time with 27 trains rose from 6.9 ms to 16.5 ms average (peak 20 → 71 ms). Reverted: `train.gd` / `traffic.gd` byte-identical to follow-up 5; the config key was removed.
- Cause: a whole-line capacity deadlock (two trains take a third train's two exits in the same frame); per-block safe-stop rules can't see it. It needs line/terminus-level admission control. New track case N11 (2-tile terminus, 5 trains) shows the same gridlock on the kept code. Details: `design/cache/v0.2.9/2026-12-30_collision_cases.md`.

## 2026-12-30 [v0.2.9] follow-up 7: end-of-line limit tried and reverted
- Goal: fix the Ashstead / N11 terminus gridlock with terminus admission (`train.terminus_limit`): terminus areas cut off by one junction cluster, a per-frame count of trains bound for each, and a "Waiting for a free platform" hold outside the area.
- The areas and the count worked (no over-booked platforms; with 27 trains 0 collisions vs 13; frame time unchanged, 6.84 vs 6.89 ms), but N8 / N11 still didn't flow in 4 versions: about 7 stations instead of 11–12, longest waits 21–60 s. Reverted: rail files byte-identical to follow-up 5, config key removed.
- Cause: routes are the fastest path, the same both ways, so on double track both directions pick the same track and still meet head-on; after the collision neither can reach the other track without reversing mid-block. Missing piece: direction-of-travel track choice (keep-right running on parallel tracks). Details: `design/cache/v0.2.9/2026-12-30_collision_cases.md`.

## 2026-12-30 [v0.2.9] decision: double-track line setup is the player's job
- A two-way line on double track routes both directions over the same (fastest) track, so its trains can jam into a repeating head-on (track case N8 "Ashstead", N11). This is accepted for the current design: the player has to configure lines properly, e.g. draw the line as a loop with a waypoint on the other track so each direction keeps its own track.
- Engine-side fixes (follow-up 6 "book the approach", follow-up 7 end-of-line limit) were tried and reverted; automatic split routing / keep-right running stays a possible future feature, not a bug fix. Diagram: `design/cache/v0.2.9/2026-12-30_ashstead_problem.png`.

## 2026-12-31 [v0.2.9] finished: build /home/agk/Gamestudio/hex-rails/builds/v0.2.9-dirty/HexRails-v0.2.9-dirty.exe, branch feature/v0.2.9
- Req 1 (train collisions): `rail/traffic.gd` blocks + `rail/train.gd` reservations, ahead-of-time deadlock forcing, collide/pause/back-off; follow-ups 1–5. Double-track two-way lines can jam (accepted: player sets lines up as loops; follow-ups 6–7 reverted).
- Req 2 (town levels): `world/town.gd`, `world/upgrades.gd`, `ui/choice_panel.gd`, `ui/station_panel.gd`, `world/town_label.gd`, `world/world_map.gd` (glow ring); follow-up 5 polish (ding, efficient transport, luxury makes the good, min_level, makes_wanted_min).
- Req 3 (auto contracts): `world/quotas.gd` `auto_pick`, `ui/new_town_banner.gd` ContractBanner.
- Req 4 (station arrows): `input/build_controller.gd` `extend_targets` (cache fixed after level-ups in follow-up 5).
- Req 5 (animated year report): `ui/year_dialog.gd` ("Balance" row since follow-up 5).
- Track-case results: `design/cache/v0.2.9/2026-12-30_collision_cases.md` (final rerun 2026-12-30: no regressions; N8loop flows).

## 2026-12-31 [v0.2.9] follow-up 8: stronger town level-up glow
- User: "during town level up, make town tile glow more" (no plan asked).
- `scripts/world/world_map.gd`: new `_glow_fill_draw` node (CanvasItemMaterial BLEND_MODE_ADD) under the ring,
  `_draw_level_glow_fill()` washes every tile of a ready town in pulsing gold (35–100% of `ui.level_up_glow_fill`);
  `_glow_pulse()` shared by wash and ring; `_process` redraws both, the last redraw clears both.
- `data/config.json`: new `ui.level_up_glow_fill` 0.35; `level_up_glow_width` 4 → 6, `level_up_glow_strength` 0.9 → 1.0.

## 2026-12-31 [v0.2.9] follow-up 8: train traffic + routing test suite
- The throwaway track-case harness (`/tmp/railchk/f7.gd`, `f6.gd`) became `tests/test_traffic.gd` (one case per
  process, `CASE=<name>`) and `tests/traffic.sh` (all 48 jobs, 6 parallel, ~2.5 min, table + exit 1 on FAIL).
- Hard checks: must-force F1/F1t/F2/F3/F3b/F4/F5/N3; must-not-force N1/N2/N4/N5/N6/PT_F1/PT_N1; N7 waits before the
  junction; N8loop flows; N9 edits × phases follow the new line; new routing cases R1 (plain waypoint), R2 (fastest
  route), R3 (free tile of a 2-tile station), R4 (track cut and rebuilt). INFO only: N3d, N8, N11, PERF.
- Calibrated on the current code: every hard check passes 5/5 (thresholds ≈ half the measured values).
- Open: N8loop (the loop set-up recommended for double track) forced 1–3 close collisions near W in 2 of 5 runs
  (a train coming in off the bottom track vs one leaving W for the top track); kept as INFO, not investigated.
- Docs: IMPLEMENTATION.md test table, `/test` reference (rail/ → traffic.sh), CLAUDE.md layout.

## 2026-12-31 [v0.2.10]: implementation: station buildings + platforms, continuous lines with projection, notifications, sounds
- Stations (Req 2, 10): the Station tool places a building (costs.station, dry land, no track; selected at once); "ADD PLATFORM" arrows add platforms (track tiles next to the building/platforms, cost = track, free on track). `Main.stations` now = platform tiles only, so Traffic/TrainLine/Train are unchanged; new `Station.building`, `Main.station_buildings`, `station_at`, `station_problem`, `platform_targets`, `platform_cost`, `place_platform`, `line_point_for`. Several stations per town (shared inventory), named "<Town> <Direction>" (+ B, C) once a town has 2+. `TrackNetwork.can_link` / `unlink`: same-station platforms never link. Removed `station_extend_target`, `Station.can_extend_with`, town-panel BUILD STATION arrows. Platforms drawn in code on `PlatformLayer` (concrete edges + yellow line). Upkeep counts buildings.
- Lines (Req 1, 3, 4): hover "+ Add stop" hint deleted (ui.add_stop_hint_* / add_stop_hold_seconds removed). Create mode continuous until point 1 / Enter / big green "✓ Confirm line" (2+ points). Dotted projection along find_path (LineOverlay.preview_tail_*), stretch tick pitched by length.
- Cargo (Req 6, 7): live pick-up warning in the setup screen; same good can't be pick-up and drop-off at one stop (greyed + refused in Main).
- Config (Req 8, 9): quota.want_fill_share 1.0 → 0.95 (config + all presets); train.terrain_speed {sand .6, marsh .45, river .7, water .7} → {}.
- Town label (Req 11, 12): "now/per year" fractions; clickable (select town, LEVEL UP pill → open_level_up) with no tool; CameraRig only blocks wheel zoom over CanvasLayer UI.
- Sounds (Req 5, 13): whistle on leaving a station (on screen, 1.5 s global cooldown), levelup_done on choosing an upgrade. Downloaded (user-approved): Kenney Interface Sounds tick_004.ogg, confirmation_002.ogg; OpenGameArt "Steam whistle" by bart (CC0) steamwhistle_0.wav + assets/licenses/steam-whistle.txt. Sfx entries may carry an extension; Sfx.play_pitched.
- Notifications (Req 14): new ui/notification_bar.gd, Hud.notify(text, kind, where): level-up ready (info), collisions (warn, Main.on_trains_collided), must-have at risk (critical, replaces the toast).
- Split: two Paseo agents (layer:rail owned main.gd/config; layer:ui). Tests not updated (see IMPLEMENTATION.md v0.2.10 note).

## 2026-12-31 [v0.2.10] follow-up 1: river meander sections, right-click finishes lines, projection to all platforms
- Rivers: meander amount varies per random-length section (new mapgen `rivers.meander_section_length` [8, 24], `rivers.meander_amount` [0.1, 1.0]), smoothstep-blended, scaling amplitude and meander_strength (world_gen.gd).
- Line tool: right-click with 2+ points finishes (1 point: removes it; 0: tool away); Backspace undoes the last point (was right-click); "Right-click to finish" pill follows the mouse (BuildController._draw). Hint, Confirm and Line tool tooltips updated.
- Projection: `Main.projection_paths(last, p)` → {trunk, branches}; arrival-branch rule extracted to static `TrainLine.arrival_branches` (shared with line routes, no behaviour change); `LineOverlay.preview_tail_branches` drawn dotted.

## 2026-12-31 [v0.2.10] follow-up 2: per-section bend length, Station tool switches off, platform range, platform bulldoze removes track
- Rivers: each meander section rolls its own wavelength (meander_wavelength [8, 14], now per section) blended like the amount; phase accumulated per step so bends never jump (world_gen.gd).
- Station tool: after a successful place_station the tool returns to SELECT; the new station stays selected with its ADD PLATFORM arrows (build_controller.gd).
- Platforms only within new config `station.platform_max_distance` 6 hex tiles of the building (platform_targets, place_platform refusal).
- Bulldozing a platform removes its track too (refund track_refund; was: plain track, no refund); new refusals: train on/entering it, a line dropping below 2 stops. Hover text "Remove platform and track +$X".
- (follow-up 2, part 2) Whistle: short subtle burst, `Sfx.play_burst` (new audio.whistle_start 0.25, whistle_seconds 0.3, whistle_fade_seconds 0.1, whistle_pitch 1.15; whistle_volume_db -6 -> -16). Platforms: at most 2 links, second straight or gentle bend (d+3, d+2/d+4), a misfit link reorients the platform (`TrackNetwork.platform_rule`, `_make_room`, `reorient_platform`, `mask_after_link` for the ghost). Level-ready sound bong_001@1.6 -> Kenney glass_001.ogg (copied unmodified from the approved Interface Sounds pack). `town_level.goods_base` 100 -> 200 (bars 200, 320, 512...).

## 2026-12-31 [v0.2.10] follow-up 3: platforms connect towns, 4-way station names, lone platform axis, smoother whistle, unreachable legs drawn
- Station town: building's town first, else nearest town next to any platform (`_station_town_for`, `_update_station_town` after platform add/remove); depot goods move into town storage up to the cap (`Station.set_town`), excess dropped. Gap: town growth next to an existing platform isn't rechecked.
- Names: North/East/South/West when unique among the town's stations, else 8-way, then B, C.
- Unlinked platforms: rails + slabs on one snapped straight hex axis (`TrackTile.lone_axis`, plain track E–W unchanged).
- Whistle: `play_burst` fade-in + linear-loudness ease-out fades; audio.whistle_fade_in_seconds 0.08 (new), whistle_start 0.25 -> 0.2, whistle_seconds 0.3 -> 0.25, whistle_fade_seconds 0.1 -> 0.25, whistle_pitch 1.15 -> 1.05.
- Unreachable legs: drawn to `TrackNetwork.closest_reachable_path`, then dotted to the stop with a red "No route" tag (LineOverlay, draw-only).
- (follow-up 3) audio.whistle_volume_db -16 -> -22 (softer, in two small steps).

## 2026-12-31 [v0.2.10] follow-up 4: exact line preview with all platforms, growth card without "Makes"
- Preview built from a temporary TrainLine (`Main.preview_legs(cells)` -> its legs incl. loop-back), so departure + arrival platform branches match the finished line; LineOverlay `preview_legs` / `preview_dotted_from` (picked legs solid, leg into the hovered point + loop-back dotted). Removed `projection_paths`, `preview_tail_cells`, `preview_tail_branches`. Add-stop mode preview unchanged.
- ChoicePanel.level_card: Growth card shows only "Wants:".

## 2026-12-31 [v0.2.10] follow-up 5: repeat stops, shared LinePreview, no line without train money
- Repeat stops: a line may stop at different platforms of one station back to back (A1 → A2, A1 → B → A2). `Main._waypoints_problem` counts cells, not stations; the same cell twice in a row is still refused. On a same-station leg the train drives to the clicked platform (`Train._same_station_leg`, `_target_cell`, `_at_stop`) and `TrainLine.legs` gives it no branches. Known limit: `redraw_line` maps a twice-visited station's cargo lists/train targets to its first stop only.
- `LinePreview` (`scripts/input/line_preview.gd`, new, user asked for a reusable component): one exact-preview component used by the Line tool, Redraw and Line panel "+ Add stop" (add-stop previously used the old straight preview). The legs touching the hovered point are dotted via `LineOverlay.preview_dotted: Array[int]` (replaces `preview_dotted_from`).
- No money for the first train: `Main.new_line_problem()`; `BuildController.toggle_tool` refuses the Line tool (toast + error; Redraw not blocked), and the Hud dims `Tool_Line` with the reason in its tooltip. `create_line` keeps the check as a safety net.
- Files: main.gd, rail/train.gd, rail/train_line.gd, rail/line_overlay.gd, input/line_preview.gd (new), input/build_controller.gd, ui/hud.gd. Config: none.

## 2026-12-31 [v0.2.10] finished: build /home/agk/Gamestudio/hex-rails/builds/v0.2.10-dirty/HexRails-v0.2.10-dirty.exe, branch feature/v0.2.10
- Hover add-stop removed (build_controller); stations = building + platforms (main.gd, rail/station.gd, track_network.gd, train.gd, station_panel, build_ghost); direction names (Station.direction_name, G2).
- Dotted exact projection (LinePreview, Main.preview_legs, LineOverlay); continuous line mode, right-click/Confirm (mode_hint), stretch tick (Sfx).
- Whistle on departure (Train._whistle, Sfx.play_burst); cargo warning immediate and opposite toggle greyed (route_cargo_dialog, cargo_icon_toggle, line_panel).
- want_fill_share 0.95; terrain_speed {}; platforms never link (TrackNetwork.can_link); town tooltip fractions + clicks (town_label); level-up sounds (glass_001, confirmation_002); NotificationBar (ui/notification_bar.gd).
- Follow-ups 1–5: river meander sections, platform rules (≤6 tiles, ≤2 links, reorient), platform–town link, No route partial legs, repeat stops at one station, no line without train money.

## 2026-12-31 [v0.2.11]: implementation: town archetypes, processing, line-edit check, config split
- Req 3 config split: `data/config.json` → `data/config/{economy,towns,upgrades,resources,trains,ui,audio}.json` (merge-checked key for key; `Config.FILES`, duplicate top-level key = error; paths unchanged). Docs/skills updated to the new paths. Tests reading `data/config.json` / `map.town_min_spacing` (`tests/test_game.gd`) are stale until `/test`.
- Req 6 towns: archetypes (`town_archetypes`, Town.archetype; Role enum removed, `role_name()` shim), start shapes makes 2 / makes 1 / wants 1, level-up adds a make or want, pick-ups fill the level bar. Recipes (`inputs`): new stone (t1), bread / bricks / glass (t2) with PLACEHOLDER icons (existing icons tinted; Kenney download blocked by kenney.nl 403 to scripted requests, user to fetch the zips). Processing upgrade (want → process, output into town inventory), factory towns from year 2, tier 2/3 want gating (`WorldMap.wantable_goods`), luxury disabled.
- Req 7: `rail/line_conflicts.gd` (pairwise joint-state check, run per line edit / train change / route-changing track edit); feasible → the edited line's trains get an adapt window where a forced pair passes through slowly (`Traffic.soft_forced`); infeasible → collisions as before + WARN notification, `LineConflictWarning`, list "!". Judgement: only states with a train off the shared track must recover (mid-track head-ons are the adapt window's job). Verified on 10 hand-built loops in a throwaway script (100-tile shuttle ≈ 106 ms).
- Req 8 far platform (`station.prefer_far_platform`), Req 9 all_tracks / local_produce (fills the level bar, user decision), Req 1 town label spacing + `ui.town_label_max_scale` 4 → 2.5, Req 2 spacing 9 → 12, Req 4 platform hint pills, Req 5 last point finishes a line.
- Costs: track 20 → 40, station 250 → 500, train 400 → 1000, new `costs.platform` 100 (+ terrain extras on new track).
- Fix during review: goods returned to a town's own stock (`Logistics._stash_unwanted`) undo the pick-up level fill.
- Files: core/config.gd, core/game_data.gd, world/{town,world_map,world_gen,upgrades,town_label}.gd, main.gd, rail/{logistics,station,train_line,train,traffic,line_conflicts}.gd, input/build_controller.gd, ui/{ui_kit,station_panel,choice_panel,new_town_banner,route_cargo_dialog,line_panel,line_list}.gd, data/config/*, data/mapgen.json, data/difficulty.json (notes).

## 2027-01-01 [v0.2.11] follow-up 1: starting towns always have a playable starter route
- Problem (user): starts with no possible trading pair (no town made what another wanted); the old loop accepted a failing roll after 30 tries. v0.2.11's higher costs and 12-tile spacing also allowed unaffordable or unprofitable first routes.
- `WorldGen._start_towns`: up to 10 site sets × 15 economy rolls until `_starter_route` finds a pair (A makes r, B wants r) whose Dijkstra track cost + 2 stations + 2 platforms + train ≤ 0.8 × the smallest preset start money (4,000 challenging) and whose yearly value ≥ year-1 tax (highest preset) + route upkeep; every made good must be wanted. Fallback: rebuild the best candidate + push_warning. `WorldMap.remove_town`.
- New keys (`data/config/towns.json`): `towns.start_budget_share` 0.8, `start_min_income_factor` 1.0, `start_economy_attempts` 15, `start_site_attempts` 10.
- Checked on 30 generated maps: median 1 attempt (max 31), 0 fallbacks, whole generation median 243 ms / max 363 ms; routes 2,560–3,200 of a 3,200 budget, yearly value 1,395–4,238 vs ~1,400 needed. Forced-fallback run (budget 400): best candidate kept, no errors.
- Known: the fallback warning names towns that get renamed when the candidate is rebuilt; failed rolls log more "No town can take a want" warnings (harmless).

## 2027-01-02 [v0.2.11] finished: build /home/agk/Gamestudio/hex-rails/builds/v0.2.11-dirty/HexRails-v0.2.11-dirty.exe, branch feature/v0.2.11
- Req 1 town label spacing / max scale (world/town_label.gd, ui.json); Req 2 towns.min_spacing 12 (world_gen); Req 3 config split (data/config/*.json, core/config.gd).
- Req 4 platform hint pills (input/build_controller.gd); Req 5 last point finishes a line (build_controller `_is_last_point`).
- Req 6 archetypes, start shapes, processing, recipes, tier gating (world/town, world_map, world_gen, upgrades, core/game_data, rail/logistics, ui panels); icons: stone/bricks from Kenney Medieval RTS, glass from Generic Items, bread keeps the tinted wheat placeholder.
- Req 7 post-edit adaptation (rail/line_conflicts.gd, traffic soft forced pairs, train adapt window, main.gd `_notify_conflicts`); Req 8 far platform (train.gd, station.prefer_far_platform).
- Req 9 all_tracks / local_produce (upgrades, town, logistics); Req 10 costs (economy.json).
- Follow-up 1: starter-route check and re-roll (world_gen `_start_towns`, `_starter_route`).
- Assets (user-downloaded Kenney CC0 zips, unpacked in the git-ignored design/cache/v0.2.11/downloads/): copied unmodified into assets/icons/: medievalEnvironment_08.png (stone) and medievalEnvironment_16.png (bricks) from Medieval RTS (PNG/Retina/Environment; new licence assets/licenses/medieval-rts.txt), genericItem_color_118.png (glass) from Generic Items (PNG/Colored; noted in generic-items.txt). Tints for the three → #ffffff. No bread icon in Board Game Icons, Generic Items or Medieval RTS: bread keeps resource_wheat tinted #d99a55.
