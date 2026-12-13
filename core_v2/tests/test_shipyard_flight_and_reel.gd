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

func test_a_strafes_lateral_without_turning_pilot_or_camera() -> void:
	var scene = _scene()
	yield(get_tree(), "physics_frame")
	yield(get_tree(), "physics_frame")
	var cm = scene.pilot.get_node("ControllerManager")
	assert_int(cm.current_mode).override_failure_message("debe estar en ZERO_G").is_equal(cm.Mode.ZERO_GRAVITY)
	var cam: Camera = scene.pilot.find_node("Camera", true, false)
	var yaw0: float = scene.pilot.yaw
	var cam_fwd0: Vector3 = -cam.global_transform.basis.z
	var pos0: Vector3 = scene.pilot.global_transform.origin
	Input.action_press("move_left")
	for _i in range(60):
		yield(get_tree(), "physics_frame")
	Input.action_release("move_left")
	var displaced: Vector3 = scene.pilot.global_transform.origin - pos0
	# 1) Se DESPLAZA (no se queda girando en el lugar).
	assert_float(displaced.length()).override_failure_message(
		"A debe desplazar al pilot (no sólo girar)").is_greater(0.8)
	# 2) El desplazamiento es LATERAL (perpendicular a la mirada de cámara), no hacia adelante.
	var fwd_h := Vector3(cam_fwd0.x, 0.0, cam_fwd0.z).normalized()
	var lateral_frac: float = abs(Vector3(displaced.x, 0.0, displaced.z).normalized().dot(fwd_h)) if displaced.length() > 0.01 else 1.0
	assert_float(lateral_frac).override_failure_message("A debe ser strafe lateral, no forward").is_less(0.35)
	# 3) NI el pilot NI la cámara giran.
	assert_float(scene.pilot.yaw - yaw0).override_failure_message("A no debe cambiar el yaw del pilot").is_equal_approx(0.0, 0.02)
	assert_float(cam_fwd0.angle_to(-cam.global_transform.basis.z)).override_failure_message(
		"A no debe girar la cámara").is_less(0.02)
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

func _wheel(button: int, pressed: bool) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = pressed
	ev.factor = 1.0
	return ev

# Rueda por el CAMINO REAL del handler `_input` (InputEventMouseButton de rueda), no
# pasando `reel_dir` a mano: con la cuerda enganchada recoge/alarga y NO acumula zoom.
func test_wheel_reels_rope_through_real_events() -> void:
	var scene = _scene()
	for _i in range(4):
		yield(get_tree(), "physics_frame")
	var bolts := []
	for a in get_tree().get_nodes_in_group("shipyard_bolt"):
		bolts.append((a as Spatial).global_transform.origin)
	var bolt: Vector3 = bolts[0]
	scene._place_pilot(bolt + Vector3(0, 0, 30), Vector3(0, 0, -1))
	scene.fast_forward(1)
	var aim: Vector3 = (bolt - scene.pilot.global_transform.origin).normalized()
	# Enganchar y MANTENER el gancho (hold E).
	Input.action_press("rope_grapple")
	scene.rope_input.step(scene.pilot, scene.course.anchors(), aim, true, DT)
	scene._rope_prev_pressed = true
	assert_bool(scene.rope_input.is_attached()).is_true()
	var len0: float = scene.rope_input.get_rope().get_rope_length()
	# Rueda ARRIBA (BUTTON_WHEEL_UP=4) x3 por el handler real: recoge.
	for _i in range(3):
		scene._input(_wheel(BUTTON_WHEEL_UP, true))
		scene.tick(DT)
	var len1: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len1).override_failure_message("rueda arriba debe recoger").is_less(len0)
	# Rueda ABAJO (BUTTON_WHEEL_DOWN=5) x3: alarga.
	for _i in range(3):
		scene._input(_wheel(BUTTON_WHEEL_DOWN, true))
		scene.tick(DT)
	var len2: float = scene.rope_input.get_rope().get_rope_length()
	assert_float(len2).override_failure_message("rueda abajo debe alargar").is_greater(len1)
	# NO zoom con cuerda enganchada: el handler consume el evento y deja zoom en cero.
	var prov = scene.pilot.input_provider
	if prov != null:
		assert_float(float(prov.zoom_delta_accum)).override_failure_message(
			"rueda con cuerda no debe zoomear").is_equal_approx(0.0, 0.001)
	Input.action_release("rope_grapple")
	scene._rope_prev_pressed = false
	scene.free()

func test_hint_hides_on_move() -> void:
	var scene = _scene()
	assert_bool(scene.hud._hints.visible).is_true()
	scene.hud.tick_hints(DT, true)
	assert_bool(scene.hud._hints.visible).is_false()
	scene.free()

# Determinismo del reel: el notch acumulado en _input se consume UNA vez por tick (no en
# _input), así que la misma secuencia de notches por tick produce la misma longitud. Y
# _input NO llama get_input()/avanza replay (no hay doble lectura fuera del tick).
func test_reel_notch_is_consumed_once_per_tick_deterministically() -> void:
	var lengths := []
	for _run in range(2):
		var scene = _scene()
		for _i in range(3):
			yield(get_tree(), "physics_frame")
		var bolts := []
		for a in get_tree().get_nodes_in_group("shipyard_bolt"):
			bolts.append((a as Spatial).global_transform.origin)
		scene._place_pilot(bolts[0] + Vector3(0, 0, 30), Vector3(0, 0, -1))
		scene.fast_forward(1)
		var aim: Vector3 = (bolts[0] - scene.pilot.global_transform.origin).normalized()
		Input.action_press("rope_grapple")
		scene.rope_input.step(scene.pilot, scene.course.anchors(), aim, true, DT)
		scene._rope_prev_pressed = true
		# Dos notches "recoger" y un tick: se consumen como reel_dir=-1 (el clamp interno)
		# en el MISMO tick; el siguiente tick sin notch no recoge más.
		scene._input(_wheel(BUTTON_WHEEL_UP, true))
		scene._input(_wheel(BUTTON_WHEEL_UP, true))
		assert_int(int(scene._reel_notch)).is_equal(-2)  # acumulado, NO consumido en _input
		scene.tick(DT)
		assert_float(scene._reel_notch).is_equal(0.0)    # consumido exactamente en el tick
		lengths.append(stepify(scene.rope_input.get_rope().get_rope_length(), 0.0001))
		Input.action_release("rope_grapple")
		scene._rope_prev_pressed = false
		scene.free()
	# Igual entrada => igual longitud (determinista).
	assert_float(lengths[0]).is_equal(lengths[1])

# Orden real de _input en Godot 3: el Pilot (hijo) recibe el evento ANTES que la escena
# (raíz). Se simula llamando pilot._input(ev) y luego scene._input(ev). El zoom no queda
# colgado (la escena lo deja en 0 y consume) y la cuerda recoge.
func test_wheel_event_pilot_first_still_reels_without_zoom() -> void:
	var scene = _scene()
	scene.fast_forward(1)
	var bolts := []
	for a in get_tree().get_nodes_in_group("shipyard_bolt"):
		bolts.append((a as Spatial).global_transform.origin)
	scene._place_pilot(bolts[0] + Vector3(0, 0, 30), Vector3(0, 0, -1))
	scene.fast_forward(1)
	var aim: Vector3 = (bolts[0] - scene.pilot.global_transform.origin).normalized()
	Input.action_press("rope_grapple")
	scene.rope_input.step(scene.pilot, scene.course.anchors(), aim, true, DT)
	scene._rope_prev_pressed = true
	assert_bool(scene.rope_input.is_attached()).is_true()
	var prov = scene.pilot.input_provider
	var len0: float = scene.rope_input.get_rope().get_rope_length()
	var ev := _wheel(BUTTON_WHEEL_UP, true)
	scene.pilot._input(ev)   # hijo primero (puede acumular zoom)
	scene._input(ev)         # raíz después: acumula reel y deja zoom 0
	scene.tick(DT)
	assert_float(float(prov.zoom_delta_accum)).override_failure_message(
		"el zoom debe quedar en 0 aunque el Pilot procese primero").is_equal_approx(0.0, 0.001)
	assert_float(scene.rope_input.get_rope().get_rope_length()).override_failure_message(
		"la rueda debe recoger aun con el Pilot primero").is_less(len0)
	Input.action_release("rope_grapple")
	scene._rope_prev_pressed = false
	scene.free()

# Variante por el pipeline de eventos de Godot (Input.parse_input_event). En el runner
# headless de GdUnit este despacho a _input NO se garantiza (se documenta): el test valida
# que, tras empujar el evento y dejar correr un frame, el zoom NO queda colgado y la cuerda
# no se alarga (recoge o queda igual). La funcionalidad exacta se cubre con el handler directo.
func test_wheel_via_parse_input_event_does_not_leave_zoom() -> void:
	var scene = _scene()
	scene.fast_forward(1)
	var bolts := []
	for a in get_tree().get_nodes_in_group("shipyard_bolt"):
		bolts.append((a as Spatial).global_transform.origin)
	scene._place_pilot(bolts[0] + Vector3(0, 0, 30), Vector3(0, 0, -1))
	scene.fast_forward(1)
	var aim: Vector3 = (bolts[0] - scene.pilot.global_transform.origin).normalized()
	Input.action_press("rope_grapple")
	scene.rope_input.step(scene.pilot, scene.course.anchors(), aim, true, DT)
	scene._rope_prev_pressed = true
	var prov = scene.pilot.input_provider
	var len0: float = scene.rope_input.get_rope().get_rope_length()
	Input.parse_input_event(_wheel(BUTTON_WHEEL_UP, true))
	Input.parse_input_event(_wheel(BUTTON_WHEEL_UP, false))
	yield(get_tree(), "idle_frame")
	yield(get_tree(), "physics_frame")
	assert_float(float(prov.zoom_delta_accum)).override_failure_message(
		"rueda con cuerda no debe dejar zoom").is_equal_approx(0.0, 0.001)
	assert_float(scene.rope_input.get_rope().get_rope_length()).is_less_equal(len0)
	Input.action_release("rope_grapple")
	scene._rope_prev_pressed = false
	scene.free()
