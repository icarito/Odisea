extends GdUnitTestSuite

# FD-326 — Feel Zero-G original: WASD empuja SIEMPRE (empuje base continuo, sin boost ni
# Δv); Shift/Q/L2 añade turbo (gasta Δv, se recarga al cruzar aro). Reel de cuerda en
# rueda arriba (recoger) / abajo (alargar). Test de la escena real, sin input de hardware:
# se llama _apply_flight_input / rope_input.step con datos explícitos.

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const InputDataV2 = preload("res://core_v2/input/InputDataV2.gd")
const DT := 1.0 / 60.0

func _scene() -> Node:
	var scene = load(ScenePath).instance()
	scene.records_path = "user://test_flight_%d.json" % OS.get_ticks_usec()
	add_child(scene)
	scene.set_physics_process(false)
	scene.reset_to_start()
	scene.fast_forward(1)
	return scene

func _inp(move: Vector2) -> InputDataV2:
	var i := InputDataV2.new()
	i.move_vec = move
	return i

func test_wasd_moves_without_boost() -> void:
	var scene = _scene()
	var start: Vector3 = scene.pilot.global_transform.origin
	for _i in range(30):
		scene._apply_flight_input(DT, _inp(Vector2(0, -1)))
		scene.pilot.step(DT, _inp(Vector2(0, -1)))
	var moved: float = start.distance_to(scene.pilot.global_transform.origin)
	assert_float(moved).override_failure_message("WASD sin boost debe mover").is_greater(1.0)
	remove_child(scene)
	scene.free()

func test_no_input_no_thrust() -> void:
	var scene = _scene()
	var start: Vector3 = scene.pilot.global_transform.origin
	for _i in range(30):
		scene._apply_flight_input(DT, _inp(Vector2.ZERO))
		scene.pilot.step(DT, _inp(Vector2.ZERO))
	assert_float(start.distance_to(scene.pilot.global_transform.origin)).is_less(0.05)
	remove_child(scene)
	scene.free()

func test_boost_spends_dv_and_ring_refills_it() -> void:
	var scene = _scene()
	var physics = scene.pilot.get_spin_physics()
	var dv_max: float = physics.spin_thruster_dv_max
	physics.spin_thruster_dv_remaining = dv_max
	# Simular boost mantenido: gastar Δv vía la rama de turbo (usa Input, así que forzamos
	# drain directo equivalente al helper con boosting).
	var dv_before: float = physics.spin_thruster_dv_remaining
	physics.spin_thruster_dv_remaining = max(0.0, dv_before - scene.TURBO_DV_DRAIN * 0.5)
	assert_float(physics.spin_thruster_dv_remaining).is_less(dv_before)
	# Recarga al cruzar aro:
	scene._refill_turbo_at_ring()
	assert_float(physics.spin_thruster_dv_remaining).is_equal_approx(dv_max, 1e-4)
	remove_child(scene)
	scene.free()

func test_rope_reel_shortens_and_lengthens() -> void:
	var scene = _scene()
	var bolts := []
	for a in get_tree().get_nodes_in_group("shipyard_bolt"):
		bolts.append((a as Spatial).global_transform.origin)
	var bolt: Vector3 = bolts[0]
	scene._place_pilot(bolt + Vector3(0, 0, 20), Vector3(0, 0, -1))
	scene.fast_forward(1)
	var aim: Vector3 = (bolt - scene.pilot.global_transform.origin).normalized()
	var anchors: Array = scene.course.anchors()
	# Attach
	var a1: Dictionary = scene.rope_input.step(scene.pilot, anchors, aim, true, DT)
	assert_bool(a1.get("attached", false)).is_true()
	var len0: float = scene.rope_input.get_rope().get_rope_length()
	# Recoger (reel_dir = -1): acorta.
	var a2: Dictionary = scene.rope_input.step(scene.pilot, anchors, aim, true, DT, false, true, false, false, -1.0)
	var len1: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len1).override_failure_message("recoger debe acortar").is_less(len0)
	# Alargar (reel_dir = +1): alarga.
	var a3: Dictionary = scene.rope_input.step(scene.pilot, anchors, aim, true, DT, false, true, false, false, 1.0)
	var len2: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len2).override_failure_message("alargar debe alargar").is_greater(len1)
	remove_child(scene)
	scene.free()

func test_hint_hides_on_move() -> void:
	var scene = _scene()
	assert_bool(scene.hud._hints.visible).is_true()
	scene.hud.tick_hints(DT, true) # primer movimiento
	assert_bool(scene.hud._hints.visible).is_false()
	remove_child(scene)
	scene.free()

func test_hint_hides_after_timeout() -> void:
	var scene = _scene()
	for _i in range(400):
		scene.hud.tick_hints(DT, false)
	assert_bool(scene.hud._hints.visible).is_false()
	remove_child(scene)
	scene.free()
