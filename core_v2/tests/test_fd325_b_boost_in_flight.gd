extends GdUnitTestSuite

# FD-325 — B (btn 1) = propulsor EN VUELO LIBRE; en suelo/contacto sigue siendo crouch.
# Decisión del usuario: en vuelo libre (zero-G, o FlightWheel/SPIN_REAL sin contacto con la
# rueda), B activa `thruster_boost` y NO agacha; en el suelo/con contacto, B agacha y NO
# propulsa. Se resuelve por contexto en InputProviderV2._resolve_flight_b_button(); el
# InputMap no duplica B en `thruster_boost` (B sigue mapeado solo a `crouch`). Teclado
# sin cambios: Espacio = boost, C = bajar.

const WheelScene := preload("res://core_v2/levels/flight_lab/FlightWheel.tscn")
const ShipyardScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"

const PAD := 7

var _pad_connected := false

func after_test() -> void:
	_send_b(false)
	if _pad_connected:
		Input.joy_connection_changed(PAD, false, "", "")
		_pad_connected = false
	for a in ["crouch", "thruster_boost"]:
		if InputMap.has_action(a):
			Input.action_release(a)
	yield(get_tree(), "idle_frame")

func _connect_pad() -> void:
	if not _pad_connected:
		Input.joy_connection_changed(PAD, true, "FD-325 test pad", "")
		_pad_connected = true

func _send_b(pressed: bool) -> void:
	var ev := InputEventJoypadButton.new()
	ev.device = PAD
	ev.button_index = JOY_BUTTON_1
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

# --- FlightWheel (SPIN_REAL con controles de vuelo) ---

func test_b_in_flight_boosts_and_does_not_crouch() -> void:
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	var spin = pilot.get_spin_physics()
	spin._was_grounded = false # sin contacto con la rueda: vuelo libre
	_connect_pad()
	_send_b(true)
	var d = pilot.input_provider.get_input()
	_send_b(false)
	assert_bool(d.thruster_boost).override_failure_message(
		"B en vuelo debe propulsar").is_true()
	assert_bool(d.crouch).override_failure_message(
		"B en vuelo no debe agachar").is_false()

func test_b_on_ground_crouches_and_does_not_boost() -> void:
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	var spin = pilot.get_spin_physics()
	spin._was_grounded = true # con contacto: en el suelo
	_connect_pad()
	_send_b(true)
	var d = pilot.input_provider.get_input()
	_send_b(false)
	assert_bool(d.crouch).override_failure_message(
		"B con contacto debe agachar").is_true()
	assert_bool(d.thruster_boost).override_failure_message(
		"B en el suelo no debe propulsar").is_false()

func test_keyboard_c_still_crouches_in_flight() -> void:
	# Teclado sin cambios: C sigue siendo crouch/bajar incluso en vuelo libre.
	var wheel = yield(_wheel(), "completed")
	var pilot = wheel.pilot
	pilot.get_spin_physics()._was_grounded = false
	var key := InputEventKey.new()
	key.physical_scancode = KEY_C
	key.pressed = true
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	var d = pilot.input_provider.get_input()
	key.pressed = false
	Input.parse_input_event(key)
	Input.flush_buffered_events()
	assert_bool(d.crouch).is_true()
	assert_bool(d.thruster_boost).is_false()

# --- Zero-G (pista del Astillero): todo es vuelo libre ---

func test_b_in_zero_g_boosts_and_does_not_crouch() -> void:
	var scene = load(ShipyardScenePath).instance()
	scene.records_path = "user://test_b_boost_%d.json" % OS.get_ticks_usec()
	add_child(scene)
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	var cm = scene.pilot.get_node("ControllerManager")
	assert_int(cm.current_mode).is_equal(cm.Mode.ZERO_GRAVITY)
	_connect_pad()
	_send_b(true)
	var d = scene.pilot.input_provider.get_input()
	_send_b(false)
	scene.free()
	assert_bool(d.thruster_boost).override_failure_message(
		"B en zero-G debe propulsar").is_true()
	assert_bool(d.crouch).override_failure_message(
		"B en zero-G no debe agachar").is_false()
