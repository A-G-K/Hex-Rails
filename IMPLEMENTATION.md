# Hex Rails — implementation guide

A real-time 2D rail tycoon on a pointy-top hex map (Godot 4.7, GDScript). Lay track,
build stations and trains, carry goods between towns, grow towns into tier 2 and 3
producers, and pay a tax every 4-minute "year" until you can't.

## Configuration: `data/config.json`

Every tunable number lives here: map size, town count, costs (track, forest, river
bridge, ocean, station, train, sign), refund rate, tax base and growth, upkeep per
item and its yearly growth, train speed, capacity and passing slowdown, trade radius,
distance bonus, station storage cap, town stock cap, demand change timing, town
growth steps, finance-graph bucket size, and the **`resources` array**. Each resource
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
  ui/                   hud.gd, ui_kit.gd, tool_icon.gd, train_panel.gd, station_panel.gd,
                        finance_panel.gd, finance_chart.gd, year_dialog.gd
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
├─ TrackNetwork        tile layer (TrackTile per tile) + sign layer (TrackSign per sign)
├─ station layer       Station nodes
├─ label layer         TownLabel panels (scaled with zoom)
├─ train layer         Train nodes (locomotive, carriages, smoke)
├─ BuildController     input + hover overlay (_draw)
│  └─ BuildGhost       CanvasGroup + hologram.gdshader: preview of the build
├─ FxLayer             floating bubbles
├─ CameraRig           Camera2D (WASD, wheel zoom)
├─ Sfx                 AudioStreamPlayers (process while paused)
├─ ScreenBob (CanvasLayer 1)  full-screen ColorRect + screen_bob.gdshader (hidden when idle)
└─ Hud (CanvasLayer 2) top bars, icon toolbar, info panel, FinancePanel, YearDialog
```

`Economy` and `Logistics` are RefCounted objects held by Main. ScreenBob sits between
the world and the Hud, so building wobbles the map but never the UI.

## Scripts

| Script | Responsibility |
|---|---|
| `main.gd` | Wires the components together and runs the loop (town ticks, label refresh, economy clock, year end). Player actions: `place_track`, `build_edge`, `place_station`, `place_train`, `place_sign`, `bulldoze` (each calls `screen_bob.pulse` on success: builds with `ScreenBob.BUILD`, bulldoze with `ScreenBob.REMOVE`), `add_stop`, `remove_stop`, `cycle_stop_mode`, `toggle_stop_resource`, `sell_train`, selection, `toggle_finances`, `continue_after_year`, `restart`. Also `upkeep_now()` and `nearest_train_distance()`. |
| `core/config.gd` | `Config`: loads the JSON; `value/num/integer(path)`; parsed `resources`. |
| `core/game_data.gd` | `GameData`: `Terrain` enum, resource lookups (name, price, tier), weighted pick by tier, `tax_for_year`, `upkeep_for`, `distance_bonus`, icon and money helpers. |
| `core/hex.gd` | `Hex`: odd-r pointy-top grid maths (centres, neighbours in E, NE, NW, W, SW, SE order, distance, pixel→cell, lines, corners). `W`/`H` come from config. |
| `core/sfx.gd` | `Sfx`: named sound effects. |
| `world/world_map.gd` | `WorldMap`: terrain, elevation, rivers, towns, `town_at`, the TileSet, `can_hold_track`, `track_cost`, `town_near`. Adds buildings when a town grows (skipping tiles with track or stations via `is_tile_free`). |
| `world/world_gen.gd` | `WorldGen.generate(map)`: noise terrain with a coastline, downhill rivers, towns. |
| `world/town.gd` | `Town`: production/stock, demand (tier 1 demands change over time), `take`/`accept`, growth. Deliveries count toward `town.growth` steps; each step adds a tier 2 or 3 product or a permanent demand and emits `grew`. |
| `world/town_label.gd` | `TownLabel`: name, ★ level, and each made or wanted resource with a live number. |
| `rail/track_network.gd` | `TrackNetwork`: connection masks, auto-connect on `add_tile`, `remove_tile`, one-way `signs` (`cycle_sign`, `remove_sign`, repair), `can_exit`/`can_move`, `find_path` (a BFS that obeys signs, cached by `version`), `bump` (tile bob). Preview helpers: `predict_mask(c)` (the links a new tile would get) and `next_sign_dir(c)` (what `cycle_sign` would set; `cycle_sign` uses it). |
| `rail/track_tile.gd` | `TrackTile`: one tile's rails; river bridge or ocean pier base; `bob()`. The drawing is the static `draw_rails(canvas, at, dirs, base, hub)`, shared with BuildGhost and ToolIcon; also `dir_offset(d)` and `base_for(terrain)`. |
| `rail/track_sign.gd` | `TrackSign`: the arrow shown on a signed tile (`TEXTURE`, `SCALE`, `BG`, `RING` are shared with the preview and toolbar icon). |
| `rail/station.gd` | `Station`: cell, served town (or none), `storage` lots, a name label with the stored goods shown as icons and counts underneath (drawn above town labels), `bob()`. Sprite `TEXTURE`, `SPRITE_SCALE` (0.92) and `SPRITE_OFFSET` are constants, shared with the preview. |
| `rail/train.gd` | `Train`: looped `stops` [{station, mode STOP/PASS, pickup, dropoff}]. The player chooses the pick-up and drop-off lists in the panel. New stops start empty, so nothing is carried until chosen (`stop_resources`, `toggle_stop_resource`, `picks_up_nothing`). Also holds `cargo` lots, movement (acceleration, braking at stops, slowing to pass trains), animation (carriages following a trail, horizontal flipping only, so never upside down, smoke, rocking, bounce) and the cargo badge above the train (`badge_resources`). Calls `Logistics.handle_stop` on arrival. |
| `rail/cargo.gd` | `Cargo`: helpers for lots `{res, n, origin}`. `origin` is where goods were first picked up, so profit spans interchanges. |
| `rail/logistics.gd` | `Logistics.handle_stop`: (1) drop off the stop's drop-off list: at a town, sell as much as it wants and keep the rest aboard; at a station away from towns, store it (interchange). (2) Stash goods that no stop on the route drops off. (3) Pick up the stop's pick-up list, only as much as later stops will take (a town's demand, or capacity for a depot), from storage first, then the town. Pays price × `distance_bonus(origin, here)`. |
| `economy/economy.gd` | `Economy`: money, year clock, `spend/refund/earn`, tax and tax rise, `pay_year_end`, totals and year stats, finance `history` buckets. |
| `ui/hud.gd` | `Hud` (canvas layer 2): money and Finances button, year panel (countdown, estimated bill, next year's tax rise), icon toolbar: one 88×88 toggle button per build tool (Track, Station, Train, Sign, Bulldoze; no Select button), named `Tool_<Name>` via `tool_button_name(t)`, tooltip "Name [key]", no ButtonGroup. `set_tool(t)` sets every button from the controller's tool, so at most one is lit (`lit_tools()`). Under the buttons: per-tool hint and the controls help line. The info panel is capped to end 12 px above the toolbar (it scrolls) and is re-placed when the hint changes height, info panel host, toasts, dialogs. |
| `ui/tool_icon.gd` | `ToolIcon`: a toolbar button's picture drawn from the game's art (a `TrackTile.draw_rails` straight, station and locomotive sprites, sign arrow in its ring, dust puff with a red cross for Bulldoze) and the keybind number in the top-left corner. |
| `ui/train_panel.gd` | `TrainPanel`: status and on-board cargo; stops list with a Stop/Pass button, a **Cargo** button that opens the Pick up / Drop off toggle grids, a warning while nothing is picked up, a summary of each list and ✕ delete; **+ Add route**, which becomes **Cancel adding** while picking; sell. Rebuilds are deferred so buttons can trigger them. |
| `ui/station_panel.gd` | `StationPanel`: town production, demand and growth progress; station storage. |
| `ui/finance_panel.gd`, `ui/finance_chart.gd` | Finances window: income and expense lines, net profit/loss bars, one y axis, year ticks, end labels, hover tooltip. |
| `ui/year_dialog.gd` | `YearDialog`: annual report (pauses the game); Continue or new game. |
| `ui/ui_kit.gd` | `UiKit`: shared panel, label, button and resource-toggle factories. |
| `input/build_controller.gd` | `BuildController`: tools (Track, Station, Train, Sign, Bulldoze on keys 1–5; F for finances). `Tool.SELECT` is the no-tool state (clicks select). `toggle_tool(t)`, used by the toolbar and keys, turns a tool on, or back off to SELECT if it is already active; Esc, right-click and placing a train also return to SELECT, track sweeping, stop picking after placing a train or pressing Add route, hover overlay with costs. Updates its `ghost` every frame. |
| `input/build_ghost.gd` | `BuildGhost` (CanvasGroup): hologram of what the active tool would do on the hovered tile: the new track tile with its links plus half-rails on the neighbours it joins, a station, a train facing along the track, the sign direction the next click sets, or a red hologram of what Bulldoze would remove (station, then sign, then track). Hidden where the tool can't act. `update_for(tool, cell, valid)` redraws only on change. |
| `input/hologram.gdshader` | Hologram look for BuildGhost: recolours the group's content toward `tint` (pale blue-white, red for removals), see-through with a pulsing alpha and scrolling scanlines. |
| `input/camera_rig.gd` | `CameraRig`: WASD/arrows, wheel zoom toward the cursor, clamping. |
| `fx/fx_layer.gd` | `FxLayer.bubble()`: floating "+$", "Loaded …", "Dropped …" and growth messages. |
| `fx/screen_bob.gd` | `ScreenBob` (CanvasLayer 1, processes while paused): `pulse(world_pos, direction)` makes the screen around a build dip and spring back (`BUILD`, +1) or, for removals, lift and spring back (`REMOVE`, −1). Keeps up to `MAX_PULSES` (8) pulses, converts them to screen pixels every frame and feeds the shader; the full-screen rect is hidden while idle. `is_active()`, `active_pulses()`. |
| `fx/screen_bob.gdshader` | Screen-space displacement read from `hint_screen_texture`: a damped spring per pulse (mostly a downward dip, partly outward; reversed by `pulse_dir` −1 for removals), fading with distance. Defaults: `radius` 190, `strength` 13. Look is set by uniforms `radius`, `strength` (world px at zoom 1), `duration`, `wobbles`, `dip_share`; ScreenBob reads `duration` from the shader. |

## Core flows

- **Building:** while a build tool is active, BuildGhost shows a hologram of the result on the hovered tile (from `network.predict_mask` / `next_sign_dir`, so it matches what the click does). A Track click runs `main.place_track`. That checks `world.can_hold_track`, charges `world.track_cost` (forest, river or ocean extras), then `network.add_tile`, which links the tile to every neighbour with track. Every successful build or bulldoze calls `screen_bob.pulse`, so the map around it bobs.
- **Train setup:** placing a train calls `controller.begin_stop_pick(train, 2)`. The toast asks for stop A, then B, then asks the player to choose cargo, and stop A's lists open. Add route picks one more stop, and Cancel adding or right-click stops picking. Trains carry nothing until the player chooses what to pick up and drop off.
- **Running:** each time a train reaches a tile it re-plans with `network.find_path`, so track and sign changes apply at once. PASS stops are driven through without stopping. At other stops `Logistics.handle_stop` runs and the station bobs if goods moved.
- **Interchange:** train 1 (picks goods up at a town, drops them off at a depot) leaves lots in the depot's storage. Train 2 (picks them up at the depot, drops them off at a town) delivers them. The sale uses the lot's origin.
- **Growth:** `Town.accept` counts deliveries. At a threshold the town levels up, gains a tier 2 or 3 good, and `WorldMap` adds 2–3 buildings next to it.
- **Year end:** `Economy.advance` reports the end of a year. `_end_year` pauses the game, pays tax plus upkeep (grown by `upkeep.growth_per_year`) and shows `YearDialog`.

## Assets

All art and sound under `assets/` comes from kenney.nl (CC0, licences in
`assets/licenses/`): hexagon-pack tiles, train-kit locomotives and carriages,
board-game and generic-item icons (resources, sign arrow), interface sounds and
smoke particles. Rails, bridges, piers, rivers and the finance chart are drawn in code.
The toolbar icons reuse these sprites (station, locomotive, arrow, puff) and
the code-drawn rails; the hologram and screen bob are shaders in `scripts/`.

## Tests (`tests/`, `extends SceneTree`)

Shared helpers are in `test_util.gd` (checks, route finding) and `bot.gd` (the
scripted player). A run passes when it prints no `FAIL:` lines.

| Test | Run | Covers |
|---|---|---|
| `test_game.gd` | headless | Config/JSON and resource list, editing the JSON, hex maths, generation, tax, upkeep growth, finance history, town growth and tiers |
| `test_rail.gd` | headless | Auto-connect, build-preview predictions (`predict_mask`, `next_sign_dir`), ocean track, signs (flip/cycle, routing, blocking, train obeys, repair, bulldoze), track bob, per-stop pick-up and drop-off lists, supply+demand loading, stopovers, station bob, distance profit, stop add/delete, interchange profit from origin, passing slowdown |
| `test_edge.gd` | headless | Invalid or unaffordable actions, route editing, bulldozing under trains, cut/rebuilt lines, deleting stations on routes, all-stopover routes, unwanted cargo, storage cap, towns not growing onto track, facing, year end, build hologram kinds (hidden when invalid, bulldoze order), screen bob pulses (cap, settle, triggered by builds, reversed for bulldoze), tool toggling and toolbar lighting |
| `test_input.gd` | Xvfb | Real mouse and keyboard for all of the above that the player clicks or sees (icon toolbar, keybind numbers and toggling tools on/off with at most one lit, holograms for each tool, screen bob in both directions, bigger stations, info panel never overlapping the toolbar), plus screenshots (`SHOT=<dir>`) |
| `test_all.gd` | headless or Xvfb | The bot plays 3 years with an interchange, sign, stopover and ocean track. Checks accounting, graph totals, sign obedience and growth, plus screenshots |
| `playtest.gd` | headless | Balance (`BOT=greedy\|steady\|one\|idle`, `YEARS=n`) |

Test runs happen on a frozen copy: `tests/snapshot.sh` copies the project into
`test-subagent/<date>_<time>_<hash>/project` (git-ignored, `.gdignore`d, last 5 runs kept), and the suites run
there with `--path <run>/project`, writing logs, screenshots and a report to `<run>/results/`. See CLAUDE.md,
"Testing in snapshots".

Headless: `godot --headless --fixed-fps 60 --path . -s tests/<test>.gd`.
Xvfb: `xvfb-run -a -s "-screen 0 1600x900x24" godot --fixed-fps 60 --path . --display-driver x11 --rendering-driver opengl3 -s tests/<test>.gd`.
