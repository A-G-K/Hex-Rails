# Changelog

Player-facing summary per version. The detailed log (files, old → new values) is in `WORK.md`; the design spec is
`IMPLEMENTATION.md`.

## v0.2.11 (2027-01-02)

- **Towns have types:** agriculture, forester, mining, dense, trading, outpost, normal, and factory towns from year 2.
  Towns start small (they make 2 goods, make 1, or want 1), and each level-up adds something they make or want.
  Picking goods up from a town now fills its level bar too.
- **Processing upgrade:** a town turns a good it wants into a finished one (wheat into bread, iron into tools) and
  keeps it in its own stock to sell. Tier 2 wants only appear from year 2, once some town can process them; tier 3
  needs two different tier 2 goods and enough tier 2 towns. New goods: stone, bread, bricks and glass (bread has a
  temporary icon).
- **New upgrades:** "All tracks lead to here" makes loading and unloading 80% faster; "Local produce" makes 2% of
  the town's wants every minute and fills its level bar.
- **Safer starts:** every new game has at least one pair of towns where one makes what the other wants, close enough
  to connect with the starting money and pay the first year's tax.
- **Line edits:** after you edit a line, its trains adapt and slowly pass each other instead of crashing. If the line
  can't run without collisions, a warning says where, and the line shows a "!".
- **Stations:** after placing a station, hint pills show where to click to add a platform. Trains use the furthest
  free platform of a station.
- **Drawing lines:** clicking the last point again finishes the line.
- **Town tooltip:** more padding, less crowded, and it no longer grows to cover the screen.
- Towns are at least 12 tiles apart. Costs: track 40, station 500, platform 100, train 1000.

## v0.2.10 (2026-12-31)

- **Stations with platforms:** a station is now a building; once placed it stays selected and pulsing arrows add
  platforms (concrete slabs with a yellow edge, track cost only, up to 6 tiles away). Trains only stop on platforms
  and pick a free one themselves. Platforms of one station never link to each other, take at most two track links
  (straight or a gentle bend) and reorient to fit new track; bulldozing a platform removes its track too. A platform
  next to a town connects the station to it.
- **Several stations per town:** stations on different sides of a town share its goods and are named by direction
  (North, East, South, West; finer names only when two share a side).
- **Drawing lines:** keep clicking points until you click the first one again, right-click ("Right-click to
  finish"), press Enter or the big ✓ Confirm line button (shown from 2 points). Backspace undoes a point. A dotted
  preview shows exactly the line you'll get, following the track with branches to every platform, with a stretchy
  tick as it grows; unreachable legs show as far as they can go, then "No route". The same preview is used when
  redrawing a line and when adding a stop from the Line panel. A line may stop at several platforms of one station.
  The hover "add stop" hint is gone.
- **No line without train money:** the Line tool is dimmed and refused until you can afford the line's first train.
- **Cargo:** the "picked up but never dropped off" warning shows straight away, and a stop can't pick up and drop off
  the same good.
- **Towns:** the tooltip shows makes and wants as fractions of the year's total; click it to select the town, or its
  level up to open the level-up. A sound plays when a town is ready to level up and another when it levels; the
  level bar needs twice as many goods. The Growth upgrade no longer lists "Makes".
- **Notification bar** for level-ups, train collisions and critical must-haves.
- **Trains whistle** softly when leaving a station. No terrain slow-down any more.
- **Must-haves** are met at 95%. Rivers now meander in varied sections.

## v0.2.9 (2026-12-31)

- **Trains never pass through each other:** track is split into sections, and a train books the track ahead up to
  the next place it can safely stop, or waits. Trains wait before a junction instead of pulling in behind a train
  standing in a station, and trains going the same way queue smoothly on one-way track.
- **Collisions:** when trains truly can't get past each other (for example head-on on single track), the game sees it
  coming and lets them drive into each other out on the track: a metal clank, a 5 s pause, then both back off and
  carry on. Trains don't stop and wait first. Editing a line, even right after a collision, takes effect at once, and
  redrawing a line keeps each train heading where it was going.
- **Double track is your job:** a line that runs both ways over double track uses one track for both directions, so
  busy lines can jam. Draw such a line as a loop (out on one track, back on the other with a routing point) and it
  flows.
- **Town levels instead of yearly upgrades:** goods a town wants fill its level bar. When it's full the town shows a
  pulsing gold "LEVEL UP" tag and glow ring, a ding plays, and its station panel offers a LEVEL UP! button: pick 1 of
  3 upgrades (more production, more wants, higher sale prices, efficient transport, stock exchange income,
  streamline, or from level 2 luxury products: the town starts making a rarer good). "Later" keeps the offer.
- **Busier towns:** every tier 2 good a town makes is wanted by at least two other towns.
- **Contracts pick themselves:** each year's contracts are assigned automatically and shown one by one at the start
  of the year.
- **Extend stations with arrows:** with a station or town selected, pulsing arrows show where a station tile can be
  added; click one to build it.
- **Animated year report:** goods, profit and balance slide in, the balance counts down by the tax and upkeep, and
  a Details button shows the full table.

## v0.2.8 (2026-12-20)

- **Pick a town to upgrade:** towns no longer grow on their own. At the start of each year (from year 2; year 3 on
  Challenging) you get 3 towns to choose from, each showing the tier 2 or 3 good it would start making and which town
  will need it (clicking a card rings both towns). Accept one and it levels up, and that town starts wanting the good. Towns' wants and production now stay the same every year.
- **Pick a contract:** instead of the game choosing must-have towns, you choose 1 of 3 contracts each year. Each card
  shows the town, how many of its wants you must fill, and how far the nearest producer of each one is. Contracts add
  up over the years.
- **Hide / Show:** both choices dock at the bottom of the screen. Press Hide to look around the map, Show to bring
  them back. Clicking a card moves the camera to that town and highlights it.
- **One station per town:** a town's station has no tile limit and its tiles no longer need to touch. Any station
  tile you build next to a town joins that town's station. Town station tiles sit on concrete, and opening a station
  outlines all its tiles.
- **Where goods come from:** raw goods follow terrain maps (fertile, wet land for grain, mineral ground for iron, oil has
  its own map). Tier 2 and 3 goods can only appear near towns that want what they are made from (planks near towns that want
  wood).
- **Winding rivers:** rivers meander in S-bends and are drawn as smooth curves.
- **Pickup warning:** after you close the cargo setup screen, a line that picks up a good but never drops it off
  shows an amber warning in its panel and a "!" in the line list.
- **Trains behind each other always queue:** a train following another the same way no longer slows both down by
  passing through it, also when the one ahead is stopped at a station or turning off.
- **Rare goods glow:** tier 2 goods have a faint blue glow, tier 3 goods a purple one, and their tooltips say how rare
  they are.

## v0.2.7 (2026-12-18)

- **Lines start with a train:** creating a line buys its first train straight away (you need the money for it).
  Lines must connect different stations, so a line can't have zero length.
- **Trains stay on their line:** a line shows every route its trains can take, including the branches into each
  tile of a bigger station. Trains never leave the line, and wait where the branches split when the station is full.
- **Passing hurts more:** trains crawl past each other on single track, so double track pays off.
- **Trains queue instead of barging through:** a train behind another going the same way always waits, and trains only pass through each other when waiting can never work (two trains meeting head-on on single track, or a train that can't move). Passing trains stay slow until their last carriages clear.
- **Smarter single track:** where a line runs both ways over the same track, a train waits before entering while a train coming the other way is on it, instead of meeting it head-on.
- **Line arrows** have a small stem.
- **Town products:** every spot on the map now has at least three candidate goods per tier, and a town's roll ignores goods far weaker than the best fit, so where a town stands decides what it makes.
  Trains only slow down when they are really on the same track; trains on separate track after a junction
  carry on at speed.
- **Shared track shows every line:** lines on the same track are drawn side by side like a ribbon, with a small gap
  between them. Direction arrows look like they did before (big on the selected line, small and faint on the rest).
- **"+ Add stop" hint:** rest the mouse on the selected line and a "+" appears; hold the mouse on it until the ring
  fills to place a stop right there. A quick click still just selects lines.
- **Town changes are shown on the map:** level-ups and changed goods get their own banner as the camera visits each
  town, instead of the year-start dialog.
- **Trains rejoining their line glow light red** after you redraw or reorder a line, until they are back on it.
- **Quota towns are shown on the map:** at the start of a year the camera visits each must-have town with a
  "MUST-HAVE QUOTA" banner instead of a dialog. A met quota turns green on the town's label.
- **New towns are shown on the map:** the camera visits each new town with an "A NEW TOWN APPEARED" banner instead of
  a dialog.
- **Town stock and selling:** towns hold at most 64 of each good and sell faster the more they have and the more they
  want, so trains have time to pick goods up.
- **Fair quotas:** must-have quotas are only set when the map can actually supply them. The game pauses when the quota
  warning appears.
- **Harder quotas:** a must-have want now needs its whole yearly amount. A clock ticks in the last minute while a
  quota is still unmet.
- **Banners take over the screen:** while a town banner shows, the map and buttons are locked; click to skip.
- **Towns keep a short list:** at most 3 goods made, 3 wanted and 5 in total.
- **"+ Add stop" is always written out** in the Line panel.
- **Bulldoze drags like track.**
- **New maps:** goods come from regions (each good has its own spread; rare ones are patchier), and rivers flow more
  naturally without folding back on themselves.
- **Clearer line colour box** in the Line panel.
- **Fix:** bulldozing a bridge, ocean or marsh track now refunds its full build cost, not just the plain track price.
- Icons by Icons8 (credited in Settings).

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
