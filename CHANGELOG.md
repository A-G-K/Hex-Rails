# Changelog

Player-facing summary per version. The detailed log (files, old → new values) is in `WORK.md`; the design spec is
`IMPLEMENTATION.md`.

## v0.2.6 (2026-12-17)

- **Must-have quotas:** from year 3, 1–2 towns a year must have a number of their wants satisfied (shown in red on
  their label). A dialog lists them at the start of the year, a red banner warns in the last minute, and missing one
  ends the game. Casual starts them later; Challenging picks more towns.
- **Train congestion:** trains never share a tile (loaded carriages count too), queue behind each other, and wait at
  junctions until their path is clear. They take a detour when there is one, and only pass through another train
  (slowly) when there is no other way, such as on single track.
- **Even drop-offs:** goods dropped at several stations are split evenly between them. Trains have at most 3 carriages.
- **Smoother track dragging:** diagonal and vertical drags no longer skip tiles, and horizontal drags stay straight
  instead of zig-zagging.
- **Quicker lines:** click two stops to create a line; add more from the Line panel (Redraw is unchanged).
- **Towns grow at year end:** level-ups and new goods appear only when a year ends. Wants and makes grow with how well
  you served them. A new tier 2 product is often wanted by a far-away town.
- **Shorter year-start summary:** the 3 biggest town changes, at most 2 goods each.
- **"Easy" is now "Casual".**

## v0.2.5 (2026-12-16)

- **Train lines:** trains are no longer placed. Use the new Line tool (key 3) to click waypoints along track (usually
  stations), then buy and sell trains for that line in its panel. Edit a line by dragging it (add a stop), dragging a
  stop (move) or right-clicking a stop (delete). A short hint with a Cancel button shows at the top while you do.
- **Line panel:** stops, trains, buy/sell, this year's units moved and profit, cargo setup per station, Edit line.
  Clicking track opens its line; click again to cycle through other lines on the same track.
- **Signs removed.** Lines are drawn on the map in their own colour, bright when selected.
- **Bigger stations:** build next to a station to extend it (up to 3 tiles); trains use the nearest free platform and
  take 1 s to unload and 1 s to load.
- **Station and town info** list their lines; towns show this year's imports, exports and profit.
- **Train setup** shows only the goods that matter at each stop; the rest are behind "+N more".
- **Bulldoze** also clears forest and jungle. Refunds: full on Easy and Normal, 40% on Challenging; selling a train
  refunds 40%.
- **Win** after 7 years (was 10).
- **Line follow-up:** "Redraw" replaces dragging lines; lines loop back to stop 1 on their own (finish with Enter or
  Done). The Line panel has a focus button, a colour picker, numbered stops you can click to focus and reorder, a
  collapsible trains list, last year's stats and one "Configure Cargo" button. Lines show direction arrows and stop
  numbers on the map. The Lines list is tidied and clicking a line focuses it. Cargo setup shows goods relevant
  anywhere on the line at every stop, notes "imported"/"exported", and keeps "makes"/"wanted" when the year's
  amount is used up.
- **More line polish:** arrows are bigger and show both ways where a line runs back and forth; lines reach every
  tile of bigger stations; redrawing pauses the game and hides the old line; add (+ Add stop) and remove (✕) stops
  in the panel; per-good units and profit for this and last year, plus expected train expenses; Buy is on the right;
  selling a train refunds fully except on Challenging; cargo setup notes "imported" next to "wanted".
- **Fixes:** trains no longer wait at a stop when there is nothing to drop off or pick up; lines draw the way back
  to stop 1 with its arrows; arrows slightly smaller.
- Two-way arrows are spaced apart; trains unload and load one carriage at a time; "imported"/"exported" now count
  other lines at any station of the same town (fixes missing "imported"); Buy/Sell sit inside the Trains list.
- Town info boxes are more compact and always drawn on top; money bubbles rise from above them.
- Trains bought together take turns loading; new trains start exactly on stop 1; the Lines list is plain clickable
  rows; stops and trains in the Line panel glow on hover; the number of years to win is set per difficulty.
- Trains take the fastest route (fewer slow tiles and sharp corners) and the same track both ways; lines with no
  trains show a red warning; add stops between existing stops with small "+" buttons; quieter Loaded/Dropped bubbles.

## v0.2.4 (2026-12-15)

- **Difficulty:** a new game starts by picking Easy, Normal or Challenging (tax, tax growth, upkeep growth, prices and
  starting money; set in `data/difficulty.json`).
- **New year:** every year starts paused with "Unpause to Start the Year" under the top bar, and a new dialog lists what
  each town now makes and wants (new goods, lost wants, per-year amounts old → new).
- **Stations anywhere:** stations away from towns are depots ("Depot", "Depot 2", ...) for interchanges and waypoints.
- **Sales:** one money bubble per town showing the total, with the base price and the distance bonus underneath.
- **Train setup:** goods show "(imported)" / "(exported)" when another train drops them off / picks them up at that
  station; goods with no use at a stop are greyed out until ticked; removing a stop asks first. The mouse wheel no
  longer zooms the map while over a panel or dialog.
- **Town info:** produced and demanded goods show both per year and right now.
- **Animation:** trains hop when loading or unloading; each track tile dips under a passing train again (the track
  shader is gone).
- **UI:** everything is smaller to fit 1920×1080 (text 2 px smaller, UI at 75%). A Settings button (top left) sets the
  UI size (70-150%, 100% = the new default) and the master volume; both are saved.
- **Not done:** new pickup/dropoff sounds (the download from kenney.nl was refused); the old sounds stay.

## v0.2.3 (2026-12-14)

- **Goal:** survive 10 years. A progress stepper at the top shows years 1-10 (year 10 is a star); after year 10 you win
  and can start over or keep playing in endless mode.
- **Trains:** clicking a train opens its setup screen (the side panel is gone). The train list has Setup and Sell buttons
  (selling asks first); clicking a row still focuses the train. Empty carriages aren't drawn. Trains only slow for a train
  ahead on their own track, never for trains on separate lines.
- **Towns:** yearly production and demand are whole numbers ("12/yr") and fully re-roll every year; storage carries
  over. Towns sell delivered goods 4 at a time every 5 s, so other trains can pick up the rest. Some new producer towns
  want nothing.
- **Top bar:** shows just the tax and this year's profit (the earnings estimate is gone).
- **Stations:** bulldozing a station that a train uses asks first.
- **Balance:** tax grows 55% a year (was 45%).
- **Amounts** come in steps of 20 (20, 40, 60...; `town.amount_step`).
- **Selling:** delivered goods go into the town's storage and are sold (and paid) 4 at a time every 5 s; nothing is paid on arrival. Picking up plays a short click, dropping off a low thud, and each sale batch plays a small coin ding.
- **Map:** a town's stored goods show once, on the town label, not on each of its stations.
- **Dialogs:** every dialog (confirm, year report, new towns, win) uses the same look and pauses the game.
- **Win:** at the end of year 10 the win screen comes first; "Keep playing (endless mode)" then shows the year report, and from year 11 the stepper is replaced by "Endless mode".
- **Setup screen:** pick-up icons show "12 (makes)" for goods the stop's town produces.
- **Fixes:** dialogs are centred; carriages no longer stack on top of each other when a train turns around, are drawn in the right depth order, and are spaced by their real length, so they no longer overlap when running sideways.
- **Top bar:** one wide strip (year + stepper | tax countdown | tax · profit), with "Last year profit" in small text.

## v0.2.2 (2026-12-14)

Based on the 22-point list in `need-to-change`, plus follow-up changes requested during the work.

### Time and pausing
- The game starts paused ("Press Space to start"); the first resume goes to 1×.
- Opening the train cargo setup or picking stops pauses the game; closing it restores the earlier speed.
- While paused, bulldozing refunds the full cost (track, stations, signs; selling trains is unchanged).

### Trains
- Faster on straights (top speed 170 → 260) and slower into corners, braking more for sharper turns.
- Slower on sand, marsh, river bridges and ocean piers.
- 4 carriages × 8 goods, up to 4 different goods per train; the UI shows "3/8" per good and "12/32" in total.
- A train costs $400 (was $800).
- One train per station: others wait ("Waiting for station") and enter anyway after 20 s.
- Loading takes 0.5 s (was 2 s); leaving a station back the way the train came costs 1 s more ("Turning
  around"), so loops and through-stations are faster.
- Stops can be moved up, moved down or removed in the setup screen.

### Towns and goods
- Every town is a consumer (2 wants, 1 make) or a producer (2 makes, 1 want); the starting towns include one of
  each.
- Production and demand are yearly: each town gets its whole year's goods as a batch at the start of each year
  (leftovers are dropped) and wants a yearly amount, refilled at year end. Shown as "makes N/yr · M left".
- Goods per year were scaled ×4 from the old per-minute rates, then ×3 again (e.g. grain 120–288 a year).
- Towns grow at 60 and 180 deliveries (was 120 and 350).
- Each town has a shared inventory used by all its stations (30 per good). Goods dropped at one station can be
  picked up at another, and the town keeps selling from it while it still wants them ("+$X"). Town labels show a
  "Has" row whose tooltip shows the money made.
- Every good a town makes is wanted by some other town, and no town wants a good that nobody makes (goods are
  rolled in two passes: all makes first, then wants from goods that exist).
- The first town to reach tier 2 always gains a new product.
- New towns appear at year end after enough goods are delivered: 100, then 250, 475, 813… (each step ×1.5).
- Every town has its own code-drawn flag, shown next to its name in labels and panels.

### Building and map
- Stations can only be built on a tile next to a town.
- Track costs appear as a bubble on each tile while dragging.
- Hovering a town makes all its tiles glow, with a ring around the town.
- New terrain: jungle (dark tinted forest, $120 to clear) and marsh (tinted grass, +$30 track, slows trains).
- About half as many mountains, with more plains and forest.

### Year end
- Tax and upkeep are charged only after the year report and new-towns dialogs are closed.

### Known issues
- The test suites have not been updated for v0.2.2 and will fail (paused start, station placement, removed
  config keys, new UI layout).
- Balance has not been playtested since the yearly production and ×3 changes.
- Trains that only pass through a station tile also wait for it.
