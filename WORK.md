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
