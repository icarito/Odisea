extends GdUnitTestSuite

# FD-326 — Feel Zero-G ORIGINAL: la pista corre en modo ZERO_G y reutiliza
# ZeroGravityController.step_zero_g (mismo mapeo que el original):
#   W/S = avanzar/retroceder, A/D = strafe relativo a cámara (NO gira), mouse = mirar,
#   J/K = roll, Espacio/Ctrl = subir/bajar.
# Test de la escena real con física: se presionan acciones y se mide posición vs yaw.
# Reel de cuerda: rueda arriba recoge, abajo alarga.

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const DT := 1.0 / 60.0

func _scene() -> Node:
	var scene = load(ScenePath).instance()
	scene.records_path = "user://test_flight_%d.json" % OS.get_ticks_usec()
	add_child(scene)
	return scene

func _release_all() -> void:
	for a in ["move_left", "move_right", "move_forward", "move_back", "jump", "crouch"]:
		if InputMap.has_action(a):
			Input.action_release(a)

func test_runs_in_zero_g_mode() -> void:
	var scene = _scene()
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	var cm = scene.pilot.get_node("ControllerManager")
	assert_int(cm.current_mode).override_failure_message("la pista debe usar ZERO_GRAVITY").is_equal(cm.Mode.ZERO_GRAVITY)
	scene.free()

func test_a_strafes_without_turning_yaw() -> void:
	var scene = _scene()
	for _i in range(6):
		yield(get_tree(), "physics_frame")
	var yaw0: float = scene.pilot.yaw
	var pos0: Vector3 = scene.pilot.global_transform.origin
	Input.action_press("move_left")
	for _i in range(40):
		yield(get_tree(), "physics_frame")
	Input.action_release("move_left")
	# A/D = strafe: se mueve lateralmente, el yaw NO cambia (antes A giraba).
	assert_float(scene.pilot.yaw - yaw0).is_equal_approx(0.0, 0.02)
	assert_float(pos0.distance_to(scene.pilot.global_transform.origin)).override_failure_message(
		"A debe desplazar lateralmente").is_greater(0.5)
	_release_all()
	scene.free()

func test_w_moves_forward() -> void:
	var scene = _scene()
	for _i in range(6):
		yield(get_tree(), "physics_frame")
	var p0: Vector3 = scene.pilot.global_transform.origin
	Input.action_press("move_forward")
	for _i in range(40):
		yield(get_tree(), "physics_frame")
	Input.action_release("move_forward")
	assert_float(p0.distance_to(scene.pilot.global_transform.origin)).is_greater(1.0)
	_release_all()
	scene.free()

func test_rope_reel_shortens_and_lengthens() -> void:
	var scene = _scene()
	for _i in range(4):
		yield(get_tree(), "physics_frame")
	var bolts := []
	for a in get_tree().get_nodes_in_group("shipyard_bolt"):
		bolts.append((a as Spatial).global_transform.origin)
	var bolt: Vector3 = bolts[0]
	scene._place_pilot(bolt + Vector3(0, 0, 20), Vector3(0, 0, -1))
	scene.fast_forward(1)
	var aim: Vector3 = (bolt - scene.pilot.global_transform.origin).normalized()
	var anchors: Array = scene.course.anchors()
	var a1: Dictionary = scene.rope_input.step(scene.pilot, anchors, aim, true, DT)
	assert_bool(a1.get("attached", false)).is_true()
	var len0: float = scene.rope_input.get_rope().get_rope_length()
	scene.rope_input.step(scene.pilot, anchors, aim, true, DT, false, true, false, false, -1.0)
	var len1: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len1).override_failure_message("recoger debe acortar").is_less(len0)
	scene.rope_input.step(scene.pilot, anchors, aim, true, DT, false, true, false, false, 1.0)
	var len2: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len2).override_failure_message("alargar debe alargar").is_greater(len1)
	scene.free()

func test_hint_hides_on_move() -> void:
	var scene = _scene()
	assert_bool(scene.hud._hints.visible).is_true()
	scene.hud.tick_hints(DT, true)
	assert_bool(scene.hud._hints.visible).is_false()
	scene.free()
