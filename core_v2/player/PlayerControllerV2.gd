extends KinematicBody

const InputProviderV2 = preload("../input/InputProviderV2.gd")
const InputDataV2 = preload("../input/InputDataV2.gd")
const UIScaleCompensatorScript = preload("res://core_v2/ui/UIScaleCompensator.gd")
const PlayerJumpV2 = preload("PlayerJumpV2.gd")
const PlayerMovementV2 = preload("PlayerMovementV2.gd")
const SpinRealPhysicsV2 = preload("SpinRealPhysicsV2.gd")
const GravityModesScript = preload("res://core_v2/systems/GravityModes.gd")
const ZeroGravitySettingsV2 = preload("ZeroGravitySettings.gd")
const TraversalLogicV2 = preload("traversal/TraversalLogicV2.gd")
# FD-316 (tarea K2): guard central del dueno unico de la camara. El player lo consulta
# ademas de su flag de interaccion autoritativa para cubrir la ventana de armado del
# offload (ver RemoteControlManager.render_slave_owns_camera).
const RemoteControlManagerScript = preload("res://core_v2/net/RemoteControlManager.gd")

const FIXED_DT := 1.0 / 60.0
const UP := Vector3.UP
const PLAYER_REQUIRED_COLLISION_MASK := 1 << 6 # Layer 7
const STEP_SUPPORT_COLLISION_MASK := (1 << 0) | (1 << 1) | (1 << 6) # Worldspawn, gameplay floors and structural props.
const PLAYER_WEAK_VISUAL_REAPPLY_FRAMES := 24
const HARDWARE_PROFILE_LOW := 1
const HYPER_LOW_ANIMATOR_STEP_INTERVAL_FRAMES := 5
const PLATFORM_TRACKING_MAX_DELTA := 120.0
const RIGID_PLATFORM_GRACE_TICKS := 3
const PLATFORM_LAUNCH_MIN_UP_SPEED := 1.5 # m/s; por debajo es jitter de reposo, no un lanzamiento

# FD-323 Fase 1: vector "up" de simulacion por tick. En todos los modos actuales
# (STANDARD_1G, SPIN_WALKABLE, ZERO_G, SPIN_DYNAMIC) vale Vector3.UP; SPIN_REAL sigue
# apagado. El refactor solo prepara la fisica para un up arbitrario sin cambiar el
# comportamiento actual. Los usos en espacio LOCAL del rig de camara siguen usando
# Vector3.UP (el prefijo del rig ya rota ese eje).
var _up: Vector3 = Vector3.UP
# FD-323 Fase 2A: componente de física rotante real. Solo se usa en SPIN_REAL,
# activado por GravityWorld o por el override explícito de tests/SpinLab.
var spin_real_physics = null
var spin_real_override := false

func get_sim_up() -> Vector3:
	if _up.length_squared() > 0.000001:
		return _up.normalized()
	return Vector3.UP

func set_sim_up(up_vec: Vector3) -> void:
	# Vector invalido: se conserva el up anterior en vez de apagar la fisica.
	if up_vec.length_squared() > 0.000001:
		_up = up_vec.normalized()

func set_spin_real_enabled(enabled: bool) -> void:
	spin_real_override = enabled

func is_spin_real_enabled() -> bool:
	return spin_real_override

func get_spin_physics():
	return spin_real_physics

# Activo por override explícito (tests/SpinLab) o por GravityWorld. En los modos
# 0..3 nunca se activa: SPIN_REAL es opt-in.
func is_spin_real_active() -> bool:
	if spin_real_override:
		return true
	var gravity_world = get_node_or_null("/root/GravityWorld")
	if gravity_world != null and gravity_world.has_method("get_current_gravity_mode"):
		return int(gravity_world.get_current_gravity_mode()) == GravityModesScript.Mode.SPIN_REAL
	var cm = _cm_cache
	if cm == null or not is_instance_valid(cm):
		cm = get_node_or_null("ControllerManager")
	return cm != null and int(cm.current_gravity_mode) == GravityModesScript.Mode.SPIN_REAL

func _step_spin_real(dt: float, input: InputDataV2) -> void:
	# En SPIN_REAL no existe la salida legacy de escalada/colgado: nunca dejar la
	# animacion trabada en Climb_Loop.
	if traversal_logic != null:
		traversal_logic.is_climbing = false
		traversal_logic.is_hanging = false
	if not _spin_real_entry_suppressed:
		_spin_real_entry_suppressed = true
		set_traversal_entry_suppressed(true)
	_update_acrobatic_snap(input)
	if spin_real_physics == null:
		spin_real_physics = SpinRealPhysicsV2.new()
		spin_real_physics.name = "SpinRealPhysics"
		add_child(spin_real_physics)
	spin_real_physics.advance_spin_frame(dt, input)
	spin_real_physics._up = _up
	_up = spin_real_physics.update_up(global_transform.origin)
	var flight_view: bool = spin_real_physics.flight_controls_enabled and camera_rig != null
	var view := Basis.IDENTITY
	var camera_offset := Basis.IDENTITY
	if flight_view:
		var rig_basis: Basis = camera_rig.global_transform.basis
		view = _cached_cam.global_transform.basis if is_instance_valid(_cached_cam) else rig_basis
		camera_offset = rig_basis.inverse() * view
		view = spin_real_physics.update_flight_view(self, view, dt, input)
		if not _rl_skip_camera_updates:
			_apply_orbit_zoom_delta(input.zoom_delta)
			if input.fov_override > 0.0:
				base_fov = input.fov_override
	elif not _rl_skip_camera_updates:
		_update_camera_orbit_state(dt, input)
	spin_real_physics.step(self, dt, input, view)
	_up = spin_real_physics._up
	if flight_view:
		camera_rig.global_transform.basis = (view * camera_offset.inverse()).orthonormalized()
	if not _rl_skip_camera_updates:
		var extension: float = spin_real_physics.airborne_camera_extension if not spin_real_physics._was_grounded else 0.0
		_update_camera_view(dt, extension)
	# SPIN_REAL ignora airlock_tracking_suspended: la camara no queda bloqueada por ese meta.
	if _cached_spring_arm != null:
		_cached_spring_arm.collision_mask = base_collision_mask
	if not _rl_fast_controller:
		_process_interaction(_interaction_input_without_crouch(input))
	if not _rl_skip_animator and not is_ragdoll and animator and animator.has_method("step_animator"):
		animator.step_animator(dt, _get_animator_velocity())
	_update_input_edge_state(input)

# Snapshot de giro 180° compartido por la rama normal y SPIN_REAL: sin esto el
# salto acrobático nunca se armaba en gravedad real (el step spin-real retorna
# antes del bloque legacy de movimiento).
func _update_acrobatic_snap(input) -> void:
	if input == null:
		return
	var current_input_3d: Vector3 = Vector3(input.move_vec.x, 0.0, input.move_vec.y).normalized()
	if current_input_3d.length() > 0.1 and last_input_vector.length() > 0.1 \
			and current_input_3d.dot(last_input_vector) < -0.6:
		if is_acrobatic_ready:
			is_acrobatic_ready = false
			frames_since_last_snap = ACROBATIC_WINDOW_FRAMES + 1
		else:
			frames_since_last_snap = 0
			is_acrobatic_ready = true
	frames_since_last_snap += 1
	if frames_since_last_snap > ACROBATIC_WINDOW_FRAMES and is_acrobatic_ready:
		is_acrobatic_ready = false
	if current_input_3d.length() > 0.1:
		last_input_vector = current_input_3d

var is_replay_mode := false

# State para drift correction
var _was_touching_rigid := false
signal rigid_contact_ended() # Emitida cuando dejamos de tocar un RigidBody
var initial_transform: Transform

# --- EXPORTED TUNING ---
export(float) var mouse_sensitivity := 0.005
export(bool) var invert_mouse_y := false
export(float) var joy_look_sensitivity := 15.0
export(float) var joy_move_sensitivity := 1.0
# D-pad como camara: velocidad maxima (multiplicador), paso de rampa por tick y curva de
# aceleracion (calibrable en el editor). La rampa sube mientras se sostiene el D-pad y se
# resetea al soltar; no toca la sensibilidad del stick.
const DEFAULT_DIGITAL_CAMERA_CURVE = preload("res://data/curves/Digital_Camera_Accel.tres")
export(float) var digital_camera_max_scale := 2.5
export(float) var digital_camera_ramp_per_tick := 0.03
export(Curve) var digital_camera_accel_curve: Curve = DEFAULT_DIGITAL_CAMERA_CURVE
export(float) var snap_length := 0.25
# Floor snap used while standing on a WorldRotator-driven moving terrace (e.g.
# OdiseaExterior). The whole world rotates around the player and the floor StaticBody
# is hard-teleported under the feet every physics tick; on a slow client one tick can
# drop the floor more than the default 0.25 snap, losing contact and letting the player
# fall through the thin slab. A larger snap re-grabs the floor each frame. Only applied
# when the active floor collider is a moving terrace plate, so normal interior
# platforming keeps the tightly-tuned default snap.
export(float) var moving_floor_snap_length := 2.0
export(float) var push_force := 1.0
export(float) var min_pitch := -85.0
export(float) var max_pitch := 85.0
export(float) var interact_distance := 3.0
export(float) var push_offset := 0.71 # Relaxed to 0.71m to close visual gap (User Request).
var traversal_jump_vertical_multiplier := 1.05
var traversal_jump_push_force := 2.8
var traversal_jump_detach_distance := 0.18
var traversal_camera_collision_grace := 0.22
var ledge_regrab_cooldown_time_above := 0.7
var ledge_regrab_cooldown_time_below := 0.4
var hang_drop_push_force := 1.2
var hang_drop_vertical_velocity := 0.35
var ladder_regrab_cooldown_time := 0.2
export(bool) var enable_auto_align := true
export(float) var auto_align_speed := 2.0
export(float) var auto_align_delay := 1.0
export(bool) var enable_cinematic_zoom := true
export(float) var cinematic_zoom_speed := 1.0
export(float) var cinematic_zoom_lerp_speed := 8.0
export(float) var cinematic_zoom_min_fov := 20.0
export(float) var cinematic_zoom_max_fov := 110.0
export(float) var camera_zoom_min_distance := 0.75
export(float) var camera_zoom_max_distance := 50.0
export(int, LAYERS_3D_PHYSICS) var camera_collision_mask := 129 # Entorno + CameraCollision
# Stair-stepping Configuration
export(float) var step_height := 0.5
export(float) var step_depth := 0.6
export(bool) var enable_step_up := true
export(float) var step_grounded_grace := 0.22
export(float) var stair_ground_probe_extra := 0.2
export(bool) var debug_stair_state := false
export(bool) var debug_acrobatic_probe := false
export(float, 0.2, 1.0) var crouch_collider_height_ratio := 0.55
export(float) var crouch_headroom_margin := 0.03
export(float, 0.0, 1.0) var crouch_camera_drop_ratio := 1.0
export(float, 0.3, 1.0) var crouch_camera_zoom_ratio := 0.8

var _step_grounded_timer := 0.0
var _just_stepped := false
# Cache del primer sondeo de _try_step_up. Ese sondeo certifica que el tramo hacia
# adelante (hasta step_depth) esta libre; como la geometria es estatica y la direccion
# se mantiene, no hace falta repetirlo en cada tick de piso plano (corria en ~86% de
# los ticks, 0.23 ms/tick en el Anbernic). Se re-sondea al cambiar de direccion o al
# consumirse el tramo certificado.
const STEP_CLEAR_REPROBE_MARGIN := 0.25
var _step_clear_origin := Vector3.ZERO
var _step_clear_dir := Vector3.ZERO
var _step_clear_dist := 0.0
# PERF: _try_step_up corre hasta ~500 veces por corrida (~80% de los ticks de piso) y
# devolvia un Dictionary nuevo por llamada. Se reusa este (solo lo consume el caller y el
# test de regresion de forma inmediata) para no asignar en el camino caliente.
var _step_up_result := {"stepped": false, "position": Vector3.ZERO}
var _ground_contact_grace_timer := 0.0
var _last_debug_effective_grounded := true
var _last_debug_on_floor := true
var _body_collision_shape: CollisionShape = null
var _body_capsule_shape: CapsuleShape = null
var _standing_capsule_height := 0.0
var _crouched_capsule_height := 0.0
var _standing_capsule_total_height := 0.0
var _crouched_capsule_total_height := 0.0
var _standing_collision_origin := Vector3.ZERO
var _crouched_collision_origin := Vector3.ZERO

# Platform Transform Tracking
var _platform_collider: Spatial = null
var _platform_last_transform: Transform = Transform.IDENTITY
var _platform_velocity: Vector3 = Vector3.ZERO
var _rigid_platform_grace := 0
var _was_on_platform := false
var _platform_tracking_key := ""
# PERF: _update_platform_tracking ya recorre los slide contacts por tick; de ahi se cachea
# si el piso es una terraza WorldRotator y _standing_on_moving_terrace() evita su propio
# escaneo (antes habia 3 recorridas de get_slide_collision por tick).
var _floor_moving_terrace_cached := false

# Camera State
var base_fov := 75.0
var _cached_cam: Camera = null
var _cached_spring_arm = null
var base_spring_length := 5.5
var base_spring_length_3d := 5.5
var current_spring_length := 5.5
var base_rig_y := 0.0
var base_collision_mask := 0
var _cinematic_zoom_target_fov := -1.0
var _cinematic_zoom_target_cam: Camera = null

# Camera Rig Vertical Follow (smooth Y-lag during jumps)
export(float, 0.5, 12.0, 0.1) var camera_rig_y_follow_speed := 2.5   # lerp weight when airborne while rising (lower = more lag)
export(float, 1.0, 40.0, 0.5) var camera_rig_y_ground_snap_speed := 18.0 # lerp weight when grounded (fast catch-up)
export(float, 0.5, 20.0, 0.1) var camera_rig_y_fall_follow_speed := 4.5
export(float, 0.5, 6.0, 0.1) var camera_rig_y_max_lag := 2.0  # max Y-offset the rig can lag behind target
export(float, 0.5, 20.0, 0.1) var camera_rig_step_snap_speed := 7.5 # gentler catch-up immediately after stair-step motion
export(float, 0.0, 0.5, 0.01) var camera_rig_jump_lazy_delay := 0.16
export(float, 0.0, 2.0, 0.01) var camera_rig_jump_lazy_deadzone := 0.85
export(float) var ots_blend_start_distance := 3.2
export(float) var ots_blend_full_distance := 1.0
export(float, 1.0, 40.0, 0.5) var ots_camera_follow_speed := 18.0
export(float, 0.5, 20.0, 0.1) var ots_camera_follow_blend_speed := 8.0
var _camera_rig_y_smoothed_global := 0.0 # smoothed global-Y for the camera pivot
var _camera_rig_y_initialized := false
var _camera_rig_airborne_anchor_global := 0.0
var _camera_rig_airborne_rise_time := 0.0
var _camera_rig_was_grounded := true
var _ots_camera_follow_weight := 0.0

# State
var velocity := Vector3()
var is_pushing: bool = false
var is_crouching: bool = false
var is_ragdoll: bool = false
var ice_submersion_depth := 0.0
var last_input: InputDataV2 = null
var _was_pushing: bool = false
var push_normal: Vector3 = Vector3.BACK
var yaw := 0.0
var pitch := 0.0
var yaw_deg := 0.0
var pitch_deg := 0.0
var external_input = null
var external_input_provided := false
# Visual Anchoring (Hysteresis)
# Stores strictly visual offset to keep hands aligned when physics collider is closer than 0.9m
var visual_push_correction: float = 0.0
var _push_correction_smoothed: float = 0.0

var _push_target: Spatial = null
# Cache del target "pushable" mas cercano en _interact_area, ver _update_push_state():
# throttlear get_overlapping_bodies() a cada 8 ticks en vez de siempre.
var _push_best_target_cached: Node = null
var _ledge_regrab_cooldown := 0.0
var _ladder_regrab_cooldown := 0.0
var _jump_was_pressed := false
var _crouch_was_pressed := false
var _pre_land_vy := 0.0
var _landed_impact_vy := 0.0
var _landed_roll_grace_timer := 0.0
var _roll_crouch_buffer_timer := 0.0
var _camera_collision_grace_left := 0.0
var _traversal_strafe_latch_active := false
# FD-314: durante el despertar el Pilot nace dentro de la capsula, cuyo interior
# tiene targets de tipo ledge/ladder; el auto-hang lo colgaba y lo sacaba del pod
# (hang_body_down_offset + hang_body_back_offset = 1.24 m) en el frame 2.
# RingHubWakeup lo suprime mientras dure la cinematica de despertar.
var _traversal_entry_suppressed := false
var _spin_real_entry_suppressed := false
var _traversal_strafe_release_coyote_left := 0.0
var _traversal_exit_yaw_target := 0.0
var _traversal_exit_yaw_target_active := false


# Cinematic Zone State
var _active_cinematic_zone: Node = null
var _prev_active_cinematic_zone: Node = null
var _current_zone_request_id: int = -1
const CINEMATIC_ZONE_EXIT_GRACE_TIME := 0.12
var _cinematic_zone_exit_grace_left := 0.0
const CINEMATIC_ZONE_SWITCH_GRACE_TIME := 0.18
var _cinematic_zone_switch_grace_left := 0.0
const PushableBoxV2Script = preload("res://core_v2/components/PushableBoxV2.gd")

var _terminal_ui_active := false
var _restore_spring_length: float = -1.0
var _post_teleport_snap_frames := 0
var _transition_airlock_placed := false
var _transition_snap_suppressed_until := 0  # physics frame counter
var _ots_snap_on_arrival := false
var _restore_fov: float = -1.0
var _exit_log_frames := 0
var _perf_disable_interaction_scan := false
var _perf_disable_cinematic_zone_scan := false
# Tier LOW: paso del escaneo de interaccion/zonas (1 = cada tick, 2 = cada 2 ticks).
var _scan_gate = null
var _scan_tick := 0
# Tier LOW: cooldown del re-escaneo de interaccion cuando no hay target cacheado.
var _interaction_null_scan_cooldown := 0
# Llamadas a _process_interaction: en LOW el re-scan con target cacheado se cuenta en
# llamadas, no en frames de fisica (ver _process_interaction).
var _interaction_scan_calls := 0
var _rl_mode := false
var _rl_fast_controller := false
var _rl_skip_animator := false
var _rl_skip_camera_updates := false
var _rl_skip_platform_tracking := false
var _rl_skip_rigidbody_push := false
var _rl_strip_visual_rig := false
var _rl_step_profile_enabled: bool = false
var _rl_step_profile_every: int = 200
var _rl_step_profile_file: String = "user://anna_rl_step_profile.log"
var _rl_step_profile_count: int = 0
var _rl_step_profile_us_total: int = 0
var _rl_step_profile_us_control: int = 0
var _rl_step_profile_us_move: int = 0
var _rl_step_profile_us_post: int = 0
var _hyper_low_animator_throttle := false
var _hyper_low_animator_tick := 0
var _best_interaction_target_cached = null
var _crouch_ledge_target_cached = null
var _crouch_ladder_target_cached = null
var _best_zone_cached = null

# Signals
signal jumped
signal acrobatic_jumped
signal hit_ceiling
signal interactable_in_range(text)
signal interactable_out_of_range

# Acrobatic State
const ACROBATIC_WINDOW_FRAMES := 15
var frames_since_last_snap := ACROBATIC_WINDOW_FRAMES + 1
var last_input_vector := Vector3.ZERO
var is_acrobatic_ready := false

var multi_tool = null
var _multi_tool_enabled := false
var _tool_secondary_was_pressed := false
var _multi_tool_grip: Spatial = null
var _multi_tool_skeleton: Skeleton = null
var _multi_tool_hand_bone_idx := -1
# Retículo del multi-tool (decision 3 + feedback de Sebastián): nodo propio
# (MultiToolCrosshair.gd) que proyecta el impacto real del rayo. Solo se instancia aca.
var _crosshair_ui: Node = null
# PERF: el Pivot visual es estatico; resolverlo una vez evita un get_node_or_null() por
# tick en _get_multi_tool_forward() (lo usa el aim del multi-tool).
var _multi_tool_visual_pivot: Spatial = null

var _current_interactable: Node = null
var _current_interaction_prompt := ""
# FD-316: en rol render-esclavo el host no simula fisica (PhysicsServer activo=false),
# asi que su scan por Area no se actualiza y el prompt titila. La autoridad (control
# remoto) resuelve la interaccion y la manda en el snapshot; aca solo se muestra.
var _remote_interaction_authoritative := false
# FD-316: la simulacion vive en la autoridad. El render-esclavo solo interpola el
# transform, asi que su `velocity` local queda en cero y el animator reproducia idle
# mientras el personaje se desplazaba. La velocidad/grounded reales viajan en el
# snapshot y el animator las usa mientras este rol este activo.
var _remote_anim_velocity := Vector3.ZERO
var _remote_anim_grounded := false
var _remote_anim_valid := false
# FD-316: direccion de caminar de la autoridad. El render-esclavo no simula, asi que su
# wish_direction queda en cero y el animator no orienta el cuerpo hacia donde se camina
# (la direccion "se reseteaba"). Llega en cada snapshot.
var _remote_wish_direction := Vector3.ZERO
# FD-316: el controlador no solo le pasa al animator una velocidad: tambien le manda
# eventos one-shot por señal (jumped/acrobatic_jumped/hit_ceiling), de los que depende el
# salto acrobatico y los aterrizajes. En el render-esclavo la fisica esta congelada y esas
# señales nunca se emiten, asi que el backflip se veia como un salto normal. La autoridad
# manda contadores de esos eventos y el esclavo re-emite la señal UNA vez por cambio (no en
# cada snapshot).
var _anim_event_jumped := 0
var _anim_event_acrobatic := 0
var _anim_event_hit_ceiling := 0
var _remote_anim_events := {}
var _remote_anim_events_applied := {}
onready var interact_config = get_node_or_null("Logic/Interact")


# Touch Tap Interact State
var _touch_tap_index := -1
var _touch_tap_start_time := 0
var _touch_tap_start_pos := Vector2.ZERO
var _ignore_emulated_mouse_until := 0
# set_mouse_mode(CAPTURED) warpea el cursor al centro de la ventana y Godot emite
# un InputEventMouseMotion sintetico con ese salto como .relative. Sin descartar
# ese primer motion, se lee como un gesto real de mouse-look/apuntado.
var _ignore_next_mouse_motion := false

# Input
var input_provider
var camera_input_locked := false
var input_locked := false setget set_input_locked

# Cache del perfilador: buscar el autoload por path en cada tick cuesta, y ese costo
# alcanza para que un replay pierda pasos de fisica y derive. Se resuelve una vez.
var _pm_perfil = null
var _pm_perfil_buscado := false
# Cache del ControllerManager para step(): evita get_node_or_null por tick.
var _cm_cache = null
# Cache FD-290: mismo patron para SessionManager en modo replay (resuelto una sola vez).
var _sm_cache = null
var _sm_resuelto := false
# Cache FD-301: mismo patron para SessionManager en _input() (resuelto una sola vez).
var _sm_input = null
var _sm_input_buscado := false

func set_input_locked(v: bool) -> void:
	input_locked = v
	if input_locked:
		velocity = Vector3.ZERO
		if is_instance_valid(movement_logic):
			movement_logic.horizontal_velocity = Vector3.ZERO
			movement_logic.wish_direction = Vector3.ZERO

func set_camera_input_locked(locked: bool):
	camera_input_locked = locked
	if input_provider:
		input_provider.hardware_input_enabled = not locked

func force_camera_current(_reset_orientation := false):
	# FD-316 (tarea K2): en render-esclavo la camara la impone el snapshot de la autoridad.
	# Sistemas locales (airlock, teleport, SessionManager) pueden reclamar la camara del
	# jugador durante una transicion; hacerlo peleaba con la vista replicada y hacia saltar
	# la camara del handheld. Con el rol activo, el player no es dueno de la camara.
	if _remote_camera_owner():
		return
	if _cached_cam:
		_cached_cam.current = true

# FD-316 (tarea K2): dueno unico de la camara. El flag de interaccion autoritativa se
# aplica recien con el primer snapshot; en la ventana de armado del offload (tier LOW
# emparejado, canal de snapshots todavia no arriba) el guard central ya marca que la vista
# la impone la autoridad, y hay que respetarlo o la camara local pelea con el primer
# snapshot. Mismo contrato que usan los terminales (TerminalCameraRig/HoloTerminalV2).
func _remote_camera_owner() -> bool:
	if _remote_interaction_authoritative:
		return true
	return RemoteControlManagerScript.render_slave_owns_camera()

func sync_camera_to_rig() -> void:
	if _cached_spring_arm:
		_cached_spring_arm.spring_length = base_spring_length_3d
		current_spring_length = base_spring_length_3d
	if _cached_cam:
		_cached_cam.fov = base_fov
	_cinematic_zoom_target_fov = -1.0

# Arrival camera telemetry. For the first frames after the player is placed in a
# scene via airlock, publishes yaw/pitch and the spring-arm lengths to ANNAV2 (the
# "arrival_camera" point) so a camera-distance or orientation yank on either side of
# a transition is observable from the bridge without console spam. Lives on the
# persistent player so it covers interiors too. Disabled via ODISEA_YANK_DEBUG=0.
var _arrival_cam_trace_frames := 0

func arm_arrival_cam_trace() -> void:
	if OS.get_environment("ODISEA_YANK_DEBUG").strip_edges() == "0":
		return
	_arrival_cam_trace_frames = 30

func _tick_arrival_cam_trace() -> void:
	if _arrival_cam_trace_frames <= 0:
		return
	_arrival_cam_trace_frames -= 1
	var arm_cur := -1.0
	if _cached_spring_arm and is_instance_valid(_cached_spring_arm):
		if "current_length" in _cached_spring_arm:
			arm_cur = float(_cached_spring_arm.current_length)
		elif "spring_length" in _cached_spring_arm:
			arm_cur = float(_cached_spring_arm.spring_length)
	var anna = get_node_or_null("/root/ANNAV2")
	if anna != null and anna.has_method("add_telemetry_data"):
		anna.add_telemetry_data("arrival_camera", {
			"frame": 30 - _arrival_cam_trace_frames,
			"yaw": stepify(yaw, 0.001),
			"pitch": stepify(pitch, 0.001),
			"spring_base": stepify(base_spring_length_3d, 0.01),
			"spring_cur": stepify(current_spring_length, 0.01),
			"spring_arm": stepify(arm_cur, 0.01)
		})

func snap_camera_to_current_state() -> void:
	# If AirlockManager already placed the player, suppress full camera snaps
	# until SessionManager has restored yaw/pitch/spring from transition state.
	# Use a frame counter so ALL calls within the same physics frame are suppressed
	# (SessionManager may call snap multiple times per transition).
	if _transition_airlock_placed:
		if Engine.get_physics_frames() <= _transition_snap_suppressed_until:
			return
		snap_ots_on_arrival_if_pending()
		_transition_airlock_placed = false
	# Called after scene transition + teleport so every lerp-based camera system
	# starts from the correct final position rather than drifting from defaults.

	# Re-anchor camera rig Y to the player's post-teleport world position.
	if camera_rig and _camera_rig_y_initialized:
		_camera_rig_y_smoothed_global = global_transform.origin.y + base_rig_y
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true
		camera_rig.transform.origin.y = _camera_rig_y_smoothed_global - global_transform.origin.y

	# Snap spring arm to target length. If collision grace is active (airlock
	# transition), skip the collision cast — the arm starts at full length and
	# physics_process handles retraction with collision mask zeroed for the grace
	# period, avoiding a snap-to-wall yank when the player is inside the airlock.
	if _cached_spring_arm:
		current_spring_length = base_spring_length_3d
		_cached_spring_arm.spring_length = base_spring_length_3d
		# Stamp current_length directly — never call snap_collision_to_scene here.
		# On scene entry the scene geometry may not be stable yet, so a collision
		# cast returns hit=-1 (open horizon) or hits a stale occluder, both of
		# which would yank the arm to an incorrect length in a single frame.
		# physics_process lerp handles gradual retraction once the scene settles.
		if "current_length" in _cached_spring_arm:
			_cached_spring_arm.current_length = base_spring_length_3d

	# Snap camera FOV.
	if _cached_cam:
		_cached_cam.fov = base_fov

	# OTS arrival snap is handled by SessionManager after it restores the
	# transition spring arm length. This function keeps a fallback for later calls
	# after the suppression window has lifted.

func snap_ots_on_arrival_if_pending() -> void:
	if not _ots_snap_on_arrival:
		return
	var ots = get_node_or_null("Logic/OverTheShoulder")
	if is_instance_valid(ots) and ots.has_method("snap_to_current_state"):
		ots.snap_to_current_state()
	_ots_snap_on_arrival = false

func ensure_input_provider():
	if not input_provider or not is_instance_valid(input_provider):
		input_provider = InputProviderV2.new()

var jump_logic: PlayerJumpV2
var movement_logic: PlayerMovementV2
var traversal_logic: TraversalLogicV2
var thermal_resistance: Node = null
var _created_jump_logic := false
var _created_movement_logic := false

# --- SNAPSHOT SERIALIZATION ---
static func _basis_snapshot(basis: Basis) -> Array:
	return [basis.x.x, basis.x.y, basis.x.z, basis.y.x, basis.y.y, basis.y.z,
		basis.z.x, basis.z.y, basis.z.z]

static func _basis_from_snapshot(axes: Array) -> Basis:
	return Basis(Vector3(axes[0], axes[1], axes[2]), Vector3(axes[3], axes[4], axes[5]),
		Vector3(axes[6], axes[7], axes[8]))

func get_full_snapshot() -> Dictionary:
	var snapshot = {
		"position": [ self.global_transform.origin.x, self.global_transform.origin.y, self.global_transform.origin.z],
		"velocity": [velocity.x, velocity.y, velocity.z],
		"yaw": yaw,
		"pitch": pitch,
		"base_spring_length_3d": base_spring_length_3d,
		"movement_state": movement_logic.get_full_snapshot() if is_instance_valid(movement_logic) else {}
	}
	var cm = get_node_or_null("ControllerManager")
	if cm:
		snapshot["controller_mode"] = cm.current_mode
	if has_node("/root/GravityWorld"):
		var gravity_world = get_node("/root/GravityWorld")
		if gravity_world and gravity_world.has_method("get_gravity_mode_at"):
			snapshot["gravity_mode"] = gravity_world.get_gravity_mode_at(global_transform.origin)
	if is_instance_valid(jump_logic):
		snapshot["jump_state"] = {
			"coyote_timer": jump_logic.coyote_timer,
			"jump_buffer_timer": jump_logic.jump_buffer_timer,
			"is_jumping": jump_logic._is_jumping,
			"launched": jump_logic._launched,
			"internal_velocity": jump_logic.internal_velocity
		}
	snapshot["rigid_platform_grace"] = _rigid_platform_grace
	snapshot["pre_land_vy"] = _pre_land_vy
	snapshot["landed_impact_vy"] = _landed_impact_vy
	snapshot["landed_roll_grace"] = _landed_roll_grace_timer
	snapshot["roll_crouch_buffer"] = _roll_crouch_buffer_timer
	if spin_real_override and spin_real_physics != null and spin_real_physics.flight_controls_enabled:
		snapshot["spin_flight"] = spin_real_physics.get_flight_snapshot()
		snapshot["spin_body_basis"] = _basis_snapshot(global_transform.basis)
		snapshot["spin_view_basis"] = _basis_snapshot(camera_rig.transform.basis)
		snapshot["spin_jump_held"] = _jump_was_pressed
	var zero_gravity = cm.zero_gravity_controller if cm and cm.current_mode == cm.Mode.ZERO_GRAVITY else null
	if zero_gravity != null:
		snapshot["zero_g_view_basis"] = _basis_snapshot(zero_gravity._get_movement_basis())
		snapshot["zero_g_roll"] = zero_gravity.roll_angle
	return snapshot

func restore_snapshot(data: Dictionary) -> void:
	if data.has("position"):
		var pos = data["position"]
		var t = self.global_transform
		t.origin = Vector3(pos[0], pos[1], pos[2])
		self.global_transform = t
		
	if data.has("controller_mode"):
		var cm = get_node_or_null("ControllerManager")
		if cm and cm.has_method("switch_to"):
			cm.switch_to(data["controller_mode"])
	if data.has("gravity_mode") and has_node("/root/GravityWorld"):
		var gravity_world = get_node("/root/GravityWorld")
		if gravity_world and gravity_world.has_method("set_gravity_mode"):
			gravity_world.set_gravity_mode(int(data["gravity_mode"]))
	if data.has("velocity"):
		var vel = data["velocity"]
		velocity = Vector3(vel[0], vel[1], vel[2])

	yaw = data.get("yaw", 0.0)
	pitch = data.get("pitch", 0.0)
	base_spring_length_3d = data.get("base_spring_length_3d", base_spring_length_3d)
	
	if data.has("movement_state") and is_instance_valid(movement_logic):
		movement_logic.restore_snapshot(data["movement_state"])

	if data.has("jump_state") and is_instance_valid(jump_logic):
		var js = data["jump_state"]
		jump_logic.coyote_timer = js.get("coyote_timer", 0.0)
		jump_logic.jump_buffer_timer = js.get("jump_buffer_timer", 0.0)
		jump_logic._is_jumping = js.get("is_jumping", false)
		jump_logic._launched = bool(js.get("launched", false))
		if js.has("internal_velocity"):
			jump_logic.internal_velocity = float(js["internal_velocity"])
	_rigid_platform_grace = int(data.get("rigid_platform_grace", 0))
	_pre_land_vy = float(data.get("pre_land_vy", 0.0))
	_landed_impact_vy = float(data.get("landed_impact_vy", 0.0))
	_landed_roll_grace_timer = float(data.get("landed_roll_grace", 0.0))
	_roll_crouch_buffer_timer = float(data.get("roll_crouch_buffer", 0.0))

	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.transform.origin.y = base_rig_y
		camera_rig.force_update_transform()
		_camera_rig_y_smoothed_global = global_transform.origin.y + base_rig_y
		_camera_rig_y_initialized = true
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true

	# FD-323: no se serializa _up; se re-deriva del modo y la posición restaurada.
	if spin_real_physics != null and is_spin_real_active():
		spin_real_physics._up = _up
		_up = spin_real_physics.update_up(global_transform.origin)

	if data.has("spin_flight") and spin_real_physics != null:
		spin_real_physics.restore_flight_snapshot(data["spin_flight"])
		_up = spin_real_physics._up
		_jump_was_pressed = bool(data["spin_jump_held"])
		global_transform.basis = _basis_from_snapshot(data["spin_body_basis"])
		if camera_rig:
			camera_rig.transform.basis = _basis_from_snapshot(data["spin_view_basis"])
			camera_rig.force_update_transform()
	if data.has("zero_g_view_basis"):
		var manager = get_node_or_null("ControllerManager")
		if manager != null and manager.zero_gravity_controller != null:
			manager.zero_gravity_controller.restore_snapshot({
				"velocity": velocity, "yaw": yaw, "pitch": pitch,
				"roll_angle": data["zero_g_roll"],
				"last_rolled_basis": _basis_from_snapshot(data["zero_g_view_basis"])
			})

func full_reset() -> void:
	end_ragdoll()
	velocity = Vector3.ZERO
	frames_since_last_snap = ACROBATIC_WINDOW_FRAMES + 1
	last_input_vector = Vector3.ZERO
	is_acrobatic_ready = false
	yaw = 0.0
	pitch = 0.0
	yaw_deg = 0.0
	pitch_deg = 0.0
	rotation = Vector3.ZERO
	
	if is_instance_valid(movement_logic):
		if movement_logic.rail_node_path != "":
			var prev_rail := get_node_or_null(movement_logic.rail_node_path)
			if is_instance_valid(prev_rail) and prev_rail.has_method("unregister_player_exception"):
				prev_rail.unregister_player_exception(self)
		movement_logic.horizontal_velocity = Vector3.ZERO
		movement_logic.wish_direction = Vector3.ZERO
		movement_logic._roll_timer = 0.0
		movement_logic._roll_direction = Vector3.ZERO
		movement_logic.exit_rail(0.0)
	_pre_land_vy = 0.0
	_landed_impact_vy = 0.0
	_landed_roll_grace_timer = 0.0
	_roll_crouch_buffer_timer = 0.0
		
	if is_instance_valid(jump_logic):
		jump_logic.internal_velocity = 0.0
		jump_logic.coyote_timer = 0.0
		jump_logic.jump_buffer_timer = 0.0
		jump_logic._is_jumping = false
	if is_instance_valid(animator) and animator.has_method("reset_state"):
		animator.reset_state()
	_clear_cinematic_zone_request()
	_active_cinematic_zone = null
	_prev_active_cinematic_zone = null
	_cinematic_zone_exit_grace_left = 0.0
	_cinematic_zone_switch_grace_left = 0.0
	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.transform.origin.y = base_rig_y
		camera_rig.force_update_transform()
		_camera_rig_y_smoothed_global = global_transform.origin.y + base_rig_y
		_camera_rig_y_initialized = true
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true

func _sync_movement_state_after_traversal(horizontal_velocity: Vector3 = Vector3.ZERO) -> void:
	if not is_instance_valid(movement_logic):
		return
	movement_logic.horizontal_velocity = Vector3(horizontal_velocity.x, 0.0, horizontal_velocity.z)
	movement_logic.wish_direction = Vector3.ZERO

func _begin_post_traversal_strafe_latch(surface_normal: Vector3, _exit_input: Vector2) -> void:
	var face_dir = surface_normal.normalized() if surface_normal.length_squared() > 0.001 else Vector3.ZERO
	if face_dir != Vector3.ZERO:
		_traversal_exit_yaw_target = atan2(-face_dir.x, -face_dir.z)
		_traversal_exit_yaw_target_active = true
	if is_instance_valid(movement_logic):
		movement_logic.is_tank_turn_mode = false
		movement_logic.camera_input_timer = 0.0
		movement_logic.current_turn_time = 0.0
		movement_logic._mouse_used_this_move = false
	var release_coyote := traversal_logic.post_traversal_strafe_release_coyote_time if traversal_logic else 0.14
	_traversal_strafe_latch_active = true
	_traversal_strafe_release_coyote_left = release_coyote

func _update_post_traversal_strafe_latch(dt: float, input: InputDataV2) -> void:
	if not _traversal_strafe_latch_active:
		return
	var deadzone := traversal_logic.post_traversal_strafe_latch_deadzone if traversal_logic else 0.1
	var release_coyote := traversal_logic.post_traversal_strafe_release_coyote_time if traversal_logic else 0.14
	if input == null or input.move_vec.length() <= deadzone:
		_traversal_strafe_release_coyote_left = max(0.0, _traversal_strafe_release_coyote_left - dt)
		if _traversal_strafe_release_coyote_left <= 0.0:
			_traversal_strafe_latch_active = false
		return
	_traversal_strafe_release_coyote_left = release_coyote
	if is_instance_valid(movement_logic):
		movement_logic.is_tank_turn_mode = false
		movement_logic.camera_input_timer = 0.0
		movement_logic.current_turn_time = 0.0
		movement_logic._mouse_used_this_move = false

func _update_post_traversal_exit_alignment(dt: float) -> void:
	if not _traversal_exit_yaw_target_active:
		return
	var align_speed := traversal_logic.post_traversal_face_wall_speed if traversal_logic else 8.0
	yaw = lerp_angle(yaw, _traversal_exit_yaw_target, clamp(align_speed * dt, 0.0, 1.0))
	yaw_deg = rad2deg(yaw)
	if abs(wrapf(_traversal_exit_yaw_target - yaw, -PI, PI)) <= 0.02:
		yaw = _traversal_exit_yaw_target
		yaw_deg = rad2deg(yaw)
		_traversal_exit_yaw_target_active = false

func _exit_tree() -> void:
	# Ensure we never leave dangling camera requests when player is respawned/freed.
	_clear_cinematic_zone_request()
	var hints = get_node_or_null("/root/PlayerHintManager")
	if hints and hints.has_method("clear_interaction_hint"):
		hints.clear_interaction_hint()

func _clear_cinematic_zone_request() -> void:
	if _current_zone_request_id != -1 and is_instance_valid(CinematicManager):
		CinematicManager.release_camera_request(_current_zone_request_id)
	_current_zone_request_id = -1

onready var camera_rig = $CameraRig
var camera_basis_prefix: Basis = Basis.IDENTITY
onready var animator = $Visual/Pivot
onready var _audio_listener = get_node_or_null("AudioListener")

func _env_enabled(name: String, default_value: bool = false) -> bool:
	var raw := OS.get_environment(name)
	if raw == "":
		return default_value
	return raw.to_lower() in ["1", "true", "yes", "on"]

func _ready():
	get_viewport().connect("size_changed", self, "_on_window_size_changed")
	_rl_mode = _env_enabled("ANNA_RL_MODE", false)
	_rl_fast_controller = _rl_mode and _env_enabled("ANNA_RL_FAST_CONTROLLER", false)
	_rl_strip_visual_rig = _rl_mode and _env_enabled("ANNA_RL_STRIP_VISUAL_RIG", false)
	if _rl_mode:
		_rl_step_profile_enabled = _env_enabled("ANNA_RL_STEP_PROFILE", false)
		var step_profile_every_env = OS.get_environment("ANNA_RL_STEP_PROFILE_EVERY")
		if step_profile_every_env.is_valid_integer():
			var raw_every = int(step_profile_every_env)
			if raw_every < 50: raw_every = 50
			_rl_step_profile_every = raw_every
		var step_profile_file_env = OS.get_environment("ANNA_RL_STEP_PROFILE_FILE")
		if step_profile_file_env.strip_edges() != "":
			_rl_step_profile_file = step_profile_file_env
		if _rl_step_profile_enabled:
			_append_profile_line(_rl_step_profile_file, "[RL_STEP_PROFILE] start")
	if _rl_fast_controller:
		_rl_skip_animator = _env_enabled("ANNA_RL_FAST_DISABLE_ANIMATOR", true)
		_rl_skip_camera_updates = _env_enabled("ANNA_RL_FAST_DISABLE_CAMERA_UPDATES", true)
		_rl_skip_platform_tracking = _env_enabled("ANNA_RL_FAST_DISABLE_PLATFORM_TRACKING", true)
		_rl_skip_rigidbody_push = _env_enabled("ANNA_RL_FAST_DISABLE_RIGID_PUSH", true)
	else:
		# Independent opt-in knobs for RL throughput without changing controller behavior.
		_rl_skip_animator = _rl_mode and _env_enabled("ANNA_RL_SKIP_ANIMATOR", false)
		_rl_skip_camera_updates = _rl_mode and _env_enabled("ANNA_RL_SKIP_CAMERA_UPDATES", false)
		_rl_skip_platform_tracking = _rl_mode and _env_enabled("ANNA_RL_SKIP_PLATFORM_TRACKING", false)
		_rl_skip_rigidbody_push = _rl_mode and _env_enabled("ANNA_RL_SKIP_RIGID_PUSH", false)

	var disable_interaction_env := OS.get_environment("ODISEA_DISABLE_INTERACTION_SCAN").to_lower()
	_perf_disable_interaction_scan = disable_interaction_env in ["1", "true", "yes", "on"]
	var disable_camera_zone_env := OS.get_environment("ODISEA_DISABLE_CAMERAZONE_SCAN").to_lower()
	_perf_disable_cinematic_zone_scan = disable_camera_zone_env in ["1", "true", "yes", "on"]
	if _rl_fast_controller:
		_perf_disable_interaction_scan = true
		_perf_disable_cinematic_zone_scan = true
		enable_step_up = false
		var dust = _get_camera_space_dust()
		if dust and "emitting" in dust:
			dust.emitting = false
		if _rl_skip_animator:
			var anim_tree = get_node_or_null("Visual/Pivot/AnimationTree")
			if anim_tree:
				anim_tree.active = false
	elif _rl_skip_animator:
		var anim_tree_rl = get_node_or_null("Visual/Pivot/AnimationTree")
		if anim_tree_rl:
			anim_tree_rl.active = false
	if _rl_strip_visual_rig:
		_rl_skip_animator = true
		_disable_visual_rig_for_rl()
	if _should_disable_auto_align_for_profile():
		enable_auto_align = false
	_hyper_low_animator_throttle = _should_throttle_animator_for_profile()

	initial_transform = global_transform
	_ensure_required_player_collision_mask()
	add_to_group("player")
	_ensure_player_audio_listener()
	if not is_instance_valid(input_provider):
		input_provider = InputProviderV2.new()

	if has_node("Logic/Jump"):
		jump_logic = get_node("Logic/Jump")
		_created_jump_logic = false
	else:
		jump_logic = PlayerJumpV2.new()
		_created_jump_logic = true
		jump_logic.name = "Jump"
		if has_node("Logic"):
			get_node("Logic").add_child(jump_logic)
		else:
			add_child(jump_logic)

	if has_node("Logic/Movement"):
		movement_logic = get_node("Logic/Movement")
		_created_movement_logic = false
	else:
		movement_logic = PlayerMovementV2.new()
		_created_movement_logic = true
		movement_logic.name = "Movement"
		if has_node("Logic"):
			get_node("Logic").add_child(movement_logic)
		else:
			add_child(movement_logic)

	if has_node("Logic/Traversal"):
		traversal_logic = get_node("Logic/Traversal")
	else:
		traversal_logic = TraversalLogicV2.new()
		traversal_logic.name = "Traversal"
		if has_node("Logic"):
			get_node("Logic").add_child(traversal_logic)
		else:
			add_child(traversal_logic)

	if traversal_logic and traversal_logic.has_method("apply_to_controller"):
		traversal_logic.apply_to_controller(self)

	if not has_node("Logic/ZeroGravity"):
		var zero_g_settings = ZeroGravitySettingsV2.new()
		zero_g_settings.name = "ZeroGravity"
		if has_node("Logic"):
			get_node("Logic").add_child(zero_g_settings)
		else:
			add_child(zero_g_settings)

	if not has_node("ZeroGravityController"):
		var zgc = load("res://core_v2/player/ZeroGravityController.gd").new()
		zgc.name = "ZeroGravityController"
		add_child(zgc)

	if not has_node("ControllerManager"):
		var cm = load("res://core_v2/player/ControllerManager.gd").new()
		cm.name = "ControllerManager"
		add_child(cm)
	if has_node("SpinRealPhysics"):
		spin_real_physics = get_node("SpinRealPhysics")
	else:
		spin_real_physics = SpinRealPhysicsV2.new()
		spin_real_physics.name = "SpinRealPhysics"
		add_child(spin_real_physics)
	_cached_cam = _find_camera(camera_rig)
	if _cached_cam:
		base_fov = _cached_cam.fov
		call_deferred("_ensure_primary_camera_current")
	
	_cached_spring_arm = _find_spring_arm(camera_rig)
	if _cached_spring_arm:
		base_spring_length = _cached_spring_arm.spring_length
		base_spring_length_3d = _cached_spring_arm.spring_length
		current_spring_length = _cached_spring_arm.spring_length
		base_collision_mask = camera_collision_mask if camera_collision_mask > 0 else _cached_spring_arm.collision_mask
		_cached_spring_arm.collision_mask = base_collision_mask
	
	if camera_rig:
		base_rig_y = camera_rig.transform.origin.y
		_camera_rig_y_smoothed_global = global_transform.origin.y + base_rig_y
		_camera_rig_y_initialized = true
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true
	
	_setup_interact_area()
	_setup_crouch_collision()
	_setup_multi_tool()
	_setup_crosshair()
	_setup_thermal_resistance()
	call_deferred("_apply_weak_visual_policy_if_needed_deferred")
	call_deferred("_apply_camera_particle_policy")

func _ensure_required_player_collision_mask() -> void:
	if (collision_mask & PLAYER_REQUIRED_COLLISION_MASK) == 0:
		collision_mask |= PLAYER_REQUIRED_COLLISION_MASK

func set_ice_submersion(depth: float) -> void:
	ice_submersion_depth = max(depth, 0.0)
	if is_instance_valid(movement_logic) and movement_logic.has_method("set_ice_movement_multiplier"):
		var normalized := clamp(ice_submersion_depth / 0.8, 0.0, 1.0)
		movement_logic.set_ice_movement_multiplier(lerp(1.0, 0.25, normalized))

# FD-051: el traje absorbe el calor del fuego; su ruptura es lo que mata, no el contacto.
func _setup_thermal_resistance() -> void:
	add_to_group("fire_vulnerable")
	add_to_group("ice_vulnerable")
	var suit = get_node_or_null("Logic/SuitThermalResistance")
	if not is_instance_valid(suit):
		suit = load("res://core_v2/player/components/SuitThermalResistance.gd").new()
		suit.name = "SuitThermalResistance"
		if has_node("Logic"):
			get_node("Logic").add_child(suit)
		else:
			add_child(suit)
	thermal_resistance = suit
	if not suit.is_connected("suit_breached", self, "_on_suit_breached"):
		var _err = suit.connect("suit_breached", self, "_on_suit_breached")

	# La viñeta vive en OverlayUIManager y sobrevive a la reinstanciación del Pilot en cada
	# respawn: hay que re-atarla al traje NUEVO explícitamente, si no queda mostrando el
	# último ratio del traje anterior (ej. viñeta a full tras morir quemado).
	var heat_vignette_manager = get_node_or_null("/root/HeatVignetteManager")
	if heat_vignette_manager and heat_vignette_manager.has_method("bind_suit"):
		heat_vignette_manager.bind_suit(suit)
	var frost_vignette_manager = get_node_or_null("/root/FrostVignetteManager")
	if frost_vignette_manager and frost_vignette_manager.has_method("bind_suit"):
		frost_vignette_manager.bind_suit(suit)

func _get_skeleton() -> Skeleton:
	var skel = get_node_or_null("Visual/Pivot/Skeleton/Skinned_Mesh_0/Skeleton")
	if skel and skel is Skeleton:
		return skel as Skeleton
	var found = find_node("Skeleton", true, false)
	if found and found is Skeleton:
		return found as Skeleton
	return null

func _ensure_physical_bones() -> void:
	var skel := _get_skeleton()
	if not skel:
		return
	for child in skel.get_children():
		if child is PhysicalBone:
			# Los huesos se preparan al cargar al piloto, pero solo el ragdoll puede
			# dejarlos simulando. Sin esta parada, sus colliders quedan junto al spawn.
			skel.physical_bones_stop_simulation()
			return

	var bone_configs = [
		{"name": "DEF-hips", "shape": "capsule", "radius": 0.16, "height": 0.22, "joint": PhysicalBone.JOINT_TYPE_PIN, "mass": 5.0},
		{"name": "DEF-spine001", "shape": "capsule", "radius": 0.15, "height": 0.2, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 30.0, "twist": 20.0, "mass": 3.0},
		{"name": "DEF-spine002", "shape": "capsule", "radius": 0.15, "height": 0.2, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 30.0, "twist": 20.0, "mass": 3.0},
		{"name": "DEF-spine003", "shape": "capsule", "radius": 0.15, "height": 0.2, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 30.0, "twist": 20.0, "mass": 3.0},
		{"name": "DEF-head", "shape": "sphere", "radius": 0.13, "height": 0.0, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 40.0, "twist": 30.0, "mass": 2.0},
		{"name": "DEF-upper_armL", "shape": "capsule", "radius": 0.08, "height": 0.26, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 60.0, "twist": 40.0, "mass": 1.5},
		{"name": "DEF-forearmL", "shape": "capsule", "radius": 0.07, "height": 0.26, "joint": PhysicalBone.JOINT_TYPE_HINGE, "min": -100.0, "max": 0.0, "mass": 1.2},
		{"name": "DEF-upper_armR", "shape": "capsule", "radius": 0.08, "height": 0.26, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 60.0, "twist": 40.0, "mass": 1.5},
		{"name": "DEF-forearmR", "shape": "capsule", "radius": 0.07, "height": 0.26, "joint": PhysicalBone.JOINT_TYPE_HINGE, "min": -100.0, "max": 0.0, "mass": 1.2},
		{"name": "DEF-thighL", "shape": "capsule", "radius": 0.11, "height": 0.36, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 60.0, "twist": 30.0, "mass": 3.0},
		{"name": "DEF-shinL", "shape": "capsule", "radius": 0.09, "height": 0.36, "joint": PhysicalBone.JOINT_TYPE_HINGE, "min": 0.0, "max": 110.0, "mass": 2.0},
		{"name": "DEF-thighR", "shape": "capsule", "radius": 0.11, "height": 0.36, "joint": PhysicalBone.JOINT_TYPE_CONE, "swing": 60.0, "twist": 30.0, "mass": 3.0},
		{"name": "DEF-shinR", "shape": "capsule", "radius": 0.09, "height": 0.36, "joint": PhysicalBone.JOINT_TYPE_HINGE, "min": 0.0, "max": 110.0, "mass": 2.0},
	]

	for cfg in bone_configs:
		var bone_idx = skel.find_bone(cfg.name)
		if bone_idx == -1:
			continue
		var pb = PhysicalBone.new()
		pb.name = "PhysicalBone_" + cfg.name
		pb.bone_name = cfg.name
		pb.mass = cfg.get("mass", 2.0)
		pb.friction = 0.8
		pb.bounce = 0.1
		pb.joint_type = cfg.joint

		if cfg.joint == PhysicalBone.JOINT_TYPE_CONE:
			pb.set("joint_constraints/swing_span", cfg.get("swing", 45.0))
			pb.set("joint_constraints/twist_span", cfg.get("twist", 30.0))
		elif cfg.joint == PhysicalBone.JOINT_TYPE_HINGE:
			pb.set("joint_constraints/angular_limit_enabled", true)
			pb.set("joint_constraints/angular_limit_lower", cfg.get("min", -90.0))
			pb.set("joint_constraints/angular_limit_upper", cfg.get("max", 90.0))

		var cs = CollisionShape.new()
		if cfg.shape == "capsule":
			var cap = CapsuleShape.new()
			cap.radius = cfg.radius
			cap.height = cfg.height
			cs.shape = cap
		else:
			var sph = SphereShape.new()
			sph.radius = cfg.radius
			cs.shape = sph
		pb.add_child(cs)
		skel.add_child(pb)
	# PhysicalBone puede conservar simulacion al entrar al arbol. El estado normal
	# del piloto siempre arranca sin ragdoll; begin_ragdoll() los activa al morir.
	skel.physical_bones_stop_simulation()

func begin_ragdoll() -> void:
	if is_ragdoll:
		return
	is_ragdoll = true

	var skel = _get_skeleton()
	if skel:
		_ensure_physical_bones()

	if _body_collision_shape and is_instance_valid(_body_collision_shape):
		_body_collision_shape.disabled = true
	else:
		var main_cs = get_node_or_null("CollisionShape")
		if main_cs:
			main_cs.disabled = true

	if animator and is_instance_valid(animator) and animator.has_method("pause_for_ragdoll"):
		animator.pause_for_ragdoll()

	if skel:
		skel.physical_bones_start_simulation()
		var init_vel = velocity
		if init_vel.length_squared() > 0.001:
			for child in skel.get_children():
				if child is PhysicalBone:
					child.apply_central_impulse(init_vel * child.mass)

func end_ragdoll() -> void:
	is_ragdoll = false

	var skel = _get_skeleton()
	if skel:
		_clear_physical_bones(skel)

	if _body_collision_shape and is_instance_valid(_body_collision_shape):
		_body_collision_shape.disabled = false
	else:
		var main_cs = get_node_or_null("CollisionShape")
		if main_cs:
			main_cs.disabled = false

	if animator and is_instance_valid(animator) and animator.has_method("resume_from_ragdoll"):
		animator.resume_from_ragdoll()


func _clear_physical_bones(skel: Skeleton) -> void:
	# No se preparan huesos físicos al spawn: tenerlos dormidos igualmente deja cuerpos
	# residuales en el origen si una instancia anterior fue reserializada por el editor.
	# Se crean sólo al morir y se retiran por completo al volver al control normal.
	skel.physical_bones_stop_simulation()
	for child in skel.get_children():
		if child is PhysicalBone:
			skel.remove_child(child)
			child.queue_free()

func _on_suit_breached() -> void:
	begin_ragdoll()
	var teleport_system = get_tree().get_root().find_node("TeleportSystem", true, false)
	if teleport_system and teleport_system.has_method("_on_player_killed"):
		teleport_system._on_player_killed()
	else:
		push_warning("[PlayerControllerV2] suit_breached sin TeleportSystem: no hay respawn.")

# Vía de daño genérica (compat con la ruta has_method("take_damage") de GasArea3D).
func take_damage(amount: float) -> void:
	if is_instance_valid(thermal_resistance) and thermal_resistance.has_method("apply_heat"):
		thermal_resistance.apply_heat(amount)

func _ensure_player_audio_listener() -> void:
	if not (_audio_listener and is_instance_valid(_audio_listener)):
		_audio_listener = Listener.new()
		_audio_listener.name = "AudioListener"
		_audio_listener.transform.origin = Vector3(0, 1.6, 0)
		add_child(_audio_listener)
	if _audio_listener.has_method("make_current"):
		_audio_listener.make_current()

func _should_force_unshaded_player_visuals() -> bool:
	return false

func _should_reduce_camera_particles() -> bool:
	return false

func _should_disable_auto_align_for_profile() -> bool:
	return false

func _should_throttle_animator_for_profile() -> bool:
	# FD-299: en el tier LOW (Mali-G31) el animator era ~2.7 ms de un tick de ~18 ms, y con
	# el render por debajo de 12 fps la mayoria de esos pasos nunca llegaba a pantalla.
	var gate = get_node_or_null("/root/GLES3VendorGate")
	return gate != null and gate.is_low_tier()

func _apply_camera_particle_policy() -> void:
	var dust = _get_camera_space_dust()
	if not is_instance_valid(dust):
		return
	var should_reduce = _should_reduce_camera_particles()
	if "emitting" in dust:
		dust.emitting = not should_reduce

func _apply_weak_visual_policy_if_needed_deferred() -> void:
	if not _should_force_unshaded_player_visuals():
		return
	var fake_shadow = get_node_or_null("Visual/Pivot/FakeShadow")
	# Con el backport de blob shadows el nodo no dibuja malla (la sombra real la
	# proyecta el caster); no hay que re-mostrarlo acá.
	var fake_shadow_is_blob: bool = fake_shadow != null and fake_shadow.has_method("is_blob_mode") and fake_shadow.is_blob_mode()
	if fake_shadow and not fake_shadow_is_blob and fake_shadow is MeshInstance:
		fake_shadow.visible = true
		fake_shadow.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		if fake_shadow.has_method("set_process"):
			fake_shadow.set_process(true)
		if fake_shadow.has_method("set_physics_process"):
			fake_shadow.set_physics_process(false)
	var pass_count = max(1, PLAYER_WEAK_VISUAL_REAPPLY_FRAMES)
	for i in range(pass_count):
		_force_unshaded_meshes_recursive(get_node_or_null("Visual"))
		if i < pass_count - 1:
			yield(get_tree(), "idle_frame")

func _force_unshaded_meshes_recursive(node: Node) -> void:
	if not is_instance_valid(node):
		return
	if node is MeshInstance:
		_apply_unshaded_mesh_policy(node as MeshInstance)
	for child in node.get_children():
		if child is Node:
			_force_unshaded_meshes_recursive(child)

func _apply_unshaded_mesh_policy(mesh_node: MeshInstance) -> void:
	if not is_instance_valid(mesh_node):
		return
	var surface_count := mesh_node.get_surface_material_count()
	if surface_count <= 0 and mesh_node.mesh:
		surface_count = mesh_node.mesh.get_surface_count()
	for i in range(surface_count):
		var mat = mesh_node.get_surface_material(i)
		if mat == null and mesh_node.mesh:
			mat = mesh_node.mesh.surface_get_material(i)
		if mat is SpatialMaterial:
			var spatial_mat = mat as SpatialMaterial
			if not spatial_mat.resource_local_to_scene:
				var duplicated = spatial_mat.duplicate()
				if duplicated is SpatialMaterial:
					spatial_mat = duplicated
			spatial_mat.flags_unshaded = true
			spatial_mat.flags_do_not_receive_shadows = true
			mesh_node.set_surface_material(i, spatial_mat)
	mesh_node.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF

func _disable_visual_rig_for_rl() -> void:
	var anim_tree = get_node_or_null("Visual/Pivot/AnimationTree")
	if anim_tree and "active" in anim_tree:
		anim_tree.active = false
	var skeleton = get_node_or_null("Visual/Pivot/Skeleton")
	if skeleton:
		skeleton.queue_free()
	var fake_shadow = get_node_or_null("Visual/Pivot/FakeShadow")
	if fake_shadow:
		fake_shadow.queue_free()
	var jump_sfx = get_node_or_null("Visual/Pivot/JumpSFX")
	if jump_sfx:
		jump_sfx.queue_free()
	var footstep = get_node_or_null("Visual/Pivot/FootstepDetector")
	if footstep:
		footstep.queue_free()
	var omni = get_node_or_null("Visual/OmniLight")
	if omni:
		omni.queue_free()
	var dust = _get_camera_space_dust()
	if dust:
		if "emitting" in dust:
			dust.emitting = false
		dust.queue_free()
	if animator:
		animator.set_process(false)
		animator.set_physics_process(false)

func _get_camera_space_dust() -> Node:
	var cam := _cached_cam
	if not is_instance_valid(cam) and camera_rig:
		cam = _find_camera(camera_rig)
	if not is_instance_valid(cam):
		return null
	return cam.get_node_or_null("SpaceDust")

func _find_camera(node: Node) -> Camera:
	if not node:
		return null
	if node is Camera:
		return node as Camera
	for i in range(node.get_child_count()):
		var cam = _find_camera(node.get_child(i))
		if cam:
			return cam
	return null

func _ensure_primary_camera_current() -> void:
	# FD-316 (tarea K2): mismo dueno unico de la camara que force_camera_current: en
	# render-esclavo (rol activo o ventana de armado del offload) no se re-arma la camara
	# del jugador por logica local.
	if _remote_camera_owner():
		return
	if not _cached_cam or not is_instance_valid(_cached_cam):
		return
	var viewport_cam = get_viewport().get_camera() if get_viewport() else null
	if viewport_cam == null:
		_cached_cam.current = true
		return
	if viewport_cam == _cached_cam:
		return
	var cam_path = String(viewport_cam.get_path())
	if cam_path.find("/CameraTransition/Camera") != -1 or cam_path.find("/ShaderCacheManager") != -1:
		_cached_cam.current = true

func _find_spring_arm(node: Node) -> Node:
	if not node:
		return null
	if node is SpringArm or node.has_method("get_hit_length"):
		return node
	for i in range(node.get_child_count()):
		var arm = _find_spring_arm(node.get_child(i))
		if arm:
			return arm
	return null

func _get_camera_to_rig_basis() -> Basis:
	if not camera_rig or not _cached_cam: return Basis.IDENTITY
	var b = Basis.IDENTITY
	var curr = _cached_cam
	while curr and curr != camera_rig and curr != self:
		b = curr.transform.basis * b
		curr = curr.get_parent()
	return b

func _get_rig_child_offset() -> Vector3:
	# Returns the local translation from CameraRig node to the start of the SpringArm
	if not camera_rig: return Vector3.ZERO
	var l_pos = Vector3.ZERO
	var arm = _find_spring_arm(camera_rig)
	var curr = arm
	while curr and curr != camera_rig:
		l_pos = curr.transform.basis * l_pos + curr.transform.origin
		curr = curr.get_parent()
	return l_pos

func snap_rig_to_camera_orbit(target_cam_pos: Vector3, target_fov: float = 70.0) -> void:
	"""
	Robustly calculates and sets yaw/pitch to place the player camera at target_cam_pos.
	Also synchronizes FOV and SpringArm length.
	"""
	# 1. Clean mouse buffer
	if input_provider and input_provider.has_method("clear_buffer"):
		input_provider.clear_buffer()

	# 2. Sync FOV
	base_fov = target_fov
	
	# 3. Find the pivot center (the world position of the SpringArm root)
	var rig_origin = camera_rig.global_transform.origin if camera_rig else global_transform.origin + Vector3.UP * base_rig_y
	var l_pivot = _get_rig_child_offset()
	var pivot_world_pos = rig_origin + global_transform.basis.xform(l_pivot)
	
	var dir_to_cam = (target_cam_pos - pivot_world_pos)
	var dist = dir_to_cam.length()
	if dist < 0.01: return
	dir_to_cam /= dist
	
	# 3. Calculate desired WORLD basis (Z points to camera)
	var z_axis = dir_to_cam
	var x_axis = Vector3.UP.cross(z_axis).normalized()
	if x_axis.length_squared() < 0.001: x_axis = Vector3.RIGHT
	var y_axis = z_axis.cross(x_axis).normalized()
	var desired_world_basis = Basis(x_axis, y_axis, z_axis)
	
	# 4. Convert World Basis to local Rig Basis (Target = GlobalPlayer * Rig * Children)
	# RigTarget = Player.inv * Target * Children.inv
	var inherent_b = _get_camera_to_rig_basis()
	var rig_local_basis = global_transform.basis.inverse() * desired_world_basis * inherent_b.inverse()
	
	# 5. Extract Yaw and Pitch using Godot's Euler YXZ (which matches our R_y * R_x)
	var euler = rig_local_basis.get_euler()
	yaw = euler.y
	pitch = euler.x
	
	# 6. Apply immediately to prevent ANY discrepancy in Frame 1
	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		var arm = _find_spring_arm(camera_rig)
		if arm:
			arm.spring_length = clamp(dist, 1.0, 50.0)
			base_spring_length_3d = arm.spring_length
			current_spring_length = arm.spring_length
		camera_rig.force_update_transform()
		if _cached_cam:
			_cached_cam.fov = base_fov

	yaw_deg = rad2deg(yaw)
	pitch_deg = rad2deg(pitch)


# La vista del jugador (orbita, distancia y FOV) para volver a ella exactamente, p. ej. al salir de una
# pantalla diegetica: CinematicManager la guarda al entrar (restore_view_on_exit) y la restaura al salir.
func capture_camera_view() -> Dictionary:
	return {"yaw": yaw, "pitch": pitch, "spring": base_spring_length_3d, "fov": base_fov}

func restore_camera_view(view: Dictionary) -> void:
	if input_provider and input_provider.has_method("clear_buffer"):
		input_provider.clear_buffer()
	yaw = float(view.get("yaw", yaw))
	pitch = float(view.get("pitch", pitch))
	base_spring_length_3d = float(view.get("spring", base_spring_length_3d))
	base_fov = float(view.get("fov", base_fov))
	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.force_update_transform()
	if _cached_spring_arm:
		current_spring_length = base_spring_length_3d
		_cached_spring_arm.spring_length = base_spring_length_3d
	if _cached_cam:
		_cached_cam.fov = base_fov
	yaw_deg = rad2deg(yaw)
	pitch_deg = rad2deg(pitch)

# Zoom visual de la orbita pasiva (T5): mueve solo el spring arm. No toca la vista guardada;
# restore_camera_view la devuelve al reanudar. El arm tiene que procesar en pausa (ver
# set_idle_orbit_camera_active) para que spring_length mueva current_length.
func set_idle_orbit_zoom(spring_length: float) -> void:
	if spring_length <= 0.0:
		return
	if _cached_spring_arm == null:
		_cached_spring_arm = _find_spring_arm(camera_rig)
	if _cached_spring_arm == null:
		return
	current_spring_length = spring_length
	_cached_spring_arm.spring_length = spring_length

# Cabeza siguiendo a la camara de la orbita (no-low-end): reenvia al animator solo el
# head-look, sin avanzar el resto de la animacion congelada.
func step_idle_orbit_head_look(dt: float) -> void:
	if animator and is_instance_valid(animator) and animator.has_method("update_head_look_for_orbit"):
		animator.update_head_look_for_orbit(dt)

# El KinematicArm3D corre en _physics_process y por defecto queda pausado con el arbol: en la
# orbita pasiva tiene que seguir procesando para que el zoom (spring_length -> current_length)
# y la colision de camara funcionen. Solo durante la orbita; al salir vuelve a INHERIT.
func set_idle_orbit_camera_active(active: bool) -> void:
	if _cached_spring_arm == null:
		_cached_spring_arm = _find_spring_arm(camera_rig)
	if _cached_spring_arm == null:
		return
	_cached_spring_arm.pause_mode = Node.PAUSE_MODE_PROCESS if active else Node.PAUSE_MODE_INHERIT

func align_exit_from_cinematic(target_cam: Camera) -> void:
	"""
	Aligns player rig heading from the cinematic camera but restores the
	player's pitch and zoom (FOV/spring) to third-person defaults.
	"""
	if not target_cam or not is_instance_valid(target_cam):
		return

	var preserved_pitch := pitch
	var preserved_base_fov := base_fov
	var preserved_base_spring := base_spring_length_3d

	# Reuse robust yaw solving from orbit snap.
	snap_rig_to_camera_orbit(target_cam.global_transform.origin, target_cam.fov)

	# Restore player defaults (prefer explicitly saved pre-cinematic values when available).
	var restored_spring := preserved_base_spring
	var restored_fov := preserved_base_fov
	if _restore_spring_length > 0.0:
		restored_spring = _restore_spring_length
	if _restore_fov > 0.0:
		restored_fov = _restore_fov

	base_spring_length_3d = restored_spring
	base_fov = restored_fov

	# Keep cinematic-aligned yaw, but restore player's vertical look.
	pitch = preserved_pitch
	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.force_update_transform()
	if _cached_spring_arm:
		current_spring_length = base_spring_length_3d
		_cached_spring_arm.spring_length = base_spring_length_3d
	if _cached_cam:
		_cached_cam.fov = base_fov

	yaw_deg = rad2deg(yaw)
	pitch_deg = rad2deg(pitch)

func _get_move_direction(input_vector: Vector2, mode = -1, camera_basis = null) -> Vector3:
	# print("[PlayerController] _get_move_direction called with mode: %d" % mode)
	if mode == -1:
		if CinematicManager.is_input_latched():
			mode = CinematicManager.latched_control_mode
		else:
			mode = CinematicManager.get_control_mode()
		
	if camera_basis == null:
		# Pass input magnitude to allow Latch release check
		camera_basis = CinematicManager.get_movement_basis(input_vector.length())
		# FD-316: en el sim host el nivel simulado vive en un Viewport oculto, asi que
		# CinematicManager.get_active_camera() no encuentra camara y devuelve Basis.IDENTITY:
		# el movimiento salia en ejes de MUNDO. La fuente de normal-play es la CAMARA
		# (get_active_camera().basis), NO el rig: el rig carga camera_basis_prefix (180° en Y)
		# y usar su basis espeja ambos ejes (W↔S, A↔D). Usar la camara propia del rig.
		if CinematicManager.get_active_camera() == null and not CinematicManager.is_input_latched():
			var sim_cam = _cached_cam
			if sim_cam == null or not is_instance_valid(sim_cam):
				sim_cam = _find_camera(camera_rig)
			if sim_cam != null and is_instance_valid(sim_cam):
				camera_basis = sim_cam.global_transform.basis
			elif camera_rig != null and is_instance_valid(camera_rig):
				camera_basis = camera_rig.global_transform.basis

	var res = Vector3.ZERO
	var sim_up: Vector3 = get_sim_up()
	match mode:
		CinematicManager.ControlMode.FREE:
			# Relative to camera (Standard Third Person). Proyecta sobre el plano
			# perpendicular al up de simulación: en SPIN_REAL el up es radial y
			# anular Y sacaría el movimiento del horizonte del jugador.
			var fwd = - camera_basis.z
			fwd -= sim_up * fwd.dot(sim_up)
			if fwd.length_squared() > 0.0001:
				fwd = fwd.normalized()
			
			var rt = camera_basis.x
			rt -= sim_up * rt.dot(sim_up)
			if rt.length_squared() > 0.0001:
				rt = rt.normalized()
			
			# mapping: Right (+X), Forward (-Y)
			res = (rt * input_vector.x + fwd * (-input_vector.y))

		
		CinematicManager.ControlMode.LOCKED_VIEW:
			# Relative to camera depth (Up = Into screen)
			var forward = - camera_basis.z
			forward -= sim_up * forward.dot(sim_up)
			if forward.length_squared() > 0.0001:
				forward = forward.normalized()
			var right = camera_basis.x
			right -= sim_up * right.dot(sim_up)
			if right.length_squared() > 0.0001:
				right = right.normalized()
			
			# mapping: Right (+X), Forward (-Y)
			res = (right * input_vector.x + forward * (-input_vector.y))

		CinematicManager.ControlMode.FIXED_AXIS:
			# Absolute World Axis
			res = Vector3(input_vector.x, 0, input_vector.y)
		
		_:
			res = Vector3(input_vector.x, 0, input_vector.y)

	if res.length_squared() > 0.001:
		var raw_fwd = - camera_basis.z
		raw_fwd.y = 0
		# print("[MoveDir] mode=%d in_y=%.3f fwd_basis_z=%s raw_fwd=%s fwd_norm=%s res=%s" % [mode, input_vector.y, camera_basis.z, raw_fwd, raw_fwd.normalized(), res])
	return res

func _get_support_normal() -> Vector3:
	if is_instance_valid(movement_logic) and movement_logic.has_method("get_floor_normal"):
		var floor_normal = movement_logic.get_floor_normal()
		if floor_normal is Vector3 and floor_normal.length_squared() > 0.25:
			return floor_normal.normalized()
	return _up

func _project_vector_onto_support_plane(vector: Vector3) -> Vector3:
	var support_normal := _get_support_normal()
	var projected := vector - support_normal * vector.dot(support_normal)
	return projected

func _get_push_plane_direction(vector: Vector3, fallback: Vector3 = Vector3.ZERO) -> Vector3:
	var projected := _project_vector_onto_support_plane(vector)
	if projected.length_squared() > 0.0001:
		return projected.normalized()
	if fallback.length_squared() > 0.0001:
		var fallback_projected := _project_vector_onto_support_plane(fallback)
		if fallback_projected.length_squared() > 0.0001:
			return fallback_projected.normalized()
	return Vector3.ZERO

func _update_camera_orbit_state(dt: float, input: InputDataV2, allow_auto_align: bool = true, allow_move_turn_input: bool = true) -> void:
	# Camera Orbit Logic (Third Person)
	if _rl_fast_controller:
		if input and input.mouse_delta:
			yaw -= input.mouse_delta.x * mouse_sensitivity
			var mouse_y_fast = - input.mouse_delta.y if invert_mouse_y else input.mouse_delta.y
			pitch -= mouse_y_fast * mouse_sensitivity
		pitch = clamp(pitch, deg2rad(min_pitch), deg2rad(max_pitch))
		_apply_orbit_zoom_delta(input.zoom_delta)
		if input.fov_override > 0.0:
			base_fov = input.fov_override
	else:
		var active_zone_mode = CinematicManager.get_control_mode()
		if active_zone_mode == CinematicManager.ControlMode.FREE:
			if input:
				var orbit_move_vec = input.move_vec if allow_move_turn_input else Vector2.ZERO
				if _traversal_strafe_latch_active:
					orbit_move_vec = Vector2.ZERO
					movement_logic.is_tank_turn_mode = false
					movement_logic.camera_input_timer = 0.0
					movement_logic.current_turn_time = 0.0
				movement_logic.update_tank_mode(dt, input.mouse_delta, orbit_move_vec, input.jump, input.sprint, input.hardware_mouse_active)
				yaw -= input.mouse_delta.x * mouse_sensitivity
				var mouse_y = - input.mouse_delta.y if invert_mouse_y else input.mouse_delta.y
				pitch -= mouse_y * mouse_sensitivity
				yaw += movement_logic.get_tank_yaw_delta(dt, orbit_move_vec)
				if allow_auto_align and enable_auto_align and not movement_logic.is_tank_turn_mode:
					if movement_logic.camera_input_timer > auto_align_delay:
						var wish_dir = movement_logic.wish_direction
						if wish_dir.length_squared() > 0.5:
							# El rig lleva prefijo de 180 grados en Y: el forward visual de la
							# camara es Basis(UP, yaw).z, no -basis.z. Alinear "mirando hacia
							# donde camina el jugador" exige atan2(wish.x, wish.z); con los
							# signos invertidos el target cae exactamente a PI del yaw actual,
							# el gap queda en el borde de wrapf(-PI, PI) y lerp_angle gira en
							# espiral a ~540 grados/s (ademas de ser caotico: el signo del paso
							# depende de ulps de float y rompe el replay determinista).
							var target_yaw = atan2(wish_dir.x, wish_dir.z)
							yaw = lerp_angle(yaw, target_yaw, auto_align_speed * dt)
			pitch = clamp(pitch, deg2rad(min_pitch), deg2rad(max_pitch))

		var active_cam = CinematicManager.get_active_camera()
		var can_zoom_cinematic = enable_cinematic_zoom and active_cam and is_instance_valid(active_cam) and active_cam != _cached_cam
		if can_zoom_cinematic:
			if _cinematic_zoom_target_cam != active_cam:
				_cinematic_zoom_target_cam = active_cam
				_cinematic_zoom_target_fov = active_cam.fov

			if abs(input.zoom_delta) > 0.01:
				_cinematic_zoom_target_fov = clamp(
					_cinematic_zoom_target_fov + (input.zoom_delta * cinematic_zoom_speed),
					cinematic_zoom_min_fov,
					cinematic_zoom_max_fov
				)

			var zoom_t = clamp(cinematic_zoom_lerp_speed * dt, 0.0, 1.0)
			active_cam.fov = lerp(active_cam.fov, _cinematic_zoom_target_fov, zoom_t)
		else:
			_cinematic_zoom_target_cam = null
			_cinematic_zoom_target_fov = -1.0
			_apply_orbit_zoom_delta(input.zoom_delta)

		if input.fov_override > 0.0:
			base_fov = input.fov_override

	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.force_update_transform()

	yaw_deg = rad2deg(yaw)
	pitch_deg = rad2deg(pitch)

func _update_camera_view(dt: float, arm_extension: float = 0.0) -> void:
	if (not _rl_skip_camera_updates) and _cached_spring_arm:
		var arm_target := base_spring_length_3d + arm_extension
		if is_crouching:
			arm_target *= clamp(crouch_camera_zoom_ratio, 0.3, 1.0)
		current_spring_length = lerp(current_spring_length, arm_target, 4.0 * dt)
		_cached_spring_arm.spring_length = current_spring_length

	if (not _rl_skip_camera_updates) and _cached_cam and abs(_cached_cam.fov - base_fov) > 0.01:
		_cached_cam.fov = lerp(_cached_cam.fov, base_fov, 4.0 * dt)

	_update_camera_rig_vertical(dt)

func _update_camera_rig_vertical(dt: float) -> void:
	if not camera_rig or _rl_skip_camera_updates:
		return
	if is_spin_real_active():
		# En SPIN_REAL el +Y del pilot es `_up` (radial en placa 0), no el Y de
		# mundo. El rig es hijo del pilot: su offset debe ser local.
		camera_rig.transform.origin = Vector3(0.0, base_rig_y - _crouch_camera_drop(), 0.0)
		_camera_rig_y_initialized = false
		return
	if not _camera_rig_y_initialized:
		_camera_rig_y_smoothed_global = global_transform.origin.y + base_rig_y
		_camera_rig_y_initialized = true
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true
		return

	var target_global_y := global_transform.origin.y + base_rig_y - _crouch_camera_drop()
	var ots_follow_weight := _update_ots_camera_follow_weight(dt)
	var grounded := _floor_contact() or _just_stepped or _step_grounded_timer > 0.0
	var step_transition := _just_stepped or _step_grounded_timer > 0.0
	var rising := not grounded and velocity.y > 0.05
	if grounded:
		_camera_rig_airborne_anchor_global = target_global_y
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true
	elif _camera_rig_was_grounded:
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = false

	if rising:
		_camera_rig_airborne_rise_time += dt
		var effective_lazy_delay: float = lerp(camera_rig_jump_lazy_delay, 0.0, ots_follow_weight)
		var effective_lazy_deadzone: float = lerp(camera_rig_jump_lazy_deadzone, 0.0, ots_follow_weight)
		if _camera_rig_airborne_rise_time < effective_lazy_delay:
			target_global_y = min(target_global_y, _camera_rig_airborne_anchor_global)
		else:
			target_global_y = max(
				_camera_rig_airborne_anchor_global,
				target_global_y - effective_lazy_deadzone
			)
	else:
		_camera_rig_airborne_rise_time = 0.0 if grounded else _camera_rig_airborne_rise_time

	var speed := camera_rig_y_ground_snap_speed if grounded else (camera_rig_y_follow_speed if rising else camera_rig_y_fall_follow_speed)
	if step_transition:
		speed = camera_rig_step_snap_speed
	if not grounded:
		speed = lerp(speed, ots_camera_follow_speed, ots_follow_weight)
	var t := clamp(speed * dt, 0.0, 1.0)
	_camera_rig_y_smoothed_global = lerp(_camera_rig_y_smoothed_global, target_global_y, t)

	# Clamp max lag so camera doesn't get left behind excessively
	var lag := target_global_y - _camera_rig_y_smoothed_global
	if abs(lag) > camera_rig_y_max_lag:
		_camera_rig_y_smoothed_global = target_global_y - sign(lag) * camera_rig_y_max_lag

	# Convert smoothed global Y back to local offset
	camera_rig.transform.origin.y = _camera_rig_y_smoothed_global - global_transform.origin.y

func _crouch_camera_drop() -> float:
	# Camera follows the head down: the collider keeps its feet and loses
	# (standing - crouched) total height, so the head drops by that same delta.
	if not is_crouching:
		return 0.0
	var delta := _standing_capsule_total_height - _crouched_capsule_total_height
	if delta <= 0.0:
		return 0.0
	return delta * clamp(crouch_camera_drop_ratio, 0.0, 1.0)

func _update_ots_camera_follow_weight(dt: float) -> float:
	var start_len := max(ots_blend_start_distance, ots_blend_full_distance + 0.001)
	var full_len := max(ots_blend_full_distance, 0.001)
	var effective_len := _get_effective_camera_arm_length()
	var raw_weight := 1.0 - clamp((effective_len - full_len) / (start_len - full_len), 0.0, 1.0)
	_ots_camera_follow_weight = lerp(
		_ots_camera_follow_weight,
		raw_weight,
		1.0 - exp(-max(ots_camera_follow_blend_speed, 0.0) * max(dt, 0.0))
	)
	return _ots_camera_follow_weight

func _get_effective_camera_arm_length() -> float:
	var target_len := current_spring_length
	if _cached_spring_arm and is_instance_valid(_cached_spring_arm):
		var spring_len = _cached_spring_arm.get("spring_length")
		if spring_len != null:
			target_len = float(spring_len)
		var current_len = _cached_spring_arm.get("current_length")
		if current_len != null:
			return min(float(current_len), target_len)
	return target_len

func _is_camera_zoom_out_blocked() -> bool:
	return (
		_cached_spring_arm
		and is_instance_valid(_cached_spring_arm)
		and _cached_spring_arm.has_method("is_zoom_out_blocked")
		and _cached_spring_arm.is_zoom_out_blocked()
	)

func _apply_orbit_zoom_delta(zoom_delta: float) -> void:
	if abs(zoom_delta) <= 0.01:
		return
	if zoom_delta > 0.0 and _is_camera_zoom_out_blocked():
		return
	base_spring_length_3d = clamp(
		base_spring_length_3d + zoom_delta,
		max(camera_zoom_min_distance, 0.1),
		max(camera_zoom_max_distance, camera_zoom_min_distance)
	)

func _update_camera_collision_mask_state(dt: float) -> void:
	if not _cached_spring_arm:
		return
	var suppress_collision := has_meta("airlock_tracking_suspended") \
		and bool(get_meta("airlock_tracking_suspended"))
	if traversal_logic and traversal_logic.is_active:
		var state = traversal_logic.current_state
		suppress_collision = suppress_collision \
			or state == traversal_logic.TraversalState.HANGING \
			or state == traversal_logic.TraversalState.MANTLING
	if suppress_collision:
		_camera_collision_grace_left = max(_camera_collision_grace_left, traversal_camera_collision_grace)
	else:
		_camera_collision_grace_left = max(0.0, _camera_collision_grace_left - dt)
	_cached_spring_arm.collision_mask = 0 if _camera_collision_grace_left > 0.0 else base_collision_mask

func _get_traversal_detach_normal() -> Vector3:
	if not traversal_logic:
		return -global_transform.basis.z
	if traversal_logic.current_state == traversal_logic.TraversalState.CLIMBING:
		if traversal_logic.ladder_normal.length_squared() > 0.001:
			return -traversal_logic.ladder_normal.normalized()
	elif traversal_logic.current_state == traversal_logic.TraversalState.HANGING or traversal_logic.current_state == traversal_logic.TraversalState.MANTLING:
		if traversal_logic.ledge_normal.length_squared() > 0.001:
			return -traversal_logic.ledge_normal.normalized()
	return -global_transform.basis.z

func _find_nearby_ladder_for_crouch() -> Node:
	if _ladder_regrab_cooldown > 0.0:
		return null
	var top_margin = traversal_logic.ladder_crouch_top_margin if traversal_logic else 0.35
	var below_margin = traversal_logic.ladder_crouch_vertical_below_margin if traversal_logic else 0.8
	var above_margin = traversal_logic.ladder_crouch_vertical_above_margin if traversal_logic else 1.0
	var lateral_limit := traversal_logic.ladder_crouch_lateral_limit if traversal_logic else 0.9
	var depth_limit := traversal_logic.ladder_crouch_depth_limit if traversal_logic else 0.9
	var ladders = get_tree().get_nodes_in_group("ladder")
	var best_ladder: Node = null
	var best_score := INF
	var player_pos = global_transform.origin
	for ladder in ladders:
		if not is_instance_valid(ladder):
			continue
		if "is_interactable" in ladder and not ladder.is_interactable:
			continue
		var anchor = ladder.get_climb_anchor() if ladder.has_method("get_climb_anchor") else ladder.global_transform.origin
		var normal = -ladder.global_transform.basis.z
		var right = normal.cross(_up).normalized()
		var rel = player_pos - anchor
		var lateral = abs(rel.dot(right))
		var depth = abs(rel.dot(normal))
		var limits = ladder.get_climb_limits() if ladder.has_method("get_climb_limits") else Vector2(-1.5, 1.5)
		var vertical = rel.y
		if vertical < limits.y - top_margin:
			continue
		var within_vertical = vertical >= limits.x - below_margin and vertical <= limits.y + above_margin
		var within_lateral = lateral <= lateral_limit
		var within_depth = depth <= depth_limit
		if not within_vertical or not within_lateral or not within_depth:
			continue
		var clamped_vertical = clamp(vertical, limits.x, limits.y)
		var score = lateral * lateral + depth * depth + abs(vertical - clamped_vertical) * 0.25
		if score < best_score:
			best_score = score
			best_ladder = ladder
	return best_ladder

func _can_auto_enter_ladder(ladder: Node) -> bool:
	if not is_instance_valid(ladder):
		return false
	var anchor = ladder.get_climb_anchor() if ladder.has_method("get_climb_anchor") else ladder.global_transform.origin
	var normal = -ladder.global_transform.basis.z
	var right = normal.cross(_up).normalized()
	var rel = global_transform.origin - anchor
	var limits = ladder.get_climb_limits() if ladder.has_method("get_climb_limits") else Vector2(-1.5, 1.5)
	var below_margin := traversal_logic.ladder_auto_enter_vertical_below_margin if traversal_logic else 0.35
	var above_margin := traversal_logic.ladder_auto_enter_vertical_above_margin if traversal_logic else 0.55
	var lateral_limit := traversal_logic.ladder_auto_enter_lateral_limit if traversal_logic else 0.55
	var depth_limit := traversal_logic.ladder_auto_enter_depth_limit if traversal_logic else 0.55
	var vertical = rel.y
	var lateral = abs(rel.dot(right))
	var depth = abs(rel.dot(normal))
	return (
		vertical >= limits.x - below_margin
		and vertical <= limits.y + above_margin
		and lateral <= lateral_limit
		and depth <= depth_limit
	)

func _find_nearby_ledge_for_crouch() -> Node:
	if _ledge_regrab_cooldown > 0.0:
		return null
	var min_vertical_from_above := traversal_logic.ledge_crouch_min_vertical_from_above if traversal_logic else 0.05
	var max_vertical_from_above := traversal_logic.ledge_crouch_max_vertical_from_above if traversal_logic else 2.6
	var lateral_margin := traversal_logic.ledge_crouch_lateral_margin if traversal_logic else 0.35
	var depth_limit := traversal_logic.ledge_crouch_depth_limit if traversal_logic else 1.35
	var ledges = get_tree().get_nodes_in_group("ledge")
	var best_ledge: Node = null
	var best_score := INF
	var player_pos = global_transform.origin
	for ledge in ledges:
		if not is_instance_valid(ledge):
			continue
		if not (ledge is PhysicsBody):
			continue
		if not ledge.has_method("get_hang_half_width"):
			continue
		if "is_interactable" in ledge and not ledge.is_interactable:
			continue
		var anchor = ledge.global_transform.origin
		var normal = -ledge.global_transform.basis.z
		var tangent = normal.cross(_up).normalized()
		var rel = player_pos - anchor
		var half_width = ledge.get_hang_half_width() if ledge.has_method("get_hang_half_width") else 0.85
		var lateral = abs(rel.dot(tangent))
		var depth = abs(rel.dot(normal))
		var vertical = rel.y
		if vertical < min_vertical_from_above:
			continue
		var within_lateral = lateral <= half_width + lateral_margin
		var within_depth = depth <= depth_limit
		var within_vertical = vertical >= min_vertical_from_above and vertical <= max_vertical_from_above
		if not within_lateral or not within_depth or not within_vertical:
			continue
		var clamped_vertical = clamp(vertical, -0.1, 1.8)
		var score = lateral * lateral + depth * depth + abs(vertical - clamped_vertical) * 0.35
		if vertical > 0.5:
			score -= 0.15
		if score < best_score:
			best_score = score
			best_ledge = ledge
	return best_ledge

func _start_ledge_regrab_cooldown(player_y: float, ledge_y: float) -> void:
	if player_y > ledge_y + 0.1:
		_ledge_regrab_cooldown = max(_ledge_regrab_cooldown, ledge_regrab_cooldown_time_above)
	else:
		_ledge_regrab_cooldown = max(_ledge_regrab_cooldown, ledge_regrab_cooldown_time_below)

func _update_input_edge_state(input: InputDataV2) -> void:
	if input == null:
		_jump_was_pressed = false
		_crouch_was_pressed = false
		return
	_jump_was_pressed = input.jump
	_crouch_was_pressed = input.crouch

func _should_auto_hang_ledge(best_target: Node, _input: InputDataV2) -> bool:
	if not best_target or _ledge_regrab_cooldown > 0.0:
		return false
	var max_rising_velocity := traversal_logic.ledge_auto_hang_max_rising_velocity if traversal_logic else 0.05
	if is_effectively_grounded() and velocity.dot(_up) >= -max_rising_velocity:
		return false
	var anchor = best_target.global_transform.origin
	var normal = -best_target.global_transform.basis.z
	var tangent = normal.cross(_up).normalized()
	var rel = global_transform.origin - anchor
	var half_width = best_target.get_hang_half_width() if best_target.has_method("get_hang_half_width") else 0.85
	var lateral_margin := traversal_logic.ledge_auto_hang_lateral_margin if traversal_logic else 0.28
	var depth_limit := traversal_logic.ledge_auto_hang_depth_limit if traversal_logic else 0.75
	var lateral = abs(rel.dot(tangent))
	var depth = abs(rel.dot(normal))
	var vertical = global_transform.origin.y - anchor.y
	var ledge_height_above_feet = -vertical
	var min_grab_height = max(
		traversal_logic.ledge_auto_hang_min_height if traversal_logic else 0.75,
		_standing_capsule_total_height * (traversal_logic.ledge_auto_hang_min_height_ratio if traversal_logic else 0.42)
	)
	var max_grab_height = max(
		min_grab_height + (traversal_logic.ledge_auto_hang_band_padding if traversal_logic else 0.2),
		min(
			traversal_logic.ledge_auto_hang_max_height if traversal_logic else 1.6,
			_standing_capsule_total_height * (traversal_logic.ledge_auto_hang_max_height_ratio if traversal_logic else 0.9)
		)
	)
	# Auto-hang should only happen when the ledge is within arm/torso reach.
	# If the ledge is too low relative to the feet, the player should keep falling
	# under gravity instead of getting "pulled" down into a hang from the hips/feet.
	if ledge_height_above_feet < min_grab_height:
		return false
	if velocity.dot(_up) > max_rising_velocity:
		return false
	if lateral > half_width + lateral_margin:
		return false
	if depth > depth_limit:
		return false
	return ledge_height_above_feet >= min_grab_height and ledge_height_above_feet <= max_grab_height

func _can_start_mantle() -> bool:
	var mantle_targets = _get_mantle_target_points()
	if mantle_targets.empty():
		return false
	var target_top = mantle_targets["top"]
	if not traversal_logic:
		return false
	if traversal_logic.current_state != traversal_logic.TraversalState.HANGING:
		return false
	var space_state = get_world().direct_space_state

	if not _body_capsule_shape:
		return true
	var stand_shape = CapsuleShape.new()
	stand_shape.radius = _body_capsule_shape.radius
	stand_shape.height = max(0.1, _standing_capsule_height)
	var params = PhysicsShapeQueryParameters.new()
	params.set_shape(stand_shape)
	var shape_basis := _body_collision_shape.transform.basis if _body_collision_shape else Basis.IDENTITY
	params.transform = Transform(global_transform.basis, target_top + _up * 0.08) * Transform(shape_basis, _standing_collision_origin)
	params.exclude = [self]
	params.collision_mask = collision_mask
	var hits = space_state.intersect_shape(params, 1)
	return hits.empty()

func _get_mantle_target_points() -> Dictionary:
	if not traversal_logic:
		return {}
	if traversal_logic.current_state != traversal_logic.TraversalState.HANGING:
		return {}
	var tangent = traversal_logic.ledge_normal.cross(_up).normalized()
	var back_offset := traversal_logic.hang_body_back_offset
	var nominal_vertical = traversal_logic.ledge_anchor_point + tangent * traversal_logic.hang_lateral_offset - traversal_logic.ledge_normal * back_offset + _up * traversal_logic.mantle_up_offset
	var nominal_top = traversal_logic.ledge_anchor_point + tangent * traversal_logic.hang_lateral_offset + _up * traversal_logic.mantle_up_offset + traversal_logic.ledge_normal * traversal_logic.mantle_forward_offset
	var space_state = get_world().direct_space_state
	var support_offsets = [
		Vector3.ZERO,
		tangent * 0.18,
		-tangent * 0.18
	]
	var best_hit = {}
	for offset in support_offsets:
		var from = nominal_top + offset + _up * 0.3
		var to = nominal_top + offset - _up * 1.4
		var hit = space_state.intersect_ray(from, to, [self], collision_mask)
		if hit.empty():
			continue
		if hit.normal.dot(_up) < 0.45:
			continue
		best_hit = hit
		break
	if best_hit.empty():
		return {}
	var support_y = best_hit.position.y + 0.06
	var target_vertical = Vector3(nominal_vertical.x, support_y, nominal_vertical.z)
	var target_top = Vector3(nominal_top.x, support_y, nominal_top.z)
	return {
		"vertical": target_vertical,
		"top": target_top
	}

var _interact_area: Area = null
# Cuanto del giro de la cabeza de Elias (head-look del animator) sigue la zona interactuable, a los
# costados y arriba/abajo. Con 0 queda fija al frente del cuerpo: se tenia que girar el cuerpo
# entero para que algo que se estaba mirando reaccionara.
export(float, 0.0, 1.0) var interact_follows_head := 0.75
var _interact_area_rest := Transform()
var _interact_area_pivot := Vector3.ZERO

func _setup_interact_area():
	if _interact_area: return
	if animator and animator.has_node("InteractArea"):
		_interact_area = animator.get_node("InteractArea")
		_remember_interact_area_rest()
		return

	_interact_area = Area.new()
	_interact_area.name = "InteractArea"
	_interact_area.monitorable = false
	_interact_area.monitoring = true
	# Mismo valor que el InteractArea de Pilot_v2.tscn: 87 = 1|2|4|16|64. Sin bit 1
	# algunos interactuables (FreeAirlockDoor, ValveWheel del hatch) dejan de verse:
	# resuelven por bodies propios en la capa por defecto. Sin 8/32/128: nada solido
	# vive ahi y nunca fue interactuable.
	_interact_area.collision_mask = 87
	var shape = CollisionShape.new()
	var box = BoxShape.new()
	box.extents = Vector3(1.5, 1.0, interact_distance / 2.0) # Widened to maintain contact when off-center
	shape.shape = box
	shape.transform.origin = Vector3(0, 1.0, -interact_distance / 2.0)
	_interact_area.add_child(shape)
	if animator:
		animator.add_child(_interact_area)
	else:
		add_child(_interact_area)
	_remember_interact_area_rest()

# La pose de la zona mirando al frente, y el punto a la altura de la cabeza sobre el que gira: girar
# sobre los pies hundiria o levantaria la caja entera al mirar abajo o arriba.
func _remember_interact_area_rest() -> void:
	_interact_area_rest = _interact_area.transform
	var head_height := 1.5
	for child in _interact_area.get_children():
		if child is CollisionShape:
			head_height = child.transform.origin.y
			break
	_interact_area_pivot = _interact_area_rest.xform(Vector3(0.0, head_height, 0.0))

# La zona interactuable sigue parcialmente a la cabeza. Empujando queda al frente del cuerpo: el
# empuje depende de la direccion del cuerpo, y girar la camara no debe soltar lo que se empuja.
func _aim_interact_area() -> void:
	if not is_instance_valid(_interact_area) or not animator or not animator.has_method("get_head_look"):
		return
	var look: Vector2 = Vector2.ZERO if is_pushing else animator.get_head_look() * interact_follows_head
	var turn := Basis(Vector3.UP, look.x) * Basis(Vector3.RIGHT, -look.y)
	_interact_area.transform = Transform(turn * _interact_area_rest.basis,
		_interact_area_pivot + turn.xform(_interact_area_rest.origin - _interact_area_pivot))

func _setup_multi_tool():
	if multi_tool and is_instance_valid(multi_tool):
		_sync_multi_tool_action_transform()
		return

	var existing_tool = get_node_or_null("MultiTool")
	if existing_tool:
		multi_tool = existing_tool
		_setup_multi_tool_grip()
		return

	if not _multi_tool_enabled:
		return
	
	var mt_scene = load("res://core_v2/player/MultiToolV2.tscn")
	if mt_scene:
		multi_tool = mt_scene.instance()
		_setup_multi_tool_grip()

# El tool cuelga de un grip: si hay esqueleto con hueso de mano (DEF-handR), el grip se
# monta en un BoneAttachment del esqueleto y sigue la animación; si no, cae a un socket
# fallback junto al cuerpo. El grip es el pivote de agarre: se apunta por frame y el
# tool conserva su pose local de empuñadura.
func _setup_multi_tool_grip():
	if not (multi_tool and is_instance_valid(multi_tool)):
		return
	_multi_tool_grip = Spatial.new()
	_multi_tool_grip.name = "MultiToolGrip"
	var bone_parent = _get_multi_tool_bone_attachment()
	if bone_parent != null:
		bone_parent.add_child(_multi_tool_grip)
	else:
		add_child(_multi_tool_grip)
		_multi_tool_grip.translation = Vector3(0.32, 1.05, -0.28)
	if multi_tool.get_parent() != null:
		multi_tool.get_parent().remove_child(multi_tool)
	_multi_tool_grip.add_child(multi_tool)
	_apply_multi_tool_hand_transform()
	_sync_multi_tool_action_transform()

# Retículo del multi-tool: nodo propio (MultiToolCrosshair.gd) que lee el estado del
# multitool y proyecta el impacto real del rayo; no vive en este controlador.
func _setup_crosshair():
	if _crosshair_ui != null and is_instance_valid(_crosshair_ui):
		return
	var script = load("res://core_v2/ui/hud/MultiToolCrosshair.gd")
	if script == null:
		return
	_crosshair_ui = script.new()
	_crosshair_ui.name = "MultiToolCrosshair"
	add_child(_crosshair_ui)


func _get_multi_tool_bone_attachment() -> Node:
	var skeleton = get_node_or_null("Visual/Pivot/Skeleton/Skinned_Mesh_0/Skeleton")
	if skeleton == null or not (skeleton is Skeleton):
		return null
	var idx = skeleton.find_bone("DEF-handR")
	if idx < 0:
		return null
	_multi_tool_skeleton = skeleton
	_multi_tool_hand_bone_idx = idx
	var att = skeleton.get_node_or_null("MultiToolBoneAttachment")
	if att == null:
		att = BoneAttachment.new()
		att.name = "MultiToolBoneAttachment"
		att.bone_name = "DEF-handR"
		skeleton.add_child(att)
	return att

func _apply_multi_tool_hand_transform() -> void:
	if not (multi_tool and is_instance_valid(multi_tool)):
		return
	# Pose local de agarre dentro del grip. El modelo del tool trae su geometria desplazada
	# (Model en (0.2,-0.2,-0.3), Laser/GlooSpawnPoint en (0.2,-0.2,-0.5)), asi que hay que
	# cancelar ese offset para que la herramienta quede EN LA PALMA (origen del grip) en vez
	# de flotar al costado, y el muzzle 0.2 m al frente. Solo roll (sobre Z) para no torcer el
	# eje de disparo -Z del tool (el laser/gloo disparan a lo largo de su -Z local).
	multi_tool.transform = Transform(
		Basis(Vector3(0, 0, 1), deg2rad(-12)),
		Vector3(-0.2, 0.2, 0.3))

func _sync_multi_tool_action_transform() -> void:
	if not (multi_tool and is_instance_valid(multi_tool)) or not is_inside_tree():
		return
	if not (is_instance_valid(_multi_tool_grip) and _multi_tool_grip.is_inside_tree()):
		return
	var origin: Vector3 = _get_multi_tool_hand_origin()
	var aim_dir: Vector3 = _get_multi_tool_aim_direction(origin)
	var look: Transform = Transform(Basis(), origin).looking_at(origin + aim_dir, Vector3.UP)
	_multi_tool_grip.global_transform = look

func _get_multi_tool_hand_origin() -> Vector3:
	if _multi_tool_skeleton and is_instance_valid(_multi_tool_skeleton) and _multi_tool_hand_bone_idx >= 0:
		var bone_pose: Transform = _multi_tool_skeleton.get_bone_global_pose(_multi_tool_hand_bone_idx)
		return (_multi_tool_skeleton.global_transform * bone_pose).origin
	if is_instance_valid(_multi_tool_grip):
		return _multi_tool_grip.global_transform.origin
	return global_transform.origin + Vector3(0.32, 1.05, -0.28)

func _get_multi_tool_forward() -> Vector3:
	# PERF: cachear el Pivot visual (nodo estatico) en vez de get_node_or_null por tick.
	if _multi_tool_visual_pivot == null or not is_instance_valid(_multi_tool_visual_pivot):
		_multi_tool_visual_pivot = get_node_or_null("Visual/Pivot") as Spatial
	var visual_pivot := _multi_tool_visual_pivot
	if visual_pivot:
		return visual_pivot.global_transform.basis.z.normalized()
	return -global_transform.basis.z.normalized()

func _get_multi_tool_aim_direction(origin: Vector3) -> Vector3:
	var visual_forward: Vector3 = _get_multi_tool_forward()
	var camera = _cached_cam
	if not (camera and is_instance_valid(camera)):
		camera = _find_camera(camera_rig)
	if not (camera and is_instance_valid(camera)):
		return visual_forward

	var center: Vector2 = get_viewport().size * 0.5
	var cam_origin: Vector3 = camera.project_ray_origin(center)
	var cam_dir: Vector3 = camera.project_ray_normal(center).normalized()
	var target: Vector3 = cam_origin + cam_dir * max(8.0, interact_distance)
	var space_state := get_world().direct_space_state
	var hit := space_state.intersect_ray(cam_origin, cam_origin + cam_dir * 80.0, [self], 255)
	if hit:
		target = hit["position"]

	var hand_to_target: Vector3 = target - origin
	if hand_to_target.length_squared() < 0.0001:
		return visual_forward
	var aim_dir: Vector3 = hand_to_target.normalized()
	if aim_dir.dot(visual_forward) < 0.1:
		return visual_forward
	return aim_dir

func set_multi_tool_enabled(enabled: bool):
	_multi_tool_enabled = enabled
	if enabled:
		_setup_multi_tool()
	elif multi_tool and is_instance_valid(multi_tool):
		multi_tool.queue_free()
		multi_tool = null

func _setup_crouch_collision() -> void:
	var body_shape = get_node_or_null("CollisionShape")
	if body_shape == null:
		for child in get_children():
			if child is CollisionShape:
				body_shape = child
				break
	if body_shape == null:
		return
	if not (body_shape.shape is CapsuleShape):
		return
	var unique_shape = body_shape.shape.duplicate()
	body_shape.shape = unique_shape
	_body_collision_shape = body_shape
	_body_capsule_shape = body_shape.shape as CapsuleShape
	if not _body_capsule_shape:
		return
	_standing_capsule_height = max(0.1, _body_capsule_shape.height)
	_crouched_capsule_height = max(0.1, _standing_capsule_height * clamp(crouch_collider_height_ratio, 0.2, 1.0))
	_standing_capsule_total_height = _standing_capsule_height + (_body_capsule_shape.radius * 2.0)
	_crouched_capsule_total_height = _crouched_capsule_height + (_body_capsule_shape.radius * 2.0)
	_standing_collision_origin = _body_collision_shape.transform.origin
	var half_delta = (_standing_capsule_total_height - _crouched_capsule_total_height) * 0.5
	_crouched_collision_origin = _standing_collision_origin + Vector3(0, -half_delta, 0)
	_apply_crouch_collision_state(false)

func _apply_crouch_collision_state(crouched: bool) -> void:
	if not _body_capsule_shape or not _body_collision_shape:
		return
	var target_height = _crouched_capsule_height if crouched else _standing_capsule_height
	var target_origin = _crouched_collision_origin if crouched else _standing_collision_origin
	if abs(_body_capsule_shape.height - target_height) <= 0.0001:
		var same_origin = _body_collision_shape.transform.origin.distance_squared_to(target_origin) <= 0.000001
		if same_origin:
			return
	_body_capsule_shape.height = target_height
	var shape_transform = _body_collision_shape.transform
	shape_transform.origin = target_origin
	_body_collision_shape.transform = shape_transform

func _resolve_crouch_state(wants_crouch: bool) -> bool:
	if wants_crouch:
		return true
	if is_crouching and not _has_headroom_to_stand():
		return true
	return false

func _has_headroom_to_stand() -> bool:
	if not _body_capsule_shape or not _body_collision_shape:
		return true
	var stand_total = _standing_capsule_total_height
	if stand_total <= 0.0:
		stand_total = _standing_capsule_height + (_body_capsule_shape.radius * 2.0)
	var crouch_total = _crouched_capsule_total_height
	if crouch_total <= 0.0:
		crouch_total = _crouched_capsule_height + (_body_capsule_shape.radius * 2.0)
	var extra_height = stand_total - crouch_total
	if extra_height <= 0.001:
		return true
	var world_shape: Transform = global_transform * _body_collision_shape.transform
	var center = world_shape.origin
	var horizontal_radius = max(0.02, _body_capsule_shape.radius - crouch_headroom_margin)
	var start_y = center.y + (crouch_total * 0.5) - crouch_headroom_margin
	var end_y = start_y + extra_height + crouch_headroom_margin
	var space_state = get_world().direct_space_state
	var offsets = [
		Vector3.ZERO,
		global_transform.basis.x * horizontal_radius,
		-global_transform.basis.x * horizontal_radius,
		global_transform.basis.z * horizontal_radius,
		-global_transform.basis.z * horizontal_radius
	]
	for offset in offsets:
		var from = Vector3(center.x + offset.x, start_y, center.z + offset.z)
		var to = Vector3(center.x + offset.x, end_y, center.z + offset.z)
		var hit = space_state.intersect_ray(from, to, [ self ], collision_mask)
		if not hit.empty():
			return false
	return true

func _resolve_interactable_root(node: Node) -> Node:
	var current = node
	while current and is_instance_valid(current):
		if current.has_meta("airlock_controller_owned") and bool(current.get_meta("airlock_controller_owned")):
			var door_root = _resolve_airlock_door_root(current)
			if is_instance_valid(door_root):
				return door_root
		if current.is_in_group("interactable") and current.has_method("get_climb_anchor"):
			return current
		if current.is_in_group("interactable") and current.has_method("get_hang_half_width"):
			return current
		if current.get("is_interactable") != null and current.get("is_interactable") and current.has_method("interact"):
			return current
		if current.get("is_focusable") != null and current.get("is_focusable"):
			return current
		if current.is_in_group("interactable") and current.has_method("interact"):
			return current
		if current.is_in_group("focusable"):
			return current
		current = current.get_parent()
	return node

func _resolve_airlock_door_root(node: Node) -> Node:
	if not node.has_meta("airlock_controller_owner_path"):
		return null
	var owner_path = node.get_meta("airlock_controller_owner_path")
	if not (owner_path is NodePath):
		return null
	var owner = node.get_node_or_null(owner_path)
	if not is_instance_valid(owner):
		return null
	var door_name := String(node.get_meta("airlock_door_name") if node.has_meta("airlock_door_name") else "").strip_edges().to_lower()
	if door_name == "inner" and owner.has_node("InnerDoor"):
		return owner.get_node("InnerDoor")
	if owner.has_node("OuterDoor"):
		return owner.get_node("OuterDoor")
	return null

func _candidate_can_interact(candidate: Node) -> bool:
	if candidate == null or not is_instance_valid(candidate):
		return false
	if candidate.get("is_interactable") != null:
		return bool(candidate.get("is_interactable"))
	return candidate.is_in_group("interactable")

func _candidate_can_focus(candidate: Node) -> bool:
	if candidate == null or not is_instance_valid(candidate):
		return false
	if candidate.has_method("can_focus"):
		return bool(candidate.call("can_focus"))
	if candidate.get("is_focusable") != null:
		return bool(candidate.get("is_focusable"))
	return candidate.is_in_group("focusable")

func _candidate_is_actionable(candidate: Node) -> bool:
	return _candidate_can_interact(candidate) or _candidate_can_focus(candidate)

func _get_interaction_prompt(candidate: Node) -> String:
	if candidate == null or not is_instance_valid(candidate):
		return ""
	if candidate.has_method("get_interaction_prompt"):
		return str(candidate.call("get_interaction_prompt"))
	# Solo la accion, sin la tecla: no hay hints de teclas en la UI (varian por dispositivo, y en el
	# control remoto el [F] del teclado del host no significa nada).
	var parts := PoolStringArray()
	if _candidate_can_interact(candidate):
		var action_text = candidate.get("interaction_text")
		parts.append(str(action_text) if action_text else "Interactuar")
	if _candidate_can_focus(candidate):
		var focus_text = candidate.get("focus_text")
		parts.append(str(focus_text) if focus_text else "Enfocar")
	return parts.join(" / ")

func _show_interaction_prompt(text: String, source: Node = null) -> void:
	if text.strip_edges() == "":
		return
	var hints = get_node_or_null("/root/PlayerHintManager")
	if hints and hints.has_method("show_interaction_hint"):
		hints.show_interaction_hint(text, source)

func _interaction_input_without_crouch(input: InputDataV2) -> InputDataV2:
	# Interaction must not couple to crouch. In zero-g crouch means "descend", so we
	# feed the scan a copy with crouch cleared; interact/focus/move_vec are preserved.
	if input == null:
		return input
	if not input.crouch:
		return input
	var stripped := InputDataV2.new()
	stripped.from_dict(input.to_dict())
	stripped.crouch = false
	stripped.mouse_delta = input.mouse_delta
	stripped.zoom_delta = input.zoom_delta
	stripped.fov_override = input.fov_override
	return stripped

# --- FD-316: interaccion resuelta por la autoridad remota ---
func set_remote_interaction_authoritative(on: bool) -> void:
	if _remote_interaction_authoritative == on:
		return
	_remote_interaction_authoritative = on
	_remote_anim_valid = false
	# FD-316: sesion nueva de animacion remota: la referencia de one-shots se re-fija con
	# el primer snapshot para no re-disparar eventos de la autoridad que ya pasaron.
	_remote_anim_events = {}
	_remote_anim_events_applied = {}
	if on:
		# El scan local no corre en render-esclavo: arrancamos limpio y el primer
		# snapshot de la autoridad trae (o no) el prompt.
		_clear_interactable()

# FD-316: el render-esclavo no simula, pero su animator necesita la velocidad y el
# estado de piso reales para elegir idle/walk/run/aire. Llegan en cada snapshot.
func set_remote_anim_state(p_velocity: Vector3, p_grounded: bool, p_wish: Vector3 = Vector3.ZERO) -> void:
	_remote_anim_velocity = p_velocity
	_remote_anim_grounded = p_grounded
	_remote_wish_direction = p_wish
	_remote_anim_valid = true

# FD-316: en render-esclavo el _physics_process queda congelado (no simula), asi que
# nadie llama step_animator y el AnimationTree se quedaba en la pose de spawn aunque
# la velocidad real llegara en cada snapshot. RemoteSimClient lo alimenta a mano con
# esa velocidad (idle/walk/run/aire en el mesh del handheld).
func step_remote_animator(dt: float) -> void:
	if not _remote_interaction_authoritative:
		return
	# One-shots de la autoridad (salto acrobatico incluido) antes de avanzar el animator:
	# los consume el handler de la señal, que arma el latch acrobatico por el mismo camino
	# que en la autoridad.
	_apply_remote_anim_events()
	if animator != null and animator.has_method("step_animator"):
		animator.step_animator(dt, _remote_anim_velocity)

# FD-316: contadores de los one-shots de animacion que el controlador le pasa a su
# animator por señal. La autoridad los manda en el snapshot y el render-esclavo los usa
# para re-disparar cada evento exactamente una vez.
func get_anim_event_counters() -> Dictionary:
	return {
		"jumped": _anim_event_jumped,
		"acrobatic": _anim_event_acrobatic,
		"hit_ceiling": _anim_event_hit_ceiling
	}

# FD-316: estado de animacion que llega de la autoridad en el snapshot (bloque "anim").
# Solo se guarda; los flancos se aplican al alimentar el animator (step_remote_animator).
func set_remote_anim_events(events: Dictionary) -> void:
	if not (events is Dictionary):
		return
	_remote_anim_events = events

# FD-316: re-emite al animator local los one-shots que disparo la autoridad, solo cuando
# su contador cambia. Replicamos lo que el controlador le pasa al animator (la señal), no
# el estado interno del AnimationTree. El primer snapshot de la sesion solo fija la
# referencia: no re-dispara eventos que ocurrieron antes de conectar el offload.
func _apply_remote_anim_events() -> void:
	if _remote_anim_events.empty():
		return
	if _remote_anim_events_applied.empty():
		_remote_anim_events_applied = _remote_anim_events.duplicate()
		return
	var jumped := int(_remote_anim_events.get("jumped", 0))
	if jumped != int(_remote_anim_events_applied.get("jumped", 0)):
		_remote_anim_events_applied["jumped"] = jumped
		emit_signal("jumped")
	var acrobatic := int(_remote_anim_events.get("acrobatic", 0))
	if acrobatic != int(_remote_anim_events_applied.get("acrobatic", 0)):
		_remote_anim_events_applied["acrobatic"] = acrobatic
		emit_signal("acrobatic_jumped")
	var hit_ceiling := int(_remote_anim_events.get("hit_ceiling", 0))
	if hit_ceiling != int(_remote_anim_events_applied.get("hit_ceiling", 0)):
		_remote_anim_events_applied["hit_ceiling"] = hit_ceiling
		emit_signal("hit_ceiling")

# FD-316: unico punto por donde salen los one-shots de animacion del controlador. Ademas
# de emitir la señal (lo que ya consumia el animator local), lleva su contador para el
# snapshot: el render-esclavo re-dispara el mismo evento una sola vez por cambio.
func _emit_anim_event(event: String) -> void:
	match event:
		"jumped":
			_anim_event_jumped += 1
		"acrobatic_jumped":
			_anim_event_acrobatic += 1
		"hit_ceiling":
			_anim_event_hit_ceiling += 1
	emit_signal(event)

func is_remote_render_slave() -> bool:
	return _remote_interaction_authoritative

# Velocidad que consume el animator: en render-esclavo la real es la de la autoridad.
func _get_animator_velocity() -> Vector3:
	if _remote_interaction_authoritative and _remote_anim_valid:
		return _remote_anim_velocity
	return velocity

# Lo que lee RemoteSimHost.capture_snapshot() del lado autoridad.
func get_interaction_state() -> Dictionary:
	var path := ""
	if is_instance_valid(_current_interactable):
		path = String(_current_interactable.get_path())
	return {"prompt": _current_interaction_prompt, "path": path}

# Lo que aplica RemoteSimClient del lado render-esclavo. El path viene de OTRA
# instancia: si no resuelve directo, se busca desde la escena actual (mismo nivel).
func apply_remote_interaction_state(prompt: String, target_path: String) -> void:
	if not _remote_interaction_authoritative:
		return
	if prompt == "":
		_clear_interactable()
		return
	if prompt == _current_interaction_prompt and is_instance_valid(_current_interactable):
		return
	var target: Node = null
	if target_path != "":
		target = get_node_or_null(NodePath(target_path))
		if target == null and is_inside_tree() and get_tree().current_scene != null:
			target = get_tree().current_scene.get_node_or_null(NodePath(target_path))
	_current_interactable = target
	_current_interaction_prompt = prompt
	emit_signal("interactable_in_range", prompt)
	_show_interaction_prompt(prompt, target)

func _process_interaction(input: InputDataV2):
	if _remote_interaction_authoritative:
		# La autoridad ya resolvio la interaccion; el host solo renderiza.
		return
	if _perf_disable_interaction_scan:
		_clear_interactable()
		return
	if input == null:
		# Zero-g calls this with a crouch-stripped copy of `input` (see step()), which
		# passes null straight through when there's no input this frame. Treat that as
		# "nothing pressed" instead of crashing every physics frame on input.crouch below.
		input = InputDataV2.new()
	if not _interact_area:
		# Sin area no hay forma de resolver un target: el prompt que hubiera quedado de un
		# frame anterior tiene que bajar (no se puede quedar pegado por un camino salteado).
		_clear_interactable()
		return
	_aim_interact_area()

	# PERF: Throttle heavy physics/search scans
	# Invalidate stale cached targets (e.g. freed on scene change / prop destroy)
	# so a freed instance never reaches is_in_group/has_method below.
	if not is_instance_valid(_best_interaction_target_cached):
		_best_interaction_target_cached = null
	if not is_instance_valid(_crouch_ledge_target_cached):
		_crouch_ledge_target_cached = null
	if not is_instance_valid(_crouch_ladder_target_cached):
		_crouch_ladder_target_cached = null
	# PERF (tier LOW): el `or cached == null` original disparaba el query de overlaps en
	# CADA tick mientras no hubiera target — y los tramos sin interactuables son la
	# mayoria. En LOW se limita a uno cada 4 ticks; fuera de LOW se conserva el
	# comportamiento exacto para no tocar replay/CI. El prompt aparece igual dentro de
	# ~0.13 s y perder el target es inmediato (la invalidacion de arriba limpia el cache).
	if _interaction_null_scan_cooldown > 0:
		_interaction_null_scan_cooldown -= 1
	var has_cached_target := is_instance_valid(_best_interaction_target_cached)
	# En LOW esta funcion corre cada `stride` ticks segun _scan_tick, que no comparte fase
	# con get_physics_frames(): con paridad opuesta el `% 8` nunca caia en una llamada y un
	# target cacheado no se soltaba mas (Anbernic, "no se des-detecta"). Ahi se cuenta en
	# llamadas; fuera de LOW se conserva el frame de fisica exacto (replay/CI).
	_interaction_scan_calls += 1
	var scan_stride := _low_scan_stride()
	var should_scan_interaction: bool
	if scan_stride <= 1:
		should_scan_interaction = Engine.get_physics_frames() % 8 == 0
	else:
		should_scan_interaction = _interaction_scan_calls % int(max(1, 8 / scan_stride)) == 0
	if not should_scan_interaction and not has_cached_target:
		should_scan_interaction = scan_stride <= 1 or _interaction_null_scan_cooldown <= 0
	if should_scan_interaction:
		var bodies = _get_interaction_overlaps()
		var best_target = null
		var crouch_ledge_target = null
		var crouch_ladder_target = null
		var min_dist = 999.0
		for body in bodies:
			var candidate = _resolve_interactable_root(body)
			if is_instance_valid(candidate) and _candidate_is_actionable(candidate):
				var dist = global_transform.origin.distance_squared_to(candidate.global_transform.origin)
				if dist < min_dist:
					min_dist = dist
					best_target = candidate
		if input.crouch and (best_target == null or best_target.is_in_group("ledge")):
			crouch_ledge_target = _find_nearby_ledge_for_crouch()
			if crouch_ledge_target:
				best_target = crouch_ledge_target
		if input.crouch and (best_target == null or best_target.is_in_group("ladder")):
			crouch_ladder_target = _find_nearby_ladder_for_crouch()
			if crouch_ladder_target:
				best_target = crouch_ladder_target

		_best_interaction_target_cached = best_target
		_crouch_ledge_target_cached = crouch_ledge_target
		_crouch_ladder_target_cached = crouch_ladder_target
		# Sin target, saltear scans: 3 llamadas fuera de LOW (cada tick). En LOW ya se llama
		# cada `stride` ticks y el handheld corre la fisica a 20 Hz: con 3 el aviso tardaba
		# 8 ticks = 0.4 s en aparecer; con 1 son 4 ticks = 0.2 s.
		_interaction_null_scan_cooldown = 0 if best_target != null else (1 if scan_stride > 1 else 3)

	var best_target = _best_interaction_target_cached
	var crouch_ledge_target = _crouch_ledge_target_cached
	var crouch_ladder_target = _crouch_ladder_target_cached

	if best_target:
		var text = _get_interaction_prompt(best_target)
		if _current_interactable != best_target:
			_current_interactable = best_target
			_current_interaction_prompt = text
			emit_signal("interactable_in_range", text)
			_show_interaction_prompt(text, best_target)

			var can_auto_trigger = not best_target.get("_auto_triggered") or not best_target.get("one_off")
			if _candidate_can_interact(best_target) and best_target.get("auto_interact") and not best_target.is_active and can_auto_trigger:
				if best_target.has_method("set_active"):
					best_target.set_active(true)
					best_target._auto_triggered = true
		elif text != _current_interaction_prompt:
			_current_interaction_prompt = text
			emit_signal("interactable_in_range", text)
			_show_interaction_prompt(text, best_target)
		if input.interact and _candidate_can_interact(best_target) and best_target.has_method("interact"):
			best_target.interact()
		# Mecanismos de mantener presionado: el controlador solo informa si esta siendo
		# sostenido; el tiempo lo acumula el propio prop en su step, que es donde el
		# contrato de replay lo puede reproducir.
		if best_target.has_method("set_held"):
			best_target.set_held(input.interact_held and _candidate_can_interact(best_target))
		if input.focus and _candidate_can_focus(best_target):
			if best_target.has_method("focus"):
				best_target.call("focus")
			elif best_target.has_method("_enter_focus_mode"):
				best_target.call("_enter_focus_mode")

		# Traversal Entry Logic
		var ladder_forward_entry = best_target.is_in_group("ladder") and input.move_vec.y < -0.1 and _can_auto_enter_ladder(best_target)
		var ladder_crouch_entry = best_target.is_in_group("ladder") and input.crouch and best_target == crouch_ladder_target
		if best_target.is_in_group("ladder") and traversal_logic and not _traversal_entry_suppressed and _ladder_regrab_cooldown <= 0.0 and (ladder_forward_entry or ladder_crouch_entry):
			var anchor = best_target.get_climb_anchor() if best_target.has_method("get_climb_anchor") else best_target.global_transform.origin
			var normal = -best_target.global_transform.basis.z # Assuming -Z is ladder forward
			var is_1d = best_target.get("is_1d_ladder") if "is_1d_ladder" in best_target else true
			var climb_limits = best_target.get_climb_limits() if best_target.has_method("get_climb_limits") else Vector2(-1.5, 1.5)
			traversal_logic.enter_climbing(anchor, normal, global_transform.origin, is_1d, climb_limits.x, climb_limits.y)
			_sync_movement_state_after_traversal()
			if jump_logic:
				jump_logic.set_internal_velocity(0.0)
		elif best_target.is_in_group("ledge") and traversal_logic and not _traversal_entry_suppressed and ((_should_auto_hang_ledge(best_target, input) and input.move_vec.y <= 0.2) or (input.crouch and best_target == crouch_ledge_target)):
			var anchor = best_target.global_transform.origin
			var normal = -best_target.global_transform.basis.z
			var half_width = best_target.get_hang_half_width() if best_target.has_method("get_hang_half_width") else 0.85
			traversal_logic.enter_hanging(anchor, normal, half_width, global_transform.origin)
			_sync_movement_state_after_traversal()
			if jump_logic:
				jump_logic.set_internal_velocity(0.0)
	else:
		_clear_interactable()

func _get_interaction_overlaps() -> Array:
	var overlaps := []
	if not _interact_area:
		return overlaps
	overlaps.append_array(_interact_area.get_overlapping_bodies())
	overlaps.append_array(_interact_area.get_overlapping_areas())
	return overlaps

func _clear_interactable():
	if _current_interactable == null:
		return
	if is_instance_valid(_current_interactable):
		if "_auto_triggered" in _current_interactable and not _current_interactable.get("one_off"):
			_current_interactable._auto_triggered = false
	# El prompt baja aunque el prop ya se haya liberado (streaming en LOW, cambio de escena,
	# one-off que se destruye): antes el clear quedaba encerrado en el if de validez y una
	# referencia liberada dejaba el widget de interaccion pegado en pantalla.
	_current_interactable = null
	_current_interaction_prompt = ""
	emit_signal("interactable_out_of_range")
	if not is_inside_tree():
		return
	var hints = get_node_or_null("/root/PlayerHintManager")
	if hints and hints.has_method("clear_interaction_hint"):
		hints.clear_interaction_hint()

func _is_over_touch_control(screen_position: Vector2) -> bool:
	var tree = get_tree()
	if not tree:
		return false
	var nodes = tree.get_nodes_in_group("touch_control")
	for node in nodes:
		if is_instance_valid(node) and node is Control and node.is_visible_in_tree():
			# Hit-test con el helper comun: get_global_rect() no escala el TAMANO por el
			# rect_scale de UIScaleCompensator, asi que a escala chica el rect de toque
			# invade vecinos y se come el toque.
			if UIScaleCompensatorScript.point_in_control(node, screen_position):
				return true
	return false

func ignore_next_mouse_motion() -> void:
	_ignore_next_mouse_motion = true

func _trigger_touch_interact() -> void:
	Input.action_press("interact")
	var tree = get_tree()
	if tree:
		yield(tree, "physics_frame")
	Input.action_release("interact")

# Godot 3 no tiene notificacion de resize en MainLoop: llega por la senal
# "size_changed" del viewport. Al redimensionar con el mouse capturado, el
# cursor se reposiciona y Godot emite un motion sintetico con ese salto.
func _on_window_size_changed() -> void:
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		_ignore_next_mouse_motion = true

func _input(event):
	if input_provider != null:
		input_provider.note_joy_event(event)
	var session_recording = false
	if not _sm_input_buscado:
		_sm_input_buscado = true
		_sm_input = get_node_or_null("/root/SessionManager")
	var sm = _sm_input
	if sm and sm.player == self and sm.is_recording:
		session_recording = true
	if (is_replay_mode and not session_recording) or camera_input_locked: return
	if _terminal_ui_active: return

	if event is InputEventScreenTouch:
		if event.pressed:
			if _is_over_touch_control(event.position):
				return
			if _touch_tap_index == -1:
				_touch_tap_index = event.index
				_touch_tap_start_time = OS.get_ticks_msec()
				_touch_tap_start_pos = event.position
		elif event.index == _touch_tap_index:
			var duration = (OS.get_ticks_msec() - _touch_tap_start_time) / 1000.0
			var distance = event.position.distance_to(_touch_tap_start_pos)
			_touch_tap_index = -1
			if duration <= 0.35 and distance <= 24.0:
				_ignore_emulated_mouse_until = OS.get_ticks_msec() + 500
				_trigger_touch_interact()
		return

	if event is InputEventScreenDrag:
		if event.index == _touch_tap_index:
			if event.position.distance_to(_touch_tap_start_pos) > 24.0:
				_touch_tap_index = -1
		return

	if event is InputEventMouseButton:
		if OS.get_ticks_msec() < _ignore_emulated_mouse_until:
			get_tree().set_input_as_handled()
			return

	if event is InputEventMouseMotion:
		if InputProviderV2.pointer_is_from_touch():
			return # es un dedo, no el mouse: la camara tactil ya llega por TouchCameraControls
		if _ignore_next_mouse_motion:
			_ignore_next_mouse_motion = false
		elif Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
			if input_provider:
				input_provider.mouse_delta_accum += event.relative

	if event.is_action_pressed("zoom_in"):
		if input_provider: input_provider.zoom_delta_accum -= 1.0
	elif event.is_action_pressed("zoom_out"):
		if input_provider: input_provider.zoom_delta_accum += 1.0

# --- OYS HOOKS ---
func play_anim(anim_name: String):
	if has_node("Visual/Pivot"):
		get_node("Visual/Pivot").play_override_animation(anim_name)

func inject_input(data: Dictionary) -> void:
	if data == null: return
	var input = InputDataV2.new()
	input.from_dict(data)
	if external_input_provided and external_input != null:
		_accumulate_input(external_input, input)
	else:
		external_input = input
		external_input_provided = true
	if input_provider:
		input_provider.last_input = external_input

func _accumulate_input(target: InputDataV2, source: InputDataV2) -> void:
	target.move_vec += source.move_vec
	if target.move_vec.length() > 1.0: target.move_vec = target.move_vec.normalized()
	target.mouse_delta += source.mouse_delta
	target.zoom_delta += source.zoom_delta
	if source.fov_override > 0.0: target.fov_override = source.fov_override
	target.jump = target.jump or source.jump
	target.sprint = target.sprint or source.sprint
	target.crouch = target.crouch or source.crouch
	target.interact = target.interact or source.interact
	target.interact_held = target.interact_held or source.interact_held
	target.focus = target.focus or source.focus

func _update_push_state(dt: float, input: InputDataV2):
	_was_pushing = is_pushing
	is_pushing = false
	var raw_push_correction := 0.0
	_push_target = null
	# Push is strictly grounded-only. Never activate or persist while airborne.
	if not is_on_floor() or velocity.dot(_up) > 0.05:
		_apply_visual_push_correction(raw_push_correction, dt)
		return
	if not _interact_area:
		_apply_visual_push_correction(raw_push_correction, dt)
		return

	# get_overlapping_bodies() consulta el broadphase de fisica igual que
	# _get_interaction_overlaps() (linea ~1827), que ya cachea su resultado y solo
	# vuelve a consultar cada 8 ticks. Esta funcion hacia la MISMA consulta sin
	# ese throttle, TODOS los ticks, sin importar si hay algo empujable cerca (que
	# es la inmensa mayoria del tiempo) — confirmado en vivo: apagar el
	# _physics_process completo del jugador daba +62% de fps en Dome_Intro. El
	# throttle solo cachea CUAL es el mejor target; la logica de direccion/empuje
	# de mas abajo, que si depende del input de ESTE frame, sigue corriendo siempre.
	if Engine.get_physics_frames() % 8 == 0 or not is_instance_valid(_push_best_target_cached):
		var bodies = _interact_area.get_overlapping_bodies()
		var min_dist = 999.0
		_push_best_target_cached = null
		for body in bodies:
			if is_instance_valid(body) and body.is_in_group("pushable"):
				var dist = global_transform.origin.distance_squared_to(body.global_transform.origin)
				if dist < min_dist:
					min_dist = dist
					_push_best_target_cached = body
	var best_target = _push_best_target_cached

	if best_target:
		# Check intention: Are we trying to move towards it?
		var world_input = _get_move_direction(input.move_vec)
		var dir_to_box = _get_push_plane_direction(
			best_target.global_transform.origin - global_transform.origin
		)

		if world_input.length_squared() > 0.01 and dir_to_box.length_squared() > 0.01:
			var input_push_dir := _get_push_plane_direction(world_input, dir_to_box)
			var dot = input_push_dir.dot(dir_to_box)
			if dot > 0.5: # Approx 45 degrees
				var space_state = get_world().direct_space_state
				var from = global_transform.origin + _get_support_normal() * 1.0
				var input_dir = input_push_dir
				var to_input = from + input_dir * 2.0
				var result = space_state.intersect_ray(from, to_input, [ self ])
				
				if not result or result.collider != best_target:
					var to_center = best_target.global_transform.origin
					result = space_state.intersect_ray(from, to_center, [ self ])
				
				if result and result.collider == best_target:
					var push_axis := _get_push_plane_direction(-result.normal, dir_to_box)
					if push_axis.length_squared() <= 0.0001:
						push_axis = dir_to_box
					push_normal = -push_axis
					var p_pos = global_transform.origin
					var h_pos = result.position
					# Project distance onto the push normal for consistent depth check (handles corners/edges)
					# surf_dist is the distance along the push axis
					var rel_vec = h_pos - p_pos
					var surf_dist = rel_vec.dot(push_axis)
					
					# Contact Gate: Apply animation if within reasonable reach (1.25m)
					# We decouple the LOGICAL push state from the VISUAL anchor point.
					if surf_dist < 1.25:
						is_pushing = true
						# Pro-actively wake up the box if it has settled into Kinematic mode
						if best_target.has_method("wake_up"):
							best_target.wake_up()
						if surf_dist <= push_offset + 0.08:
							var desired_push_speed := max(0.5, movement_logic.move_speed * input.move_vec.length())
							if best_target.has_method("set_external_velocity"):
								best_target.set_external_velocity(push_axis * desired_push_speed)
							elif best_target is RigidBody:
								var rigid_target := best_target as RigidBody
								rigid_target.apply_central_impulse(push_axis * push_force * dt)
							
						# Visual Anchoring: Calculate discrepancy from ideal push_offset (0.71m)
						raw_push_correction = max(0.0, push_offset - surf_dist)
					else:
						raw_push_correction = 0.0
				else:
					push_normal = - dir_to_box
					raw_push_correction = 0.0
				
				_push_target = best_target
	_apply_visual_push_correction(raw_push_correction, dt)

func _apply_visual_push_correction(raw_correction: float, dt: float) -> void:
	_push_correction_smoothed = lerp(_push_correction_smoothed, raw_correction, clamp(15.0 * dt, 0.0, 1.0))
	visual_push_correction = _push_correction_smoothed

func _apply_push_constraint(dt: float) -> void:
	if not is_pushing or not is_instance_valid(_push_target):
		return
	if push_normal.length_squared() <= 0.0001:
		return

	var away_from_box := push_normal.normalized()
	var toward_box := -away_from_box
	var support_normal := _get_support_normal()
	var space_state = get_world().direct_space_state
	var from = global_transform.origin + support_normal * 1.0
	var cast_to = from + toward_box * (interact_distance + 0.5)
	var result = space_state.intersect_ray(from, cast_to, [self])
	if not result or result.collider != _push_target:
		return

	var rel_vec = result.position - global_transform.origin
	var surf_dist = rel_vec.dot(toward_box)
	if surf_dist >= push_offset:
		return

	var penetration = push_offset - surf_dist
	var correction_dist = min(penetration, max(0.02, 6.0 * dt))
	global_transform.origin += away_from_box * correction_dist

	var into_box_speed = velocity.dot(away_from_box)
	if into_box_speed < 0.0:
		velocity -= away_from_box * into_box_speed

	if is_instance_valid(movement_logic):
		var h_vel = movement_logic.get_horizontal_velocity()
		var h_into_box_speed = h_vel.dot(away_from_box)
		if h_into_box_speed < 0.0:
			h_vel -= away_from_box * h_into_box_speed
			movement_logic.horizontal_velocity = h_vel

func step(dt: float, input: InputDataV2) -> void:
	if is_ragdoll:
		# FD-323: el tumble de SPIN_REAL no mata; recupera solo tras el tiempo fijo.
		if spin_real_physics != null:
			spin_real_physics.tick_tumble_recovery(dt, self)
		return
	if input_locked:
		input = InputDataV2.new()
		velocity = Vector3.ZERO
		if is_instance_valid(movement_logic):
			movement_logic.horizontal_velocity = Vector3.ZERO
			movement_logic.wish_direction = Vector3.ZERO
	last_input = input
	# Cache FD-290: get_node_or_null por tick en el paso mas caliente del juego.
	# El hijo es fijo (escena Pilot_v2); solo re-resolver si el cache apunta a un
	# nodo invalido o a un hijo distinto (re-instancia de escena).
	var cm = _cm_cache
	if cm == null or not is_instance_valid(cm) or cm.get_parent() != self:
		cm = get_node_or_null("ControllerManager")
		_cm_cache = cm
	if cm and cm.current_mode == cm.Mode.ZERO_GRAVITY:
		var zgc = cm.zero_gravity_controller
		if zgc and zgc.has_method("step_zero_g"):
			zgc.step_zero_g(dt, input)
			# Zero-g delegates stepping to ZeroGravityController and returns early, so
			# the interaction scan that lives further down in step() never runs. Without
			# this, airlocks/iris doors in the (zero-g) duct maze never become targetable
			# even though they overlap the InteractArea. Run the scan here too, but strip
			# crouch first: in zero-g crouch means "descend", and interaction must never
			# couple to crouch (it would mis-fire the crouch->ledge/ladder entry path).
			if not _rl_fast_controller:
				_process_interaction(_interaction_input_without_crouch(input))
			_update_input_edge_state(input)
			return

	if input == null:
		_update_input_edge_state(null)
		return
	if is_spin_real_active():
		_step_spin_real(dt, input)
		return
	if _spin_real_entry_suppressed:
		_spin_real_entry_suppressed = false
		set_traversal_entry_suppressed(false)
	_update_post_traversal_strafe_latch(dt, input)
	_update_post_traversal_exit_alignment(dt)
	var jump_just_pressed = input.jump and not _jump_was_pressed
	var crouch_just_pressed = input.crouch and not _crouch_was_pressed
	_ledge_regrab_cooldown = max(0.0, _ledge_regrab_cooldown - dt)
	_ladder_regrab_cooldown = max(0.0, _ladder_regrab_cooldown - dt)

	# --- TRAVERSAL STATE CHECK ---
	if traversal_logic and traversal_logic.is_active:
		var current_traversal_state = traversal_logic.current_state
		var was_climbing = current_traversal_state == traversal_logic.TraversalState.CLIMBING
		var was_hanging = current_traversal_state == traversal_logic.TraversalState.HANGING
		var was_mantling = current_traversal_state == traversal_logic.TraversalState.MANTLING
		var traversal_surface_normal := Vector3.ZERO
		if current_traversal_state == traversal_logic.TraversalState.CLIMBING and traversal_logic.ladder_normal.length_squared() > 0.001:
			traversal_surface_normal = traversal_logic.ladder_normal.normalized()
		elif (current_traversal_state == traversal_logic.TraversalState.HANGING or current_traversal_state == traversal_logic.TraversalState.MANTLING) and traversal_logic.ledge_normal.length_squared() > 0.001:
			traversal_surface_normal = traversal_logic.ledge_normal.normalized()
		var ledge_y_before = traversal_logic.ledge_anchor_point.y if traversal_logic else global_transform.origin.y
		var old_pos = global_transform.origin
		traversal_logic.crouch_just_pressed = crouch_just_pressed
		var next_pos = traversal_logic.step(dt, input.move_vec, old_pos, input.crouch)
		global_transform.origin = next_pos
		var traversal_jump_velocity = null
		var traversal_drop_velocity = null

		if was_climbing and not traversal_logic.is_active:
			_ladder_regrab_cooldown = max(_ladder_regrab_cooldown, ladder_regrab_cooldown_time)
			_begin_post_traversal_strafe_latch(traversal_surface_normal, input.move_vec)
		if was_hanging and not traversal_logic.is_active and not input.jump:
			_start_ledge_regrab_cooldown(global_transform.origin.y, ledge_y_before)
			var detach_normal = _get_traversal_detach_normal()
			global_transform.origin += detach_normal * 0.08
			traversal_drop_velocity = detach_normal * hang_drop_push_force
			traversal_drop_velocity += _up * (hang_drop_vertical_velocity - traversal_drop_velocity.dot(_up))
			if jump_logic:
				jump_logic.set_internal_velocity(traversal_drop_velocity.dot(_up))
			_sync_movement_state_after_traversal(traversal_drop_velocity)
			_begin_post_traversal_strafe_latch(traversal_surface_normal, input.move_vec)
		if was_mantling and not traversal_logic.is_active:
			_start_ledge_regrab_cooldown(global_transform.origin.y, ledge_y_before)
			_sync_movement_state_after_traversal()
			_begin_post_traversal_strafe_latch(traversal_surface_normal, input.move_vec)

		if traversal_logic.current_state == traversal_logic.TraversalState.HANGING and input.move_vec.y < -0.5 and not crouch_just_pressed and traversal_logic._hang_attach_active == false and traversal_logic._hang_mantle_input_grace_left <= 0.0:
			var mantle_targets = _get_mantle_target_points()
			if not mantle_targets.empty() and _can_start_mantle():
				traversal_logic.configure_mantle_targets(mantle_targets["vertical"], mantle_targets["top"])
				traversal_logic.start_mantle()

		# Mantle auto-exit
		if traversal_logic.current_state == traversal_logic.TraversalState.MANTLING and traversal_logic.anim_progress >= 1.0:
			var top_target := traversal_logic.get_mantle_target_top()
			traversal_logic.exit()
			_start_ledge_regrab_cooldown(global_transform.origin.y, ledge_y_before)
			global_transform.origin = top_target
			if traversal_logic.ledge_normal.length_squared() > 0.001:
				global_transform.origin += traversal_logic.ledge_normal.normalized() * 0.12

		# Jump to exit traversal
		if jump_just_pressed:
			var detach_normal = _get_traversal_detach_normal()
			var upward_force = jump_logic.jump_force * traversal_jump_vertical_multiplier if jump_logic else 12.0
			traversal_logic.exit()
			if current_traversal_state == traversal_logic.TraversalState.CLIMBING:
				_ladder_regrab_cooldown = max(_ladder_regrab_cooldown, ladder_regrab_cooldown_time)
			if current_traversal_state == traversal_logic.TraversalState.HANGING or current_traversal_state == traversal_logic.TraversalState.MANTLING:
				_start_ledge_regrab_cooldown(global_transform.origin.y, ledge_y_before)
			if jump_logic:
				jump_logic.consume_jump()
				jump_logic.set_internal_velocity(upward_force)
			velocity = detach_normal * traversal_jump_push_force
			velocity += _up * (upward_force - velocity.dot(_up))
			traversal_jump_velocity = velocity
			_sync_movement_state_after_traversal(traversal_jump_velocity)
			_begin_post_traversal_strafe_latch(traversal_surface_normal, input.move_vec)
			global_transform.origin += detach_normal * traversal_jump_detach_distance + _up * min(0.12, upward_force * dt)
			_emit_anim_event("jumped")

		# Sync visual velocity for animator
		var delta_pos = global_transform.origin - old_pos
		if traversal_jump_velocity != null:
			velocity = traversal_jump_velocity
		elif traversal_drop_velocity != null:
			velocity = traversal_drop_velocity
		else:
			velocity = delta_pos / dt if dt > 0 else Vector3.ZERO

		_update_camera_orbit_state(dt, input, false, false)
		_update_camera_collision_mask_state(dt)

		# Update animator with traversal state
		if animator and animator.has_method("step_animator"):
			animator.step_animator(dt, _get_animator_velocity())
		_update_camera_view(dt)
		_update_input_edge_state(input)
		return
	var prof_enabled := _rl_step_profile_enabled
	var prof_t0 := 0
	var prof_t_control := 0
	var prof_t_move := 0
	if prof_enabled:
		prof_t0 = OS.get_ticks_usec()

	# Perfil por corrida (FD perf Anbernic 2026-09-20): step() no pasa por
	# _physics_process durante un replay (SessionManager lo desactiva y llama step()
	# a mano), asi que el envoltorio de _physics_process de mas abajo nunca corre en
	# esa condicion. Mismos cortes control/move/post que el profiler de RL de arriba,
	# pero contra PerformanceMonitor para que aparezca en replay_perf.json junto al
	# resto del desglose (SM.player_step ya mostraba el total; esto lo abre en tres).
	if not _pm_perfil_buscado:
		_pm_perfil_buscado = true
		_pm_perfil = get_node_or_null("/root/PerformanceMonitor")
	var _pm_fino: bool = _pm_perfil != null and _pm_perfil._perfil_corrida_on
	if _pm_fino:
		_pm_perfil.perfil_inicio("PC.control")

	if _rl_fast_controller and _rl_skip_rigidbody_push:
		_was_pushing = is_pushing
		is_pushing = false
		visual_push_correction = 0.0
		_push_correction_smoothed = 0.0
		_push_target = null
	else:
		_update_push_state(dt, input)
	var motion_grounded := is_effectively_grounded()
	if _rl_fast_controller:
		motion_grounded = is_on_floor() or _just_stepped or _step_grounded_timer > 0.0
	var physics_grounded := is_on_floor() or _just_stepped or _step_grounded_timer > 0.0
	if debug_stair_state:
		var on_floor_now := is_on_floor()
		if motion_grounded != _last_debug_effective_grounded or on_floor_now != _last_debug_on_floor:
			print("[STAIR] floor=", on_floor_now,
				" effective=", motion_grounded,
				" vy=", String(velocity.y),
				" stepped=", _just_stepped,
				" step_timer=", String(step_grounded_grace),
				" step_grace_left=", String(_step_grounded_timer),
				" contact_grace_left=", String(_ground_contact_grace_timer))
		_last_debug_effective_grounded = motion_grounded
		_last_debug_on_floor = on_floor_now

	# if input.move_vec.length_squared() > 0.001:
		# var mode = CinematicManager.get_control_mode()
		# var cam = CinematicManager.get_active_camera()
		# var cam_name = cam.name if cam else "null"
		# var cam_basis_z = cam.global_transform.basis.z if cam else Vector3.ZERO
		# print("[PlayerController] step: move_vec=%s yaw=%.4f actual_cam=%s basis.z=%s mode=%d" % [input.move_vec, yaw, cam_name, cam_basis_z, mode])
	if is_instance_valid(movement_logic) and input_provider:
		input_provider.move_response_curve = movement_logic.move_response_curve
		input_provider.camera_response_curve = movement_logic.camera_response_curve
		input_provider.joy_look_sensitivity = joy_look_sensitivity
		input_provider.joy_move_sensitivity = joy_move_sensitivity
		input_provider.digital_camera_max_scale = digital_camera_max_scale
		input_provider.digital_camera_ramp_per_tick = digital_camera_ramp_per_tick
		input_provider.digital_camera_accel_curve = digital_camera_accel_curve
		# hardware_look_sensitivity can be 1.0 or tied to mouse_sensitivity if needed

	if camera_input_locked and input_provider:
		input_provider.hardware_input_enabled = false
	if _terminal_ui_active:
		input.move_vec = Vector2.ZERO
		input.jump = false
		input.sprint = false

	_update_camera_orbit_state(dt, input)

	# PERF (tier LOW): el escaneo de interaccion y el de zonas cinematicas corren cada 2
	# ticks. En el handheld el tick de scripts es el cuello medido (control ~1.4 ms, de los
	# cuales ~0.7 son estos scans). La interaccion conserva su target cacheado entre scans y
	# cualquier input de interaccion (press/hold/focus/crouch) fuerza el scan para no perder
	# el edge del boton. Fuera de LOW el paso es 1: desktop/CI/replay no cambian.
	var scan_stride := _low_scan_stride()
	_scan_tick += 1
	if not _rl_fast_controller:
		if scan_stride <= 1 or _scan_tick % scan_stride == 0 \
				or input.interact or input.interact_held or input.focus or input.crouch:
			_process_interaction(input)

	if crouch_just_pressed:
		_roll_crouch_buffer_timer = 0.22
	elif _roll_crouch_buffer_timer > 0.0:
		_roll_crouch_buffer_timer = max(0.0, _roll_crouch_buffer_timer - dt)

	var velocity_up: float = velocity.dot(_up)
	if not physics_grounded:
		if velocity_up < _pre_land_vy:
			_pre_land_vy = velocity_up
		_landed_roll_grace_timer = 0.0
	else:
		var min_roll_vy: float = movement_logic.landing_roll_min_fall_vy if is_instance_valid(movement_logic) else -6.0
		if _pre_land_vy <= min_roll_vy:
			_landed_impact_vy = _pre_land_vy
			_landed_roll_grace_timer = 0.14
			_pre_land_vy = 0.0
		elif velocity_up <= 0.0:
			_pre_land_vy = 0.0

	if physics_grounded and velocity_up < 0 and movement_logic.get_horizontal_velocity().dot(_up) <= 0:
		velocity -= _up * velocity_up
		if is_instance_valid(jump_logic):
			jump_logic.set_internal_velocity(0.0)

	if physics_grounded:
		jump_logic.reset_on_floor()
	else:
		jump_logic.on_air_tick(dt)

	if jump_just_pressed and not (traversal_logic and traversal_logic.is_active):
		jump_logic.buffer_jump()

	# --- CINEMATIC ZONE DETECTION ---
	if not _rl_fast_controller and not _perf_disable_cinematic_zone_scan:
		if scan_stride <= 1 or _scan_tick % scan_stride == 0:
			_update_cinematic_zone_detection(input, dt)
	
	# --- MOVEMENT ---
	if prof_enabled:
		prof_t_control = OS.get_ticks_usec()
	if _pm_fino:
		_pm_perfil.perfil_fin("PC.control")
		_pm_perfil.perfil_inicio("PC.move")
		_pm_perfil.perfil_inicio("PC.move.pre")
	var move_vec = input.move_vec
	# Calculate World Direction based on Control Mode (or Latch)
	# Logic delegated to CinematicManager (FSM)
	var world_dir: Vector3 = _get_move_direction(move_vec)
	if _rl_fast_controller:
		world_dir = _get_move_direction_rl_fast(move_vec)

	# --- ACROBATIC SNAP DETECTION (Legacy) ---
	# Uses input.move_vec directly to capture raw intent before processing
	var current_input_3d = Vector3(input.move_vec.x, 0, input.move_vec.y).normalized()
	if current_input_3d.length() > 0.1 and last_input_vector.length() > 0.1:
		var dot_product = current_input_3d.dot(last_input_vector)
		if dot_product < -0.6: # Detección de giro 180°
			if is_acrobatic_ready:
				# Si ya estábamos listos y giramos OTRA VEZ (Double Snap), cancelamos.
				# Esto evita el backflip "al revés" cuando rectificas la dirección muy rápido.
				is_acrobatic_ready = false
				frames_since_last_snap = ACROBATIC_WINDOW_FRAMES + 1
			else:
				# Primer snap detectado
				frames_since_last_snap = 0
				is_acrobatic_ready = true
	
	# Manage acrobatic window counter
	frames_since_last_snap += 1
	if frames_since_last_snap > ACROBATIC_WINDOW_FRAMES and is_acrobatic_ready:
		is_acrobatic_ready = false
	
	if current_input_3d.length() > 0.1:
		last_input_vector = current_input_3d
	
	var basis = Basis.IDENTITY
	
	if world_dir.length() > 0.01:
		var b_z = - world_dir.normalized()
		# Construct basis looking at the movement direction
		basis = Basis(_up.cross(b_z), _up, b_z)
		# Simplify input to just "forward" magnitude for the logic
		move_vec = Vector2(0, -world_dir.length())
	
	if _landed_roll_grace_timer > 0.0:
		_landed_roll_grace_timer = max(0.0, _landed_roll_grace_timer - dt)
		if physics_grounded and (input.crouch or _roll_crouch_buffer_timer > 0.0) \
				and is_instance_valid(movement_logic) and not movement_logic.is_rolling():
			var roll_dir := world_dir
			if roll_dir.length_squared() < 0.001:
				var carried := movement_logic.get_horizontal_velocity()
				roll_dir = carried - _up * carried.dot(_up)
			if roll_dir.length_squared() < 0.001:
				var cam_b := get_camera_basis()
				var cam_dir := -cam_b.z
				roll_dir = cam_dir - _up * cam_dir.dot(_up)
			movement_logic.start_landing_roll(roll_dir, _landed_impact_vy, _up)
			_landed_roll_grace_timer = 0.0
			_roll_crouch_buffer_timer = 0.0

	var is_rolling_now := is_instance_valid(movement_logic) and movement_logic.is_rolling()
	var wants_crouch = (input.crouch or is_rolling_now) and physics_grounded
	is_crouching = _resolve_crouch_state(wants_crouch)
	_apply_crouch_collision_state(is_crouching)
	var effective_sprint = (input.sprint and not is_crouching) or is_rolling_now

	if _step_magrail(dt, input, world_dir, jump_just_pressed):
		if _pm_fino:
			_pm_perfil.perfil_fin("PC.move.pre")
			_pm_perfil.perfil_fin("PC.move")
			_pm_perfil.perfil_inicio("PC.post")
		_finalize_step(dt, input, prof_enabled, _pm_fino, prof_t0, prof_t_control, prof_t_move)
		return

	if _pm_fino: _pm_perfil.perfil_inicio("PC.move.pre.movement")
	movement_logic.process_movement(dt, move_vec, basis, effective_sprint, physics_grounded, is_crouching and not is_rolling_now, _up)
	if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.movement")

	# Reemplaza el plano del movimiento con el de movement_logic y conserva la
	# componente vertical actual salvo en piso (donde la dicta el slope alignment).
	var h_vel = movement_logic.get_horizontal_velocity()
	var h_up: float = h_vel.dot(_up)
	var h_planar: Vector3 = h_vel - _up * h_up
	var current_up: float = velocity.dot(_up)
	velocity = h_planar + _up * (h_up if physics_grounded else current_up)

	if _pm_fino: _pm_perfil.perfil_inicio("PC.move.pre.push")
	_apply_push_constraint(dt)
	if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.push")
	if _pm_fino: _pm_perfil.perfil_inicio("PC.move.pre.jump")

	# --- ACROBATIC JUMP CHECK (before normal jump) ---
	if is_acrobatic_ready and physics_grounded and jump_logic.jump_buffer_timer > 0 and not CinematicManager.latch_active:
		if debug_acrobatic_probe:
			print("[ACRO] rama=ACROBATICA force=%.1f snap_age=%d" % [jump_logic.acrobatic_jump_force, frames_since_last_snap])
		var force = jump_logic.acrobatic_jump_force
		# Fijar la componente vertical en 'force' conservando el plano actual.
		velocity = velocity - _up * velocity.dot(_up) + _up * force
		
		# 1. FRENADO EN SECO: frena solo el plano, no el impulso de salto.
		var acrobatic_planar := velocity - _up * velocity.dot(_up)
		acrobatic_planar *= jump_logic.acrobatic_brake_factor
		velocity = acrobatic_planar + _up * force
		
		# 2. IMPULSO HACIA ATRÁS: Usamos el vector de intención actual.
		if last_input_vector.length() > 0.1:
			var move_dir = last_input_vector.normalized()
			# Kick: Base impulse + boost, proyectado al plano de simulación.
			var planar_push: Vector3 = move_dir - _up * move_dir.dot(_up)
			velocity += planar_push * jump_logic.acrobatic_backward_impulse
			
			# Camera Visual Impact
			# (Skipped: sidescroll_logic not available in V2 controller yet)
			# if is_instance_valid(sidescroll_logic) and sidescroll_logic.is_active:
			# 	var push_val = 0.0
			# 	if sidescroll_logic.lock_axis == 2: push_val = move_dir.x
			# 	elif sidescroll_logic.lock_axis == 1: push_val = move_dir.z
			# 	sidescroll_logic.manual_yaw += push_val * jump_logic.acrobatic_camera_push
		
		jump_logic.consume_jump()
		jump_logic.set_internal_velocity(force)
		# Igual que el salto normal: MIN_JUMP_TIME protege el despegue del recorte variable
		jump_logic._jump_time_tracker = 0.0
		is_acrobatic_ready = false
		_emit_anim_event("acrobatic_jumped")
	else:
		# --- JUMP ---
		var old_vy: float = velocity.dot(_up)
		velocity = jump_logic.step_velocity(dt, input.jump, velocity, physics_grounded, _up)
		var new_vy: float = velocity.dot(_up)
		if new_vy == jump_logic.jump_force and old_vy != jump_logic.jump_force:
			if debug_acrobatic_probe:
				# Por qué NO fue acrobático: aísla ventana vencida vs doble-snap vs latch cinemático.
				var motivo := "ready=false(ventana/doble-snap)"
				if is_acrobatic_ready and CinematicManager.latch_active:
					motivo = "latch_cinematico"
				elif is_acrobatic_ready:
					motivo = "sin_jump_buffer"
				print("[ACRO] rama=NORMAL force=%.1f snap_age=%d motivo=%s" % [jump_logic.jump_force, frames_since_last_snap, motivo])
			_emit_anim_event("jumped")
	if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.jump")
	if _pm_fino: _pm_perfil.perfil_inicio("PC.move.pre.other")

	# --- EXTERNAL VELOCITY ---
	var external_vel = Vector3.ZERO
	if not is_on_floor() or not movement_logic.external_source_is_static:
		external_vel = movement_logic.integrate_external_velocity(dt)
	velocity += external_vel

	if _step_grounded_timer > 0:
		_step_grounded_timer -= dt
	_just_stepped = false

	var _effective_snap := snap_length
	if _post_teleport_snap_frames > 0:
		_post_teleport_snap_frames -= 1
		_effective_snap = max(snap_length, 1.0)
	# On a WorldRotator-driven moving terrace, use a larger snap so the player stays
	# glued to the floor that teleports under it each tick (anti-tunneling). Detected
	# from last frame's slide contacts — the snap only matters while continuously
	# grounded on the same moving plate, so a one-frame lag is harmless.
	if _standing_on_moving_terrace():
		_effective_snap = max(_effective_snap, moving_floor_snap_length)
	var snap_vec = -_up * _effective_snap if (velocity.dot(_up) <= 0 and not input.jump) else Vector3.ZERO
	if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.other")

	if enable_step_up and (not _rl_fast_controller) and is_on_floor() and velocity.dot(_up) <= 0:
		if _pm_fino: _pm_perfil.perfil_inicio("PC.move.pre.stepup")
		var wish_dir := movement_logic.wish_direction
		var step_motion = wish_dir if wish_dir.length() > 0.1 else velocity
		# PERF: el early-out interno solo cubre <0.01 m/s, pero igual se pagaba el call,
		# el Dictionary y el global_transform por tick quieto/frenando. Con menos de
		# ~0.04 m/s de intencion horizontal no hay escalon posible, asi que se saltea el
		# sondeo (el gate no cambia la fisica de escalones: subirlos exige movimiento).
		if Vector3(step_motion.x, 0.0, step_motion.z).length_squared() > 0.0016:
			var step_result = _try_step_up(step_motion)
			if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.stepup")
			if step_result.stepped:
				global_transform.origin = step_result.position
				_just_stepped = true
				_step_grounded_timer = step_grounded_grace
				if debug_stair_state:
					print("[STAIR] step_up success: pos=", step_result.position, " vy=", velocity.y)
		else:
			_step_clear_dist = 0.0
			if _pm_fino: _pm_perfil.perfil_fin("PC.move.pre.stepup")
	else:
		# Sin gate (aire, salto o step-up apagado): el tramo certificado deja de valer.
		_step_clear_dist = 0.0
	
	if _pm_fino:
		_pm_perfil.perfil_fin("PC.move.pre")
		_pm_perfil.perfil_inicio("PC.move.slide")
	velocity = move_and_slide_with_snap(velocity, snap_vec, _up, true, 4, deg2rad(45), false)
	if _pm_fino:
		_pm_perfil.perfil_fin("PC.move.slide")
		_pm_perfil.perfil_inicio("PC.move.post")

	_update_floor_info()
	if _rl_fast_controller and _rl_skip_platform_tracking:
		_platform_velocity = Vector3.ZERO
		_floor_moving_terrace_cached = false
	else:
		_update_platform_tracking(dt)

	# Keep a short ground-contact grace to avoid false air states on tiny stair gaps.
	if is_on_floor():
		_ground_contact_grace_timer = step_grounded_grace
	else:
		_ground_contact_grace_timer = max(0.0, _ground_contact_grace_timer - dt)
	
	if is_on_ceiling() and velocity.dot(_up) > 0:
		velocity -= _up * velocity.dot(_up)
		if is_instance_valid(jump_logic):
			jump_logic.set_internal_velocity(0.0)
		_emit_anim_event("hit_ceiling")

	# Rigid body push
	var touched_rigid = false
	if not (_rl_fast_controller and _rl_skip_rigidbody_push):
		var slide_count := get_slide_count()
		for i in slide_count:
			var collision = get_slide_collision(i)
			var body = collision.collider
			if is_instance_valid(body) and body is RigidBody:
				touched_rigid = true
				if is_pushing and body == _push_target:
					continue
				if body is RigidBody:
					# Optimization: Skip push impulse for far RigidBodies (e.g. decorative props in other rooms)
					# Player is at global origin or very close in centrifugal mode, but distance is safer.
					if body.global_transform.origin.distance_squared_to(global_transform.origin) < 6.25: # 2.5m radius
						var push_dir := _get_push_plane_direction(-collision.normal, velocity)
						if push_dir.length_squared() > 0.0001:
							var impulse = push_dir * push_force * dt
							body.apply_central_impulse(impulse)
	
	if _was_touching_rigid and not touched_rigid:
		emit_signal("rigid_contact_ended")
	_was_touching_rigid = touched_rigid
	if prof_enabled:
		prof_t_move = OS.get_ticks_usec()
	if _pm_fino:
		_pm_perfil.perfil_fin("PC.move.post")
		_pm_perfil.perfil_fin("PC.move")
		_pm_perfil.perfil_inicio("PC.post")

	_finalize_step(dt, input, prof_enabled, _pm_fino, prof_t0, prof_t_control, prof_t_move)

func _finalize_step(dt: float, input: InputDataV2, prof_enabled: bool, _pm_fino: bool, prof_t0: int, prof_t_control: int, prof_t_move: int) -> void:
	var should_step_animator := true
	var animator_dt := dt
	if _hyper_low_animator_throttle:
		_hyper_low_animator_tick += 1
		if _hyper_low_animator_tick >= HYPER_LOW_ANIMATOR_STEP_INTERVAL_FRAMES:
			_hyper_low_animator_tick = 0
			animator_dt = dt * float(HYPER_LOW_ANIMATOR_STEP_INTERVAL_FRAMES)
		else:
			should_step_animator = false

	if should_step_animator and (not _rl_skip_animator) and animator and animator.has_method("step_animator"):
		var anim_vel = _get_animator_velocity()
		if not _remote_anim_valid and not movement_logic.external_source_is_static:
			anim_vel = velocity - movement_logic.external_velocity
		animator.step_animator(animator_dt, anim_vel)
		
	movement_logic.external_source_is_static = true

	_update_camera_collision_mask_state(dt)
	_update_camera_view(dt)

	if multi_tool and is_instance_valid(multi_tool):
		_sync_multi_tool_action_transform()
		multi_tool.step(dt, input)
		if input.tool_fire_secondary and not _tool_secondary_was_pressed:
			if multi_tool.has_method("fire_gloo"):
				multi_tool.fire_gloo()
			elif multi_tool.has_method("_fire_gloo"):
				multi_tool.call("_fire_gloo")
		_tool_secondary_was_pressed = input.tool_fire_secondary

	if prof_enabled:
		_rl_step_profile_add(prof_t0, prof_t_control, prof_t_move, OS.get_ticks_usec())
	if _pm_fino: _pm_perfil.perfil_fin("PC.post")
	_update_input_edge_state(input)

func _step_magrail(dt: float, input: InputDataV2, world_dir: Vector3, jump_just_pressed: bool) -> bool:
	if not is_instance_valid(movement_logic):
		return false
	movement_logic.tick_rail_cooldown(dt)

	if not movement_logic.is_on_rail:
		if not movement_logic.can_engage_rail() or is_ragdoll or CinematicManager.latch_active:
			return false
		var tree := get_tree()
		if tree == null:
			return false
		var best_rail: Node = null
		var best_dist := INF
		for rail in tree.get_nodes_in_group("magrail"):
			if not is_instance_valid(rail) or not rail.has_method("get_closest_point_info"):
				continue
			var info: Dictionary = rail.get_closest_point_info(global_transform.origin)
			if info.empty():
				continue
			var dist: float = float(info["distance"])
			var rail_pt: Vector3 = info["world_pos"]
			# Enganche al saltar sobre el riel o pasar por encima dentro del radio.
			if dist <= rail.engage_radius and dist < best_dist and velocity.dot(_up) <= 2.5 and (global_transform.origin - rail_pt).dot(_up) >= -0.6:
				var engage_target: Vector3 = rail_pt + _up * rail.player_offset_y
				var engage_delta: Vector3 = engage_target - global_transform.origin
				if engage_delta.length_squared() > 0.0001 and test_move(global_transform, engage_delta):
					continue
				best_dist = dist
				best_rail = rail
		if best_rail != null:
			best_rail.register_player_exception(self)
			movement_logic.enter_rail(best_rail, global_transform.origin, velocity)
		else:
			return false

	var active_rail: Node = get_node_or_null(movement_logic.rail_node_path)
	var res: Dictionary = movement_logic.step_rail(dt, active_rail, input.move_vec, world_dir, jump_just_pressed)
	if res.get("active", false):
		var delta_pos: Vector3 = res["target_pos"] - global_transform.origin
		var col: KinematicCollision = move_and_collide(delta_pos)
		if col != null:
			var move_dir: Vector3 = delta_pos.normalized() if delta_pos.length_squared() > 0.000001 else res["tangent"]
			if col.normal.dot(move_dir) < -0.25 or col.remainder.length() > 0.02:
				movement_logic.exit_rail()
				if is_instance_valid(active_rail) and active_rail.has_method("unregister_player_exception"):
					active_rail.unregister_player_exception(self)
				velocity = res["velocity"].slide(col.normal)
				movement_logic.horizontal_velocity = velocity - _up * velocity.dot(_up)
				movement_logic._ballistic_ticks = 0
				_platform_collider = null
				_platform_tracking_key = ""
				_platform_velocity = Vector3.ZERO
				return true
		velocity = res["velocity"]
		_platform_collider = null
		_platform_tracking_key = ""
		_platform_velocity = Vector3.ZERO
		if is_instance_valid(jump_logic):
			jump_logic.reset_on_floor()
			jump_logic.set_internal_velocity(0.0)
		return true

	if is_instance_valid(active_rail) and active_rail.has_method("unregister_player_exception"):
		active_rail.unregister_player_exception(self)
	var launch_v: Vector3 = res.get("launch_velocity", Vector3.ZERO)
	var reason: String = str(res.get("exit_reason", ""))
	if reason == "jump":
		var jump_v: float = jump_logic.jump_force if is_instance_valid(jump_logic) else 12.0
		var launch_up: float = launch_v.dot(_up)
		velocity = launch_v - _up * launch_up + _up * (jump_v + max(0.0, launch_up))
		if is_instance_valid(jump_logic):
			jump_logic.consume_jump()
			jump_logic.set_internal_velocity(velocity.dot(_up))
			jump_logic._jump_time_tracker = 0.0
		global_transform.origin += _up * min(0.15, velocity.dot(_up) * dt)
		_emit_anim_event("jumped")
		velocity = move_and_slide(velocity, _up, true, 4, deg2rad(45), false)
		return true
	elif reason == "end" or reason == "lost":
		velocity = launch_v
		if is_instance_valid(jump_logic) and launch_v.dot(_up) > 0.1:
			jump_logic.launch(launch_v.dot(_up))
		velocity = move_and_slide(velocity, _up, true, 4, deg2rad(45), false)
		return true
	return false

func _rl_step_profile_add(t0: int, t_control: int, t_move: int, t_end: int) -> void:
	if t0 <= 0:
		return
	if t_control <= 0:
		t_control = t0
	if t_move <= 0:
		t_move = t_control
	_rl_step_profile_count += 1
	var diff_total = t_end - t0
	if diff_total < 0: diff_total = 0
	_rl_step_profile_us_total += diff_total

	var diff_control = t_control - t0
	if diff_control < 0: diff_control = 0
	_rl_step_profile_us_control += diff_control

	var diff_move = t_move - t_control
	if diff_move < 0: diff_move = 0
	_rl_step_profile_us_move += diff_move

	var diff_post = t_end - t_move
	if diff_post < 0: diff_post = 0
	_rl_step_profile_us_post += diff_post
	if _rl_step_profile_count % _rl_step_profile_every != 0:
		return
	var n := float(_rl_step_profile_every)
	var line = "[RL_STEP_PROFILE] control=%.1fus move=%.1fus post=%.1fus total=%.1fus" % [
		_rl_step_profile_us_control / n,
		_rl_step_profile_us_move / n,
		_rl_step_profile_us_post / n,
		_rl_step_profile_us_total / n
	]
	_append_profile_line(_rl_step_profile_file, line)
	_rl_step_profile_us_total = 0
	_rl_step_profile_us_control = 0
	_rl_step_profile_us_move = 0
	_rl_step_profile_us_post = 0

func _append_profile_line(path: String, line: String) -> void:
	var f := File.new()
	var err = ERR_CANT_OPEN
	if f.file_exists(path):
		err = f.open(path, File.READ_WRITE)
		if err == OK:
			f.seek_end()
	else:
		err = f.open(path, File.WRITE)
	if err != OK:
		return
	f.store_line(line)
	f.close()
		
func _update_cinematic_zone_detection(_input: InputDataV2, dt: float = 1.0 / 60.0):
	var current_zone: Node = _active_cinematic_zone

	# Drop the cached zone (freed, deactivated, or body no longer inside) BEFORE the
	# throttle check, so the scan below is forced to run this frame and can pick up a
	# replacement zone immediately. Otherwise a freshly-entered overlapping zone would
	# be missed until the next throttled scan, and exit grace would resurrect the stale
	# zone in the meantime.
	if not is_instance_valid(_best_zone_cached):
		_best_zone_cached = null
	elif not _best_zone_cached.is_zone_active or not _best_zone_cached.is_body_in_zone(self):
		_best_zone_cached = null

	# PERF: Throttle group-wide search
	if Engine.get_physics_frames() % 16 == 8 or _best_zone_cached == null:
		var all_zones = get_tree().get_nodes_in_group("CameraZoneV2")
		var best_zone: Node = null
		var min_volume = INF

		for zone in all_zones:
			if zone.is_zone_active and zone.is_body_in_zone(self ):
				# Simple volume comparison for priority (smaller = higher priority)
				var vol = zone.get_volume() if zone.has_method("get_volume") else 1000.0
				if vol < min_volume:
					min_volume = vol
					best_zone = zone
				elif abs(vol - min_volume) <= 0.0001:
					# Deterministic tie-break: prefer current zone if still valid,
					# then stable lexical NodePath (instance_id is not deterministic across reloads).
					if zone == current_zone and best_zone != current_zone:
						best_zone = zone
					elif best_zone != current_zone:
						var zone_path = str(zone.get_path()) if zone.is_inside_tree() else zone.name
						var best_path = str(best_zone.get_path()) if best_zone and best_zone.is_inside_tree() else (best_zone.name if best_zone else "")
						if zone_path < best_path:
							best_zone = zone
		_best_zone_cached = best_zone

	# Ensure current zone exit is detected promptly even if search is throttled.
	# Drop freed instances first (a freed zone is truthy but not valid).
	if not is_instance_valid(_best_zone_cached):
		_best_zone_cached = null
	elif not _best_zone_cached.is_zone_active or not _best_zone_cached.is_body_in_zone(self):
		_best_zone_cached = null

	var resolved_zone: Node = _best_zone_cached
	if resolved_zone != null:
		_cinematic_zone_exit_grace_left = CINEMATIC_ZONE_EXIT_GRACE_TIME
		var current_still_inside: bool = (
			current_zone != null
			and is_instance_valid(current_zone)
			and current_zone.is_zone_active
			and current_zone.is_body_in_zone(self )
		)
		if current_still_inside and resolved_zone != current_zone:
			# Hold current zone briefly to avoid ping-pong between overlapping boundaries.
			if _cinematic_zone_switch_grace_left > 0.0:
				_cinematic_zone_switch_grace_left = max(0.0, _cinematic_zone_switch_grace_left - dt)
				resolved_zone = current_zone
			else:
				# Allow switch now, and prime grace for next border crossing.
				_cinematic_zone_switch_grace_left = CINEMATIC_ZONE_SWITCH_GRACE_TIME
		else:
			_cinematic_zone_switch_grace_left = CINEMATIC_ZONE_SWITCH_GRACE_TIME
	elif _active_cinematic_zone != null and _cinematic_zone_exit_grace_left > 0.0:
		# Keep the previous zone briefly to prevent enter/exit flicker near bounds.
		_cinematic_zone_exit_grace_left = max(0.0, _cinematic_zone_exit_grace_left - dt)
		resolved_zone = _active_cinematic_zone
		_cinematic_zone_switch_grace_left = max(0.0, _cinematic_zone_switch_grace_left - dt)
	else:
		_cinematic_zone_exit_grace_left = 0.0
		_cinematic_zone_switch_grace_left = 0.0

	_active_cinematic_zone = resolved_zone

	if _active_cinematic_zone != _prev_active_cinematic_zone:
		# FSM-based Transition Logic
		if _active_cinematic_zone:
			# If we switched zones, release the previous request first.
			# Otherwise stale requests remain active and can keep the camera locked
			# after leaving the latest zone.
			if _current_zone_request_id != -1:
				CinematicManager.release_camera_request(_current_zone_request_id)
				_current_zone_request_id = -1

			# Enter Zone
			var rig = _active_cinematic_zone._rig_node
			if rig:
				var trans_time = rig.transition_time if "transition_time" in rig else 0.0
				var payload = {
					"rig": rig,
					"transition_time": trans_time,
					"latch_on_enter": _active_cinematic_zone.get("latch_on_enter"),
					"latch_on_exit": _active_cinematic_zone.get("latch_on_exit")
				}
				_current_zone_request_id = CinematicManager.request_camera_mode(
					_active_cinematic_zone.control_mode,
					payload,
					"zone_" + _active_cinematic_zone.name,
					5
				)
		else:
			# Exit Zone
			if _current_zone_request_id != -1:
				CinematicManager.release_camera_request(_current_zone_request_id)
				_current_zone_request_id = -1
			
			# Recovery of local spring/fov state
			if _restore_spring_length > 0.0:
				base_spring_length_3d = _restore_spring_length
				base_fov = _restore_fov
				_restore_spring_length = -1.0
				_restore_fov = -1.0
		
	# --- CINEMATIC RECOVERY FALLBACK ---
	# If no zone is current, but CinematicManager is still active (and we don't have a request),
	# it means something else (script/system) is controlling it, OR we are in a bad state.
	# We only force deactivate if WE think we should be in control (FREE mode) but CinematicManager is stuck.
	# With the new Request system, this fallback is less critical as releasing requests handles it.
	# We retain a basic check: If we have no active zone request, and CinematicManager is active,
	# we assume it's valid (another system). We don't force deactivate anymore.
	
	_prev_active_cinematic_zone = _active_cinematic_zone

	# Update Terminal UI active state
	_terminal_ui_active = false
	if _active_cinematic_zone:
		var terminal = _active_cinematic_zone.get_parent()
		if terminal and terminal.get_parent():
			terminal = terminal.get_parent()
		if terminal and terminal.has_method("is_focused"):
			_terminal_ui_active = terminal.is_focused()

# Helpers
func _update_floor_info() -> void:
	if not is_on_floor():
		movement_logic.set_floor_normal(_up, _up)
		return
	for i in get_slide_count():
		var collision = get_slide_collision(i)
		if collision.normal.dot(_up) > 0.7:
			movement_logic.set_floor_normal(collision.normal, _up)
			return
	movement_logic.set_floor_normal(_up, _up)

func is_effectively_grounded() -> bool:
	# During post-teleport snap frames, force grounded to prevent animation state flicker.
	if _post_teleport_snap_frames > 0:
		return true
	# FD-316 render-esclavo: el piso real lo resolvio la autoridad; el sondeo local
	# corre sobre un broadphase que ya no se actualiza, asi que se usa su estado.
	if _remote_interaction_authoritative and _remote_anim_valid:
		return _remote_anim_grounded
	# Camino rapido: sobre el piso el resultado ya es true. El sondeo hacia abajo solo
	# hace falta para sostener "grounded" un frame al perder contacto (escalon o
	# aterrizaje). Sin esto el raycast corre en cada tick de piso (0.26 ms/tick medido
	# en el Anbernic) y su resultado queda tapado por el OR de abajo.
	if _floor_contact():
		return true
	# Stair stepping can lose floor contact for one frame; keep grounded briefly to avoid air-state flicker.
	var jump_in_progress := false
	if is_instance_valid(jump_logic):
		jump_in_progress = jump_logic._is_jumping
	var recent_floor_contact := _ground_contact_grace_timer > 0.0 and not jump_in_progress
	var near_ground := false
	if not jump_in_progress:
		var space_state = get_world().direct_space_state
		var from = global_transform.origin + _up * 0.05
		var to = from - _up * (step_height + stair_ground_probe_extra)
		var hit = space_state.intersect_ray(from, to, [ self ], _get_step_support_collision_mask())
		near_ground = not hit.empty()
	return _floor_contact() or _just_stepped or _step_grounded_timer > 0.0 or recent_floor_contact or near_ground

# Fuente unica de "apoyado". is_on_floor() solo se refresca con move_and_slide, asi que en la
# rueda (vuelo con move_and_collide) queda rancio en true y animaba caminata flotando.
func _floor_contact() -> bool:
	if spin_real_physics != null and spin_real_physics.owns_contact():
		return spin_real_physics.in_contact()
	return is_on_floor()

func _get_step_support_collision_mask() -> int:
	var support_mask := collision_mask & STEP_SUPPORT_COLLISION_MASK
	return support_mask if support_mask != 0 else collision_mask

func _update_platform_tracking(dt: float) -> void:
	# If a carrier (e.g. MaintenanceElevator deck) has reparented us under itself,
	# the carrier's transform already moves us via scene-graph inheritance. Running
	# the delta-tracking carry on top of that double-counts the motion and makes the
	# passenger judder (worst on a fast vertical lift). Skip tracking while carried.
	if _is_carried_by_parent():
		_platform_collider = null
		_platform_tracking_key = ""
		_platform_velocity = Vector3.ZERO
		_floor_moving_terrace_cached = false
		return
	var new_platform: Spatial = null
	var new_platform_key := ""
	var floor_moving_terrace := false
	if is_on_floor():
		for i in get_slide_count():
			var collision: KinematicCollision = get_slide_collision(i)
			if collision == null:
				continue
			var normal_up := collision.normal.dot(_up)
			# Mismo escaneo que _standing_on_moving_terrace(): se evita repetir el loop.
			# Solo se lee el collider en contactos de piso (normal alta), no en paredes.
			if normal_up > 0.5:
				var collider = collision.collider
				if collider != null and (collider.has_meta("canonical_tx") or collider.has_meta("world_rotator_collision")):
					floor_moving_terrace = true
				if normal_up > 0.7 and _is_trackable_platform_collider(collider):
					new_platform = collider
					new_platform_key = _get_platform_tracking_key(collider)
					break
	_floor_moving_terrace_cached = floor_moving_terrace
	# FD-320: una pieza rigida que acelera hacia arriba se incrusta un tick en la capsula y
	# el contacto de piso parpadea. Sin esta histeresis el jugador "deja" la pieza a mitad
	# de la aceleracion y sale con una fraccion del impulso.
	if new_platform != null:
		_rigid_platform_grace = RIGID_PLATFORM_GRACE_TICKS
	elif _rigid_platform_grace > 0 and is_on_floor() and _platform_collider is RigidBody \
			and is_instance_valid(_platform_collider):
		_rigid_platform_grace -= 1
		new_platform = _platform_collider
		new_platform_key = _platform_tracking_key
	
	if new_platform != _platform_collider or new_platform_key != _platform_tracking_key:
		if _platform_collider != null and new_platform == null:
			if _platform_velocity.length() > 0.1:
				if _platform_collider is RigidBody:
					_apply_launch_momentum(_platform_velocity)
				else:
					velocity += _platform_velocity
		
		_platform_collider = new_platform
		_platform_tracking_key = new_platform_key
		if new_platform:
			_platform_last_transform = new_platform.global_transform
		_was_on_platform = new_platform != null
	
	if _platform_collider != null and is_instance_valid(_platform_collider):
		var current_transform = _platform_collider.global_transform
		var old_local_pos = _platform_last_transform.affine_inverse().xform(global_transform.origin)
		var new_global_pos = current_transform.xform(old_local_pos)
		var delta_pos = new_global_pos - global_transform.origin
		if _platform_collider is RigidBody:
			_track_rigid_platform(_platform_collider as RigidBody, dt)
		elif delta_pos.length() <= PLATFORM_TRACKING_MAX_DELTA:
			global_transform.origin += delta_pos
			_platform_velocity = delta_pos / dt if dt > 0 else Vector3.ZERO
		else:
			_platform_velocity = Vector3.ZERO
		_platform_last_transform = current_transform
	else:
		_platform_velocity = Vector3.ZERO
		_platform_tracking_key = ""

# FD-320: sobre un RigidBody (brazo de balancin, catapulta) no se acarrea por delta de
# transform: move_and_slide ya suma la velocidad del piso en el punto de contacto, y sumar
# el delta encima duplica el movimiento y hace parpadear el contacto. Aca solo se mide esa
# velocidad para (a) heredarla al saltar o caer de la pieza y (b) el desprendimiento
# inercial: si la pieza frena hacia abajo mas fuerte que la gravedad, el jugador conserva
# la velocidad que traia y sale lanzado.
func _track_rigid_platform(body: RigidBody, dt: float) -> void:
	var arm: Vector3 = global_transform.origin - body.global_transform.origin
	var point_velocity: Vector3 = body.linear_velocity + body.angular_velocity.cross(arm)
	var gravity_y: float = jump_logic.get_gravity() if is_instance_valid(jump_logic) else -24.0
	if dt > 0.0 and _platform_velocity.dot(_up) > PLATFORM_LAUNCH_MIN_UP_SPEED \
			and (point_velocity.dot(_up) - _platform_velocity.dot(_up)) / dt < gravity_y:
		# El jugador procesa antes que el solver: viene un tick (v*dt) detras de la pieza,
		# incrustado en ella. Sin recuperar ese tramo, el slide siguiente choca y frena.
		global_transform.origin += _platform_velocity * dt
		_apply_launch_momentum(_platform_velocity)
		_platform_collider = null
		_platform_tracking_key = ""
		_platform_velocity = Vector3.ZERO
		_was_on_platform = false
		return
	# El backend Box3D del fork resuelve get_velocity_at_local_position() con el punto en
	# coordenadas LOCALES del cuerpo (Godot pasa un offset en orientacion global), asi que
	# sobre una pieza rotada move_and_slide acarrea en la direccion equivocada. Se repone
	# la diferencia; cuando el fork lo corrija, esta resta da cero.
	var state := PhysicsServer.body_get_direct_state(body.get_rid())
	if state != null:
		global_transform.origin += (point_velocity - state.get_velocity_at_local_position(arm)) * dt
	_platform_velocity = point_velocity

# FD-320: el jugador hereda el momentum de la pieza que deja. `velocity` sola no alcanza:
# el tick siguiente la pisan movement_logic (horizontal) y jump_logic (vertical).
func _apply_launch_momentum(v: Vector3) -> void:
	velocity += v
	if is_instance_valid(movement_logic):
		movement_logic.add_launch_velocity(v, _up)
	if is_instance_valid(jump_logic):
		var base_vy: float = jump_logic.internal_velocity if jump_logic._is_jumping else 0.0
		jump_logic.launch(base_vy + v.dot(_up))

# True when the player is currently grounded on a WorldRotator-driven terrace plate.
# Those StaticBody colliders carry a "canonical_tx" meta (set by the pool/active-body
# assignment) — a reliable, exclusive marker for the moving exterior floor.
# PERF: el resultado se calcula en _update_platform_tracking (que ya recorre los slide
# contacts); antes se repetia el escaneo aca. El dato cacheado es del post-slide del
# tick anterior, que es exactamente lo que este scan pre-slide veia igual.
func _standing_on_moving_terrace() -> bool:
	return is_on_floor() and _floor_moving_terrace_cached

# True when an ancestor node has reparented us to carry us directly (it is in the
# "player_carrier" group). While carried, scene-graph transform inheritance moves
# us, so the per-frame delta-tracking carry must stand down to avoid double motion.
func _is_carried_by_parent() -> bool:
	var node = get_parent()
	while node != null:
		if node.is_in_group("player_carrier"):
			return true
		node = node.get_parent()
	return false

func _is_trackable_platform_collider(collider: Object) -> bool:
	if not collider is Spatial:
		return false
	if collider.has_meta("platform_tracking_excluded") and bool(collider.get_meta("platform_tracking_excluded")):
		return false
	if collider is StaticBody:
		return collider.has_meta("world_rotator_collision")
	return true

func _get_platform_tracking_key(collider: Object) -> String:
	if collider == null:
		return ""
	var key := str(collider.get_instance_id())
	if collider.has_meta("spiral_index") and collider.has_meta("plate_index"):
		key += ":%s:%s" % [str(collider.get_meta("spiral_index")), str(collider.get_meta("plate_index"))]
	return key

func _try_step_up(motion: Vector3) -> Dictionary:
	# PERF: se escribe sobre un Dictionary reusado en vez de instanciar uno por llamada.
	var result := _step_up_result
	result["stepped"] = false
	var origin := global_transform.origin
	result["position"] = origin
	var horizontal_motion := motion - _up * motion.dot(_up)
	if horizontal_motion.length_squared() < 0.0001:
		return result
	var move_dir := horizontal_motion.normalized()
	var probe_distance := clamp(motion.length(), 0.05, step_depth)

	# Tramo ya certificado libre: geometria estatica + misma direccion no puede tener un
	# escalon nuevo, asi que se evita el sondeo (y el swap de collision_mask) mientras el
	# jugador siga dentro del tramo. El margen deja que el proximo sondeo llegue antes que
	# el obstaculo, para detectarlo al avanzar desde atras sin toparlo primero.
	if _step_clear_dist > 0.0 and move_dir.dot(_step_clear_dir) > 0.985:
		var clear_delta: Vector3 = origin - _step_clear_origin
		var traveled := (clear_delta - _up * clear_delta.dot(_up)).length()
		var margin: float = min(STEP_CLEAR_REPROBE_MARGIN, _step_clear_dist * 0.5)
		if traveled < _step_clear_dist - margin:
			return result

	var old_mask = collision_mask
	collision_mask = _get_step_support_collision_mask()
	var can_try_step := true
	var advanced_x := Vector3.ZERO
	var check_pos := origin

	var foot_collision = move_and_collide(move_dir * probe_distance, true, true, true)
	if foot_collision == null or foot_collision.normal.dot(_up) > 0.7:
		# Libre (o rampa caminable): certificar el tramo para no volver a sondearlo.
		_step_clear_origin = origin
		_step_clear_dir = move_dir
		_step_clear_dist = probe_distance
		can_try_step = false
	else:
		# Hay obstaculo: el tramo deja de estar certificado hasta resolverlo.
		_step_clear_dist = 0.0

	if can_try_step:
		var head_collision = move_and_collide(_up * step_height, true, true, true)
		if head_collision != null:
			can_try_step = false

	if can_try_step:
		var step_up_pos = origin + _up * step_height
		var old_pos = global_transform.origin
		global_transform.origin = step_up_pos
		var forward_test = move_and_collide(move_dir * probe_distance, true, true, true)
		advanced_x = move_dir * probe_distance
		if forward_test:
			# Una baranda queda a la altura del torso una vez levantados: su
			# contacto no es piso y su travel (contaminado por la depenetracion
			# del motor al arrancar en contacto) no sirve como avance del escalon.
			if forward_test.normal.dot(_up) <= 0.7:
				can_try_step = false
			else:
				advanced_x = forward_test.travel
		if can_try_step:
			check_pos = step_up_pos + advanced_x
			global_transform.origin = check_pos
			var down_collision = move_and_collide(-_up * (step_height + 0.1), true, true, true)
			if down_collision != null and down_collision.normal.dot(_up) > 0.7:
				var step_surface: Vector3 = check_pos - _up * down_collision.travel.length()
				var height_gain: float = (step_surface - origin).dot(_up)
				# Allow a tiny tolerance for collision rounding around configured step height.
				if height_gain > 0.01 and height_gain <= step_height + 0.02:
					result.stepped = true
					# Mismo criterio que el original: solo avance planar + altura de apoyo,
					# ignorando cualquier componente vertical residual de advanced_x.
					var planar_delta: Vector3 = advanced_x - _up * advanced_x.dot(_up)
					var planar_origin: Vector3 = origin - _up * origin.dot(_up)
					result.position = planar_origin + planar_delta + _up * (origin.dot(_up) + height_gain)
		global_transform.origin = old_pos
		
	collision_mask = old_mask # Restore original mask
	return result

func _physics_process(_delta):
	# Envoltorio de perfilado: el cuerpo tiene varios return, asi que se mide desde afuera.
	if not _pm_perfil_buscado:
		_pm_perfil_buscado = true
		_pm_perfil = get_node_or_null("/root/PerformanceMonitor")
	if _pm_perfil != null and _pm_perfil._perfil_corrida_on:
		_pm_perfil.perfil_inicio("PlayerControllerV2")
		_paso_fisica(_delta)
		_pm_perfil.perfil_fin("PlayerControllerV2")
		return
	_paso_fisica(_delta)

# 2 en tier LOW (handheld), 1 en el resto. El tier puede activarse recien cuando entra un
# nivel (el gate resuelve el adapter/opcion), asi que NO se cachea el resultado: se
# consulta el bool del gate por tick, que es barato.
func _low_scan_stride() -> int:
	if _scan_gate == null or not is_instance_valid(_scan_gate):
		_scan_gate = get_node_or_null("/root/GLES3VendorGate")
	if _scan_gate != null and _scan_gate.has_method("is_low_tier") and _scan_gate.is_low_tier():
		return 2
	return 1

func _paso_fisica(_delta):
	_tick_arrival_cam_trace()
	if _exit_log_frames > 0:
		_exit_log_frames -= 1
	if is_replay_mode:
		# During SessionManager-driven recording/replay, physics stepping is centralized there.
		# For standalone tests with manual external_input, keep local stepping enabled.
		# Cache FD-290: el autoload vive toda la sesion; buscarlo por path en cada tick
		# cuesta lo que un replay usa para perder pasos de fisica y derivar.
		if not _sm_resuelto:
			_sm_resuelto = true
			_sm_cache = get_node_or_null("/root/SessionManager")
		var sm = _sm_cache
		if sm and sm.player == self:
			if sm.is_recording:
				return
			if sm.is_replaying and not external_input_provided:
				return

	var input = null
	if external_input_provided and external_input:
		external_input_provided = false
		input = external_input
	else:
		input = input_provider.get_input()

	# El paso vale lo que dura un tick real: 1/60 exacto con la frecuencia por defecto (replays
	# y CI no cambian), 1/30 en PortMaster (override.cfg), donde con FIXED_DT fijo menos ticks
	# por segundo eran camara lenta.
	var dt := 1.0 / float(Engine.iterations_per_second)
	if HotzoneRecorder:
		HotzoneRecorder.record_frame(input, dt)

	step(dt, input)

func set_external_velocity(v: Vector3) -> void:
	if is_instance_valid(movement_logic):
		movement_logic.set_external_velocity(v)

func get_external_velocity() -> Vector3:
	return movement_logic.external_velocity if is_instance_valid(movement_logic) else Vector3.ZERO

func set_external_source_is_static(is_static: bool) -> void:
	if is_instance_valid(movement_logic):
		movement_logic.set_external_source_is_static(is_static)

func get_wish_direction() -> Vector3:
	# FD-316: en render-esclavo la direccion real la manda la autoridad en el snapshot.
	if _remote_anim_valid:
		return _remote_wish_direction
	return movement_logic.wish_direction

func reconnect_input_provider():
	if not input_provider: ensure_input_provider()

func get_camera_basis() -> Basis:
	return camera_rig.global_transform.basis if camera_rig else Basis.IDENTITY

func _get_move_direction_rl_fast(input_vector: Vector2) -> Vector3:
	var basis_fast = camera_rig.global_transform.basis if camera_rig else global_transform.basis
	var sim_up: Vector3 = get_sim_up()
	var forward = - basis_fast.z
	# SPIN_REAL: el horizonte es perpendicular al up radial, no al Y de mundo.
	forward -= sim_up * forward.dot(sim_up)
	if forward.length_squared() > 0.0001:
		forward = forward.normalized()
	else:
		forward = Vector3.FORWARD
	var right = basis_fast.x
	right -= sim_up * right.dot(sim_up)
	if right.length_squared() > 0.0001:
		right = right.normalized()
	else:
		right = Vector3.RIGHT
	return right * input_vector.x + forward * (-input_vector.y)

func set_traversal_entry_suppressed(value: bool) -> void:
	_traversal_entry_suppressed = value


func teleport_to(target_transform: Transform) -> void:
	end_ragdoll()
	# print("[PlayerController] teleport_to called. Target: ", target_transform.origin, " Rot: ", target_transform.basis.get_euler())
	global_transform = target_transform
	velocity = Vector3.ZERO
	# Pequeña velocidad negativa para que snap_vec se active en el primer physics frame
	# y move_and_slide_with_snap adhiera al suelo sin el micro-salto de velocity.y=0.
	velocity = -_up * 0.001
	_post_teleport_snap_frames = 8
	if is_instance_valid(animator) and animator.has_method("freeze"):
		animator.call("freeze", 8)
	
	# Reset yaw/pitch to match target orientation to avoid state bleeding
	var euler = target_transform.basis.get_euler()
	yaw = euler.y
	pitch = euler.x
	yaw_deg = rad2deg(yaw)
	pitch_deg = rad2deg(pitch)
	# print("[PlayerController] teleport_to finished. Yaw: ", yaw, " Pitch: ", pitch)
	
	if camera_rig:
		camera_rig.transform.basis = camera_basis_prefix * Basis(Vector3.UP, yaw) * Basis(Vector3.RIGHT, pitch)
		camera_rig.transform.origin.y = base_rig_y
		camera_rig.force_update_transform()
		_camera_rig_y_smoothed_global = target_transform.origin.y + base_rig_y
		_camera_rig_y_initialized = true
		_camera_rig_airborne_anchor_global = _camera_rig_y_smoothed_global
		_camera_rig_airborne_rise_time = 0.0
		_camera_rig_was_grounded = true

	ensure_input_provider()
	set_camera_input_locked(false)
	if input_provider and input_provider.has_method("clear_buffer"):
		input_provider.clear_buffer()

	# Con physics_interpolation activo el transform se interpola entre ticks: sin este
	# reset, el teleport/spawn se ve como un barrido desde la posicion vieja.
	reset_physics_interpolation()
