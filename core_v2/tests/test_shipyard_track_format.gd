extends GdUnitTestSuite

# FD-326 F0 — contrato del formato de pista del Astillero (`shipyard-race.md`):
# esquema, aros ordenados, cobertura de rutas (el atajo no saltea aros) y peligros
# ciclicos deterministas. No instancia escenas: valida el JSON tal como viaja en disco.

const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const RaceScript = preload("res://core_v2/levels/ark_run/ArkRunRaceController.gd")
const TRACK_PATH := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"
const TRACK_PATH_SHA := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"
const HASH_PATH_F3 := "res://core_v2/tests/shipyard_track_file_sha256.hash"

func _load() -> Dictionary:
	return TrackScript.load_file(TRACK_PATH)

func test_track_01_loads_without_errors() -> void:
	var result: Dictionary = _load()
	assert_bool(result["ok"]).is_true()
	assert_array(result["errors"]).is_empty()

func test_track_01_has_ordered_numbered_rings() -> void:
	var track: Dictionary = _load()["track"]
	var rings: Array = track["rings"]
	assert_int(rings.size()).is_between(8, 10)
	for i in range(rings.size()):
		assert_int(int(rings[i]["index"])).is_equal(i + 1)
		assert_float(float(rings[i]["radius"])).is_greater_equal(5.0)

func test_safe_route_and_shortcut_exist_and_shortcut_is_shorter() -> void:
	var track: Dictionary = _load()["track"]
	var routes: Array = track["routes"]
	var main: Array = []
	var shortcut: Array = []
	for route in routes:
		if String(route["kind"]) == "main":
			main = route["waypoints"]
		elif String(route["kind"]) == "shortcut":
			shortcut = route["waypoints"]
	assert_array(main).is_not_empty()
	assert_array(shortcut).is_not_empty()
	assert_float(_polyline_length(shortcut)).is_less(_polyline_length(main))

func test_shortcut_crosses_every_ring() -> void:
	var track: Dictionary = _load()["track"]
	for route in track["routes"]:
		for ring in track["rings"]:
			assert_bool(TrackScript.passes_ring(route["waypoints"], ring)) \
				.override_failure_message("ruta %s saltea el aro %d" % [route["id"], ring["index"]]) \
				.is_true()

func test_cyclic_plasma_is_deterministic_and_alternates() -> void:
	var track: Dictionary = _load()["track"]
	var plasma: Dictionary = track["hazards"][0]
	assert_str(String(plasma["id"])).is_equal("plasma_andamio")
	var first: String = RaceScript.cyclic_hazard_state(plasma, 1.25)
	var again: String = RaceScript.cyclic_hazard_state(plasma, 1.25)
	assert_str(first).is_equal(again)
	# Un periodo completo (4 s) tiene que pasar por vent y por fuego.
	var seen := {}
	for step in range(41):
		seen[RaceScript.cyclic_hazard_state(plasma, float(step) * 0.1)] = true
	assert_bool(seen.has("fire")).is_true()
	assert_bool(seen.has("vent")).is_true()

func test_route_that_skips_a_ring_is_rejected() -> void:
	var data := {
		"schema_version": 1, "id": "bad", "spawn": {"position": [0, 0, 0]},
		"rings": [
			{"index": 1, "position": [0, 0, 0], "radius": 5.0},
			{"index": 2, "position": [0, 0, -40], "radius": 5.0},
		],
		"routes": [{"id": "main", "kind": "main", "waypoints": [[0, 0, -40]]}],
		"hazards": [],
		"medals": {"bronze": 95.0, "silver": 78.0, "gold": 62.0},
	}
	var result: Dictionary = TrackScript.from_dictionary(data)
	assert_bool(result["ok"]).is_false()
	assert_array(result["errors"]).contains(["ruta 'main' no arranca junto al aro 1"])

# FD-326 F3 — contrato "la pista no cambia": el JSON de la pista 1 debe ser byte a byte el
# que fija el hash versionado. El arte (F3) viste encima del greybox pero no puede tocar el
# track (aros, rutas, spawn). Si alguien regenera el JSON sin querer, este test lo frena.
func test_track_file_matches_versioned_sha256() -> void:
	var file := File.new()
	assert_int(file.open(TRACK_PATH_SHA, File.READ)).is_equal(OK)
	var bytes: PoolByteArray = file.get_buffer(file.get_len())
	file.close()
	var ctx := HashingContext.new()
	ctx.start(HashingContext.HASH_SHA256)
	ctx.update(bytes)
	var digest: String = PoolByteArray(ctx.finish()).hex_encode()
	var golden_file := File.new()
	assert_int(golden_file.open(HASH_PATH_F3, File.READ)).is_equal(OK)
	var golden: String = golden_file.get_as_text().strip_edges()
	golden_file.close()
	assert_str(digest).is_equal(golden)

static func _polyline_length(points: Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		total += (points[i] as Vector3).distance_to(points[i - 1])
	return total
