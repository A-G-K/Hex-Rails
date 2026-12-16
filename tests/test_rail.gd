extends SceneTree
## Rail features: drag-only linking, build-preview predictions, ocean track, straight chord track
## on vertical/30° runs, train facing and the 3D frame maths.
## (v0.2.5: the sign, route, cargo-list, interchange, pass-through and passing checks were removed
## with signs, stops and per-train routes; train lines get their own tests when asked for.)
## Run: godot --headless --fixed-fps 60 --path . -s tests/test_rail.gd

const U := preload("res://tests/test_util.gd")
const T := GameData.Terrain

var main


func _initialize() -> void:
	main = U.start_game(self)
	await process_frame
	main.economy.money = 1000000
	main.economy.year_time = -1.0e6  # keep the tax popup out of these tests
	_track_checks()
	_linking_checks()
	_chord_checks()
	_facing_checks()
	U.finish(self)


func _track_checks() -> void:
	var line: Array = U.straight_land(main, 3)
	var prev := TrackNetwork.NO_CELL
	for c in line:
		var predicted: int = main.network.predict_mask(c, prev)
		main.place_track(c, prev)
		U.check(main.network.masks[c] == predicted, "predict_mask (build preview) matches the links the tile got")
		prev = c
	U.check(main.network.predict_mask(line[1]) == main.network.masks[line[1]], "predict_mask of an existing tile is its mask")
	U.check(main.network.has_edge(line[0], line[1]) and main.network.has_edge(line[1], line[2]) \
		and main.network.has_edge(line[1], line[0]), "dragged tiles link to the previous tile both ways")
	# Ocean track
	var shore := Vector2i(-1, -1)
	var sea := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		var c := Hex.cell(i)
		if main.world.terrain_at(c) != T.WATER or main.network.has(c):
			continue
		for n in Hex.neighbors(c):
			if main.world.is_land(n) and not main.network.has(n) and main.world.town_near(n) == null:
				shore = n
				sea = c
		if shore.x >= 0:
			break
	main.place_track(shore)
	var m: int = main.economy.money
	U.check(main.place_track(sea, shore), "track can be built on ocean")
	U.check(m - main.economy.money == Config.integer("costs.track") + Config.integer("costs.ocean_track"),
		"ocean track costs extra (%s)" % GameData.format_money(m - main.economy.money))
	U.check(main.network.tile(sea).base == TrackTile.Base.WATER and main.network.has_edge(shore, sea), "ocean tile is drawn as a pier and connects")
	var mtn := Vector2i(-1, -1)
	for i in main.world.terrain.size():
		if main.world.terrain[i] == T.MOUNTAIN:
			mtn = Hex.cell(i)
			break
	m = main.economy.money
	U.check(not main.place_track(mtn) and main.economy.money == m, "mountains still refuse track")


## Track links only where the player drags: side-by-side lines stay apart until joined.
func _linking_checks() -> void:
	var rows: Array = U.parallel_rows(main, 4)
	U.check(rows.size() == 2, "found room for two side-by-side lines")
	if rows.size() != 2:
		return
	var a: Array = rows[0]
	var b: Array = rows[1]
	var net: TrackNetwork = main.network
	U.check(net.predict_mask(a[0]) == 0, "predict_mask without from: a clicked tile gets no links")
	main.place_track(a[0])
	main.place_track(b[0])
	U.check(net.has(a[0]) and net.has(b[0]) and net.masks[a[0]] == 0 and net.masks[b[0]] == 0,
		"side-by-side clicked tiles don't link")
	var want: int = net.predict_mask(a[1], a[0])
	U.check(want == 1 << Hex.dir_between(a[1], a[0]), "predict_mask with from: only the link back to from")
	main.place_track(a[1], a[0])
	U.check(net.masks[a[1]] == want and net.has_edge(a[0], a[1]) and net.has_edge(a[1], a[0]),
		"a tile laid from a neighbour links to it, both ways")
	U.check(net.connected_dirs(a[1]).size() == 1, "...and to no other neighbouring track")
	U.build_path(main, a)
	U.build_path(main, b)
	var touching := false
	for p in a:
		for q in b:
			touching = touching or net.has_edge(p, q)
	U.check(not touching, "two lines laid side by side don't link")
	U.check(net.find_path(a[0], b[-1]).is_empty(), "no route between the side-by-side lines")
	U.check(net.predict_mask(b[1], a[1]) == net.masks[b[1]] | (1 << Hex.dir_between(b[1], a[1])),
		"predict_mask of existing track with from: its links plus the join")
	var m: int = main.economy.money
	U.check(main.place_track(b[1], a[1]) and net.has_edge(a[1], b[1]) and net.has_edge(b[1], a[1]),
		"dragging from one line onto the other joins them")
	U.check(main.economy.money == m, "joining existing track is free")
	U.check(not net.find_path(a[0], b[-1]).is_empty(), "joined lines have a route")
	U.check(not net.link(a[1], b[1]), "link refuses tiles already linked")
	U.check(not net.link(a[0], a[-1]), "link refuses tiles that aren't neighbours")
	var bare := Vector2i(-1, -1)
	for n in Hex.neighbors(a[-1]):
		if not net.has(n) and main.world.can_hold_track(n) and main.world.town_near(n) == null:
			bare = n
			break
	if bare.x >= 0:
		var st: Station = main.place_station(bare)
		U.check(st != null and net.has(bare) and net.masks[bare] == 0, "a station on bare land lays an unlinked tile")


## Straight chords: a 2-connection tile whose links are 120° apart is drawn as one straight
## line between edge midpoints.
func _chord_checks() -> void:
	# Geometry rules, from masks alone.
	var bit := func(dirs: Array) -> int:
		var m := 0
		for d in dirs:
			m |= 1 << d
		return m
	U.check(TrackTile.is_chord([2, 4]) and TrackTile.is_chord([0, 2]) and TrackTile.is_chord([1, 5]), "links 120° apart are chords")
	U.check(not TrackTile.is_chord([0, 3]) and not TrackTile.is_chord([0, 1]) and not TrackTile.is_chord([0, 2, 4]) and not TrackTile.is_chord([3]),
		"straights, sharp bends, junctions and dead ends are not")
	U.check(TrackTile.anchor_offset(bit.call([0, 1])) == Vector2.ZERO and TrackTile.anchor_offset(bit.call([2, 4, 0])) == Vector2.ZERO,
		"sharp bends and junctions pass through the centre")
	var off: Vector2 = TrackTile.anchor_offset(bit.call([2, 4]))
	U.check(off.is_equal_approx(Vector2(-30, 0)), "NW+SW chord passes left of centre, through the edge midpoints' line (%s)" % str(off))

	# A vertical run: SE, SW, SE, ... lines its anchors up on one x.
	var v: Array = U.find_run(main, [5, 4], 8)
	U.check(v.size() == 8, "found a free vertical run")
	if v.size() != 8:
		return
	U.build_path(main, v)
	var xs := []
	for c in v.slice(1, v.size() - 1):
		xs.append(main.network.anchor(c).x)
	U.check(xs.all(func(x): return absf(x - xs[0]) < 0.01), "vertical run's rails form one straight line: x = %s" % str(xs))

	# A 30° run (E, NE, E, NE...) is one straight line too.
	var d: Array = U.find_run(main, [0, 1], 9)
	if d.size() == 9:
		U.build_path(main, d)
		var a: Vector2 = main.network.anchor(d[1])
		var b: Vector2 = main.network.anchor(d[-2])
		var n := (b - a).orthogonal().normalized()
		var dev := 0.0
		for c in d.slice(1, d.size() - 1):
			dev = maxf(dev, absf((main.network.anchor(c) - a).dot(n)))
		U.check(dev < 0.01, "30° run's rails form one straight line (off by %.3f px)" % dev)


## Train.face: 3D model frames by direction (TrainViews), else (headless) the 2D art by diagonal.
func _facing_checks() -> void:
	# TrainViews maths and files (the frames themselves are baked only with a renderer: test_input).
	var missing := TrainViews.all_sprites().filter(func(p): return not ResourceLoader.exists(TrainViews.model_path(p)))
	U.check(missing.is_empty(), "every train sprite has its 3D model: missing %s" % str(missing))
	var want := {Vector2(1, 0): 0, Vector2(0, 1): 6, Vector2(-1, 0): 12, Vector2(0, -1): 18}
	for d in 6:
		var a := TrackTile.dir_offset(d).angle()
		want[TrackTile.dir_offset(d)] = posmod(roundi(rad_to_deg(a) / 15.0), 24)
	var wrong := []
	for v in want:
		if TrainViews.frame_index(v) != want[v]:
			wrong.append([v, TrainViews.frame_index(v), want[v]])
	U.check(wrong.is_empty(), "frames: one exact frame per hex direction and straight up/down: %s" % str(wrong))
	U.check(TrainViews.frame_index(TrackTile.dir_offset(1)) == 20 and TrainViews.frame_index(TrackTile.dir_offset(2)) == 16,
		"NE and NW have their own frames (front first going north)")
	U.check(is_equal_approx(TrainViews.yaw_for(0.0), PI / 2) and is_zero_approx(TrainViews.yaw_for(PI / 2)),
		"model yaw: east turns the front (+Z) to +X, south faces the camera")
	U.check(not TrainViews.baked and not TrainViews.has_views(Train.SPRITES[0]) and TrainViews.frame(Train.SPRITES[0], Vector2.RIGHT) == null,
		"headless: no frames, trains use the 2D fallback")
	var spr := Sprite2D.new()
	var cases := [
		[Hex.center(Vector2i(5, 4)) - Hex.center(Vector2i(4, 4)), true, "E"],
		[Hex.center(Vector2i(3, 4)) - Hex.center(Vector2i(4, 4)), false, "W"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 1)) - Hex.center(Vector2i(4, 4)), false, "NE"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 4)) - Hex.center(Vector2i(4, 4)), false, "SW"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 2)) - Hex.center(Vector2i(4, 4)), true, "NW"],
		[Hex.center(Hex.neighbor(Vector2i(4, 4), 5)) - Hex.center(Vector2i(4, 4)), true, "SE"],
	]
	for c in cases:
		spr.flip_h = not c[1]
		Train.face(spr, c[0])
		U.check(spr.flip_h == c[1] and not spr.flip_v, "heading %s: art %s" % [c[2], "mirrored" if c[1] else "as drawn"])
	for prev in [true, false]:
		spr.flip_h = prev
		Train.face(spr, Vector2(0, -50))
		U.check(spr.flip_h == prev, "straight up keeps the previous look (%s)" % str(prev))
	spr.free()
