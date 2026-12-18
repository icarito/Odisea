extends GdUnitTestSuite

# FD-325 B — gancho RT / reel LT por InputDataV2.
# Contratos:
#  - `rope_grapple` es RT (botón 7 + eje 7) + E + clic derecho; el gancho va grabado en
#    InputDataV2.rope_grapple.
#  - El reel (rueda y LT) va grabado en InputDataV2.reel_dir y el replay lo reproduce.
#  - B en el suelo agacha (crouch, no está en thruster_boost en el InputMap); en vuelo
#    libre el InputProvider lo resuelve como propulsor (test_fd325_b_boost_in_flight).
#    Shift corre en suelo y LT recoge cuerda.
#  - El reel analógico es proporcional al gatillo (|reel_dir| escala la velocidad).

const InputData = preload("res://core_v2/input/InputDataV2.gd")
const ProviderScript = preload("res://core_v2/input/InputProviderV2.gd")
const RopeInputScript = preload("res://core_v2/player/traversal/SpinRopeInputV2.gd")
const DT := 1.0 / 60.0

func _has_event(action: String, ev_target) -> bool:
	return InputMap.has_action(action) and InputMap.action_has_event(action, ev_target)

func test_rope_grapple_is_rt_and_thruster_avoids_b_and_lt() -> void:
	var rt_axis := InputEventJoypadMotion.new()
	rt_axis.axis = 7; rt_axis.axis_value = 1.0
	var rt_btn := InputEventJoypadButton.new()
	rt_btn.button_index = 7
	assert_bool(_has_event("rope_grapple", rt_axis)).override_failure_message("RT eje 7 = gancho").is_true()
	assert_bool(_has_event("rope_grapple", rt_btn)).override_failure_message("RT botón 7 = gancho").is_true()
	var b_btn := InputEventJoypadButton.new()
	b_btn.button_index = 1
	assert_bool(_has_event("crouch", b_btn)).is_true()
	# B != boost en el mapa: en el suelo es crouch; el boost con B en vuelo es por contexto.
	assert_bool(_has_event("thruster_boost", b_btn)).is_false()
	var lt_axis := InputEventJoypadMotion.new()
	lt_axis.axis = JOY_ANALOG_L2; lt_axis.axis_value = 1.0
	assert_bool(_has_event("thruster_boost", lt_axis)).override_failure_message("LT ya NO es propulsor").is_false()
	var lt_btn := InputEventJoypadButton.new()
	lt_btn.button_index = 6
	assert_bool(_has_event("thruster_boost", lt_btn)).override_failure_message("LT (btn 6) ya NO es propulsor").is_false()

func test_rt_axis_and_button_reach_provider_from_another_device() -> void:
	var provider = ProviderScript.new()
	var axis := InputEventJoypadMotion.new()
	axis.device = 3
	axis.axis = JOY_ANALOG_R2
	axis.axis_value = 0.75
	_send(axis)
	assert_bool(provider.get_input().rope_grapple).is_true()
	axis.axis_value = 0.0
	_send(axis)
	assert_bool(provider.get_input().rope_grapple).is_false()

	var button := InputEventJoypadButton.new()
	button.device = 3
	button.button_index = JOY_R2
	button.pressed = true
	_send(button)
	assert_bool(provider.get_input().rope_grapple).is_true()
	button.pressed = false
	_send(button)
	assert_bool(provider.get_input().rope_grapple).is_false()

func test_lt_axis_reaches_frame_proportionally_with_digital_fallback() -> void:
	var provider = ProviderScript.new()
	Input.joy_connection_changed(3, true, "FD-325 test pad", "")
	var axis := InputEventJoypadMotion.new()
	axis.device = 3
	axis.axis = JOY_ANALOG_L2
	var button := InputEventJoypadButton.new()
	button.device = 3
	button.button_index = JOY_L2
	button.pressed = true
	# LT se lee con deadzone reescalado (654a3cd4): 0.3 -> 0.125, 0.8 -> 0.75.
	for value in [0.3, 0.8]:
		axis.axis_value = value
		_send(axis)
		var expected: float = ProviderScript.reel_trigger_strength(value, false)
		assert_float(float(provider.get_input().reel_dir)).is_equal_approx(-expected, 1e-6)
	# El botón digital no pisa un eje analógico activo.
	_send(button)
	assert_float(float(provider.get_input().reel_dir)).is_equal_approx(
		-ProviderScript.reel_trigger_strength(0.8, true), 1e-6)
	# Eje en 0 + botón digital = tope (1.0).
	axis.axis_value = 0.0
	_send(axis)
	assert_float(float(provider.get_input().reel_dir)).is_equal_approx(-1.0, 1e-6)
	Input.joy_connection_changed(3, false, "", "")
	assert_float(float(provider.get_input().reel_dir)).is_equal_approx(0.0, 1e-6)

func _send(event: InputEvent) -> void:
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func test_rope_grapple_and_reel_dir_serialize_and_roundtrip() -> void:
	var d = InputData.new()
	d.rope_grapple = true
	d.reel_dir = -0.6
	var back = InputData.new()
	back.from_dict(d.to_dict())
	assert_bool(back.rope_grapple).is_true()
	assert_float(back.reel_dir).is_equal_approx(-0.6, 1e-6)
	assert_bool(d.is_equal_to(back)).override_failure_message("reel/gancho deben comparar igual").is_true()
	# Cambiar el reel rompe la igualdad (la entrada cuenta en el hash del replay).
	back.reel_dir = 0.0
	assert_bool(d.is_equal_to(back)).is_false()

func test_provider_reel_accumulator_lands_in_frame_and_clears() -> void:
	var p = ProviderScript.new()
	p.hardware_input_enabled = true
	p.add_rope_reel(-1.0)
	var d = p.get_input()
	assert_float(float(d.reel_dir)).override_failure_message("el notch de reel viaja al frame").is_equal_approx(-1.0, 1e-6)
	# Consumido: el siguiente frame sin notch da 0 (no arrastra).
	var d2 = p.get_input()
	assert_float(float(d2.reel_dir)).override_failure_message("el acumulador se limpia").is_equal_approx(0.0, 1e-6)

func test_reel_survives_record_and_replay() -> void:
	# Grabar una secuencia con reel y reproducirla: el proveedor en REPLAY entrega el mismo
	# reel_dir (y rope_grapple), así fantasma/ranking reproducen la recogida.
	var rec = ProviderScript.new()
	rec.hardware_input_enabled = true
	var frames: Array = []
	for reel in [0.0, -1.0, -0.5, 1.0, 0.0]:
		rec.add_rope_reel(reel)
		var d = rec.get_input()
		d.rope_grapple = reel <= 0.0
		frames.append({"input": d.to_dict()})
	var rep = ProviderScript.new()
	rep.set_replay_data(frames)
	var got: Array = []
	while true:
		var d = rep.get_input()
		if d == null:
			break
		got.append(float(d.reel_dir))
	assert_int(got.size()).override_failure_message("debe reproducir todos los frames").is_equal(5)
	assert_float(got[1]).override_failure_message("frame 1 recoge a tope").is_equal_approx(-1.0, 1e-6)
	assert_float(got[2]).override_failure_message("frame 2 recoge suave").is_equal_approx(-0.5, 1e-6)
	assert_float(got[3]).override_failure_message("frame 3 alarga").is_equal_approx(1.0, 1e-6)

func test_reel_is_proportional_to_trigger() -> void:
	# Misma duración/geometría, distinta escala de gatillo: 100% acorta más que 30%. Se prueba
	var rope_in = RopeInputScript.new()
	add_child(rope_in)
	var pos := Vector3.ZERO
	var anchor := Vector3(0, 0, -20)
	var full: Dictionary = rope_in._reel_velocity(pos, Vector3.ZERO, anchor, 20.0, DT, 1.0)
	var soft: Dictionary = rope_in._reel_velocity(pos, Vector3.ZERO, anchor, 20.0, DT, 0.3)
	var full_short: float = 20.0 - float(full["length"])
	var soft_short: float = 20.0 - float(soft["length"])
	assert_float(full_short).override_failure_message("el reel a tope acorta").is_greater(0.0)
	assert_float(soft_short).override_failure_message("el gatillo suave recoge algo").is_greater(0.0)
	assert_float(soft_short).override_failure_message("30% recoge menos que 100%").is_less(full_short)
	rope_in.free()

class ReelPilot extends Spatial:
	var velocity := Vector3.ZERO

func test_rt_attaches_without_shortening_or_kick_and_release_of_lt_freezes_length() -> void:
	var pilot := ReelPilot.new()
	add_child(auto_free(pilot))
	var rope := RopeInputScript.new()
	add_child(auto_free(rope))
	var anchor := Vector3(0, 0, -20)
	pilot.velocity = Vector3.RIGHT * 3.0
	var attached: Dictionary = rope.step(pilot, [anchor], Vector3.FORWARD, true, DT)
	assert_bool(attached["attached"]).is_true()
	assert_bool(attached["taut"]).is_false()
	assert_float(attached["length"]).is_equal_approx(20.0, 1e-5)
	assert_vector3(pilot.velocity).is_equal(Vector3.RIGHT * 3.0)

	var partial: Dictionary = rope.step(pilot, [anchor], Vector3.FORWARD, true, DT,
		false, true, false, false, -0.5)
	assert_float(partial["length"]).is_equal_approx(19.95, 1e-5)
	assert_float(-pilot.velocity.z).is_equal_approx(0.06875, 1e-5)
	var full: Dictionary = rope.step(pilot, [anchor], Vector3.FORWARD, true, DT,
		false, true, false, false, -1.0)
	assert_float(full["length"]).is_equal_approx(19.85, 1e-5)
	assert_float(-pilot.velocity.z).is_equal_approx(0.20625, 1e-5)

	var held: Dictionary = rope.step(pilot, [anchor], Vector3.FORWARD, true, DT)
	assert_bool(held["reeling"]).is_false()
	assert_float(held["length"]).is_equal_approx(19.85, 1e-5)
	assert_float(pilot.velocity.x).is_equal_approx(3.0, 1e-5)

func test_lt_resolves_idle_partial_full_and_digital_without_overriding_analog() -> void:
	var deadzone: float = ProviderScript.JOY_DEADZONE
	var midpoint: float = (deadzone + 1.0) * 0.5
	assert_float(ProviderScript.reel_trigger_strength(0.0, false)).is_equal(0.0)
	assert_float(ProviderScript.reel_trigger_strength(deadzone * 0.5, false)).is_equal(0.0)
	assert_float(ProviderScript.reel_trigger_strength(midpoint, true)).is_equal_approx(0.5, 1e-6)
	assert_float(ProviderScript.reel_trigger_strength(1.0, true)).is_equal(1.0)
	assert_float(ProviderScript.reel_trigger_strength(0.0, true)).is_equal(1.0)
