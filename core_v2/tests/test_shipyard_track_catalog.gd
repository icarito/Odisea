extends GdUnitTestSuite

# FD-326 F2 — loader generalizado: catálogo de las 5 pistas (solo la 1 jugable en F2,
# las demás bloqueadas/placeholder) y medallas bronce/plata/oro por pista. No instancia
# escenas: valida el contrato de `ShipyardTrack.gd` tal como lo consumen la selección de
# pistas y los resultados.

const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const TRACK_PATH := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"

func _track() -> Dictionary:
	return TrackScript.load_file(TRACK_PATH)["track"]

func test_catalog_has_five_slots_with_only_track_01_playable() -> void:
	var slots: Array = TrackScript.catalog()
	assert_int(slots.size()).is_equal(5)
	# Slots numerados 1..5 en orden.
	for i in range(slots.size()):
		assert_int(int(slots[i]["slot"])).is_equal(i + 1)
	# Solo la pista 1 existe: jugable, con su JSON en disco.
	assert_str(String(slots[0]["path"])).is_equal(TRACK_PATH)
	assert_bool(bool(slots[0]["playable"])).is_true()
	assert_str(String(slots[0]["title"])).is_equal("Andamio")
	for i in range(1, slots.size()):
		assert_bool(bool(slots[i]["locked"])).is_true()
		assert_bool(bool(slots[i]["playable"])).is_false()
		assert_str(String(slots[i]["subtitle"])).is_equal("Próximamente")

func test_first_playable_path_is_track_01() -> void:
	assert_str(TrackScript.first_playable_path()).is_equal(TRACK_PATH)

func test_find_slot_by_path_defaults_to_empty() -> void:
	assert_int(TrackScript.find_slot_by_path(TRACK_PATH).get("slot", -1)).is_equal(1)
	assert_bool(TrackScript.find_slot_by_path("res://nope.json").empty()).is_true()

func test_catalog_is_a_copy_not_the_const() -> void:
	# Mutar el resultado no contamina el catálogo (la UI no debe poder romper los slots).
	var slots: Array = TrackScript.catalog()
	slots[0]["title"] = "roto"
	assert_str(String(TrackScript.catalog()[0]["title"])).is_equal("Andamio")

func test_medals_parsed_in_seconds_and_validated() -> void:
	var track := _track()
	assert_float(TrackScript.medal_threshold(track, "bronze")).is_equal(95.0)
	assert_float(TrackScript.medal_threshold(track, "silver")).is_equal(78.0)
	assert_float(TrackScript.medal_threshold(track, "gold")).is_equal(62.0)
	# Una pista sin medallas nunca concede una.
	assert_float(TrackScript.medal_threshold({}, "bronze")).is_equal(INF)

func test_missing_or_invalid_medals_are_loader_errors() -> void:
	var data := {
		"schema_version": 1, "id": "x", "spawn": {"position": [0, 0, 0]},
		"rings": [
			{"index": 1, "position": [0, 0, 0], "radius": 5.0},
			{"index": 2, "position": [0, 0, -40], "radius": 5.0},
		],
		"routes": [{"id": "main", "kind": "main", "waypoints": [[0, 0, 0], [0, 0, -40]]}],
		"hazards": [],
		"medals": {"bronze": 95.0, "silver": 0.0},
	}
	var result: Dictionary = TrackScript.from_dictionary(data)
	assert_bool(result["ok"]).is_false()
	assert_array(result["errors"]).contains([
		"medalla `gold` faltante",
		"medalla `silver` inválida (debe ser > 0 s)",
	])

func test_classify_medal_is_monotonic_and_deterministic() -> void:
	var track := _track()
	assert_str(TrackScript.classify_medal(track, 60.0)).is_equal("gold")
	assert_str(TrackScript.classify_medal(track, 70.0)).is_equal("silver")
	assert_str(TrackScript.classify_medal(track, 90.0)).is_equal("bronze")
	assert_str(TrackScript.classify_medal(track, 120.0)).is_equal(TrackScript.MEDAL_NONE)
	assert_str(TrackScript.classify_medal(track, 0.0)).is_equal(TrackScript.MEDAL_NONE)
	assert_str(TrackScript.classify_medal(track, INF)).is_equal(TrackScript.MEDAL_NONE)
	# Mismo tiempo -> misma medalla (función pura).
	assert_str(TrackScript.classify_medal(track, 85.5)).is_equal(TrackScript.classify_medal(track, 85.5))

func test_medal_rank_and_display() -> void:
	assert_int(TrackScript.medal_rank(TrackScript.MEDAL_NONE)).is_equal(0)
	assert_int(TrackScript.medal_rank("bronze")).is_equal(1)
	assert_int(TrackScript.medal_rank("silver")).is_equal(2)
	assert_int(TrackScript.medal_rank("gold")).is_equal(3)
	assert_str(TrackScript.medal_display_name("silver")).is_equal("Plata")
	assert_str(TrackScript.medal_display_name("none")).is_equal("Sin medalla")
