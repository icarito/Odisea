extends GdUnitTestSuite

# FD-325 — L1 (btn 4) = propulsor EN VUELO LIBRE; en carrera reinicia y en Ark Run es slot_1.
# Decisión del usuario: L1 activa `thruster_boost` en vuelo libre de FlightWheel (SPIN_REAL
# con flight_controls y sin contacto con la rueda) y en zero-G; en la carrera del Astillero
# (`restart_last_ring`) y en el Ark Run (`slot_1`) L1 conserva su acción actual y NUNCA
# propulsa. Se resuelve por contexto en InputProviderV2._resolve_flight_l1_button(); el
# InputMap no duplica L1 en `thruster_boost`. B (btn 1) en vuelo sigue siendo crouch/bajar
# (no boost). Teclado sin cambios: Espacio = boost, C = bajar.

const WheelScene := preload("res://core_v2/levels/flight_lab/FlightWheel.tscn")
const ShipyardScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const ArkRunSliceScene := preload("res://core_v2/levels/ark_run/ArkRunSlice.tscn")

const PAD := 0

var _pad_connected := false

func after_test() -> void:
	_send_button(JOY_L, false)
	_send_button(JOY_BUTTON_1, false)
	if _pad_connected:
		Input.joy_connection_changed(PAD, false, "", "")
		_pad_connected = false
	for a in ["crouch", "thruster_boost", "slot_1", "restart_last_ring"]:
		if InputMap.has_action(a):
			Input.action_release(a)
	yield(get_tree(), "idle_frame")

func _connect_pad() -> void:
	if not _pad_connected:
		Input.joy_connection_changed(PAD, true, "FD-325 test pad", "")
		_pad_connected = true

func _send_button(button_index: int, pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = PAD
	ev.button_index = button_index
	ev.pressed = pressed
	Input.parse_input_event(ev)
	Input.flush_buffered_events()

func _wheel():
	var wheel = auto_free(WheelScene.instance())
	add_child(wheel)
	wheel.set_physics_process(false)
	wheel.pilot.set_physics_process(false)
	yield(get_tree(), "idle_frame")
	return wheel

func _shipyard_isolated():
	var scene = load(ShipyardScenePath).instance()
	scene.records_path = "user://test_l1_boost_%d.json" % OS.get_ticks_usec()
	add_child(scene)
	scene.set_physics_process(false)
	return scene

# --- FlightWheel (SPIN_REAL con flight_controls): L1 = boost en vuelo libre ---

func test_l1_in_flight_boosts_and_does_not_publish_slot_or_restart() -> void:
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	var spin = pilot.get_spin_physics()
	spin._was_grounded = false # sin contacto con la rueda: vuelo libre
	_connect_pad()
	_send_button(JOY_L, true)
	var d = pilot.input_provider.get_input()
	var intent: String = String(pilot.input_provider.take_restart_intent())
	_send_button(JOY_L, false)
	assert_bool(d.thruster_boost).override_failure_message(
		"L1 en vuelo libre debe propulsar").is_true()
	assert_int(d.hud_slot).override_failure_message(
		"L1 en vuelo libre no debe publicar slot_1").is_equal(0)
	assert_str(intent).override_failure_message(
		"L1 en vuelo libre no debe dejar intento de reinicio").is_equal("")

func test_l1_on_ground_is_not_boost() -> void:
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	pilot.get_spin_physics()._was_grounded = true # con contacto: en el suelo
	_connect_pad()
	_send_button(JOY_L, true)
	var d = pilot.input_provider.get_input()
	_send_button(JOY_L, false)
	assert_bool(d.thruster_boost).override_failure_message(
		"L1 con contacto no debe propulsar").is_false()

# --- ShipyardRace (carrera ZERO_G): L1 = restart_last_ring, nunca boost ---

func test_l1_in_shipyard_race_restarts_and_does_not_boost() -> void:
	var scene = _shipyard_isolated()
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	var pilot = scene.pilot
	_connect_pad()
	# Primer get_input registra el flanco del reinicio; no debe propulsar.
	_send_button(JOY_L, true)
	var d = pilot.input_provider.get_input()
	var intent: String = String(pilot.input_provider.take_restart_intent())
	_send_button(JOY_L, false)
	scene.free()
	assert_bool(d.thruster_boost).override_failure_message(
		"L1 en la carrera del Astillero no debe propulsar").is_false()
	assert_str(intent).override_failure_message(
		"L1 en la carrera del Astillero debe reiniciar (restart_last_ring)").is_equal("last_ring")

# --- Ark Run (SPIN_REAL): L1 = slot_1, nunca boost ---
# Nota: el InputMap preexistente liga L1 a `slot_1` (device 0) y `restart_last_ring` (device -1);
# en Ark Run esa coexistencia es la conducta actual y no se toca: aquí sólo se verifica que L1
# sigue siendo slot_1 y NO se convierte en boost.

func test_l1_in_ark_run_is_slot_1_and_does_not_boost() -> void:
	var slice = auto_free(ArkRunSliceScene.instance())
	add_child(slice)
	slice.set_physics_process(false)
	if slice.pilot != null:
		slice.pilot.set_physics_process(false)
	yield(get_tree(), "idle_frame")
	var pilot = slice.pilot
	_connect_pad()
	_send_button(JOY_L, true)
	var d = pilot.input_provider.get_input()
	_send_button(JOY_L, false)
	assert_bool(d.thruster_boost).override_failure_message(
		"L1 en Ark Run no debe propulsar").is_false()
	assert_int(d.hud_slot).override_failure_message(
		"L1 en Ark Run debe seguir siendo slot_1").is_equal(1)

# --- B (btn 1) en vuelo libre sigue siendo crouch/bajar, no boost ---

func test_b_in_flight_crouches_and_does_not_boost() -> void:
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	pilot.get_spin_physics()._was_grounded = false
	_connect_pad()
	_send_button(JOY_BUTTON_1, true)
	var d = pilot.input_provider.get_input()
	_send_button(JOY_BUTTON_1, false)
	assert_bool(d.crouch).override_failure_message(
		"B en vuelo debe agachar/bajar").is_true()
	assert_bool(d.thruster_boost).override_failure_message(
		"B en vuelo no debe propulsar").is_false()
