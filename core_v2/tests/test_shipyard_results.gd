extends GdUnitTestSuite

# FD-326 F2 — pantalla de resultados sobre la pista real: al cruzar la meta aparece el
# overlay con tiempo, medalla y récord; muestra narrativa mínima; el botón reintentar
# rearma la corrida y la congela mientras está abierta. Sin tocar spawn/respawn (src-93).

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const FIXED_DT := 1.0 / 60.0

func _scene(records_path: String) -> Node:
	var scene = load(ScenePath).instance()
	scene.records_path = records_path
	add_child(scene)
	scene.set_physics_process(false)
	return scene

func _tmp_path(tag: String) -> String:
	return "user://test_shipyard_results_%s_%d.json" % [tag, OS.get_ticks_usec()]

func _cleanup(records_path: String) -> void:
	var dir := Directory.new()
	if dir.file_exists(records_path):
		dir.remove(records_path)

func _finish(scene) -> void:
	for ring in scene.track["rings"]:
		scene._place_pilot(ring["position"], ring["forward"])
		scene.tick(FIXED_DT)

func test_results_appear_on_finish_with_time_and_medal() -> void:
	var p := _tmp_path("finish")
	var scene = _scene(p)
	scene.reset_to_start()
	assert_bool(scene.results.is_showing()).is_false()
	_finish(scene)
	assert_bool(scene.race.finished).is_true()
	assert_bool(scene.results.is_showing()).is_true()
	# El overlay muestra un tiempo real (no "--.- s") y la medalla del tiempo.
	assert_bool(scene.results._time_label.text.find("--") < 0).is_true()
	assert_bool(scene.results._time_label.text.find("s") >= 0).is_true()
	assert_bool(scene.results._medal_label.text.strip_edges() != "").is_true()
	# "Siguiente" oculto: en F2 no existe una pista siguiente.
	assert_bool(scene.results._next_button.visible).is_false()
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_results_freeze_the_track_until_retry() -> void:
	var p := _tmp_path("freeze")
	var scene = _scene(p)
	scene.reset_to_start()
	_finish(scene)
	var frozen_time: float = scene.t_sim
	for _i in range(10):
		scene.tick(FIXED_DT)
	assert_float(scene.t_sim).is_equal_approx(frozen_time, 1e-6)
	# Reintentar: se cierra el overlay y se rearma la carrera desde la salida.
	scene._on_results_retry()
	assert_bool(scene.results.is_showing()).is_false()
	assert_bool(scene.race.finished).is_false()
	assert_float(scene.t_sim).is_equal_approx(0.0, 1e-6)
	remove_child(scene)
	scene.free()
	_cleanup(p)

func test_results_narrative_is_minimal_odisea_voice() -> void:
	var p := _tmp_path("narrative")
	var scene = _scene(p)
	scene.reset_to_start()
	_finish(scene)
	# La narrativa es de la IA Odisea (fría), no un mensaje de héroe.
	assert_bool(scene.results._narrative.text.begins_with("Odisea:")).is_true()
	remove_child(scene)
	scene.free()
	_cleanup(p)
