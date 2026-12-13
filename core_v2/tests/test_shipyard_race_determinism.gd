extends GdUnitTestSuite

# FD-326 F0 — determinismo del greybox del Astillero: dos instancias frescas de
# ShipyardRace.tscn producen el mismo hash de recorrido (aros, respawn, peligro) y
# coinciden con `core_v2/tests/shipyard_track_01.hash`.

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"

# Escena con récords aislados: correr carreras no debe leer/escribir el user:// real del
# jugador (contaminaba otros tests y el device).
func _isolated_scene():
	var scene = load(ScenePath).instance()
	scene.records_path = "user://test_shipyard_%d.json" % OS.get_ticks_usec()
	return scene
const HASH_PATH := "res://core_v2/tests/shipyard_track_01.hash"

func before() -> void:
	var anna = get_node_or_null("/root/ANNAV2")
	if anna and anna.has_method("set_replay_mode"):
		anna.set_replay_mode(true)

func _run_fresh() -> Dictionary:
	var scene = _isolated_scene()
	add_child(scene)
	scene.set_physics_process(false)
	var state: Dictionary = scene.run_determinism_scenario(240)
	remove_child(scene)
	scene.free()
	return state

static func _normalize(value) -> String:
	if typeof(value) == TYPE_VECTOR3:
		return "%0.6f,%0.6f,%0.6f" % [value.x, value.y, value.z]
	if typeof(value) == TYPE_REAL:
		return "%0.6f" % value
	if typeof(value) == TYPE_BOOL:
		return "1" if value else "0"
	return str(value)

func _hash_state(state: Dictionary) -> String:
	var keys: Array = state.keys()
	keys.sort()
	var parts: Array = []
	for key in keys:
		parts.append("%s=%s" % [String(key), _normalize(state[key])])
	var context := HashingContext.new()
	context.start(HashingContext.HASH_SHA256)
	context.update(PoolStringArray(parts).join("|").to_utf8())
	return context.finish().hex_encode()

func test_scenario_passes_all_rings_and_respawns() -> void:
	var state: Dictionary = _run_fresh()
	assert_int(int(state["rings_passed"])).is_equal(9)
	assert_bool(bool(state["finished"])).is_true()
	# El cronometro avanza con dt de simulacion: un tiempo 0 seria el bug de timer congelado.
	assert_float(float(state["time_sec"])).is_greater(0.0)
	assert_int(int(state["respawn_ring"])).is_equal(2)
	assert_float(float(state["respawn_speed"])).is_equal_approx(0.0, 0.0001)
	assert_int(int(state["hazard_transitions"])).is_greater(0)

func test_two_fresh_runs_match_versioned_golden_hash() -> void:
	var first: Dictionary = _run_fresh()
	var second: Dictionary = _run_fresh()
	assert_bool(first.empty()).is_false()
	var first_hash: String = _hash_state(first)
	assert_str(first_hash).is_equal(_hash_state(second))
	var golden := ""
	var file := File.new()
	if file.open(HASH_PATH, File.READ) == OK:
		golden = file.get_as_text().strip_edges()
		file.close()
	if golden == "":
		printerr("SHIPYARD_TRACK_01_HASH=%s" % first_hash)
	assert_str(first_hash).is_equal(golden)
