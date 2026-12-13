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
const RopeSwingScript = preload("res://core_v2/player/traversal/SpinRopeSwingV2.gd")
const CameraScript = preload("res://core_v2/camera/SpinRealCameraController.gd")
const GravityModes = preload("res://core_v2/systems/GravityModes.gd")
const InputDataV2 = preload("res://core_v2/input/InputDataV2.gd")
const DeterminismScenarioScript = preload("res://core_v2/levels/shipyard/ShipyardDeterminismScenario.gd")
const ArtScript = preload("res://core_v2/levels/shipyard/ShipyardArt.gd")
const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")
const ResultsScript = preload("res://core_v2/ui/shipyard/ShipyardResults.gd")
const TRACK_SELECT_SCENE := "res://core_v2/ui/shipyard/TrackSelect.tscn"

signal race_recorded(summary)

const FIXED_DT := 1.0 / 60.0
# Zero-G como el controlador original: WASD empuja SIEMPRE (empuje suave continuo, sin
# boost ni Δv). Boost (Shift/Q/L2) añade un empuje fuerte que consume el Δv del traje; el
# Δv se recupera al cruzar cada aro (refuerza el loop de la pista y nunca deja a Elías
# varado: el empuje base no depende del Δv).
const RESPAWN_COOLDOWN := 0.6      # segundos de invulnerabilidad post-respawn
const HUD_INTERVAL := 0.1
# Radio de la pista: salir de acá es KillZone (respawn). El greybox mide ~410 m.
const VOID_RADIUS := 340.0

export(String) var track_path := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"
# F2: traje de la partida (perillas de cuerda/propulsor/control) y ruta de los récords.
# Vacíos = default (traje estándar) y `user://shipyard_records.json`. La selección de
# pistas inyecta el traje elegido antes de instanciar la escena.
export(String) var suit_id := "standard"
export(String) var records_path := ""
# Los tests deterministas/tests de presentación lo apagan: sin lectura ni escritura de
# `user://` el estado no depende de récords previos (el golden hash es reproducible).
export(bool) var persist_records := true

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
var art = null
var results = null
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
var _records = null
var _suit = null
var _record_submitted := false

func _ready() -> void:
	add_to_group("no_suitos_hud")
	process_priority = 100
	race = get_node_or_null("ArkRunRaceController")
	if race == null:
		race = RaceScript.new()
		race.name = "ArkRunRaceController"
		add_child(race)
	pilot = get_node_or_null("Pilot")
	# F2: la selección de pistas inyecta el track y el traje por `SceneManager._transition_params`.
	# Sólo pisa los valores si la escena no los trae ya fijados (tests/editores).
	var scene_manager = get_node_or_null("/root/SceneManager")
	if scene_manager != null and "_transition_params" in scene_manager:
		var params: Dictionary = scene_manager._transition_params
		if suit_id == "standard" and params.has("suit_id"):
			suit_id = String(params["suit_id"])
		if params.has("track_path") and String(params["track_path"]) != "":
			track_path = String(params["track_path"])
	var loaded: Dictionary = TrackScript.load_file(track_path)
	track = loaded["track"]
	errors = loaded["errors"]
	if not errors.empty():
		printerr("[ShipyardRace] pista inválida (%s): %s" % [track_path, str(errors)])
	_build_world()
	_build_pilot_modules()
	_apply_control_flags()
	race.set_rings(_race_rings())
	_load_best_ghost()
	reset_to_start()

# --- Construcción ---

func _build_world() -> void:
	var greybox = GreyboxScript.new()
	greybox.name = "Greybox"
	add_child(greybox)
	greybox.build(track)
	# FD-326 F3: el arte (kit industrial horneado + pernos de kit + cielo) reemplaza la
	# luz de greybox. Sin luces dinámicas extra: sol direccional de la escena + emisión
	# horneada de focos/paneles. El greybox de colisión y los `shipyard_bolt` no cambian.
	art = ArtScript.new()
	art.name = "ShipyardArt"
	add_child(art)
	art.build(track)
	# El ambient/contraste de la pista lo fija ShipyardArt (_configure_sun): un solo dueño,
	# respetando el tier (LOW) y el fill del lado del planeta.
	course = CourseScript.new()
	course.name = "RingCourse"
	add_child(course)
	course.build(track)
	course.connect("lethal_contact", self, "_on_lethal_contact")
	hud = HudScript.new()
	hud.name = "ShipyardHud"
	add_child(hud)
	results = ResultsScript.new()
	results.name = "ShipyardResults"
	add_child(results)
	results.connect("retry_pressed", self, "_on_results_retry")
	results.connect("next_pressed", self, "_on_results_next")
	results.connect("menu_pressed", self, "_on_results_menu")

func _build_pilot_modules() -> void:
	if pilot == null:
		return
	pilot.set_spin_real_enabled(true)
	# Feel Zero-G ORIGINAL: la pista corre en modo ZERO_G, así `pilot.step` delega en
	# `ZeroGravityController.step_zero_g` (mismo mapeo que el ZeroG original: W/S avanza-
	# retrocede, A/D strafe relativo a cámara, mouse mira, J/K roll, Espacio/Ctrl subir/
	# bajar). Reusamos ese camino, no lo reimplementamos.
	_force_gravity_mode()
	_sync_controller_mode()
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
	_apply_suit()
	camera = CameraScript.new()
	camera.name = "ShipyardCamera"
	camera.enable_25d_override = false
	add_child(camera)

# FD-326 F2 — aplica las perillas del traje a los sistemas YA existentes (no crea uno
# nuevo): cuerda (longitud/rebobinado), propulsor (Δv total y respuesta por tick = control
# aéreo). `push_received`/`mass` quedan expuestos para los peligros de empuje de F4
# (`apply_push`), que hoy no existen en la pista 1.
func _apply_suit() -> void:
	_suit = SuitScript.load_suit(suit_id)
	if _suit == null:
		return
	if rope_input != null:
		rope_input.get_rope().max_len = float(_suit.rope_max_len)
		# El alcance de adquisición sigue al traje: `attach()` recorta la longitud a
		# `max_len`, pero sólo se puede enganchar dentro de `max_range`. Si `max_range`
		# quedara fijo en 60, la cuerda larga del Ingeniero/Pesado nunca se usaría y el
		# Ágil agarraría anclajes más lejos de lo que su cuerda permite (snap a 56).
		rope_input.max_range = float(_suit.rope_max_len)
		rope_input.reel_speed = float(_suit.rope_reel_speed)
		rope_input.reel_accel = float(_suit.rope_reel_accel)
	var physics = pilot.get_spin_physics() if pilot != null and pilot.has_method("get_spin_physics") else null
	if physics != null:
		physics.spin_thruster_dv_max = float(_suit.thruster_dv_max)
		physics.spin_thruster_rate_scale = float(_suit.air_control)
		physics.spin_thruster_dv_remaining = physics.spin_thruster_dv_max

# Escala del empuje externo (viento/barridos) para el traje: `push_received` < 1 resiste.
# Hook listo para F4; sin peligros de empuje en la pista 1 no se llama todavía.
# Entrada de vuelo: el movimiento lo resuelve ZeroGravityController.step_zero_g (mapeo del
# ZeroG original). Acá sólo se anula `interact` (clic derecho = únicamente gancho).
func _apply_flight_input(_dt: float, input: InputDataV2) -> void:
	# En ZERO_G el movimiento lo resuelve step_zero_g (WASD strafe + mouse + J/K + Space/
	# Ctrl). Acá sólo: clic derecho = únicamente gancho (interact anulado durante la carrera).
	if input != null:
		input.interact = false
		input.interact_held = false

func apply_push(accel: Vector3) -> void:
	if _suit == null or accel.length_squared() <= 0.0:
		return
	var physics = pilot.get_spin_physics() if pilot != null and pilot.has_method("get_spin_physics") else null
	if physics != null:
		physics.add_spin_external_accel(accel * float(_suit.push_received))

# --- Récords locales (F2) ---

func _load_records():
	if _records == null:
		_records = RecordsScript.new(records_path if records_path != "" else RecordsScript.DEFAULT_PATH)
	return _records

# Carga el fantasma del mejor intento persistido para la pista actual y siembra el mejor
# tiempo del controlador (para que el HUD muestre el récord real hasta que se supere).
func _load_best_ghost() -> void:
	if not persist_records:
		return
	var records = _load_records()
	if records == null or race == null:
		return
	var track_id := String(track.get("id", ""))
	var best: float = records.best_time(track_id)
	if best < INF:
		race.best_time_sec = best
	var stored: Array = records.best_ghost(track_id)
	if stored.empty():
		return
	var samples: Array = RecordsScript.ghost_to_samples(stored)
	if not samples.empty():
		race.ghost_trace = samples.duplicate(true)

# Registra la corrida al cruzar la meta: mejor tiempo/medalla/fantasma persistidos por
# pista, con el traje grabado. Emite `race_recorded` con el resumen para los resultados.
func _on_race_finished() -> void:
	if _record_submitted:
		return
	_record_submitted = true
	if not persist_records:
		return
	var records = _load_records()
	if records == null or race == null:
		return
	var summary: Dictionary = records.submit_run(track, race.last_time_sec,
		race.ghost_trace, suit_id)
	records.save_to_disk()
	summary["medal_name"] = TrackScript.medal_display_name(String(summary.get("medal", TrackScript.MEDAL_NONE)))
	summary["suit_id"] = suit_id
	summary["track_id"] = String(track.get("id", ""))
	summary["track_title"] = String(track.get("title", ""))
	if results != null:
		results.show_result(summary, _has_next_track())
	emit_signal("race_recorded", summary)

# Siguiente pista jugable distinta de la actual (F2: ninguna, sólo existe la 1).
func _has_next_track() -> bool:
	var current_id := String(track.get("id", ""))
	for slot in TrackScript.catalog():
		if not bool(slot["playable"]) or String(slot["path"]) == track_path:
			continue
		var other: Dictionary = TrackScript.load_file(String(slot["path"]))["track"]
		if String(other.get("id", "")) != current_id:
			return true
	return false

# --- Resultados (F2) ---

func _on_results_retry() -> void:
	if results != null:
		results.hide_result()
	reset_to_start()

func _on_results_next() -> void:
	# F2: no hay pista siguiente; si la hubiera, se elegiría en la selección de pistas.
	_goto_track_select()

func _on_results_menu() -> void:
	_goto_track_select()

func _goto_track_select() -> void:
	var sm = get_node_or_null("/root/SceneManager")
	if sm != null and sm.has_method("goto_scene"):
		sm.goto_scene(TRACK_SELECT_SCENE, {"transition": "loading"})
	else:
		get_tree().change_scene(TRACK_SELECT_SCENE)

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
	world.set_gravity_mode(GravityModes.Mode.ZERO_G)

# Fuerza al ControllerManager del pilot a sincronizar con la gravedad (ZERO_G) tras el
# teleport: sin esto el modo se resuelve recién en el próximo tick y el primer input
# iría por SPIN_REAL (A/D giraría).
func _sync_controller_mode() -> void:
	if pilot == null:
		return
	var cm = pilot.get_node_or_null("ControllerManager")
	if cm != null and cm.has_method("sync_to_gravity_world"):
		cm.sync_to_gravity_world()

func _exit_tree() -> void:
	var suit_os = get_node_or_null("/root/SuitOS")
	if suit_os != null:
		suit_os.shoulder_slots_suppressed = _saved_shoulder_suppressed
	var mobile_ui = get_node_or_null("/root/MobileUIManager")
	if mobile_ui != null and mobile_ui.has_method("set_spin_controls_active"):
		# El layout se repone APARTE: set_spin_controls_active(active=false, layout) ignora
		# el layout (solo lo escribe con active=true), asi que pasar "default" al salir dejaba
		# _race_touch_layout=true y Ark Run heredaba el esquema de carrera. Primero el layout
		# explicito, despues el flag de activo.
		var previous_layout: String = "race_touch" if _saved_race_touch else "default"
		if mobile_ui.has_method("set_race_touch_layout"):
			mobile_ui.set_race_touch_layout(previous_layout)
		mobile_ui.set_spin_controls_active(_saved_spin_controls_active)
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
	_record_submitted = false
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
	# Con la pantalla de resultados abierta la pista queda congelada hasta retry/next/menu.
	if results != null and results.is_showing():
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
	var reel_dir: float = clamp(float(input.reel_dir), -3.0, 3.0)
	# En ZERO_G Espacio = subir (mapeo original), así que NO se usa para soltar la cuerda:
	# soltar el gancho (E/clic derecho/RT) ya la suelta. jump_pressed = false.
	# Gancho grabado (InputDataV2.rope_grapple): un replay con cuerda lo reproduce en vez de
	# leer Input en vivo, así no diverge.
	var grappled: bool = bool(input.rope_grapple)
	rope_input.step(pilot, anchors, aim, grappled, dt,
		false, _rope_prev_pressed, false, rope_input.touch_toggle_mode, reel_dir)
	_rope_prev_pressed = grappled
	# Resaltar el perno objetivo mientras no hay cuerda enganchada.
	if rope_input.is_attached():
		course.hide_bolt_target()
	else:
		course.set_bolt_target(RopeSwingScript.select_best_anchor(
			pilot.global_transform.origin, aim, anchors, rope_input.max_range, rope_input.cone_deg))
	_apply_flight_input(dt, input)
	pilot.step(dt, input)
	if not racing:
		racing = true
		race.start_run()
	# 2) Aros: avance en orden; pasar el último cierra la carrera.
	var pos: Vector3 = pilot.global_transform.origin
	if not race.finished:
		race.observe_rings(pos, pilot.global_transform.basis, dt)
		ring_index = int(race.last_ring_index)
		if race.finished:
			_on_race_finished()
	# 3) Peligros cíclicos (función de t_sim) y respawn al tocar plasma o salir de la pista.
	_hazard_states = race.poll_hazards(track["hazards"], t_sim)
	if not race.finished and _cooldown <= 0.0 and _inside_lethal_or_void(pos):
		_respawn()
	# 4) Presentación: aros, línea al siguiente, peligro, chispas, cámara y HUD.
	course.refresh(ring_index, t_sim, track["hazards"])
	if art != null:
		art.refresh(t_sim)
	var next = race.next_ring()
	if next != null:
		course.update_next(next["position"], pos)
	else:
		course.hide_next()
	camera.apply_to_pilot(pilot, 1.0e6, dt)
	# Fantasma del mejor intento persistido: se reproduce al ritmo del cronómetro vivo.
	if not race.finished and race.has_ghost_trace():
		race.update_ghost_visual(race.t_run)
	if hud.has_method("tick_hints"):
		hud.tick_hints(dt, input.move_vec.length_squared() > 0.01)
	_hud_accum += dt
	if _hud_accum >= HUD_INTERVAL:
		_hud_accum = 0.0
		hud.refresh(_hud_data())
	_poll_restart()

# Rueda CON cuerda enganchada = reel (grabado en InputDataV2.reel_dir vía el proveedor), y
# NO zoom. Corre en el nodo raíz (ShipyardRace). En Godot 3 el _input de un nodo hijo puede
# ejecutarse antes que el del padre; lo que garantiza "sin zoom" NO es el orden, sino que
# aquí se deja zoom_delta_accum en 0 y se marca el evento como handled (así el
# PlayerControllerV2 del Pilot no lo convierte en zoom). Sin cuerda, la rueda queda para zoom.
# Rueda CON cuerda enganchada = reel (y sin zoom). OJO con el orden: en Godot 3 el _input de
# un nodo hijo (el Pilot) puede ejecutarse ANTES que el de este nodo raíz; NO se asume
# "consumir antes". Lo que evita el zoom es dejar zoom_delta_accum = 0 y marcar el evento
# handled: aunque el Pilot ya haya acumulado zoom, este handler lo descarta en el mismo frame.
# La rueda NO marca el dispositivo (no debe pasar al jugador a touch). Sin cuerda, zoom.
func _input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton) or not event.pressed:
		return
	if not rope_input.is_attached():
		return
	var provider = pilot.input_provider if pilot != null and is_instance_valid(pilot) and pilot.get("input_provider") != null else null
	if InputMap.has_action("rope_reel_in") and event.is_action("rope_reel_in"):
		if provider != null and provider.has_method("add_rope_reel"):
			provider.add_rope_reel(-1.0)
		get_tree().set_input_as_handled()
	elif InputMap.has_action("rope_reel_out") and event.is_action("rope_reel_out"):
		if provider != null and provider.has_method("add_rope_reel"):
			provider.add_rope_reel(1.0)
		get_tree().set_input_as_handled()
	else:
		return
	if provider != null:
		provider.zoom_delta_accum = 0.0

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
	_sync_controller_mode()

# Apunta la cámara 3ra persona hacia la marcha. El CameraRig lo gobierna PlayerControllerV2
# desde su `yaw`/`pitch` (prefijo identidad en SPIN_REAL), así que se escribe el yaw del
# controlador, no el transform del rig (que se reconstruye cada tick).
# Orienta la vista hacia la marcha tras un teleport. En ZERO_G la cámara la gobierna el
# ZeroGravityController (forward = _last_rolled_basis.z = Basis(UP,yaw)*... .z), así que se
# fija su `yaw` y `_last_rolled_basis` (no el nodo CameraRig/Yaw, que step_zero_g reconstruye).
func _face_camera(forward: Vector3) -> void:
	var flat := Vector3(forward.x, 0.0, forward.z)
	if flat.length_squared() < 1e-6:
		return
	# forward deseado = (sin(yaw), 0, cos(yaw)) => yaw = atan2(x, z).
	var yaw_value: float = atan2(flat.x, flat.z)
	if "yaw" in pilot:
		pilot.yaw = yaw_value
	var cm = pilot.get_node_or_null("ControllerManager")
	var zgc = cm.zero_gravity_controller if cm != null and "zero_gravity_controller" in cm else null
	if zgc != null and "yaw" in zgc:
		zgc.yaw = yaw_value
		zgc.pitch = 0.0
		zgc.roll_angle = 0.0
		zgc._last_rolled_basis = Basis(Vector3.UP, yaw_value)
		zgc._last_sync_yaw = yaw_value
		zgc._last_sync_pitch = 0.0
		zgc._last_sync_roll = 0.0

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

# Dirección de recogida de cuerda: rueda arriba (rope_reel_in) recoge, abajo
# (rope_reel_out) alarga. +1 = alargar, -1 = recoger, 0 = nada.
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

