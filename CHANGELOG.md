# Changelog

Player-facing summary per version. The detailed log (files, old → new values) is in `WORK.md`; the design spec is
`IMPLEMENTATION.md`.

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
