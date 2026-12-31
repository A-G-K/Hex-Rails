extends SceneTree
## Train traffic and routing cases (v0.2.9 follow-up 8): one case per process, picked with the CASE
## environment variable (tests/traffic.sh runs them all, 6 at a time). Each case searches the random
## map for a free site, builds a small layout (track, stations, a line), places trains, runs about
## 60 s of game time at 4x and watches forced pairs, collisions, waits and stations worked. It prints
## a sketch of the layout and a summary, then checks what must happen (`FAIL:` on a miss). Cases whose
## outcome depends on timing, or that are accepted jams, only print `INFO:` lines.
##
##   CASE=F1 godot --headless --path . -s tests/test_traffic.gd
##
## Cases (see tests/traffic.sh and IMPLEMENTATION.md's test table):
##   Must force a collision ahead of time: F1 (head-on), F1t (both placed in one block), F2 (one
##     unloading, one coming), F3 (trapped in a 1-tile terminus), F5 (both leave at once);
##     F3b (terminus + a 3rd train: no stall), F4 (3-train ring: forced, then flows), N3 (single track: a force).
##   Must not force: N1 (one-way loop queue), N2 (busy station + spur), N4 (passing loop), N5 (merge),
##     N6 (Y junction), N8loop (double track drawn as a loop: must flow; its forces are INFO), PT_F1 / PT_N1 (train.passthrough on);
##     N7 (2-tile through station: the third train first waits before the junction).
##   N9 (EDIT=redraw|add|move|reorder|remove, PHASE=forced|collided|backing|after): a line edit during
##     a collision; trains follow the new line.
##   Routing: R1 (plain waypoint on the longer of two routes), R2 (fastest of two routes, both ways),
##     R3 (2-tile station, one tile held: the free tile is used), R4 (track cut ahead of a train, rebuilt).
##   INFO only: N3d, N8 (EDIT=none|redraw|add|move), N11 (the accepted double-track jams), PERF.
const U := preload("res://tests/test_util.gd")
const NO := Vector2i(-1, -1)
const CASES := ["F1", "F1t", "F2", "F3", "F3b", "F4", "F5", "N1", "N2", "N3", "N3d", "N4", "N5", "N6", "N7",
	"N8", "N8loop", "N9", "N11", "PT_F1", "PT_N1", "PERF", "R1", "R2", "R3", "R4"]
## Cases with no hard checks beyond "it ran" (timing-driven or accepted jams): INFO lines only.
const INFO_CASES := ["N3d", "N8", "N11", "PERF"]

var main
var trains: Array = []
var gt := 0.0
var forced_log := {}
var first_force_t := -1.0
var first_col_t := -1.0
var first_col_pair: Array = []
var cols := 0
var col_pairs := {}
var wait_t := {}          # Train -> {cell: secs}
var worked := {}          # Train -> int (UNLOADING entries)
var worked_at := {}       # Train -> [cell, ...] where it unloaded, in order
var prev_state := {}
var prev_pos := {}
var prev_cell := {}
var prev_stop := {}
var cell_log := {}        # Train -> [[cell, stop_index it was heading for], ...]
var first_hit_wait := {}  # Train -> secs WAITING before its first collision
var first_wait_cell := {} # Train -> cell of its first WAITING
var hit_seen := {}
var streak := {}
var longest := {}
var longest_at := {}
var last_move_t := 0.0    # last game time any train moved
var off_track := 0        # frames a train stood on / headed for a tile with no track
var layout_cells := {}    # cell -> char (sketch)
var junction_cells := {}

func _initialize() -> void:
	_run.call_deferred()

# ------------------------------------------------------------- site search / build

func _free(c: Vector2i) -> bool:
	if not Hex.in_bounds(c) or not main.world.is_land(c) or main.network.has(c) or main.world.town_near(c) != null:
		return false
	if not main.world.can_hold_track(c):
		return false
	for n in Hex.neighbors(c):
		if main.network.has(n):
			return false
	return true

func walk(o: Vector2i, dirs: Array) -> Array:
	var out := [o]
	for d in dirs:
		out.append(Hex.neighbor(out[-1], d))
	return out

## builder(origin) -> {paths: [[cells]], ...}; the first origin where every cell is free (and, with
## same_terrain, all of one terrain, so the fastest path is the shortest).
func site(builder: Callable, same_terrain := false) -> Dictionary:
	for y in range(6, Hex.H - 8):
		for x in range(6, Hex.W - 6):
			var L: Dictionary = builder.call(Vector2i(x, y))
			var ok := true
			var seen := {}
			for p in L["paths"]:
				for c in p:
					seen[c] = true
			var terr := -1
			for c in seen:
				if not _free(c):
					ok = false
					break
				if same_terrain:
					var t: int = main.world.terrain_at(c)
					if terr == -1:
						terr = t
					elif t != terr:
						ok = false
						break
			if ok:
				return L
	return {}

func build(L: Dictionary) -> void:
	for p in L["paths"]:
		U.build_path(main, p)
		for c in p:
			layout_cells[c] = "-"
	for c in layout_cells.keys():
		var deg := 0
		for n in Hex.neighbors(c):
			if main.network.has_edge(c, n):
				deg += 1
		if deg >= 3:
			junction_cells[c] = true
			layout_cells[c] = "+"

func station(c: Vector2i, letter: String) -> void:
	main.place_station(c)
	layout_cells[c] = letter

func need(L, what: String) -> bool:
	var ok: bool = L != null and not (L is Dictionary and L.is_empty()) and not (L is Array and L.is_empty())
	U.check(ok, "site found for " + what)
	return ok

# ------------------------------------------------------------- trains

func cargo(t: Train) -> void:
	t.cargo = [{"res": 0, "n": 3, "origin": t.cell}, {"res": 1, "n": 3, "origin": t.cell}, {"res": 2, "n": 3, "origin": t.cell}]
	t.update_cars()

## Put t on hist[-1] (hist = tiles it came over, oldest first), heading for stop `stop`.
func put(t: Train, hist: Array, stop: int, st := Train.State.MOVING) -> void:
	var c: Vector2i = hist[-1]
	t.cell = c
	t.next_cell = NO
	t.progress = 0.0
	t.stop_index = stop
	t.position = main.network.anchor(c)
	var tr := PackedVector2Array()
	for k in range(hist.size() - 1, -1, -1):
		tr.append(main.network.anchor(hist[k]))
	if tr.size() == 1:
		tr.append(tr[0] + Vector2(0.01, 0))
	t._trail = tr
	var h: Array[Vector2i] = []
	for x in hist:
		h.append(x)
	t._history = h
	t._plan = []
	t._route = []
	t._route_version = -1
	t.state = st
	t.speed = 0.0
	cargo(t)

func new_train(line: TrainLine) -> Train:
	var t: Train = main.buy_line_train(line)
	trains.append(t)
	return t

# ------------------------------------------------------------- monitor

func _mon(dt: float) -> void:
	var tr: Traffic = main.traffic
	for k in tr._forced:
		if not forced_log.has(k):
			var f: Dictionary = tr._forced[k]
			var a: Train = f["a"]
			var b: Train = f["b"]
			var d := a.position.distance_to(b.position)
			if first_force_t < 0.0:
				first_force_t = gt
			forced_log[k] = "%.1fs T%d+T%d %.1f tiles (%s/%s)" % [gt, a.number, b.number, d / Hex.TILE_W, Train.State.keys()[a.state], Train.State.keys()[b.state]]
	for t in trains:
		if not is_instance_valid(t):
			continue
		var s: int = t.state
		if s == Train.State.COLLIDED and prev_state.get(t, -1) != Train.State.COLLIDED:
			var o: Train = t._collided_with
			var lo := mini(t.number, o.number)
			var hi := maxi(t.number, o.number)
			var key := "%d_%d_%d" % [lo, hi, int(gt)]
			if not col_pairs.has(key) and not col_pairs.has("%d_%d_%d" % [lo, hi, int(gt) - 1]):
				col_pairs[key] = true
				cols += 1
				if first_col_t < 0.0:
					first_col_t = gt
					first_col_pair = [t, o]
			if not hit_seen.has(t):
				hit_seen[t] = true
				var tot := 0.0
				for c in wait_t.get(t, {}):
					tot += wait_t[t][c]
				first_hit_wait[t] = tot
		if s == Train.State.UNLOADING and prev_state.get(t, -1) != Train.State.UNLOADING:
			worked[t] = worked.get(t, 0) + 1
			if not worked_at.has(t):
				worked_at[t] = []
			worked_at[t].append(t.cell)
		if s == Train.State.WAITING:
			if not first_wait_cell.has(t):
				first_wait_cell[t] = t.cell
			if not wait_t.has(t):
				wait_t[t] = {}
			wait_t[t][t.cell] = wait_t[t].get(t.cell, 0.0) + dt
			streak[t] = streak.get(t, 0.0) + dt
			if streak[t] > longest.get(t, 0.0):
				longest[t] = streak[t]
				longest_at[t] = "%s@%.0fs" % [t.cell, gt]
		else:
			streak[t] = 0.0
		if prev_pos.has(t) and t.position.distance_to(prev_pos[t]) > 0.5:
			last_move_t = gt
		prev_pos[t] = t.position
		if t.cell != prev_cell.get(t, NO):
			if not cell_log.has(t):
				cell_log[t] = []
			cell_log[t].append([t.cell, prev_stop.get(t, t.stop_index)])
			prev_cell[t] = t.cell
		prev_stop[t] = t.stop_index
		if not main.network.has(t.cell) or (t.next_cell != NO and not main.network.has(t.next_cell)):
			off_track += 1
		prev_state[t] = s

func _step() -> float:
	await process_frame
	main.speed = 1
	var dt: float = main.get_process_delta_time()
	gt += dt
	_mon(dt)
	return dt

func run_for(secs: float) -> void:
	Engine.time_scale = 4.0
	var end := gt + secs
	while gt < end:
		await _step()

## Runs until cond() or secs of game time pass; true if cond held.
func run_until(cond: Callable, secs: float) -> bool:
	Engine.time_scale = 4.0
	var end := gt + secs
	while gt < end:
		if cond.call():
			return true
		await _step()
	return cond.call()

# ------------------------------------------------------------- report and shared checks

func total_worked() -> int:
	var s := 0
	for t in trains:
		s += worked.get(t, 0)
	return s

func longest_wait() -> float:
	var m := 0.0
	for t in trains:
		m = maxf(m, longest.get(t, 0.0))
	return m

func report(name: String) -> void:
	print("=== CASE ", name, " passthrough=", Config.value("train.passthrough"))
	if not layout_cells.is_empty():
		print(" sketch (odd rows shifted right):")
		var xs := []
		var ys := []
		for c in layout_cells:
			xs.append(c.x); ys.append(c.y)
		var tpos := {}
		for t in trains:
			if is_instance_valid(t) and t.has_meta("start"):
				tpos[t.get_meta("start")] = str(t.number)
		for y in range(ys.min(), ys.max() + 1):
			var line := "   " + (" " if y % 2 == 1 else "")
			for x in range(xs.min(), xs.max() + 1):
				var c := Vector2i(x, y)
				var ch: String = layout_cells.get(c, ".")
				if tpos.has(c):
					ch = tpos[c] if ch == "-" or ch == "+" else ch + tpos[c]
					line += ch + (" " if ch.length() == 1 else "")
					continue
				line += ch + " "
			print(line.rstrip(" "))
	print(" forced: ", forced_log.values() if not forced_log.is_empty() else "none")
	print(" collisions: ", cols)
	for t in trains:
		if not is_instance_valid(t):
			continue
		var w: Dictionary = wait_t.get(t, {})
		var tot := 0.0
		var worst := NO
		for c in w:
			tot += w[c]
			if worst == NO or w[c] > w[worst]:
				worst = c
		var where := ""
		if worst != NO:
			where = " (most at %s%s %.1fs)" % [worst, " station" if main.stations.has(worst) else (" junction" if junction_cells.has(worst) else ""), w[worst]]
		var fw := (" | waited %.1fs before its first hit" % first_hit_wait[t]) if first_hit_wait.has(t) else ""
		var wo: Train = main.traffic.waiting_on(t)
		print(" T%d: longest wait %.1fs %s" % [t.number, longest.get(t, 0.0), longest_at.get(t, "")])
		print(" T%d: WAITING %.1fs%s%s | stations worked %d | end: %s '%s' wait_on=%s" % [t.number, tot, where, fw, worked.get(t, 0), Train.State.keys()[t.state], t.status_text(), ("T%d" % wo.number) if wo else "-"])
	print("SUMMARY %s F%d C%d LW%.1f S%d" % [name, forced_log.size(), cols, longest_wait(), total_worked()])

func mark() -> void:
	for t in trains:
		if not t.has_meta("start"):
			t.set_meta("start", t.cell)

## Must force: a forced pair is logged no later than the first collision, the two trains of the
## first collision waited less than max_wait s before it (the force comes ahead of time, nobody
## stops first), and something still moves near the end (no stall).
func check_forced(name: String, max_wait := 3.0) -> void:
	U.check(first_force_t >= 0.0, "%s: a deadlock is forced (forced pairs %d)" % [name, forced_log.size()])
	U.check(cols >= 1, "%s: at least one collision (%d)" % [name, cols])
	U.check(first_force_t >= 0.0 and first_col_t >= 0.0 and first_force_t <= first_col_t + 0.05,
		"%s: forced at %.1fs, before the first collision at %.1fs" % [name, first_force_t, first_col_t])
	var w := 0.0
	for t in first_col_pair:
		w = maxf(w, first_hit_wait.get(t, 0.0))
	U.check(w < max_wait, "%s: the first colliding pair waited %.1fs (< %.1fs) before the hit" % [name, w, max_wait])
	check_moving(name)

## No stall: some train moved within the last `secs` of game time.
func check_moving(name: String, secs := 10.0) -> void:
	U.check(gt - last_move_t < secs, "%s: trains still moving at the end (last move %.1fs before)" % [name, gt - last_move_t])

## Must not force: no forced pair, no collision, at least min_worked station stops in all.
func check_clear(name: String, min_worked: int) -> void:
	U.check(forced_log.is_empty(), "%s: nothing forced (%s)" % [name, forced_log.values()])
	U.check(cols == 0, "%s: no collision (%d)" % [name, cols])
	U.check(total_worked() >= min_worked, "%s: stations worked %d >= %d" % [name, total_worked(), min_worked])

func info(name: String) -> void:
	print("INFO: %s forced %d, collisions %d, longest wait %.1fs, stations worked %d" % [name, forced_log.size(), cols, longest_wait(), total_worked()])

# ------------------------------------------------------------- dispatch

func _run() -> void:
	var which := OS.get_environment("CASE")
	if not which in CASES:
		print("CASE=<name> picks one case; cases: ", " ".join(CASES))
		print("Run them all with tests/traffic.sh")
		U.check(false, "CASE '%s' is a known case" % which)
		U.finish(self)
		return
	main = U.start_game(self)
	await process_frame
	await process_frame
	main.economy.money = 100000000
	main.economy.year_time = -1.0e6  # no year end during a case
	if which.begins_with("PT_"):
		Config.data["train"]["passthrough"] = true
	main.speed = 1
	match which:
		"F1": await f1(false)
		"F1t": await f1(true)
		"F2": await f2()
		"F3": await f3(false)
		"F3b": await f3(true)
		"F4": await f4()
		"F5": await f5()
		"N1", "PT_N1": await n1()
		"PT_F1": await f1(false)
		"N2": await n2()
		"N3": await n3()
		"N3d": await n3d()
		"N4": await n4()
		"N5": await n5()
		"N6": await n6()
		"N7": await n7()
		"N8": await n8()
		"N8loop": await n8loop()
		"N9": await n9()
		"N11": await n11()
		"PERF": await perf()
		"R1": await r1()
		"R2": await r2()
		"R3": await r3()
		"R4": await r4()
	if which != "N9":
		report(which)
	print("KIND ", "INFO" if which in INFO_CASES else "CHECK")
	_checks(which)
	U.check(off_track == 0, "%s: no train on or heading for a tile without track (%d frames)" % [which, off_track])
	U.finish(self)

## The hard checks (and INFO lines) per case. Thresholds: about half of what the case gave in 5 runs
## on the v0.2.9 code (collision_cases.md, follow-up 8 calibration), so run-to-run spread passes.
func _checks(which: String) -> void:
	match which:
		"F1", "F1t", "F2", "F3", "F5":
			check_forced(which)
		"F3b":
			# The forced pair keeps cycling (repeat head-ons); the third train may queue at its station.
			U.check(first_force_t >= 0.0, "F3b: a deadlock is forced")
			U.check(cols >= 2, "F3b: the forced pair keeps cycling (collisions %d >= 2)" % cols)
			check_moving(which)
		"F4":
			U.check(first_force_t >= 0.0 and first_force_t < 2.0, "F4: the ring deadlock is forced at once (%.1fs)" % first_force_t)
			U.check(cols >= 1 and cols <= 2, "F4: one collision, then it flows (%d)" % cols)
			U.check(total_worked() >= 12, "F4: stations worked %d >= 12" % total_worked())
			check_moving(which)
		"N3":
			U.check(first_force_t >= 0.0, "N3: the single-track deadlock is forced")
			check_moving(which)
		"N1": check_clear(which, 15)
		"PT_N1": check_clear(which, 15)
		"N2": check_clear(which, 9)
		"N4": check_clear(which, 8)
		"N5": check_clear(which, 6)
		"N6": check_clear(which, 7)
		"N8loop":
			# The loop flows (each direction keeps its own track). Forces are INFO, not FAIL: in the
			# follow-up 8 calibration 2 of 5 runs had 1-3 forces 1 tile apart at the W station throat
			# (trains leaving W for the top track against trains arriving from the bottom one);
			# the other 3 were 0/0. Stations worked was 22-27 in all 5.
			U.check(total_worked() >= 16, "N8loop: the loop flows, stations worked %d >= 16" % total_worked())
			check_moving(which)
			print("INFO: N8loop forced %d, collisions %d (0/0 expected; see the comment in _checks)" % [forced_log.size(), cols])
		"PT_F1":
			# Passthrough on: trains pass through each other as in v0.2.8.
			check_clear(which, 5)
		"N7":
			if trains.size() < 3:
				return
			var t3: Train = trains[2]
			var w: Array = _n7_w
			var fc: Vector2i = first_wait_cell.get(t3, NO)
			U.check(fc == NO or fc in w, "N7: T3 first waits before the junction (%s, run %s)" % [fc, w])
			check_moving(which)
		"N3d", "N8", "N11":
			info(which + ("" if which != "N8" else " EDIT=" + _edit()))
			check_moving(which, 61.0)  # just that the case ran
		"PERF":
			info(which)

func _edit() -> String:
	var e := OS.get_environment("EDIT")
	return e if e != "" else "none"

# ------------------------------------------------------------- collision cases (from follow-up 5)

func straight(n: int) -> Array:
	var L := site(func(o): return {"paths": [walk(o, Array(range(n - 1)).map(func(_i): return 0))]})
	return L["paths"][0] if not L.is_empty() else []

## F1: head-on, both moving: T1 sets off from A; 1.5 s later T2 sets off from B toward it.
## F1t: both placed moving inside the same plain block.
func f1(tele: bool) -> void:
	var r := straight(12)
	if not need(r, "F1"):
		return
	build({"paths": [r]})
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], r[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	await process_frame
	if tele:
		put(t1, [r[0], r[1], r[2]], 1)
		put(t2, [r[11], r[10], r[9]], 0)
		mark()
		await run_for(60.0)
		return
	put(t1, [r[0]], 1)
	main._remove_train(t2, false)
	trains.erase(t2)
	await run_for(1.5)
	t2 = new_train(line)
	await process_frame
	put(t2, [r[10], r[11]], 0)
	mark()
	await run_for(58.5)

## F2: T1 unloading at A (carriages trailing on the run), T2 comes from B.
func f2() -> void:
	var r := straight(10)
	if not need(r, "F2"):
		return
	build({"paths": [r]})
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], r[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	await process_frame
	put(t1, [r[3], r[2], r[1], r[0]], 0, Train.State.UNLOADING)
	t1._wait = 6.0
	t1._steps = []
	put(t2, [r[9]], 0)
	mark()
	await run_for(60.0)

## F3: T1 in the 1-tile terminus A wants out; T2 comes in. (F3b: T3 also stands on A.)
func f3(overlap: bool) -> void:
	var r := straight(9)
	if not need(r, "F3"):
		return
	build({"paths": [r]})
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], r[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	var t3: Train = new_train(line) if overlap else null
	await process_frame
	put(t1, [r[2], r[1], r[0]], 1)
	put(t2, [r[8], r[7], r[6], r[5], r[4]], 0)
	if t3:
		put(t3, [r[1], r[0]], 1, Train.State.WAITING)
	mark()
	await run_for(60.0)

## F5: both leave opposite stations at the same moment.
func f5() -> void:
	var r := straight(10)
	if not need(r, "F5"):
		return
	build({"paths": [r]})
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], r[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	await process_frame
	put(t1, [r[0]], 1)
	put(t2, [r[9]], 0)
	mark()
	await run_for(60.0)

## A hexagon of side 2 starting at o (12 tiles).
func ring12(o: Vector2i) -> Array:
	return walk(o, [0, 0, 5, 5, 4, 4, 3, 3, 2, 2, 1])

## F4: ring with 3 spur stations (junctions at ring[0], [4], [8]); 3 trains each needing the next one's run.
func f4() -> void:
	var L := site(func(o):
		var ring := ring12(o)
		var spurs := []
		for k in [0, 4, 8]:
			var c: Vector2i = ring[k]
			var outd: int = [2, 5, 3][[0, 4, 8].find(k)]
			spurs.append([c, Hex.neighbor(c, outd)])
		var ps := [ring + [ring[0]]]
		for s in spurs:
			ps.append(s)
		return {"paths": ps, "ring": ring, "spurs": spurs})
	if not need(L, "F4"):
		return
	build(L)
	var ring: Array = L["ring"]
	var sp: Array = []
	for k in 3:
		var c: Vector2i = L["spurs"][k][1]
		sp.append(c)
		station(c, ["A", "B", "C"][k])
	var cw: TrainLine = main.create_line([sp[0], sp[1], sp[2]])
	var ccw: TrainLine = main.create_line([sp[2], sp[1], sp[0]])
	main.sell_line_train(ccw)
	var a: Train = cw.trains[0]; trains.append(a)
	var b := new_train(cw)
	var c3 := new_train(cw)
	await process_frame
	put(a, [ring[1], ring[2], ring[3]], 2)
	put(b, [ring[5], ring[6], ring[7]], 0)
	put(c3, [ring[9], ring[10], ring[11]], 1)
	mark()
	await run_for(60.0)

## N1: one-way loop queue, 7 trains, busy 1-tile station (3 s unloads at B).
func n1() -> void:
	var L := site(func(o): var ring := ring12(o); return {"paths": [ring + [ring[0]]], "ring": ring})
	if not need(L, "N1"):
		return
	build(L)
	var ring: Array = L["ring"]
	station(ring[0], "A"); station(ring[6], "B")
	var line: TrainLine = main.create_line([ring[0], ring[3], ring[6], ring[9]])
	trains.append(line.trains[0])
	for k in 6:
		new_train(line)
	for t in trains:
		cargo(t)
	mark()
	Engine.time_scale = 4.0
	var end := gt + 60.0
	var busy := {}
	while gt < end:
		await _step()
		for t in trains:
			if t.state == Train.State.UNLOADING and t.cell == ring[6] and not busy.get(t, false):
				busy[t] = true
				t._wait = 3.0
			elif t.state != Train.State.UNLOADING:
				busy[t] = false

## N2: busy station B at the end of the run; spur station C off run[6]; T2 (line A-B) arrives while T1 works at B.
func n2() -> void:
	var L := site(func(o):
		var r := walk(o, [0, 0, 0, 0, 0, 0, 0])
		var spur := walk(r[6], [2, 2])
		return {"paths": [r, spur], "r": r, "spur": spur})
	if not need(L, "N2"):
		return
	build(L)
	var r: Array = L["r"]
	var spur: Array = L["spur"]
	station(r[0], "A"); station(r[7], "B"); station(spur[2], "C")
	var la: TrainLine = main.create_line([r[7], spur[2]])
	var lb: TrainLine = main.create_line([r[0], r[7]])
	var t1: Train = la.trains[0]; trains.append(t1)
	var t2: Train = lb.trains[0]; trains.append(t2)
	await process_frame
	put(t1, [spur[1], r[6], r[7]], 0, Train.State.UNLOADING)
	t1._wait = 14.0
	t1._steps = []
	put(t2, [r[0]], 1)
	mark()
	await run_for(60.0)

## N3 ("Deepton"): 2-tile station S1 S2; a triangle junction in front; two tracks down-left to P and
## down-right to Q, linked by a crossover. T1 leaves S1 for P; T2 works on S2 (then to Q); T3 comes in from Q.
func n3() -> void:
	var L := site(func(o):
		var s1: Vector2i = o
		var s2 := Hex.neighbor(o, 0)
		var j := Hex.neighbor(s1, 5)
		var left := walk(j, [4, 4, 4, 3, 3])
		var right := walk(j, [5, 5, 5, 0, 0])
		var tri := [s1, j, s2]
		var cross := [left[1], Hex.neighbor(left[1], 0), right[1]]
		return {"paths": [tri, left, right, cross], "s1": s1, "s2": s2, "j": j, "left": left, "right": right})
	if not need(L, "N3"):
		return
	build(L)
	var left: Array = L["left"]
	var right: Array = L["right"]
	station(L["s1"], "S"); station(L["s2"], "S"); station(left[-1], "P"); station(right[-1], "Q")
	var lp: TrainLine = main.create_line([L["s1"], left[-1]])
	var lq: TrainLine = main.create_line([L["s2"], right[-1]])
	var t1: Train = lp.trains[0]; trains.append(t1)
	var t2: Train = lq.trains[0]; trains.append(t2)
	var t3 := new_train(lq)
	await process_frame
	put(t1, [L["j"], L["s1"]], 1)
	put(t2, [L["j"], L["s2"]], 1, Train.State.UNLOADING)
	t2._wait = 4.0
	t2._steps = []
	put(t3, [right[-1], right[-2], right[-3]], 0)
	mark()
	await run_for(60.0)

## N3d ("Deepton", double track): 2-tile station S; parallel tracks L and R run SW to the 2-tile
## station D; a crossover L[3]-R[3]; S1 also links to R[1]. One line S <-> D, 3 trains.
func n3d() -> void:
	var L := site(func(o):
		var s1: Vector2i = o
		var s2 := Hex.neighbor(o, 0)
		var lt := walk(s1, [4, 4, 4, 4, 4, 4])
		var rt := walk(s2, [4, 4, 4, 4, 4, 4])
		return {"paths": [lt, rt, [lt[3], rt[3]], [s1, rt[1]]], "lt": lt, "rt": rt})
	if not need(L, "N3d"):
		return
	build(L)
	var lt: Array = L["lt"]; var rt: Array = L["rt"]
	station(lt[0], "S"); station(rt[0], "S"); station(lt[-1], "D"); station(rt[-1], "D")
	var line: TrainLine = main.create_line([lt[0], lt[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	var t3 := new_train(line)
	await process_frame
	put(t1, [lt[1], lt[0]], 1)
	put(t2, [rt[1], rt[0]], 1, Train.State.UNLOADING)
	t2._wait = 5.0; t2._steps = []
	put(t3, [rt[-1], rt[-2], rt[-3]], 0)
	mark()
	await run_for(60.0)

## N4: single line A..B with a passing loop; line A -> loop -> B -> A, so trains pass at the loop.
func n4() -> void:
	var L := site(func(o):
		var r := walk(o, [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0])
		var loop := walk(r[4], [1, 0, 0, 5])
		return {"paths": [r, loop], "r": r, "loop": loop})
	if not need(L, "N4"):
		return
	build(L)
	var r: Array = L["r"]
	var loop: Array = L["loop"]
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], loop[2], r[-1]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	await process_frame
	put(t1, [r[0]], 1)
	put(t2, [r[-1]], 0)
	mark()
	await run_for(60.0)

## A Y: trunk east from o, branches NW (b1) and SW (b2).
func _y_site() -> Dictionary:
	return site(func(o):
		var trunk := walk(o, [0, 0, 0, 0, 0, 0])
		var b1 := walk(o, [2, 2, 2, 2])
		var b2 := walk(o, [4, 4, 4, 4])
		return {"paths": [trunk, b1, b2], "trunk": trunk, "b1": b1, "b2": b2})

## N5: merge: P and R branches meet at J, one trunk to Q; both trains reach J together.
func n5() -> void:
	var L := _y_site()
	if not need(L, "N5"):
		return
	build(L)
	var tr: Array = L["trunk"]; var b1: Array = L["b1"]; var b2: Array = L["b2"]
	station(b1[-1], "P"); station(b2[-1], "R"); station(tr[-1], "Q")
	var l1: TrainLine = main.create_line([b1[-1], tr[-1]])
	var l2: TrainLine = main.create_line([b2[-1], tr[-1]])
	var t1: Train = l1.trains[0]; trains.append(t1)
	var t2: Train = l2.trains[0]; trains.append(t2)
	await process_frame
	put(t1, [b1[-1], b1[-2]], 1)
	put(t2, [b2[-1], b2[-2]], 1)
	mark()
	await run_for(60.0)

## N6: Y junction: T1 runs R -> P (branch to branch), T2 runs Q -> P right behind.
func n6() -> void:
	var L := _y_site()
	if not need(L, "N6"):
		return
	build(L)
	var tr: Array = L["trunk"]; var b1: Array = L["b1"]; var b2: Array = L["b2"]
	station(b1[-1], "P"); station(b2[-1], "R"); station(tr[-1], "Q")
	var l1: TrainLine = main.create_line([b1[-1], b2[-1]])
	var l2: TrainLine = main.create_line([tr[-1], b1[-1]])
	var t1: Train = l1.trains[0]; trains.append(t1)
	var t2: Train = l2.trains[0]; trains.append(t2)
	await process_frame
	put(t1, [b2[-1], b2[-2]], 0)
	put(t2, [tr[-1], tr[-2], tr[-3]], 1)
	mark()
	await run_for(60.0)

var _n7_w: Array = []

## N7: through station with 2 tiles: W..J1 -> S1 / S2 -> J2..E. Line W -> S -> E -> S. T1 and T2
## work at S1/S2, T3 comes from W and must wait before J1.
func n7() -> void:
	var L := site(func(o):
		var w := walk(o, [0, 0, 0])
		var j1: Vector2i = w[-1]
		var s1 := Hex.neighbor(j1, 0)
		var j2 := Hex.neighbor(s1, 0)
		var s2 := Hex.neighbor(j1, 5)
		var e := walk(j2, [0, 0, 0])
		return {"paths": [w, [j1, s1, j2], [j1, s2, j2], e], "w": w, "e": e, "s1": s1, "s2": s2, "j1": j1, "j2": j2})
	if not need(L, "N7"):
		return
	build(L)
	var w: Array = L["w"]; var e: Array = L["e"]
	_n7_w = w
	station(w[0], "W"); station(L["s1"], "S"); station(L["s2"], "S"); station(e[-1], "E")
	var line: TrainLine = main.create_line([w[0], L["s1"], e[-1], L["s1"]])
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	var t3 := new_train(line)
	await process_frame
	put(t1, [L["j1"], L["s1"]], 1, Train.State.UNLOADING)
	t1._wait = 8.0; t1._steps = []
	put(t2, [L["j1"], L["s2"]], 1, Train.State.UNLOADING)
	t2._wait = 10.0; t2._steps = []
	put(t3, [w[0], w[1]], 1)
	mark()
	await run_for(60.0)

## The Ashstead layout: two parallel tracks a, b (12 tiles) with crossovers at 0, 1, 5, 10, 11 and
## 2-tile stations W (a0, b0) and E (a11, b11). Returns [a, b] or [].
func _ashstead(prefix := "") -> Array:
	var rows: Array = U.parallel_rows(main, 12)
	if rows.is_empty():
		return []
	var a: Array = rows[0]; var b: Array = rows[1]
	build({"paths": [a, b, [a[1], b[1]], [a[5], b[5]], [a[10], b[10]], [a[0], b[0]], [a[11], b[11]]]})
	station(a[0], prefix + "W"); station(b[0], prefix + "W"); station(a[11], prefix + "E"); station(b[11], prefix + "E")
	return [a, b]

## N8 ("Ashstead"): one line W <-> E with 5 full trains; both directions share the double track
## (an accepted jam: the player sets up such lines). After 20 s the line is edited (EDIT=none|redraw|add|move).
func n8() -> void:
	var ab := _ashstead()
	if not need(ab, "N8"):
		return
	var a: Array = ab[0]; var b: Array = ab[1]
	var line: TrainLine = main.create_line([a[0], a[11]])
	trains.append(line.trains[0])
	for k in 4:
		new_train(line)
	for t in trains:
		cargo(t)
	mark()
	await run_for(20.0)
	var ed := _edit()
	var ok := true
	match ed:
		"redraw": ok = main.redraw_line(line, [b[0], b[11]])
		"add": ok = main.add_waypoint(line, 1, b[5])
		"move": ok = main.move_waypoint(line, 1, b[11])
	U.check(ok, "N8: edit %s accepted" % ed)
	var w0 := worked.duplicate()
	await run_for(40.0)
	var s := 0
	for t in trains:
		s += worked.get(t, 0) - w0.get(t, 0)
	print("INFO: N8 EDIT=%s stations worked in the 40 s after the edit: %d" % [ed, s])

## N8loop: the Ashstead layout and 5 trains, the line drawn as a loop: W -> top track (waypoint a3)
## -> E -> bottom track (waypoints b8, b3) -> W, so each direction keeps its own track.
func n8loop() -> void:
	var ab := _ashstead()
	if not need(ab, "N8loop"):
		return
	var a: Array = ab[0]; var b: Array = ab[1]
	var line: TrainLine = main.create_line([a[0], a[3], a[11], b[8], b[3]])
	U.check(line != null, "N8loop: the loop line is accepted")
	if line == null:
		return
	trains.append(line.trains[0])
	for k in 4:
		new_train(line)
	for t in trains:
		cargo(t)
	mark()
	await run_for(60.0)

## N11: 2-tile terminus S (a0, b0) with a double-track approach (10 tiles, crossovers at 0, 1, 6);
## a9 = P (line 1, 3 trains), b9 = Q (line 2, 2 trains). An accepted jam.
func n11() -> void:
	var rows: Array = U.parallel_rows(main, 10)
	if not need(rows, "N11"):
		return
	var a: Array = rows[0]; var b: Array = rows[1]
	build({"paths": [a, b, [a[1], b[1]], [a[6], b[6]], [a[0], b[0]]]})
	station(a[0], "S"); station(b[0], "S"); station(a[9], "P"); station(b[9], "Q")
	var l1: TrainLine = main.create_line([a[0], a[9]])
	trains.append(l1.trains[0])
	new_train(l1); new_train(l1)
	var l2: TrainLine = main.create_line([b[0], b[9]])
	trains.append(l2.trains[0])
	new_train(l2)
	for t in trains:
		cargo(t)
	mark()
	await run_for(60.0)

## PERF: up to three Ashstead layouts with 9 trains each; process frame time over 40 s of game.
## INFO only (machine dependent, and other cases may run alongside).
func perf() -> void:
	var lines := []
	for rep in 3:
		var ab := _ashstead(str(rep))
		if ab.is_empty():
			break
		var a: Array = ab[0]; var b: Array = ab[1]
		var line: TrainLine = main.create_line([a[0], a[11]])
		trains.append(line.trains[0])
		for k in 8:
			new_train(line)
		lines.append(line)
	if not need(lines, "PERF"):
		return
	for t in trains:
		cargo(t)
	await run_for(5.0)
	var n := 0
	var tot := 0
	var peak := 0
	var end := gt + 40.0
	while gt < end:
		var t0 := Time.get_ticks_usec()
		await _step()
		var dtu := Time.get_ticks_usec() - t0
		n += 1
		tot += dtu
		peak = maxi(peak, dtu)
	print("INFO: PERF trains=%d lines=%d frames=%d avg=%.2f ms peak=%.2f ms" % [trains.size(), lines.size(), n, tot / 1000.0 / n, peak / 1000.0])

# ------------------------------------------------------------- N9: line edits during a collision

func _d(t: Train) -> String:
	var fp: Train = main.traffic.forced_partner(t)
	return "T%d %s '%s' cell=%s stop=%d back=%s forced=%s" % [t.number, Train.State.keys()[t.state], t.status_text(), t.cell, t.stop_index, t._back_from != null, ("T%d" % fp.number) if fp else "-"]

## N9: a straight run A..B with a 2-tile spur off run[5] ending in station C; line A-B, two trains
## head-on. When PHASE (forced | collided | backing | after) is reached the line is edited (EDIT =
## redraw A-C-B | add C | move stop 1 to C | reorder | remove; reorder/remove start from A-B-C).
## The edit must be accepted; after redraw/add/reorder no moving train may plan over tiles the line
## doesn't cover; something still moves at the end. Whether both trains work stations again is INFO.
func n9() -> void:
	var edit := _edit()
	var phase := OS.get_environment("PHASE")
	var run: Array = []
	var s1 := NO
	var s2 := NO
	for tries in 60:
		run = U.straight_land(main, 10)
		if run.is_empty():
			break
		for d in 6:
			var n := Hex.neighbor(run[5], d)
			if n in run or not Hex.in_bounds(n) or not main.world.is_land(n) or main.network.has(n) or not main.world.can_hold_track(n) or main.world.town_near(n) != null:
				continue
			for d2 in 6:
				var n2 := Hex.neighbor(n, d2)
				if n2 in run or n2 == run[5] or not Hex.in_bounds(n2) or not main.world.is_land(n2) or main.network.has(n2) or not main.world.can_hold_track(n2) or main.world.town_near(n2) != null:
					continue
				s1 = n; s2 = n2
				break
			if s1 != NO:
				break
		if s1 != NO:
			break
	if not need(run if s1 != NO else [], "N9"):
		return
	U.build_path(main, run)
	U.build_path(main, [run[5], s1, s2])
	var A: Vector2i = run[0]
	var B: Vector2i = run[-1]
	var C: Vector2i = s2
	main.place_station(A); main.place_station(B); main.place_station(C)
	var first := [A, B, C] if (edit == "reorder" or edit == "remove") else [A, B]
	var line: TrainLine = main.create_line(first)
	var t1: Train = line.trains[0]
	var t2: Train = main.buy_line_train(line)
	trains = [t1, t2]
	t2.cell = B; t2.stop_index = 0
	t2.position = main.network.anchor(B)
	t2._trail = PackedVector2Array([t2.position])
	t2._history = [B] as Array[Vector2i]
	t1.stop_index = 1
	for t in [t1, t2]:
		cargo(t)
	print("=== CASE N9 EDIT=", edit, " PHASE=", phase, " A=", A, " B=", B, " C=", C, " line ", line.waypoints)
	Engine.time_scale = 4.0
	var edited := false
	var ok := false
	var visits := {t1: [], t2: []}
	var collided_seen := false
	var back_seen := false
	var edit_t := -1.0
	var offline_frames := 0
	while gt < 240.0:
		await _step()
		if t1.state == Train.State.COLLIDED: collided_seen = true
		if t1._back_from != null: back_seen = true
		var trig := false
		match phase:
			"forced": trig = not main.traffic._forced.is_empty() and not collided_seen
			"collided": trig = t1.state == Train.State.COLLIDED and t1._collide_t > 1.0
			"backing": trig = t1._back_from != null and t2._back_from != null
			"after": trig = back_seen and t1._back_from == null and t2._back_from == null
		if trig and not edited:
			edited = true
			edit_t = gt
			print(" before edit at %.1fs: %s | %s" % [gt, _d(t1), _d(t2)])
			match edit:
				"redraw": ok = main.redraw_line(line, [A, C, B])
				"add": ok = main.add_waypoint(line, 1, C)
				"move": ok = main.move_waypoint(line, 1, C)
				"reorder": ok = main.reorder_waypoint(line, 1, 1)
				"remove": ok = main.remove_waypoint(line, 1)
			print(" edit ok=", ok, " line now ", line.waypoints, " | after: %s | %s" % [_d(t1), _d(t2)])
		if edited:
			var cov: Dictionary = line.covered_cells(main.network)
			for t in [t1, t2]:
				if t._back_from == null and t.state == Train.State.MOVING and not t._plan.is_empty():
					for c in t._plan:
						if not cov.has(c):
							offline_frames += 1
							if offline_frames == 1:
								print(" off-line plan T%d at +%.1fs: %s not covered" % [t.number, gt - edit_t, c])
							break
				if t.state == Train.State.UNLOADING and (visits[t].is_empty() or visits[t].back() != t.cell):
					visits[t].append(t.cell)
			if gt > edit_t + 60.0:
				break
	var name := "N9 %s/%s" % [edit, phase]
	print("SUMMARY N9.%s.%s F%d C%d LW%.1f S%d" % [edit, phase, forced_log.size(), cols, longest_wait(), visits[t1].size() + visits[t2].size()])
	U.check(edited, "%s: the phase was reached and the line edited" % name)
	U.check(ok, "%s: the edit was accepted" % name)
	if edit in ["redraw", "add", "reorder"]:
		U.check(offline_frames == 0, "%s: no moving train plans off the line (%d frames)" % [name, offline_frames])
	else:
		print("INFO: %s off-line plan frames %d (known after move/remove)" % [name, offline_frames])
	check_moving(name)
	var flows: bool = not visits[t1].is_empty() and not visits[t2].is_empty()
	print("INFO: %s %s: stations worked after the edit T1 %s T2 %s" % [name, "flows" if flows else "repeats the head-on", visits[t1], visits[t2]])

# ------------------------------------------------------------- routing cases

## Two routes A..B: a straight run r (10 tiles, A = r[0], B = r[9]) and a loop over the row above
## from r[3] to r[7] (5 edges against 4), all of one terrain so the shorter route is the fastest.
func _two_routes() -> Dictionary:
	var builder := func(o):
		var r := walk(o, [0, 0, 0, 0, 0, 0, 0, 0, 0])
		var loop := walk(r[3], [1, 0, 0, 0, 5])
		return {"paths": [r, loop], "r": r, "loop": loop}
	return site(builder, true)

func _visited_while(t: Train, cells: Array, stop: int) -> int:
	var n := 0
	for e in cell_log.get(t, []):
		if e[0] in cells and (stop < 0 or e[1] == stop):
			n += 1
	return n

func _arrivals(t: Train, c: Vector2i) -> int:
	var n := 0
	for e in cell_log.get(t, []):
		if e[0] == c:
			n += 1
	return n

## R1: line A -> plain waypoint (middle of the loop) -> B. Each trip out goes over the waypoint;
## the way back (stop A) takes the fastest route, the straight run, never the loop.
func r1() -> void:
	var L := _two_routes()
	if not need(L, "R1"):
		return
	build(L)
	var r: Array = L["r"]; var loop: Array = L["loop"]
	U.check(loop[-1] == r[7], "R1: the loop rejoins the run at r[7]")
	station(r[0], "A"); station(r[9], "B")
	var wp: Vector2i = loop[2]
	layout_cells[wp] = "w"
	var line: TrainLine = main.create_line([r[0], wp, r[9]])
	if not need(line, "R1 line"):
		return
	var t: Train = line.trains[0]; trains.append(t)
	mark()
	await run_for(60.0)
	var inner := loop.slice(1, loop.size() - 1)
	U.check(_arrivals(t, wp) >= 2, "R1: the train passed the waypoint on every trip out (%d times)" % _arrivals(t, wp))
	U.check(worked_at.get(t, []).count(r[9]) >= 2, "R1: reached B at least twice (%d)" % worked_at.get(t, []).count(r[9]))
	U.check(_visited_while(t, inner, 0) == 0, "R1: on the way back to A it never takes the loop (%d loop tiles)" % _visited_while(t, inner, 0))
	U.check(_visited_while(t, [r[4], r[5], r[6]], 1) == 0, "R1: on the way to the waypoint it never takes the straight run past r[3]")

## R2: line A <-> B, no waypoint: the train takes the shorter straight run both ways, never the loop.
func r2() -> void:
	var L := _two_routes()
	if not need(L, "R2"):
		return
	build(L)
	var r: Array = L["r"]; var loop: Array = L["loop"]
	station(r[0], "A"); station(r[9], "B")
	var line: TrainLine = main.create_line([r[0], r[9]])
	if not need(line, "R2 line"):
		return
	var t: Train = line.trains[0]; trains.append(t)
	mark()
	await run_for(60.0)
	var inner := loop.slice(1, loop.size() - 1)
	var wa: Array = worked_at.get(t, [])
	U.check(wa.count(r[9]) >= 2 and wa.count(r[0]) >= 2, "R2: at least two round trips (A %d, B %d)" % [wa.count(r[0]), wa.count(r[9])])
	U.check(_visited_while(t, inner, -1) == 0, "R2: never takes the longer loop, either way (%d loop tiles)" % _visited_while(t, inner, -1))
	U.check(_visited_while(t, [r[5]], 1) >= 2 and _visited_while(t, [r[5]], 0) >= 2, "R2: the straight run both ways")

## R3: terminus B with 2 tiles one tile apart from the split: run r (9 tiles, split r[6], B1 = r[8]
## behind the plain r[7]) and a branch r[6] -> b2 -> B2 (b2 NE of r[6], B2 east of b2, next to B1).
## The platforms sit a tile past the split, so a train standing at B1 keeps its carriages (3, about a
## tile) off the split. T1 works at B1 for 20 s; T2 comes from A and must take B2 without waiting.
func r3() -> void:
	var L := site(func(o):
		var r := walk(o, [0, 0, 0, 0, 0, 0, 0, 0])
		var br := walk(r[6], [1, 0])
		return {"paths": [r, br], "r": r, "br": br})
	if not need(L, "R3"):
		return
	build(L)
	var r: Array = L["r"]; var b2: Vector2i = L["br"][2]
	station(r[0], "A"); station(r[8], "B"); station(b2, "B")
	U.check(main.stations.get(r[8]) == main.stations.get(b2), "R3: B1 and B2 are one station")
	var line: TrainLine = main.create_line([r[0], r[8]])
	if not need(line, "R3 line"):
		return
	var t1: Train = line.trains[0]; trains.append(t1)
	var t2 := new_train(line)
	await process_frame
	put(t1, [r[6], r[7], r[8]], 0, Train.State.UNLOADING)
	t1._wait = 20.0
	t1._steps = []
	put(t2, [r[0]], 1)
	mark()
	var got := await run_until(func(): return t2.state == Train.State.UNLOADING and t2.cell == b2, 20.0)
	var w := 0.0
	for c in wait_t.get(t2, {}):
		w += wait_t[t2][c]
	U.check(got, "R3: T2 works at the free tile B2 while T1 holds B1 (%s at %s)" % [Train.State.keys()[t2.state], t2.cell])
	U.check(w < 1.0, "R3: T2 didn't wait on the way in (%.1fs)" % w)
	# Only up to here: afterwards the two trains head back over the single track (a legit head-on).
	U.check(forced_log.is_empty() and cols == 0, "R3: nothing forced, no collision on the way in (F%d C%d)" % [forced_log.size(), cols])
	await run_for(5.0)

## R4: straight run A..B (14 tiles), one train. With it on the first tiles, the tile r[8] ahead is
## bulldozed: the train never stands on or heads for the missing tile and doesn't get past it. Then
## the tile is rebuilt and linked, and the train carries on to B.
func r4() -> void:
	var r := straight(14)
	if not need(r, "R4"):
		return
	build({"paths": [r]})
	station(r[0], "A"); station(r[-1], "B")
	var line: TrainLine = main.create_line([r[0], r[-1]])
	if not need(line, "R4 line"):
		return
	var t: Train = line.trains[0]; trains.append(t)
	mark()
	var cut: Vector2i = r[8]
	var started := await run_until(func(): return t.cell == r[2] and t.state == Train.State.MOVING, 20.0)
	U.check(started, "R4: the train sets off toward B")
	main.bulldoze(cut)
	U.check(not main.network.has(cut), "R4: the tile ahead is bulldozed")
	await run_for(10.0)
	var idx := r.find(t.cell)
	U.check(idx >= 0 and idx < 8, "R4: the train stays short of the gap (at r[%d], %s '%s')" % [idx, Train.State.keys()[t.state], t.status_text()])
	main.place_track(cut, r[7])
	main.place_track(r[9], cut)
	U.check(main.network.has_edge(r[7], cut) and main.network.has_edge(cut, r[9]), "R4: the tile is rebuilt and linked")
	var w0: int = worked_at.get(t, []).count(r[-1])
	var arrived := await run_until(func(): return worked_at.get(t, []).count(r[-1]) > w0, 30.0)
	U.check(arrived, "R4: after the rebuild the train carries on to B (%s '%s' at %s)" % [Train.State.keys()[t.state], t.status_text(), t.cell])
