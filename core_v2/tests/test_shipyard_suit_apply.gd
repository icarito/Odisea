extends GdUnitTestSuite

# FD-326 F2 — el traje se aplica a las perillas YA existentes (cuerda, propulsor, control
# aéreo) en la escena real, y una corrida que cierra registra récord/medalla/fantasma en
# `user://` con el traje grabado. Sin tocar spawn/respawn (src-93).

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const FIXED_DT := 1.0 / 60.0
const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")

func _scene(suit_id: String, records_path: String) -> Node:
	var scene = load(ScenePath).instance()
	scene.suit_id = suit_id
	scene.records_path = records_path
	add_child(scene)
	scene.set_physics_process(false)
	return scene

func _tmp_path(tag: String) -> String:
	return "user://test_shipyard_suit_%s_%d.json" % [tag, OS.get_ticks_usec()]

func _cleanup(records_path: String) -> void:
	var dir := Directory.new()
	if dir.file_exists(records_path):
		dir.remove(records_path)

func test_suit_applied_to_rope_and_thruster_knobs() -> void:
	var p := _tmp_path("knobs")
	var scene = _scene("engineer", p)
	var engineer := SuitScript.load_suit("engineer")
	var physics = scene.pilot.get_spin_physics()
	# Cuerda larga con reel rápido del Ingeniero.
	assert_float(float(scene.rope_input.get_rope().max_len)).is_equal_approx(float(engineer.rope_max_len), 1e-4)
	assert_float(float(scene.rope_input.reel_speed)).is_equal_approx(float(engineer.rope_reel_speed), 1e-4)
	# El alcance de enganche sigue al traje (no queda fijo en 60): el Ingeniero llega más
	# lejos porque su cuerda es más larga.
	assert_float(float(scene.rope_input.max_range)).is_equal_approx(float(engineer.rope_max_len), 1e-4)
	assert_float(float(scene.rope_input.max_range)).is_greater(60.0)
	# Propulsor débil del Ingeniero (Δv y respuesta).
	assert_float(float(physics.spin_thruster_dv_max)).is_equal_approx(float(engineer.thruster_dv_max), 1e-4)
	assert_float(float(physics.spin_thruster_rate_scale)).is_equal_approx(float(engineer.air_control), 1e-4)
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_agile_suit_shorter_rope_also_shrinks_reach() -> void:
	# El Ágil no debe poder enganchar anclajes más lejos de lo que su cuerda corta permite.
	var p := _tmp_path("agile_reach")
	var scene = _scene("agile", p)
	var agile := SuitScript.load_suit("agile")
	assert_float(float(scene.rope_input.max_range)).is_equal_approx(float(agile.rope_max_len), 1e-4)
	assert_float(float(scene.rope_input.max_range)).is_less(60.0)
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_heavy_suit_has_slower_thruster_response() -> void:
	var p := _tmp_path("heavy")
	var scene = _scene("heavy", p)
	var physics = scene.pilot.get_spin_physics()
	assert_float(float(physics.spin_thruster_rate_scale)).is_less(1.0)
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_finishing_a_run_records_best_time_medal_and_suit() -> void:
	var p := _tmp_path("finish")
	var scene = _scene("agile", p)
	scene.reset_to_start()
	# Recorrer los aros en orden cierra la carrera (mismo camino que el escenario determinista).
	for ring in scene.track["rings"]:
		scene._place_pilot(ring["position"], ring["forward"])
		scene.tick(FIXED_DT)
	assert_bool(scene.race.finished).is_true()
	# El récord quedó persistido con el traje grabado.
	var records = auto_free(RecordsScript.new(p))
	var track_id := String(scene.track["id"])
	assert_bool(records.has_record(track_id)).is_true()
	assert_float(records.best_time(track_id)).is_greater(0.0)
	assert_str(records.best_suit(track_id)).is_equal("agile")
	assert_array(records.best_ghost(track_id)).is_not_empty()
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_second_finish_better_time_updates_record() -> void:
	var p := _tmp_path("improve")
	var scene = _scene("standard", p)
	scene.reset_to_start()
	# Corrida larga: avanzar ticks antes de tocar cada aro deja un tiempo alto.
	for _i in range(30):
		scene.tick(FIXED_DT)
	for ring in scene.track["rings"]:
		scene._place_pilot(ring["position"], ring["forward"])
		scene.tick(FIXED_DT)
	var first_time: float = scene.race.last_time_sec
	# Nueva corrida más rápida: el reintento real cierra la pantalla de resultados y rearma.
	scene._on_results_retry()
	for ring in scene.track["rings"]:
		scene._place_pilot(ring["position"], ring["forward"])
		scene.tick(FIXED_DT)
	var second_time: float = scene.race.last_time_sec
	assert_float(second_time).is_less(first_time)
	var records = auto_free(RecordsScript.new(p))
	assert_float(records.best_time(String(scene.track["id"]))).is_equal_approx(second_time, 1e-4)
	remove_child(scene)
	scene.free()
	_cleanup(p)
