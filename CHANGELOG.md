# Changelog

Player-facing summary per version. The detailed log (files, old → new values) is in `WORK.md`; the design spec is
`IMPLEMENTATION.md`.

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
