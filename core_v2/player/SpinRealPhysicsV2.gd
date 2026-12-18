extends Node
const SpinFrameScript = preload("res://core_v2/systems/SpinFrame.gd")
const FlightControls = preload("res://core_v2/player/ZeroGravityController.gd")
const FLIGHT_ACCEL := 4.0
const FLIGHT_BRAKE_DAMPING := 0.95
const MIN_SUPPORT_GRAVITY := 0.4
const FULL_ALIGNMENT_GRAVITY := 4.0
const GROUND_CAMERA_ROLL_RATE := 1.5
enum Landing { NORMAL, SLIDE, TUMBLE }
const GROUND_PROBE_DISTANCE := 0.1
const EPS := 0.000001
const TAKEOFF_LOCK := 0.12  # s tras un salto sin sondeo de suelo mientras sube (rueda)
const TAKEOFF_MIN_SPEED := 1.0
export(float) var spin_omega := 0.0
export(float) var a_axial := 0.0
export(float) var coriolis_ground_factor := 0.3
export(float) var spin_capsule_align_rate_rad_s := 6.0
export(float) var spin_v_safe := 12.0
export(float) var spin_v_slide := 26.0
export(float) var spin_tumble_recovery_sec := 1.8
export(float) var spin_slide_decel := 14.0
export(float) var spin_thruster_dv_max := 18.0
# FD-326 F2 — control aéreo: escala la respuesta por tick del propulsor (rate = dv_max*dt).
# 1.0 = histórico (Ark Run/F0). >1 responde más rápido (Ágil); <1 más lento (Pesado).
export(float) var spin_thruster_rate_scale := 1.0
export(float) var spin_snap := 0.25
# > 0: altura de salto en metros a gravedad local (0 = impulso historico jump_force).
export(float) var spin_jump_height := 0.0
var flight_controls_enabled := false
# Optional driver for experiments with a mechanical spin-up/down.
var spin_frame_driver: Node = null
var _previous_spin_omega := 0.0
var airborne_camera_extension := 0.0
var spin_thruster_dv_remaining := 0.0
var _up: Vector3 = Vector3.UP
var _external_accel: Vector3 = Vector3.ZERO
var _thruster_delta_v: Vector3 = Vector3.ZERO
var _tumble_timer := 0.0
var _slide_active := false
var _was_grounded := false
var _air_landed := false
var _takeoff_time := 0.0
var _air_collider := ""
func _init() -> void:
	if spin_omega <= 0.0: spin_omega = SpinFrameScript.omega_for()
	spin_thruster_dv_remaining = spin_thruster_dv_max
func advance_spin_frame(dt: float, input) -> void:
	_previous_spin_omega = spin_omega
	if is_instance_valid(spin_frame_driver):
		spin_omega = spin_frame_driver.advance_spin_frame(dt, input)

func update_up(position: Vector3) -> Vector3:
	# SpinFrame conserva el último _up si |r_perp| < r_eps (zona del eje).
	_up = SpinFrameScript.up(position, _up)
	return _up
func centrifugal_strength(position: Vector3) -> float:
	return SpinFrameScript.a_centrif(position, spin_omega).length()

func has_gravity_support(position: Vector3) -> bool:
	return not flight_controls_enabled or centrifugal_strength(position) >= MIN_SUPPORT_GRAVITY

func get_flight_snapshot() -> Dictionary:
	return {
		"omega": spin_omega,
		"axial": a_axial,
		"up": [_up.x, _up.y, _up.z],
		"grounded": _was_grounded,
		"takeoff": _takeoff_time,
		"sliding": _slide_active,
		"tumble_timer": _tumble_timer,
		"dv": spin_thruster_dv_remaining,
		"external": [_external_accel.x, _external_accel.y, _external_accel.z],
		"thruster": [_thruster_delta_v.x, _thruster_delta_v.y, _thruster_delta_v.z]
	}

func restore_flight_snapshot(data: Dictionary) -> void:
	spin_omega = float(data["omega"])
	a_axial = float(data["axial"])
	_was_grounded = bool(data["grounded"])
	_takeoff_time = float(data.get("takeoff", 0.0))
	_slide_active = bool(data["sliding"])
	_tumble_timer = float(data["tumble_timer"])
	spin_thruster_dv_remaining = float(data["dv"])
	var up: Array = data["up"]
	_up = Vector3(up[0], up[1], up[2])
	var external: Array = data["external"]
	_external_accel = Vector3(external[0], external[1], external[2])
	var thruster: Array = data["thruster"]
	_thruster_delta_v = Vector3(thruster[0], thruster[1], thruster[2])

func add_spin_external_accel(accel: Vector3) -> void:
	_external_accel += accel
# Delta-v limitado por presupuesto finito.
func apply_spin_thruster(dir: Vector3, dt: float) -> float:
	if dt <= 0.0 or dir.length_squared() <= EPS or spin_thruster_dv_remaining <= 0.0: return 0.0
	var dv: float = min(spin_thruster_dv_remaining, spin_thruster_dv_max * max(spin_thruster_rate_scale, 0.0) * dt)
	_thruster_delta_v += dir.normalized() * dv
	spin_thruster_dv_remaining = max(0.0, spin_thruster_dv_remaining - dv)
	return dv
# Rotación mínima para alinear el eje Y del basis a `up`, con tasa angular máxima
# fija. El caso antiparalelo elige un eje perpendicular determinista.
func align_capsule_basis(current: Basis, up: Vector3, dt: float, radius: float = INF) -> Basis:
	var target_up: Vector3 = up.normalized() if up.length_squared() > EPS else Vector3.UP
	var local_y: Vector3 = current.y.normalized()
	if local_y.length_squared() <= EPS: return current
	var angle: float = acos(clamp(local_y.dot(target_up), -1.0, 1.0))
	if angle <= 0.000001: return current
	var attenuation: float = 1.0
	if radius != INF:
		attenuation = clamp((radius - 12.0) / 80.0, 0.12, 1.0)
	angle = min(angle, max(0.0, spin_capsule_align_rate_rad_s * attenuation * dt))
	var axis: Vector3 = local_y.cross(target_up)
	if axis.length_squared() <= EPS:
		axis = current.z if current.z.length_squared() > EPS else current.x
		if axis.length_squared() <= EPS: axis = Vector3.RIGHT
	return (Basis(axis.normalized(), angle) * current).orthonormalized()
func _turn_toward(current: Basis, target: Basis, dt: float) -> Basis:
	var q: Quat = Quat(current.orthonormalized())
	var t: Quat = Quat(target.orthonormalized())
	var angle: float = 2.0 * acos(clamp(abs(q.dot(t)), 0.0, 1.0))
	if angle <= EPS:
		return target.orthonormalized()
	return Basis(q.slerp(t, min(1.0, spin_capsule_align_rate_rad_s * dt / angle))).orthonormalized()
func ground_acceleration(position: Vector3, velocity: Vector3) -> Vector3:
	return SpinFrameScript.a_centrif(position, spin_omega) \
		+ SpinFrameScript.a_coriolis(velocity, spin_omega) * coriolis_ground_factor
func air_step(position: Vector3, velocity: Vector3, dt: float, extra_accel: Vector3 = Vector3.ZERO) -> Dictionary:
	if is_instance_valid(spin_frame_driver):
		return SpinFrameScript.step_free_flight_ramp(
			position, velocity, _previous_spin_omega, spin_omega, dt, a_axial, extra_accel)
	return SpinFrameScript.step_free_flight_axial(position, velocity, spin_omega, dt, a_axial, extra_accel)
func classify_landing(impact_speed: float) -> int:
	var speed: float = abs(impact_speed)
	if speed < spin_v_safe: return Landing.NORMAL
	return Landing.SLIDE if speed < spin_v_slide else Landing.TUMBLE
# Conserva la tangencial, anula la normal y frena el plano.
func slide_velocity(velocity: Vector3, up: Vector3, dt: float) -> Vector3:
	var up_dir: Vector3 = up.normalized() if up.length_squared() > EPS else Vector3.UP
	var planar: Vector3 = velocity - up_dir * velocity.dot(up_dir)
	var speed: float = planar.length()
	if speed <= 0.0001: return Vector3.ZERO
	return planar.normalized() * max(0.0, speed - spin_slide_decel * dt)
func handle_landing(controller, impact_speed: float) -> int:
	var kind: int = classify_landing(impact_speed)
	_slide_active = kind == Landing.SLIDE
	if kind == Landing.TUMBLE:
		_slide_active = false
		_tumble_timer = spin_tumble_recovery_sec
		if controller != null and controller.has_method("begin_ragdoll") \
				and not bool(controller.get("is_ragdoll")):
			controller.begin_ragdoll()
	return kind
# Devuelve true el tick en que termina la recuperación del tumble.
func tick_tumble_recovery(dt: float, controller) -> bool:
	if _tumble_timer <= 0.0: return false
	_tumble_timer = max(0.0, _tumble_timer - dt)
	if _tumble_timer > 0.0: return false
	if controller != null and controller.has_method("end_ragdoll") \
			and bool(controller.get("is_ragdoll")):
		controller.end_ragdoll()
	_was_grounded = true
	return true
# El driver puede vetar el contra-giro (p. ej. con gancho enganchado).
# Contactos reales del ultimo tick (para diagnostico): slides solo si se uso move_and_slide.
func contact_names(controller, grounded_branch: bool) -> Array:
	var names := []
	if grounded_branch:
		for i in range(controller.get_slide_count()):
			names.append(str(controller.get_slide_collision(i).collider.name))
	elif _air_collider != "":
		names.append(_air_collider)
	return names
# Fuente unica de contacto de la rueda (paso, salto y animacion). Solo con driver de rueda.
func owns_contact() -> bool:
	return _wheel_driver()
func in_contact() -> bool:
	return _was_grounded
func _wheel_driver() -> bool:
	return is_instance_valid(spin_frame_driver) and spin_frame_driver.has_method("allows_inertial_view")
func _inertial_view_allowed() -> bool:
	if not is_instance_valid(spin_frame_driver) or not spin_frame_driver.has_method("allows_inertial_view"):
		return false
	return spin_frame_driver.allows_inertial_view()
func update_flight_view(controller, view: Basis, dt: float, input) -> Basis:
	var sensitivity: float = controller.mouse_sensitivity
	var pitch_sign: float = -1.0 if controller.invert_mouse_y else 1.0
	var grounded: bool = _probe_ground(controller)
	var roll: float = FlightControls.flight_roll_delta(input, deg2rad(90.0), dt) if not grounded else 0.0
	var next_view: Basis = FlightControls.rotate_view(view, -input.mouse_delta.x * sensitivity,
		-input.mouse_delta.y * sensitivity * pitch_sign, roll)
	if not grounded and _inertial_view_allowed():
		# Libre: la camara queda fija en el espacio inercial (el marco rotante gira -omega).
		var omega_mid: float = 0.5 * (_previous_spin_omega + spin_omega)
		next_view = (Basis(Vector3.BACK, -omega_mid * dt) * next_view).orthonormalized()
	if grounded:
		# Level around the current line of sight so landing never redirects the view.
		var target_up: Vector3 = _up.slide(next_view.z)
		if target_up.length_squared() > EPS:
			var angle: float = atan2(next_view.z.dot(next_view.y.cross(target_up)), next_view.y.dot(target_up))
			var limit: float = GROUND_CAMERA_ROLL_RATE * dt
			next_view = (Basis(next_view.z, clamp(angle, -limit, limit)) * next_view).orthonormalized()
	return next_view

func step(controller, dt: float, input, view: Basis = Basis.IDENTITY) -> void:
	if controller == null or dt <= 0.0 or _tumble_timer > 0.0:
		return
	var position: Vector3 = controller.global_transform.origin
	var up: Vector3 = update_up(position)
	var incoming_velocity: Vector3 = controller.velocity
	var grounded: bool = _probe_ground(controller)
	if flight_controls_enabled:
		if grounded or not _inertial_view_allowed():
			var alignment: float = smoothstep(0.0, FULL_ALIGNMENT_GRAVITY, centrifugal_strength(position))
			controller.global_transform.basis = align_capsule_basis(
				controller.global_transform.basis, up, dt * alignment)
		else:
			# Libre: el cuerpo conserva su orientacion inercial (sin enderezado radial).
			var omega_mid: float = 0.5 * (_previous_spin_omega + spin_omega)
			controller.global_transform.basis = (Basis(Vector3.BACK, -omega_mid * dt) \
				* controller.global_transform.basis).orthonormalized()
			if input != null and (FlightControls.flight_direction(view, input).length_squared() > 0.0001 or input.thruster_boost):
				# Con propulsores el cuerpo sigue la vista (como en zero-G), nunca el radial.
				controller.global_transform.basis = _turn_toward(controller.global_transform.basis, view, dt)
	else:
		controller.global_transform.basis = align_capsule_basis(
			controller.global_transform.basis, up, dt, SpinFrameScript.r_perp(position).length())
	var move_input: Vector2 = input.move_vec if input != null else Vector2.ZERO
	var jump_pressed: bool = input != null and input.jump
	var jump_logic = controller.get("jump_logic")
	if grounded:
		_apply_planar_input(controller, dt, input, move_input, up, view)
		if jump_logic != null:
			jump_logic.reset_on_floor()
	elif jump_logic != null:
		jump_logic.on_air_tick(dt)
	if jump_logic != null and jump_pressed and not bool(controller.get("_jump_was_pressed")):
		jump_logic.buffer_jump()
	# Rueda: coyote + buffer reales (can_jump(grounded) usa el coyote en el aire); resto: solo suelo.
	var jumped: bool = jump_logic != null and (jump_logic.can_jump(grounded) if _wheel_driver() else grounded and jump_logic.can_jump(true))
	if jumped:
		# Salto: fija la componente sobre `up` y sale por aire en este mismo tick
		# (move_and_slide_with_snap anularia el impulso contra el piso).
		var acrobatic: bool = bool(controller.get("is_acrobatic_ready"))
		var force: float = jump_logic.acrobatic_jump_force if acrobatic else jump_logic.jump_force
		if spin_jump_height > 0.0:
			# Impulso fisico: v = sqrt(2 g h) con la gravedad centrifuga local (no el de zero-G).
			force = min(force, sqrt(2.0 * centrifugal_strength(position) * spin_jump_height))
		controller.velocity += up * (force - controller.velocity.dot(up))
		if acrobatic:
			var planar: Vector3 = controller.velocity - up * controller.velocity.dot(up)
			planar *= jump_logic.acrobatic_brake_factor
			controller.velocity = planar + up * force
			var last_vec = controller.get("last_input_vector")
			if typeof(last_vec) == TYPE_VECTOR3 and last_vec.length() > 0.1:
				var push: Vector3 = last_vec.normalized()
				push -= up * push.dot(up)
				controller.velocity += push * jump_logic.acrobatic_backward_impulse
			controller.set("is_acrobatic_ready", false)
			controller.set("frames_since_last_snap", 16)
			if controller.has_method("_emit_anim_event"):
				# `acrobatic` no existe como señal en PlayerControllerV2; la real
				# (declarada en PlayerControllerV2.gd) es `acrobatic_jumped`. Usar
				# el nombre correcto evita el error de consola y anima el backflip.
				controller._emit_anim_event("acrobatic_jumped")
		jump_logic.consume_jump()
		_takeoff_time = TAKEOFF_LOCK
		_slide_active = false
		_was_grounded = false
	var external: Vector3 = _external_accel
	var thruster: Vector3 = _thruster_delta_v
	_external_accel = Vector3.ZERO
	_thruster_delta_v = Vector3.ZERO
	if grounded and not jumped:
		_step_grounded(controller, dt, incoming_velocity, external, thruster, up)
	else:
		if flight_controls_enabled and input != null and not jumped:
			if input.roll_left and input.roll_right:
				var brake: float = pow(FLIGHT_BRAKE_DAMPING, dt * 180.0)
				if _inertial_view_allowed():
					# Frena contra el espacio: amortigua v inercial, no la del marco rotante (eso
					# lo acarrearia hacia la co-rotacion con la estacion sin tocarla).
					var carried: Vector3 = Vector3(0.0, 0.0, spin_omega).cross(controller.global_transform.origin)
					controller.velocity = (controller.velocity + carried) * brake - carried
				else:
					controller.velocity *= brake
			else:
				external += FlightControls.flight_direction(view, input) * FLIGHT_ACCEL
				if input.thruster_boost and not input.crouch:
					apply_spin_thruster(-view.z, dt)
					thruster += _thruster_delta_v
					_thruster_delta_v = Vector3.ZERO
		_step_airborne(controller, dt, external, thruster, up)
	var grounded_now: bool = false
	if not jumped and has_gravity_support(controller.global_transform.origin):
		# is_on_floor() solo se refresca con move_and_slide (rama grounded); tras despegar queda
		# rancio en true y metia un tick de friccion de suelo en pleno aire (acarreo). Solo la rueda.
		var floor_fresh: bool = (grounded and not jumped) if _wheel_driver() else true
		grounded_now = _probe_ground(controller) or (floor_fresh and bool(controller.is_on_floor()))
		if grounded_now:
			spin_thruster_dv_remaining = spin_thruster_dv_max
	_was_grounded = grounded_now or (not jumped and _air_landed)
	_air_landed = false
	_takeoff_time = max(0.0, _takeoff_time - dt)
	controller.set("_jump_was_pressed", jump_pressed)
	if is_instance_valid(spin_frame_driver) and spin_frame_driver.has_method("trace_tick"):
		# Solo observacion: no muta la simulacion.
		var branch := "jump" if jumped else ("grounded" if grounded else "air")
		spin_frame_driver.trace_tick(controller, {"branch": branch, "probe": grounded,
			"was_gr": _was_grounded, "support": has_gravity_support(controller.global_transform.origin),
			"g": centrifugal_strength(controller.global_transform.origin),
			"floor": _was_grounded, "raw_floor": controller.is_on_floor(), "jump_in": jump_pressed, "buf": jump_logic.jump_buffer_timer if jump_logic != null else 0.0,
			"coy": jump_logic.coyote_timer if jump_logic != null else 0.0, "lock": _takeoff_time})
func _apply_planar_input(controller, dt: float, input, move_input: Vector2, up: Vector3, view: Basis) -> void:
	var movement_logic = controller.get("movement_logic")
	if movement_logic == null or not is_instance_valid(movement_logic): return
	var world_dir := Vector3.ZERO
	if move_input.length_squared() > 0.0001 and controller.has_method("_get_move_direction"):
		if flight_controls_enabled:
			var right: Vector3 = view.x.slide(up)
			if right.length_squared() <= EPS:
				right = up.cross(view.z)
			right = right.normalized()
			world_dir = right * move_input.x + up.cross(right) * (-move_input.y)
		else:
			world_dir = controller._get_move_direction(move_input)
		world_dir -= up * world_dir.dot(up)
	var basis := Basis.IDENTITY
	var logic_move: Vector2 = move_input
	if world_dir.length() > 0.01:
		var b_z: Vector3 = -world_dir.normalized()
		basis = Basis(up.cross(b_z), up, b_z)
		logic_move = Vector2(0.0, -world_dir.length())
	var sprint: bool = input.sprint if input != null else false
	var crouch: bool = input.crouch if input != null else false
	movement_logic.process_movement(dt, logic_move, basis, sprint, true, crouch, up)
	var h_vel: Vector3 = movement_logic.get_horizontal_velocity()
	controller.velocity = (h_vel - up * h_vel.dot(up)) + up * controller.velocity.dot(up)
func _step_grounded(controller, dt: float, incoming_velocity: Vector3, external: Vector3, thruster: Vector3, up: Vector3) -> void:
	controller.velocity += ground_acceleration(controller.global_transform.origin, controller.velocity) * dt
	controller.velocity += external * dt + thruster
	if is_instance_valid(spin_frame_driver):
		var delta_omega: Vector3 = Vector3.BACK * (spin_omega - _previous_spin_omega)
		controller.velocity -= delta_omega.cross(controller.global_transform.origin)
	if _slide_active:
		controller.velocity = slide_velocity(controller.velocity, up, dt)
		if controller.velocity.length() < 0.2:
			_slide_active = false
	if not _was_grounded:
		var kind: int = handle_landing(controller, max(0.0, -incoming_velocity.dot(up)))
		if kind == Landing.TUMBLE: return
		if _slide_active:
			controller.velocity = slide_velocity(controller.velocity, up, dt)
	controller.velocity = controller.move_and_slide_with_snap(
		controller.velocity, -up * spin_snap, up, true, 4, deg2rad(45), false)
	if controller.has_method("_update_floor_info"):
		controller._update_floor_info()
	# AGENTS §5.2: en SPIN_REAL también se arrastra al Pilot sobre plataformas
	# móviles (p. ej. las placas kinemáticas de la conversión de terrazas F5).
	# El controller hace el tracking por delta de transform tras el move_and_slide.
	if controller.has_method("_update_platform_tracking"):
		controller._update_platform_tracking(dt)
func _step_airborne(controller, dt: float, external: Vector3, thruster: Vector3, up: Vector3) -> void:
	var position: Vector3 = controller.global_transform.origin
	var state: Dictionary = air_step(position, controller.velocity + thruster, dt, external)
	var target_vel: Vector3 = state["velocity"]
	var delta: Vector3 = state["position"] - position
	var impact_speed: float = max(0.0, -controller.velocity.dot(up))
	var collision = controller.move_and_collide(delta) if delta.length_squared() > 0.0 else null
	# get_slide_count() solo cambia con move_and_slide: en el aire queda rancio. Esto es el contacto real.
	_air_collider = str(collision.collider.name) if collision != null and is_instance_valid(collision.collider) else ""
	if collision == null:
		controller.velocity = target_vel
		return
	if collision.normal.dot(up) > 0.5 and has_gravity_support(controller.global_transform.origin):
		_air_landed = true
		var kind: int = handle_landing(controller, impact_speed)
		if kind == Landing.TUMBLE:
			controller.velocity = Vector3.ZERO; return
		controller.velocity = target_vel.slide(collision.normal)
		controller.velocity -= up * controller.velocity.dot(up)
		if kind == Landing.SLIDE:
			controller.velocity = slide_velocity(controller.velocity, up, dt)
		return
	controller.velocity = target_vel.slide(collision.normal)
func _probe_ground(controller) -> bool:
	if not has_gravity_support(controller.global_transform.origin): return false
	if _wheel_driver():
		# Tras despegar el impulso no puede cancelarlo el snap del suelo: sin sondeo mientras sube.
		if _takeoff_time > 0.0 and controller.velocity.dot(_up) > TAKEOFF_MIN_SPEED: return false
	elif _was_grounded and controller.is_on_floor(): return true
	if not controller.is_inside_tree() or not controller.has_method("get_world"): return false
	var world = controller.get_world()
	if world == null or world.direct_space_state == null: return false
	var from: Vector3 = controller.global_transform.origin + _up * 0.05
	var distance: float = 0.8 if _was_grounded else GROUND_PROBE_DISTANCE
	var hit: Dictionary = world.direct_space_state.intersect_ray(
		from, from - _up * distance, [controller], controller.collision_mask)
	return not hit.empty() and hit.normal.dot(_up) > 0.5
