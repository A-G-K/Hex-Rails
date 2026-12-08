# Hex Rails — implementation guide

A real-time 2D rail tycoon on a pointy-top hex map (Godot 4.7, GDScript). Lay track,
build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a tax every 4-minute "year" until you can't.

## Configuration: `data/config.json`

Every tunable number lives here: map size, town count, costs (track, forest, river
bridge, ocean, station, train, sign), refund rate, tax base and growth, upkeep per
item and its yearly growth, train speed, capacity and passing slowdown, trade radius,
distance bonus, station storage cap, town stock cap, demand change timing, town
growth steps, finance-graph bucket size, game speed steps (`speed.steps`, [1, 2, 4]:
the speed bar's buttons besides pause; the game starts at the first), and the
**`resources` array**. Each resource
has `id`, `name`, `tier`, `rarity` (weight), `price` (per unit),
`production_per_minute` [min, max], `icon` and `tint`.

`Config` (scripts/core/config.gd) loads it once. Read values by dotted path, e.g.
`Config.integer("costs.track")` or `Config.num("tax.growth_per_year")`. Resources are
referenced everywhere by their index in that array. Code must not hard-code
gameplay numbers; add them to the JSON. The file is read from `res://`, so exported
builds need `*.json` in the export filter.

## Folder layout

```
data/config.json        all gameplay parameters + resource list
scenes/main.tscn        one Node2D with scripts/main.gd
scripts/
  main.gd               composition root + player actions
  core/                 config.gd, game_data.gd, hex.gd, sfx.gd
  world/                world_map.gd, world_gen.gd, town.gd, town_label.gd
  rail/                 track_network.gd, track_tile.gd, track_sign.gd, station.gd,
                        train.gd, cargo.gd, logistics.gd
  economy/              economy.gd
  ui/                   hud.gd, ui_kit.gd, tool_icon.gd, tool_cursor.gd, speed_bar.gd,
                        train_panel.gd, cargo_list.gd, pick_banner.gd, route_cargo_dialog.gd,
                        station_panel.gd, finance_panel.gd, finance_chart.gd, year_dialog.gd
  input/                build_controller.gd, build_ghost.gd, hologram.gdshader, camera_rig.gd
  fx/                   fx_layer.gd, screen_bob.gd, screen_bob.gdshader
tests/                  SceneTree test scripts + shared helpers (see below)
```

Put new code in the folder for its layer: map and towns in `world/`, anything that
runs on track in `rail/`, money in `economy/`, screen UI in `ui/`, and mouse and
keyboard handling in `input/`. A `.gdshader` lives next to the script that loads it.

## Node tree (built in `main.gd::_ready`)

```
Main (Node2D, main.gd)
├─ WorldMap            TileMapLayer (terrain/towns) + river drawing
├─ TrackNetwork        tile layer (CanvasGroup + track_bob.gdshader, TrackTile per tile)
│                      + sign layer (TrackSign per sign)
├─ station layer       Station nodes
├─ label layer         TownLabel panels (scaled with zoom)
├─ train layer         Train nodes (locomotive, carriages, smoke)
├─ BuildController     input + hover overlay (_draw)
│  └─ BuildGhost       CanvasGroup + hologram.gdshader: preview of the build
├─ FxLayer             floating bubbles
├─ CameraRig           Camera2D (WASD, middle-drag pan, wheel zoom)
├─ Sfx                 AudioStreamPlayers (process while paused)
├─ ScreenBob (CanvasLayer 1)  full-screen ColorRect + screen_bob.gdshader (hidden when idle)
└─ Hud (CanvasLayer 2) ToolCursor (full-screen, first), top bars, icon toolbar,
                       SpeedBar (bottom-right), info panel, PickBanner (top),
                       RouteCargoDialog (left, while open), FinancePanel, YearDialog
```

`Economy` and `Logistics` are RefCounted objects held by Main. ScreenBob sits between
the world and the Hud, so building wobbles the map but never the UI.

**Game speed** is `Main.speed` (0 = paused, else one of `speed.steps`). Everything that
simulates (town ticks, the economy and year clock, trains and their smoke) takes
`Main.sim_delta(delta)`; camera, input, UI, holograms and effects keep real time, so the
player can pan, build and edit routes while paused. This is separate from the year-end
dialog, which pauses the whole tree, and from `Engine.time_scale`, which the tests use.

**Padding:** the Hud's root uses `UiKit.theme()`, so every panel, dialog and tooltip gets
8 px (`UiKit.PAD`) more room around button text and between items, and tooltips are
padded more (`TOOLTIP_PAD` 10 px left/right, 8 px top/bottom). Gaps
and margins set by hand anywhere (UI and map labels, bubbles) go through `UiKit.gap(n)`.

**Text size:** every font size in code is a design size passed through `UiKit.size(n)`
(`n + UiKit.TEXT_BOOST`, 6), for the UI and for map text alike (town labels, station
names, bubbles, overlay costs). `UiKit.apply_default_font_size()` sets Godot's fallback
size (16 + 6) for controls without one, such as buttons.

## Scripts

| Script | Responsibility |
|---|---|
| `main.gd` | Wires the components together and runs the loop (town ticks, label refresh, economy clock, year end). Player actions: `place_track`, `build_edge`, `place_station`, `place_train`, `place_sign`, `bulldoze` (each calls `screen_bob.pulse` on success: builds with `ScreenBob.BUILD`, bulldoze with `ScreenBob.REMOVE`), `add_stop`, `remove_stop`, `cycle_stop_mode`, `toggle_stop_resource`, `sell_train`, selection, `toggle_finances`, `continue_after_year`, `restart`, `set_speed(s)` (0 or a `speed.steps` value; refuses others), `toggle_pause()` (Space; resumes at the speed before). Also `speed`, `sim_delta(delta)`, `upkeep_now()` and `nearest_train_distance()`. Money helpers used by the actions: `try_spend(cost, where)` (toast + error sound if short), `give_refund` and `_refund_of`. Injects two Callables: `world.is_tile_free` (no track or station, for town growth) and `network.train_points` (every train's `car_points()`). |
| `core/config.gd` | `Config`: loads the JSON; `value/num/integer(path)`; parsed `resources`. |
| `core/game_data.gd` | `GameData`: `Terrain` enum, resource lookups (name, price, tier), weighted pick by tier, `tax_for_year`, `upkeep_for`, `distance_bonus`, icon and money helpers. |
| `core/hex.gd` | `Hex`: odd-r pointy-top grid maths (centres, neighbours in E, NE, NW, W, SW, SE order, distance, pixel→cell, lines, corners). `W`/`H` come from config. |
| `core/sfx.gd` | `Sfx`: named sound effects. |
| `world/world_map.gd` | `WorldMap`: terrain, elevation, rivers, towns, `town_at`, the TileSet, `can_hold_track`, `track_cost`, `town_near`. Adds buildings when a town grows (skipping tiles with track or stations via `is_tile_free`). |
| `world/world_gen.gd` | `WorldGen.generate(map)`: noise terrain with a coastline, downhill rivers, towns. |
| `world/town.gd` | `Town`: production/stock, demand (tier 1 demands change over time), `take`/`accept`, growth. Deliveries count toward `town.growth` steps; each step adds a tier 2 or 3 product or a permanent demand and emits `grew`. |
| `world/town_label.gd` | `TownLabel`: name, ★ level, and each made or wanted resource with a live number. |
| `rail/track_network.gd` | `TrackNetwork`: connection masks, auto-connect on `add_tile`, `remove_tile`, one-way `signs` (`cycle_sign`, `remove_sign`, repair), `can_exit`/`can_move`, `find_path` (a BFS that obeys signs, cached by `version`). `add_tile` also calls `WorldMap.clear_forest`. `anchor(c)` (where trains pass through a tile: centre, or chord middle) and static `edge_mid(a, b)`. Track bob: the tile layer is a CanvasGroup with `track_bob.gdshader`; each frame `_update_bob` sends the shader the screen positions of `train_points` (`MAX_CARS` 64) and spring-back wakes (`add_wake`, `MAX_WAKES` 32, `wake_count()`); `track_bob_at(world_pos)` gives the same sag on the CPU (1 = full sag) for tests. Preview helpers: `predict_mask(c)` (the links a new tile would get) and `next_sign_dir(c)` (what `cycle_sign` would set; `cycle_sign` uses it). |
| `rail/track_tile.gd` | `TrackTile`: one tile's rails; river bridge or ocean pier base. The drawing is the static `draw_rails(canvas, at, dirs, base, hub)`, shared with BuildGhost and ToolIcon; also `dir_offset(d)`, `base_for(terrain)`, `mask_dirs(m)`. **Chords:** a tile with exactly two links 120° apart (`is_chord(dirs)`, e.g. NW+SW in a vertical run, or E+NW on a 30° slope) is drawn as one straight piece between the two edge midpoints instead of bending through the centre, so vertical and 30° runs are straight lines. `anchor_offset(mask)` is where trains pass (chord middle, else the centre). Junctions, 60° bends, straights and ends still use the centre. |
| `rail/train_views.gd` | `TrainViews` (Node added first by Main): at start-up renders each train sprite's 3D model (`assets/trains/models/<same name>.glb`, Kenney Train Kit) once in a hidden SubViewport (orthographic camera, `PITCH_DEG` 35, `PX_PER_UNIT` 22, MSAA 4×) at `FRAMES` (24) screen directions, one grid render per model, kept in memory as AtlasTextures (no files written). `frame(sprite_path, dir)`, `frame_index(dir)` (every 15°, exact for the six hex directions and vertical/30° chords), `yaw_for(phi)`, `chimney_offset(dir)`, `OFFSET` (puts the model's ground point on the sprite position), `has_views`, `baked`. Skipped headless or when a model is missing (callers use the 2D sprites). Redraws the `train_views_listeners` group (ToolIcon) when done. |
| `rail/track_bob.gdshader` | Track sag for TrackNetwork's tile layer: samples `hint_screen_texture`, moves rail pixels down within `radius` (44) of each car (`car_pos`, deepest wins) by up to `depth` (6 world px), plus a damped spring per wake (`wake_pos`, `wake_age`, `wake_duration` 0.5 s, `wobbles` 2.5); scaled by `zoom`. Only rails move: trains, stations and signs are other nodes. |
| `rail/track_sign.gd` | `TrackSign`: the arrow shown on a signed tile (`TEXTURE`, `SCALE`, `BG`, `RING` are shared with the preview and toolbar icon). |
| `rail/station.gd` | `Station`: cell, served town (or none), `storage` lots, a name label with the stored goods shown as icons and counts underneath (drawn above town labels), `bob()`. Sprite `TEXTURE`, `SPRITE_SCALE` (0.92) and `SPRITE_OFFSET` are constants, shared with the preview. |
| `rail/train.gd` | `Train`: looped `stops` [{station, mode STOP/PASS, pickup, dropoff}]. The player chooses the pick-up and drop-off lists in the panel. What the lists offer: `pickup_options(i)` (the town's products, goods stored at the station, goods any other stop of any train drops off there, plus anything already ticked), `dropoff_options(i)` (what the train picks up at its other stops or has on board, plus anything already ticked), `cargo_options(i)` (both); all empty for PASS stops. New stops start empty, so nothing is carried until chosen (`stop_resources`, `toggle_stop_resource`, `picks_up_nothing`). Also holds `cargo` lots, movement on game time (`world.sim_delta`) from anchor to the shared edge midpoint to the next anchor (`_segment`, `_segment_length`, `_segment_point`; braking uses this real path length), so it follows chords; each tile reached adds a track wake at the last carriage. `car_points()` (loco + visible carriages) feeds the track bob. Animation: carriages following a trail; `set_art(sprite, path)` and `face(sprite, dir)`: with TrainViews the sprite shows the 3D frame for its direction (front first in every direction, smoke at `TrainViews.chimney_offset`); without it (headless) the 2D art by diagonal (NE/SW as drawn, NW/SE mirrored, horizontal mirrored when heading right, near-vertical keeps the previous look; never flipped vertically), smoke, rocking, bounce and the cargo badge above the train: up to 3 icons each with its unit count (`badge_entries` [[res, n]], `badge_resources`; icon textures kept in `_badge_tex`). Calls `Logistics.handle_stop` on arrival. |
| `rail/cargo.gd` | `Cargo`: helpers for lots `{res, n, origin}`. `origin` is where goods were first picked up, so profit spans interchanges. |
| `rail/logistics.gd` | `Logistics.handle_stop`: (1) drop off the stop's drop-off list: at a town, sell as much as it wants and keep the rest aboard; at a station away from towns, store it (interchange). (2) Stash goods that no stop on the route drops off. (3) Pick up the stop's pick-up list, only as much as later stops will take (a town's demand, or capacity for a depot), from storage first, then the town. Pays price × `distance_bonus(origin, here)`. |
| `economy/economy.gd` | `Economy`: money, year clock, `spend/refund/earn`, tax and tax rise, `pay_year_end`, totals and year stats, finance `history` buckets. |
| `ui/hud.gd` | `Hud` (canvas layer 2): money and Finances button, year panel (countdown, estimated bill, next year's tax rise), icon toolbar: one 88×88 toggle button per build tool (Track, Station, Train, Sign, Bulldoze; no Select button), named `Tool_<Name>` via `tool_button_name(t)`, tooltip "Name [key]", no ButtonGroup. `set_tool(t)` sets every button from the controller's tool, so at most one is lit (`lit_tools()`). Under the buttons: per-tool hint and the controls help line. The info panel is capped to end 12 px above the toolbar (it scrolls) and is re-placed when the hint changes height, info panel host, toasts, dialogs. Also owns `tool_cursor` (`ToolCursor`, told the tool by `set_tool`), `pick_banner` (`refresh_pick_banner()`, run from `refresh_info`; centred in the space left of the info panel at y 170; toasts move below it while it shows) and the cargo setup dialog (`show_cargo_setup(train, stop_indices)`, `close_cargo_setup()`, `relayout_cargo_setup()`; placed top-left at y 130 and capped to end above the toolbar; opening it closes the train panel's own cargo list so each toggle is on screen once). |
| `ui/tool_cursor.gd` | `ToolCursor`: while Bulldoze is the tool, a red frame round the screen with a "BULLDOZE · right-click to stop" tag bottom-left, and the bulldoze `ToolIcon` following the mouse pointer (hidden over UI). `show_for(tool)`, `is_active()`, `icon`. |
| `ui/pick_banner.gd` | `PickBanner`: shown while `controller.pick_train` is set: "Click a station for stop A", "Train #n · 1 of 2 · stations outlined in yellow", big red **Cancel** (`CancelPickBanner`). `refresh()`, `title_text()`. |
| `ui/cargo_list.gd` | `CargoList`: one stop's cargo as a vertical list, one row per good in `train.cargo_options(stop)`: icon, name, info line ("makes n/min · n ready · wants n · stored n · aboard ×n"), and green **↑ Pick up** / orange **↓ Drop off** toggles (`UiKit.colored_toggle`) named `pickup_<stop>_<res>` / `dropoff_<stop>_<res>`, greyed out when not in `pickup_options` / `dropoff_options`. `refresh()` updates states and counts, and rebuilds (deferred) when the set of goods changes. Used by TrainPanel and RouteCargoDialog. |
| `ui/route_cargo_dialog.gd` | `RouteCargoDialog`: after stop picking ends, steps through the new STOP stops ("Step 1 of 2", "Stop A: name", a CargoList) with **← Back** (`SetupBack`), **Skip** (`SetupSkip`) and **Next: stop B →** / **Done ✓** (`SetupNext`). After the last step it adds one revisit of an earlier stop whose drop-off options grew (a later stop now picks up goods it could drop off). Done toasts "Route ready!" or warns the train runs empty. `current_stop()`, `list()`, `fit(max_h)`, `refresh()` (false when the train or stop is gone). |
| `ui/speed_bar.gd` | `SpeedBar` (bottom-right of the Hud): pause plus one button per `speed.steps`, named `Speed<n>` (`Speed0` = pause) via `button_name(s)`, code-drawn icons (bars, 1–3 play triangles, `n×`). A click calls `main.set_speed`; `show_speed(s)` lights exactly one button and shows "Speed n×" or "Paused" (`lit_speeds()`, `status_text()`). |
| `ui/tool_icon.gd` | `ToolIcon`: a toolbar button's picture drawn from the game's art (a `TrackTile.draw_rails` straight, station and locomotive sprites, sign arrow in its ring, dust puff with a red cross for Bulldoze) and the keybind number in the top-left corner. |
| `ui/train_panel.gd` | `TrainPanel` (440 px wide): title, status, one "Cargo n/cap:" line with what's on board, a short warning while nothing is picked up; **Route** as one card per stop (left edge in the stop's colour): name and ✕ delete, then the Stop/Pass button and a big amber **Cargo** button (lit while open; "passes through" for PASS stops), then a one-line summary (green ↑ pick-ups, orange ↓ drop-offs). The open stop's lists sit in green- and orange-tinted boxes with 52 px toggles whose pressed colour matches (`UiKit.PICKUP_COLOR` / `DROPOFF_COLOR`). A full-width green **+ Add route** button becomes a red **Cancel adding** while picking. Sell and Close share the bottom row. Help text lives in the Stop/Pass and Cargo tooltips. Opening a stop's lists or starting to pick scrolls the panel to them. Rebuilds are deferred so buttons can trigger them. |
| `ui/station_panel.gd` | `StationPanel`: town production, demand and growth progress; station storage. |
| `ui/finance_panel.gd`, `ui/finance_chart.gd` | Finances window: income and expense lines, net profit/loss bars, one y axis, year ticks, end labels, hover tooltip (sized to its longest line plus `TIP_PAD` 20 px each side; plot margins `PAD_L/R/T/B` 108/128/16/46; `hover_box`, `hover_text_width` for tests). |
| `ui/year_dialog.gd` | `YearDialog`: annual report (pauses the game); Continue or new game. |
| `ui/ui_kit.gd` | `UiKit`: shared panel, label, button and resource-toggle factories; `TEXT_BOOST` (6), `size(n)`, `apply_default_font_size()`, `HINT_WIDTH` (380). Padding: `PAD` (8), `gap(n)` (n + 8, for every hand-set gap or margin), `theme()` (the Hud root's theme: Godot's default Button styles with 8 px more content margin, box/grid/flow separations +8, the tooltip panel +`TOOLTIP_PAD` 10 px left/right and 8 px top/bottom), `grown(stylebox, by)`, `tip(text)` (wraps tooltip text at `TOOLTIP_CHARS` 40). Accent buttons: `big_button(text, colour, action, height)` (52 px default, white size(18) text) and `set_button_color(b, colour, lit)`, with `ADD_COLOR`, `CARGO_COLOR`, `CANCEL_COLOR`; cargo colours `PICKUP_COLOR` (green) and `DROPOFF_COLOR` (orange); `resource_toggle(..., on_color)`; `colored_toggle(text, colour, pressed, action)` (text toggle filled with the colour when on, outlined when off; the CargoList buttons). |
| `input/build_controller.gd` | `BuildController`: tools (Track, Station, Train, Sign, Bulldoze on keys 1–5; F for finances; Space pauses/resumes via `main.toggle_pause`). `Tool.SELECT` is the no-tool state (clicks select). `toggle_tool(t)`, used by the toolbar and keys, turns a tool on, or back off to SELECT if it is already active; Esc and placing a train also return to SELECT. Right-click (`on_right_click`) puts a tool away; with no tool it closes the open panel, or with nothing selected turns on Bulldoze. Neither right-click nor Esc cancels stop picking (they toast a hint); only the Cancel buttons (`cancel_pick`) do. Track sweeping, stop picking after placing a train or pressing Add route (`picks_total`; when it ends, `hud.show_cargo_setup` for the new stops), hover overlay with costs, and for Bulldoze a red outline and what a click removes with its refund (`bulldoze_text(c)`) (`add_drag_cost` / `flush_drag_cost` batch the cost bubble while sweeping track). Updates its `ghost` every frame. |
| `input/build_ghost.gd` | `BuildGhost` (CanvasGroup): hologram of what the active tool would do on the hovered tile: the new track tile with its links plus each neighbour it joins as it will look (so a run that straightens into a chord shows it), a station, a train facing along the track (its 3D frame when baked), the sign direction the next click sets, or a red hologram of what Bulldoze would remove (station, then sign, then track). Hidden where the tool can't act. `update_for(tool, cell, valid)` redraws only on change. |
| `input/hologram.gdshader` | Hologram look for BuildGhost: recolours the group's content toward `tint` (pale blue-white, red for removals), see-through with a pulsing alpha and scrolling scanlines. |
| `input/camera_rig.gd` | `CameraRig`: WASD/arrows, middle-mouse drag (`middle_dragging`; the map follows the cursor, `relative / zoom`; the event is marked handled so no tool acts), wheel zoom toward the cursor, clamping. |
| `fx/fx_layer.gd` | `FxLayer.bubble()`: floating "+$", "Loaded …", "Dropped …" and growth messages. |
| `fx/screen_bob.gd` | `ScreenBob` (CanvasLayer 1, processes while paused): `pulse(world_pos, direction)` makes the screen around a build dip and spring back (`BUILD`, +1) or, for removals, lift and spring back (`REMOVE`, −1). Keeps up to `MAX_PULSES` (8) pulses, converts them to screen pixels every frame and feeds the shader; the full-screen rect is hidden while idle. `is_active()`, `active_pulses()`. |
| `fx/screen_bob.gdshader` | Screen-space displacement read from `hint_screen_texture`: a damped spring per pulse (mostly a downward dip, partly outward; reversed by `pulse_dir` −1 for removals), fading with distance. Defaults: `radius` 190, `strength` 13. Look is set by uniforms `radius`, `strength` (world px at zoom 1), `duration`, `wobbles`, `dip_share`; ScreenBob reads `duration` from the shader. |

## Core flows

- **Building:** while a build tool is active, BuildGhost shows a hologram of the result on the hovered tile (from `network.predict_mask` / `next_sign_dir`, so it matches what the click does). A Track click runs `main.place_track`. That checks `world.can_hold_track`, charges `world.track_cost` (forest, river or ocean extras), then `network.add_tile`, which links the tile to every neighbour with track. Every successful build or bulldoze calls `screen_bob.pulse`, so the map around it bobs.
- **Train setup:** placing a train calls `controller.begin_stop_pick(train, 2)`. The PickBanner asks for stop A, then B (right-click and Esc don't cancel; its Cancel button or the panel's Cancel adding do). Then the RouteCargoDialog walks through A and B with each stop's CargoList (pick-up offers what the stop supplies, drop-off what the train will carry), plus a revisit of A if B now picks up something A could drop off. Add route picks one more stop, then opens the dialog for it. Trains carry nothing until the player chooses what to pick up and drop off.
- **Start-up:** Main adds `TrainViews` first; it bakes the train frames in the first frames of the game. Trains placed earlier show the 2D sprite until then, and switch on their next `face`.
- **Running:** trains move on game time (`Main.sim_delta`: paused, 1×, 2×, 4×). Each time a train reaches a tile it re-plans with `network.find_path`, so track and sign changes apply at once. The rails sag under every car (track bob shader) and spring back behind. PASS stops are driven through without stopping. At other stops `Logistics.handle_stop` runs and the station bobs if goods moved.
- **Interchange:** train 1 (picks goods up at a town, drops them off at a depot) leaves lots in the depot's storage. Train 2 (picks them up at the depot, drops them off at a town) delivers them. The sale uses the lot's origin.
- **Growth:** `Town.accept` counts deliveries. At a threshold the town levels up, gains a tier 2 or 3 good, and `WorldMap` adds 2–3 buildings next to it.
- **Year end:** `Economy.advance` reports the end of a year. `_end_year` pauses the game, pays tax plus upkeep (grown by `upkeep.growth_per_year`) and shows `YearDialog`.

## Assets

All art and sound under `assets/` comes from kenney.nl (CC0, licences in
`assets/licenses/`): hexagon-pack tiles, train-kit locomotives and carriages,
board-game and generic-item icons (resources, sign arrow), interface sounds and
smoke particles. Trains on the map are drawn from the Train Kit's **3D models**
(`assets/trains/models/`: the 9 `.glb` files matching the 2D train sprites plus their shared
`Textures/colormap.png`, copied unmodified), baked into frames at start-up by `TrainViews`.
The 2D train sprites stay as the fallback. Rails, bridges, piers, rivers and the finance chart are drawn in code.
The toolbar icons reuse these sprites (station, locomotive, arrow, puff) and
the code-drawn rails; the hologram, screen bob and track bob are shaders in `scripts/`.
The speed bar icons are drawn in code.

## Tests (`tests/`, `extends SceneTree`)

Shared helpers are in `test_util.gd` (checks, route finding) and `bot.gd` (the
scripted player). A run passes when it prints no `FAIL:` lines.

| Test | Run | Covers |
|---|---|---|
| `test_game.gd` | headless | Config/JSON and resource list, `speed.steps`, editing the JSON, hex maths, generation, tax, upkeep growth, finance history, town growth and tiers |
| `test_rail.gd` | headless | Auto-connect, build-preview predictions (`predict_mask`, `next_sign_dir`), ocean track, signs (flip/cycle, routing, blocking, train obeys, repair, bulldoze), track bob shader (sag under cars, none far away, wakes, settles), chord geometry (120° pairs, centre for bends/junctions, vertical and 30° runs straight), a train on a vertical run keeps one x and arrives, `Train.face` for all 6 directions (2D fallback), TrainViews frame maths (one exact frame per hex direction, NE/NW front-first, model yaw) and every model file present, carriages lined up on NE/NW track, per-stop pick-up and drop-off lists, supply+demand loading, stopovers, station bob, distance profit, stop add/delete, interchange profit from origin, passing slowdown, cargo list options (town supply, nothing to drop until picked up elsewhere, PASS stops empty, another train's drop-offs offered for pick up), badge counts |
| `test_edge.gd` | headless | Invalid or unaffordable actions, route editing, bulldozing under trains, cut/rebuilt lines, deleting stations on routes, all-stopover routes, unwanted cargo, storage cap, towns not growing onto track, facing by diagonal, game speed (pause freezes trains/towns/clock, 2×/4× scale the clock, invalid speeds refused, unpause restores, speed survives year end), a branch off a vertical run becomes a junction and trains still run, year end, build hologram kinds (hidden when invalid, bulldoze order), screen bob pulses (cap, settle, triggered by builds, reversed for bulldoze), tool toggling and toolbar lighting |
| `test_input.gd` | Xvfb | Real mouse and keyboard for all of the above that the player clicks or sees (icon toolbar, keybind numbers and toggling tools on/off with at most one lit, holograms for each tool, screen bob in both directions, bigger stations, info panel never overlapping the toolbar, middle-drag panning, speed bar by click and Space with one lit and the Paused tag, all HUD text ≥ 19 px and panels on screen, vertical track with its hologram and a sagging train, trains heading NE and NW using front-first 3D frames, no welcome message at start, the padding theme (tooltip, buttons, rows) and tooltip wrapping, big Add route / Cargo / Cancel buttons with their accents, green pick-up and orange drop-off toggles, the open cargo lists and Cancel button scrolled into view, the padded finance hover box, TrainViews baked with no blank frames, the Train tool icon drawing the 3D locomotive, right-click turning Bulldoze on/off with the cursor icon following the mouse and the bulldoze hover text, the stop-picking banner (on screen, clear of the panel, survives right-click and Esc, its Cancel), the cargo setup dialog after picking A and B (vertical rows of only the stop's goods, side-by-side green/orange buttons, "aboard ×n", Next/Done, Skip for an added stop), the panel's Cargo list, badge counts), plus screenshots (`SHOT=<dir>`) |
| `test_all.gd` | headless or Xvfb | The bot plays 3 years with an interchange, sign, stopover and ocean track. Checks accounting, graph totals, sign obedience and growth, plus screenshots |
| `playtest.gd` | headless | Balance (`BOT=greedy\|steady\|one\|idle`, `YEARS=n`) |

Test runs happen on a frozen copy: `tests/snapshot.sh` copies the project into
`test-subagent/<date>_<time>_<hash>/project` (git-ignored, `.gdignore`d, last 5 runs kept), and the suites run
there with `--path <run>/project`, writing logs, screenshots and a report to `<run>/results/`. See CLAUDE.md,
"Testing in snapshots".

Headless: `godot --headless --fixed-fps 60 --path . -s tests/<test>.gd`.
Xvfb: `xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/<test>.gd`.
