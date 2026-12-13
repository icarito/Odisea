extends GdUnitTestSuite

# FD-326 F0 — contrato del formato de pista del Astillero (`shipyard-race.md`):
# esquema, aros ordenados, cobertura de rutas (el atajo no saltea aros) y peligros
# ciclicos deterministas. No instancia escenas: valida el JSON tal como viaja en disco.

const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const RaceScript = preload("res://core_v2/levels/ark_run/ArkRunRaceController.gd")
const TRACK_PATH := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"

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
	}
	var result: Dictionary = TrackScript.from_dictionary(data)
	assert_bool(result["ok"]).is_false()
	assert_array(result["errors"]).contains(["ruta 'main' no arranca junto al aro 1"])

static func _polyline_length(points: Array) -> float:
	var total := 0.0
	for i in range(1, points.size()):
		total += (points[i] as Vector3).distance_to(points[i - 1])
	return total
