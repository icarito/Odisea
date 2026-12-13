extends GdUnitTestSuite

# FD-326 F0 — presentación de la pista sobre la escena REAL (ShipyardRace.tscn), no solo el
# controlador: el aro siguiente brilla (conteo 1-based vs progreso 0-based), el HUD no
# muestra el cronómetro congelado en 0, la etiqueta de aros es coherente en la salida y al
# terminar, y el estado del peligro (ámbar/rojo) refleja el ciclo real.

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"

# Escena con récords aislados: correr carreras no debe leer/escribir el user:// real del
# jugador (contaminaba otros tests y el device).
func _isolated_scene():
	var scene = load(ScenePath).instance()
	scene.records_path = "user://test_shipyard_%d.json" % OS.get_ticks_usec()
	return scene
const FIXED_DT := 1.0 / 60.0

func _fresh_scene() -> Node:
	var scene = _isolated_scene()
	# F2: apagar la persistencia para no leer/escribir récords reales del `user://`.
	scene.persist_records = false
	add_child(scene)
	scene.set_physics_process(false)
	return scene

func _ring_state(scene, number: int) -> int:
	return int(scene.course.get_node("Ring_%02d" % number).get_meta("state"))

# Avanza ticks reales hasta 0.5 s (el HUD refresca cada 0.1 s) tras sentar el pilot.
func _settle(scene, seconds: float = 0.5) -> void:
	var steps := int(ceil(seconds / FIXED_DT))
	for _i in range(steps):
		scene.tick(FIXED_DT)

func test_next_ring_glows_at_start_and_moves_after_passing() -> void:
	# Sólo el aro 1 brilla al arrancar (bug: aro 1 idle por comparar 1-based con -1).
	var scene = _fresh_scene()
	scene.reset_to_start()
	scene._place_pilot(scene.track["spawn"]["position"], scene.track["spawn"]["forward"])
	_settle(scene, 0.1)
	assert_int(_ring_state(scene, 1)).is_equal(0)
	assert_int(_ring_state(scene, 2)).is_equal(2)
	# Pasar el aro 1: el 1 queda verde y el 2 pasa a brillar.
	scene._place_pilot(scene.track["rings"][0]["position"], scene.track["rings"][0]["forward"])
	scene.tick(FIXED_DT)
	scene.course.refresh(int(scene.race.last_ring_index), scene.t_sim, scene.track["hazards"])
	assert_int(_ring_state(scene, 1)).is_equal(1)
	assert_int(_ring_state(scene, 2)).is_equal(0)
	assert_int(_ring_state(scene, 3)).is_equal(2)
	remove_child(scene)
	scene.free()

func test_real_scene_timer_is_not_frozen_at_zero() -> void:
	# Bug del revisor: el cronómetro de la escena quedaba en 0 toda la carrera.
	var scene = _fresh_scene()
	scene.reset_to_start()
	scene._place_pilot(scene.track["spawn"]["position"], scene.track["spawn"]["forward"])
	_settle(scene, 0.5)
	assert_float(scene.race.t_run).is_greater(0.0)
	# El HUD muestra un tiempo real (> 0), no "0.0 s" congelado.
	scene.refresh_hud_now()
	assert_bool(scene.hud._timer.text.find("0.0 s") < 0).is_true()
	remove_child(scene)
	scene.free()

func test_hud_ring_label_at_start_and_finish() -> void:
	var scene = _fresh_scene()
	scene.reset_to_start()
	scene.refresh_hud_now()
	assert_bool(scene.hud._rings.text.find("ARO 1 /") >= 0).is_true()
	# Completar la carrera: la etiqueta pasa a META.
	for ring in scene.track["rings"]:
		scene._place_pilot(ring["position"], ring["forward"])
		scene.tick(FIXED_DT)
	assert_bool(scene.race.finished).is_true()
	scene.refresh_hud_now()
	assert_bool(scene.hud._rings.text.begins_with("META")).is_true()
	remove_child(scene)
	scene.free()

func test_hud_hazard_status_reflects_cycle() -> void:
	# vent -> ámbar, fire -> ROJO (rama muerta "AMARILLO" eliminada).
	var scene = _fresh_scene()
	scene.reset_to_start()
	var plasma_id: String = String(scene.track["hazards"][0]["id"])
	while scene.hazard_state(plasma_id) != "fire":
		scene.tick(FIXED_DT)
	scene.refresh_hud_now()
	assert_bool(scene.hud._status.text.find("ROJO") >= 0).is_true()
	while scene.hazard_state(plasma_id) != "vent":
		scene.tick(FIXED_DT)
	scene.refresh_hud_now()
	assert_bool(scene.hud._status.text.find("ámbar") >= 0).is_true()
	assert_bool(scene.hud._status.text.find("AMARILLO") < 0).is_true()
	remove_child(scene)
	scene.free()
