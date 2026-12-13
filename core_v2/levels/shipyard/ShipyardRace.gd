extends Spatial

# FD-326 F0 — ShipyardRace: pista jugable del Astillero orbital (zona 1, andamiaje en
# zero-G). Punto de entrada del greybox; se abre directo desde Experimentos.
#
# Flujo: carga el JSON de pista (ShipyardTrack) → greybox (ShipyardGreybox) →
# presentación de aros/peligro (ShipyardRingCourse) → carrera con aros ordenados y
# respawn en el último aro (ArkRunRaceController, extendido) → HUD mínimo.
#
# Reutiliza, no reimplementa: SpinRealPhysicsV2/SPIN_REAL del pilot, SpinRopeInputV2 +
# SpinRopeSwingV2 (solo anclajes `shipyard_bolt`), ArkRunThrusterInput y
# SpinRealCameraController (3ra persona natural). Determinismo: física en
# `_physics_process` a dt fijo; peligros y presentación solo función de t_sim
# acumulado (nunca reloj de pared ni randf()).

const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const GreyboxScript = preload("res://core_v2/levels/shipyard/ShipyardGreybox.gd")
const CourseScript = preload("res://core_v2/levels/shipyard/ShipyardRingCourse.gd")
const HudScript = preload("res://core_v2/levels/shipyard/ShipyardHud.gd")
const RaceScript = preload("res://core_v2/levels/ark_run/ArkRunRaceController.gd")
const ThrusterScript = preload("res://core_v2/levels/ark_run/ArkRunThrusterInput.gd")
const RopeInputScript = preload("res://core_v2/player/traversal/SpinRopeInputV2.gd")
const CameraScript = preload("res://core_v2/camera/SpinRealCameraController.gd")
const GravityModes = preload("res://core_v2/systems/GravityModes.gd")
const InputDataV2 = preload("res://core_v2/input/InputDataV2.gd")
const DeterminismScenarioScript = preload("res://core_v2/levels/shipyard/ShipyardDeterminismScenario.gd")

const FIXED_DT := 1.0 / 60.0
const RESPAWN_COOLDOWN := 0.6      # segundos de invulnerabilidad post-respawn
const HUD_INTERVAL := 0.1
# Radio de la pista: salir de acá es KillZone (respawn). El greybox mide ~410 m.
const VOID_RADIUS := 340.0

export(String) var track_path := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"

var track: Dictionary = {}
var errors: Array = []
var ring_index := 0
var t_sim := 0.0
var respawns := 0

var racing := false
var pilot = null
var race = null
var course = null
var rope_input = null
var thruster = null
var camera = null
var hud = null
var _tick := 0
var _cooldown := 0.0
var _prev_gravity_mode := -1
var _gravity_forced := false
var _saved_shoulder_suppressed := false
# F1: esquema táctil race_touch y estado previo de MobileUIManager para restaurar al salir.
var _saved_spin_controls_active := false
var _saved_race_touch := false
var _hud_accum := 0.0
var _hazard_states: Dictionary = {}
var _rope_prev_pressed := false

func _ready() -> void:
	process_priority = 100
	race = get_node_or_null("ArkRunRaceController")
	if race == null:
		race = RaceScript.new()
		race.name = "ArkRunRaceController"
		add_child(race)
	pilot = get_node_or_null("Pilot")
	var loaded: Dictionary = TrackScript.load_file(track_path)
	track = loaded["track"]
	errors = loaded["errors"]
	if not errors.empty():
		printerr("[ShipyardRace] pista inválida (%s): %s" % [track_path, str(errors)])
	_build_world()
	_build_pilot_modules()
	_apply_control_flags()
	race.set_rings(_race_rings())
	reset_to_start()

# --- Construcción ---

func _build_world() -> void:
	var greybox = GreyboxScript.new()
	greybox.name = "Greybox"
	add_child(greybox)
	greybox.build(track)
	# Iluminación de greybox (F3 trae sol + focos horneados): una luz sobre la pista para
	# que el andamio y los pernos se lean en el vacío.
	var lamp := OmniLight.new()
	lamp.name = "GreyboxLamp"
	lamp.light_energy = 4.0
	lamp.omni_range = 420.0
	lamp.omni_attenuation = 0.4
	lamp.shadow_enabled = false
	# Sobre la ruta, del lado de donde miran las capturas (sur) para iluminar la cara
	# cercana del andamio en vez de dejarlo a contraluz.
	lamp.transform.origin = Vector3(0, 40, 40)
	add_child(lamp)
	var env := get_node_or_null("WorldEnvironment")
	if env != null and env.environment != null:
		env.environment.ambient_light_energy = 1.6
	course = CourseScript.new()
	course.name = "RingCourse"
	add_child(course)
	course.build(track)
	course.connect("lethal_contact", self, "_on_lethal_contact")
	hud = HudScript.new()
	hud.name = "ShipyardHud"
	add_child(hud)

func _build_pilot_modules() -> void:
	if pilot == null:
		return
	pilot.set_spin_real_enabled(true)
	# Sin rotación ni empuje axial en la pista: `spin_omega = 0` deja sólo vuelo libre
	# recto y el up de la pista. La gravedad global se aparta para que el pilot no pase
	# al controlador ZERO_G legacy (SPIN_REAL es opt-in del propio pilot).
	var physics = pilot.get_spin_physics()
	if physics != null:
		physics.spin_omega = 0.0
		physics.a_axial = 0.0
	_force_gravity_mode()
	thruster = ThrusterScript.new()
	thruster.name = "ArkRunThrusterInput"
	add_child(thruster)
	thruster.keyboard_thruster_scancode = KEY_SHIFT
	rope_input = RopeInputScript.new()
	rope_input.name = "ShipyardRopeInput"
	add_child(rope_input)
	rope_input.set_pilot(pilot)
	rope_input.max_range = 60.0
	rope_input.cone_deg = 26.0
	rope_input.get_rope().max_len = 70.0
	rope_input.set_physics_process(false)
	camera = CameraScript.new()
	camera.name = "ShipyardCamera"
	camera.enable_25d_override = false
	add_child(camera)

# FD-325: los gatillos son gameplay (cuerda/propulsor) y los hombros no abren slots en carrera.
# F1: al entrar se activa el esquema táctil de carrera (RESTART incluido); se repone al salir.
func _apply_control_flags() -> void:
	var suit_os = get_node_or_null("/root/SuitOS")
	if suit_os != null:
		_saved_shoulder_suppressed = bool(suit_os.shoulder_slots_suppressed)
		suit_os.triggers_reserved_for_gameplay = true
		suit_os.shoulder_slots_suppressed = true
	var mobile_ui = get_node_or_null("/root/MobileUIManager")
	if mobile_ui != null and mobile_ui.has_method("set_spin_controls_active"):
		_saved_spin_controls_active = mobile_ui.is_spin_controls_active() \
			if mobile_ui.has_method("is_spin_controls_active") else false
		_saved_race_touch = mobile_ui.is_race_touch_layout() \
			if mobile_ui.has_method("is_race_touch_layout") else false
		mobile_ui.set_spin_controls_active(true, "race_touch")

func _force_gravity_mode() -> void:
	var world = get_node_or_null("/root/GravityWorld")
	if world == null:
		return
	if not _gravity_forced:
		_prev_gravity_mode = int(world.get_current_gravity_mode())
		_gravity_forced = true
	world.set_gravity_mode(GravityModes.Mode.SPIN_REAL)

func _exit_tree() -> void:
	var suit_os = get_node_or_null("/root/SuitOS")
	if suit_os != null:
		suit_os.shoulder_slots_suppressed = _saved_shoulder_suppressed
	var mobile_ui = get_node_or_null("/root/MobileUIManager")
	if mobile_ui != null and mobile_ui.has_method("set_spin_controls_active"):
		var previous_layout: String = "race_touch" if _saved_race_touch else "default"
		mobile_ui.set_spin_controls_active(_saved_spin_controls_active, previous_layout)
	var world = get_node_or_null("/root/GravityWorld")
	if world != null and _gravity_forced and _prev_gravity_mode >= 0:
		world.set_gravity_mode(_prev_gravity_mode)

# Aros como los consume el controlador de carrera: ordenados, con radio de paso.
func _race_rings() -> Array:
	var rings: Array = []
	for ring in track["rings"]:
		rings.append({"index": int(ring["index"]), "position": ring["position"],
			"radius": float(ring["radius"])})
	return rings

# --- Estado de la pista ---

func reset_to_start() -> void:
	# Convención del proyecto (+Z = back): el prefijo del rig carga 180° en Y; los controladores
	# SPIN_REAL (Ark Run) lo dejan en identidad. Sin él la cámara 3ra persona mira hacia atrás.
	if pilot != null and "camera_basis_prefix" in pilot:
		pilot.camera_basis_prefix = Basis.IDENTITY
	_tick = 0
	t_sim = 0.0
	ring_index = 0
	respawns = 0
	_cooldown = 0.0
	racing = false
	race.reset_for_track()
	race.set_rings(_race_rings())
	_place_pilot(track["spawn"]["position"], track["spawn"]["forward"])
	if rope_input != null:
		rope_input.step(pilot, [], Vector3.FORWARD, false, FIXED_DT)
	course.hide_next()
	course.refresh(-1, 0.0, track["hazards"])
	_hazard_states = race.poll_hazards(track["hazards"], 0.0)

# Motor de la simulación: llamar con dt fijo. Lo usa `_physics_process` y los tests.
func tick(dt: float) -> void:
	if pilot == null or not is_instance_valid(pilot):
		return
	dt = max(dt, 0.0)
	_tick += 1
	t_sim += dt
	_cooldown = max(0.0, _cooldown - dt)
	var input: InputDataV2 = _read_input()
	rope_input.touch_toggle_mode = _touch_active()
	# 1) Input → cuerda y propulsor escriben solo velocidad; el pilot integra en su paso.
	var anchors: Array = course.anchors()
	var aim: Vector3 = _rope_aim_dir()
	rope_input.step(pilot, anchors, aim, Input.is_action_pressed("rope_grapple"), dt,
		false, _rope_prev_pressed, Input.is_action_pressed("jump"), rope_input.touch_toggle_mode)
	_rope_prev_pressed = Input.is_action_pressed("rope_grapple")
	thruster.apply_input(pilot.get_spin_physics(), dt, input.move_vec, _heading_basis(),
		pilot.get_sim_up())
	pilot.step(dt, input)
	if not racing:
		racing = true
		race.start_run()
	# 2) Aros: avance en orden; pasar el último cierra la carrera.
	var pos: Vector3 = pilot.global_transform.origin
	if not race.finished:
		race.observe_rings(pos, pilot.global_transform.basis, dt)
		ring_index = int(race.last_ring_index)
	# 3) Peligros cíclicos (función de t_sim) y respawn al tocar plasma o salir de la pista.
	_hazard_states = race.poll_hazards(track["hazards"], t_sim)
	if not race.finished and _cooldown <= 0.0 and _inside_lethal_or_void(pos):
		_respawn()
	# 4) Presentación: aros, línea al siguiente, peligro, cámara y HUD.
	course.refresh(ring_index, t_sim, track["hazards"])
	var next = race.next_ring()
	if next != null:
		course.update_next(next["position"], pos)
	else:
		course.hide_next()
	camera.apply_to_pilot(pilot, 1.0e6, dt)
	_hud_accum += dt
	if _hud_accum >= HUD_INTERVAL:
		_hud_accum = 0.0
		hud.refresh(_hud_data())
	_poll_restart()

# F1: el flanco de reinicio se registra ya en el evento de input (aunque el árbol esté
# pausado), no sólo al tickear: `InputProviderV2.get_input()` consume el polling de acción.
func _input(_event: InputEvent) -> void:
	if Input.is_action_just_pressed("restart_total") \
			or Input.is_action_just_pressed("restart_last_ring"):
		if pilot != null and is_instance_valid(pilot) and pilot.get("input_provider") != null \
				and pilot.input_provider.has_method("get_input"):
			pilot.input_provider.get_input()

func _physics_process(dt: float) -> void:
	tick(dt)

# Peligro letal = plasma quemando (función de t_sim) o salir del volumen de la pista.
func _inside_lethal_or_void(pos: Vector3) -> bool:
	for hazard in track["hazards"]:
		if String(hazard["type"]) != "cyclic":
			continue
		if String(_hazard_states.get(String(hazard["id"]), "vent")) != "fire":
			continue
		if pos.distance_to(hazard["center"]) <= float(hazard["radius"]) + 0.4:
			return true
	var last: Vector3 = track["rings"][track["rings"].size() - 1]["position"]
	return pos.distance_to(last) > VOID_RADIUS

func _on_lethal_contact(hazard_id: String) -> void:
	if racing and not race.finished and _cooldown <= 0.0:
		_respawn()

# Respawn instantáneo en el último aro con velocidad cero: el cronómetro sigue (el
# castigo es el tiempo perdido). Sin recargar la escena.
func _respawn() -> void:
	var target: Dictionary = race.request_respawn(track["spawn"]["position"])
	_place_pilot(target["position"], _forward_from(target["position"]))
	respawns += 1
	race.respawn_count = respawns
	_cooldown = RESPAWN_COOLDOWN

func _forward_from(pos: Vector3) -> Vector3:
	var next = race.next_ring()
	if next != null:
		var dir: Vector3 = next["position"] - pos
		if dir.length_squared() > 1e-6:
			return dir.normalized()
	return track["spawn"]["forward"]

func _place_pilot(pos: Vector3, forward: Vector3) -> void:
	if pilot == null:
		return
	var up: Vector3 = track["player_up"]
	var fwd: Vector3 = forward - up * forward.dot(up)
	if fwd.length_squared() < 1e-6:
		fwd = Vector3(0, 0, -1)
	fwd = fwd.normalized()
	var right: Vector3 = fwd.cross(up).normalized()
	pilot.global_transform = Transform(Basis(right, up, -fwd), pos)
	_face_camera(fwd)
	pilot.velocity = Vector3.ZERO
	pilot.set_sim_up(up)
	if "movement_logic" in pilot and is_instance_valid(pilot.movement_logic):
		pilot.movement_logic.horizontal_velocity = Vector3.ZERO
		pilot.movement_logic.wish_direction = Vector3.ZERO
	if "jump_logic" in pilot and is_instance_valid(pilot.jump_logic):
		pilot.jump_logic.set_internal_velocity(0.0)
	var physics = pilot.get_spin_physics() if pilot.has_method("get_spin_physics") else null
	if physics != null:
		physics._was_grounded = false
		physics._slide_active = false
		physics._tumble_timer = 0.0
		physics.spin_thruster_dv_remaining = physics.spin_thruster_dv_max

# Apunta la cámara 3ra persona hacia la marcha. El CameraRig lo gobierna PlayerControllerV2
# desde su `yaw`/`pitch` (prefijo identidad en SPIN_REAL), así que se escribe el yaw del
# controlador, no el transform del rig (que se reconstruye cada tick).
func _face_camera(forward: Vector3) -> void:
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length_squared() < 1e-6:
		return
	# Con el prefijo identidad, la mirada es Rotation(Y, yaw) * (0,0,-1) = (-sin, 0, -cos).
	var yaw_value: float = atan2(-flat.x, -flat.z)
	if "yaw" in pilot:
		pilot.yaw = yaw_value
	var yaw_node = pilot.get_node_or_null("CameraRig/Yaw")
	if yaw_node is Spatial:
		(yaw_node as Spatial).rotation.y = yaw_value

# --- Input (solo intents; jamás velocidad ni transform) ---

# Input del frame desde la fuente oficial del pilot (espeja gamepad/teclado/touch; en
# tests se sustituye por InputDataV2 neutro). Siempre en el tick de física.
func _read_input():
	if pilot != null and is_instance_valid(pilot) and pilot.get("input_provider") != null:
		return pilot.input_provider.get_input()
	var input := InputDataV2.new()
	input.move_vec = Vector2(
		Input.get_action_strength("move_right") - Input.get_action_strength("move_left"),
		Input.get_action_strength("move_back") - Input.get_action_strength("move_forward"))
	input.jump = Input.is_action_pressed("jump")
	input.sprint = Input.is_action_pressed("run")
	return input

# Rayo CENTRAL de la cámara (1:1 con el crosshair), como en Ark Run: el anclaje elegido
# es el que señala la mirilla. Sin cámara, el forward del pilot.
func _rope_aim_dir() -> Vector3:
	var forward: Vector3 = Vector3.ZERO
	var camera_node = _pilot_camera()
	if camera_node != null:
		# +Z es BACK en el proyecto: la mirada es el eje +Z de la cámara.
		forward = camera_node.global_transform.basis.z
	elif pilot != null:
		forward = pilot.global_transform.basis.z
	return forward.normalized() if forward.length_squared() > 1e-6 else Vector3.FORWARD

# La cámara del pilot vive dentro del CameraRig. Se resuelve por tick (el CameraRig
# está en el camino caliente y un cache fuera del render queda con transform viejo).
func _pilot_camera() -> Camera:
	if pilot == null:
		return null
	return pilot.find_node("Camera", true, false) as Camera

# Touch (F1): la cuerda es toggle para un dedo. Se lee del proveedor si expone el
# dispositivo activo (FD-325 §4); sin él, hold como mando/teclado.
func _touch_active() -> bool:
	if pilot == null or not is_instance_valid(pilot):
		return false
	var provider = pilot.get("input_provider")
	if provider != null and provider.has_method("get_active_input_device"):
		return String(provider.get_active_input_device()) == "touch"
	return false

# Basis de rumbo para el propulsor: up de la pista y forward del pilot.
func _heading_basis() -> Basis:
	var up: Vector3 = track["player_up"]
	var forward: Vector3 = -pilot.global_transform.basis.z
	forward -= up * forward.dot(up)
	if forward.length_squared() < 1e-6:
		forward = track["spawn"]["forward"]
	forward = forward.normalized()
	return Basis(forward.cross(up).normalized(), up, -forward)

# --- HUD ---

func _hud_data() -> Dictionary:
	var dv_ratio := 0.0
	var physics = pilot.get_spin_physics() if pilot != null and pilot.has_method("get_spin_physics") else null
	if physics != null and float(physics.spin_thruster_dv_max) > 0.0:
		dv_ratio = float(physics.spin_thruster_dv_remaining) / float(physics.spin_thruster_dv_max)
	var hazard: String = String(_hazard_states.get(String(track["hazards"][0]["id"]), "vent")) \
		if not track["hazards"].empty() else "vent"
	var finished: bool = race != null and race.finished
	# Aro mostrado: 0 = salida (aun no el 1); 1..N el pendiente; N al terminar (todos hechos).
	var shown_ring: int = track["rings"].size() if finished else ring_index + 1
	return {"race": race, "ring_index": shown_ring, "ring_total": track["rings"].size(),
		"hazard_state": hazard, "dv_ratio": dv_ratio, "finished": finished}

# --- Consultas para tests y telemetría ---

# --- Captura / inspección (OYS, tests y perfiles) ---

# Avanza `steps` ticks fijos sin depender del frame (presentación y estado).
func fast_forward(steps: int) -> void:
	for _i in range(max(steps, 0)):
		tick(FIXED_DT)

# Hasta que el plasma esté quemando (o `max_steps`), a dt fijo. Para capturas y tests.
func advance_until_fire(hazard_id: String, max_steps: int = 600) -> bool:
	for _i in range(max_steps):
		if hazard_state(hazard_id) == "fire":
			return true
		tick(FIXED_DT)
	return hazard_state(hazard_id) == "fire"

# Fuerza un refresco de HUD con el estado actual (tests y capturas; no toca gameplay).
func refresh_hud_now() -> void:
	hud.refresh(_hud_data())

# Reinicia y deja el pilot en el aro indicado, con ese aro como último alcanzado
# (capturas y tests). El siguiente aro queda enfrente.
func jump_to_ring(index: int) -> void:
	reset_to_start()
	racing = true
	race.start_run()
	var idx: int = clamp(index, 0, track["rings"].size() - 1)
	race.last_ring_index = idx
	ring_index = idx
	var ring: Dictionary = track["rings"][idx]
	_place_pilot(ring["position"], ring["forward"])

# Destacado de vista: coloca (o actualiza) una cámara de debug que mira desde `eye` hacia
# `target`, para capturas de pista (OYS/tests). La cámara del pilot la retoma el gameplay
# al volver a rotar el mouse; aquí solo se captura la pista.
func _place_debug_camera(eye: Array, target: Array) -> void:
	var cam: Camera = get_node_or_null("DebugCamera") as Camera
	if cam == null:
		cam = Camera.new()
		cam.name = "DebugCamera"
		cam.fov = 70.0
		cam.far = 4000.0
		add_child(cam)
	var e := Vector3(eye[0], eye[1], eye[2])
	var t := Vector3(target[0], target[1], target[2])
	cam.global_transform = Transform(Basis.IDENTITY, e).looking_at(t, Vector3.UP)
	# El camera.enable() del pilot corre al final del primer frame y re-activa su cámara:
	# reasumir diferido para que la captura use la vista de debug.
	cam.transform = cam.global_transform
	cam.call_deferred("make_current")

func get_error_list() -> Array:
	return errors.duplicate()

func ring_total() -> int:
	return track["rings"].size()

func hazard_state(hazard_id: String) -> String:
	return String(_hazard_states.get(hazard_id, ""))

func physics_tick_count() -> int:
	return _tick

# F1: reinicios como flanco del proveedor de input (no polling de teclas): una pulsación de
# `restart_last_ring` (Backspace/L1/RESTART táctil) = un respawn en el último aro (mismo de F0,
# con cooldown); `restart_total` (F5/R1) = reinicio completo desde la salida. El flanco lo
# consume el proveedor una sola vez, así una lectura extra de HUD/UI no duplica el reinicio.
func _poll_restart() -> void:
	var intent: String = _take_restart_intent()
	if intent == "total":
		reset_to_start()
	elif intent == "last_ring":
		_begin_race_if_needed()
		_respawn()

func _begin_race_if_needed() -> void:
	if not racing:
		racing = true
		race.start_run()

func _take_restart_intent() -> String:
	if pilot != null and is_instance_valid(pilot) and pilot.get("input_provider") != null \
			and pilot.input_provider.has_method("take_restart_intent"):
		return String(pilot.input_provider.take_restart_intent())
	return ""

func run_determinism_scenario(tick_count: int = 240) -> Dictionary:
	return DeterminismScenarioScript.run(self, tick_count)

