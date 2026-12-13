extends GdUnitTestSuite

# FD-326 F1 wiring (input #440) — en la escena real ShipyardRace:
#  - `restart_last_ring` (Backspace/L1/RESTART táctil) respawnea en el último aro, igual que
#    el respawn de F0: una pulsación = exactamente un respawn (flanco, no hold);
#  - `restart_total` (F5/R1) reinicia la carrera completa desde la salida;
#  - al entrar se activa el esquema táctil race_touch y se restaura al salir.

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
	add_child(scene)
	scene.set_physics_process(false)
	return scene

func _release_all() -> void:
	Input.action_release("restart_last_ring")
	Input.action_release("restart_total")

# Una pulsación: un tick con la acción presionada (registra el flanco y el mismo tick lo
# consume), luego se suelta. Así la pulsación aplica exactamente un reinicio.
func _tap(action: String, scene) -> void:
	scene.tick(FIXED_DT)
	Input.action_press(action)
	scene.tick(FIXED_DT)
	Input.action_release(action)

func test_restart_last_ring_is_one_respawn_per_press() -> void:
	var scene = _fresh_scene()
	scene.reset_to_start()
	# Avanzar hasta pasar los aros 1 y 2 (último aro alcanzado = índice 1).
	for i in range(2):
		scene._place_pilot(scene.track["rings"][i]["position"], scene.track["rings"][i]["forward"])
		scene.tick(FIXED_DT)
	assert_int(scene.race.last_ring_index).is_equal(1)
	# Lejos de todo, en movimiento: un restart debe traerlo al borde del aro 2, quieto.
	scene._place_pilot(Vector3(60, 40, 10), Vector3(0, 0, -1))
	scene.pilot.velocity = Vector3(5, 1, 0)
	var before: int = scene.respawns
	_tap("restart_last_ring", scene)
	assert_int(scene.respawns).is_equal(before + 1)
	assert_int(scene.race.last_ring_index).is_equal(1)
	assert_float(scene.pilot.velocity.length()).is_equal_approx(0.0, 0.0001)
	# El cronómetro NO se rearma con el restart: sigue contando.
	assert_float(scene.race.t_run).is_greater(0.0)
	# Sostener no genera otro respawn: sin flanco nuevo, nada.
	Input.action_press("restart_last_ring")
	scene.tick(FIXED_DT)
	scene.tick(FIXED_DT)
	assert_int(scene.respawns).is_equal(before + 1)
	_release_all()
	remove_child(scene)
	scene.free()

func test_restart_total_returns_to_start() -> void:
	var scene = _fresh_scene()
	scene.reset_to_start()
	for i in range(3):
		scene._place_pilot(scene.track["rings"][i]["position"], scene.track["rings"][i]["forward"])
		scene.tick(FIXED_DT)
	assert_int(scene.race.last_ring_index).is_equal(2)
	_tap("restart_total", scene)
	assert_int(scene.race.last_ring_index).is_equal(-1)
	assert_float(scene.race.t_run).is_equal_approx(0.0, 1e-5)
	assert_vector3(scene.pilot.global_transform.origin).is_equal_approx(
		scene.track["spawn"]["position"], Vector3(0.01, 0.01, 0.01))
	_release_all()
	remove_child(scene)
	scene.free()

func test_race_touch_scheme_active_on_enter_restored_on_exit() -> void:
	var ui = get_node_or_null("/root/MobileUIManager")
	if ui == null or not ui.has_method("set_spin_controls_active"):
		return  # autoload ausente: nada que verificar
	# Partir de un estado CONOCIDO (inactivo, layout default) para que el test no pueda
	# pasar por un flag que quedó prendido de otra prueba.
	ui.set_race_touch_layout("default")
	ui.set_spin_controls_active(false)
	assert_bool(ui.is_spin_controls_active()).is_false()
	assert_bool(ui.is_race_touch_layout()).is_false()
	var scene = _isolated_scene()
	add_child(scene)
	scene.set_physics_process(false)
	assert_bool(ui.is_spin_controls_active()).is_true()
	assert_bool(ui.is_race_touch_layout()).is_true()
	remove_child(scene)
	scene.free()
	# Al salir se repone exactamente el estado previo: inactivo y layout default (no
	# race_touch, que es el bug que heredaba Ark Run).
	assert_bool(ui.is_spin_controls_active()).is_false()
	assert_bool(ui.is_race_touch_layout()).is_false()

# Requisito del gate: entrar y salir de la pista deja MobileUIManager EXACTAMENTE como estaba,
# para cualquier estado previo (menú inactivo/default, race_touch activo, default activo).
func test_enter_and_exit_leave_mobile_ui_unchanged() -> void:
	var ui = get_node_or_null("/root/MobileUIManager")
	if ui == null or not ui.has_method("set_spin_controls_active"):
		return
	var combos := [[false, false], [true, true], [true, false], [false, true]]
	for combo in combos:
		var was_active: bool = combo[0]
		var was_race_touch: bool = combo[1]
		ui.set_race_touch_layout("race_touch" if was_race_touch else "default")
		ui.set_spin_controls_active(was_active)
		var scene = _isolated_scene()
		add_child(scene)
		scene.set_physics_process(false)
		remove_child(scene)
		scene.free()
		# Sin supuestos sobre el orden: el estado tras entrar+saliar == estado previo.
		assert_bool(ui.is_spin_controls_active()).override_failure_message(
			"active no restaurado, previo active=%s race_touch=%s" % [was_active, was_race_touch]) \
			.is_equal(was_active)
		assert_bool(ui.is_race_touch_layout()).override_failure_message(
			"layout no restaurado, previo active=%s race_touch=%s" % [was_active, was_race_touch]) \
			.is_equal(was_race_touch)
	# Limpieza.
	ui.set_race_touch_layout("default")
	ui.set_spin_controls_active(false)

func test_restores_race_touch_when_previous_scene_used_it() -> void:
	var ui = get_node_or_null("/root/MobileUIManager")
	if ui == null or not ui.has_method("set_spin_controls_active"):
		return
	# Si la escena previa ya usaba race_touch activo, se repone igual.
	ui.set_spin_controls_active(true, "race_touch")
	var scene = _isolated_scene()
	add_child(scene)
	scene.set_physics_process(false)
	remove_child(scene)
	scene.free()
	assert_bool(ui.is_spin_controls_active()).is_true()
	assert_bool(ui.is_race_touch_layout()).is_true()
	# Limpieza para no filtrar estado a otras suites.
	ui.set_race_touch_layout("default")
	ui.set_spin_controls_active(false)
