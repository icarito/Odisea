extends Spatial

const RopeSwing = preload("res://core_v2/player/traversal/SpinRopeSwingV2.gd")
const RopeInput = preload("res://core_v2/player/traversal/SpinRopeInputV2.gd")
const GravityModes = preload("res://core_v2/systems/GravityModes.gd")
const GalleryGeometry = preload("res://core_v2/levels/flight_lab/FlightWheelGeometry.gd")
const LeverScene = preload("res://core_v2/props/controls/LeverV2.tscn")
# Gravedad objetivo en el suelo (0.86 g): omega = sqrt(g / R) segun el radio del suelo.
const TARGET_G := 8.422
const MAX_OMEGA := sqrt(TARGET_G / GalleryGeometry.FLOOR_RADIUS)
const MAX_RPM := MAX_OMEGA * 60.0 / TAU
const RAMP_SECONDS := 20.0
# Salto realista: impulso v=sqrt(2 g h) con g centrifuga local; h=1.2 da un apex medido ~1.2 m.
const JUMP_HEIGHT := 1.2
const SKY_YAW_DEG := 136.0
const SkyPath := "res://assets/hdris/_unused/ringed_gas_giant_planet.hdr"

onready var pilot: KinematicBody = $Pilot
var angular_velocity := 0.0
var spin_angle := 0.0
var rotation_lever: Spatial
var _anchors := []
var _rope: Node
var _camera: Camera
var _previous_grapple := false
var _trace: File
var _trace_ticks := 0

func _ready() -> void:
	add_to_group("replay_sync")
	pilot.input_provider.canonical_move_y = true
	pilot.set_spin_real_enabled(true)
	var physics = pilot.get_spin_physics()
	physics.flight_controls_enabled = true
	physics.spin_omega = 0.0
	physics.spin_frame_driver = self
	physics.spin_jump_height = JUMP_HEIGHT
	pilot.get_node("ControllerManager").set_gravity_mode(GravityModes.Mode.SPIN_REAL)
	_camera = pilot.find_node("Camera", true, false) as Camera
	var gallery := GalleryGeometry.new()
	gallery.name = "Wheel"
	add_child(gallery)
	_anchors = gallery.build()
	rotation_lever = LeverScene.instance()
	rotation_lever.name = "RotationLever"
	rotation_lever.translation = GalleryGeometry.LEVER_MOUNT
	rotation_lever.interaction_text = "Cambiar giro de la rueda"
	add_child(rotation_lever)
	_build_sky()
	_rope = RopeInput.new()
	_rope.name = "WheelRope"
	_rope.max_range = 180.0
	add_child(_rope)
	_rope.set_physics_process(false)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	var pads := {}
	for device in Input.get_connected_joypads():
		pads[str(device)] = Input.get_joy_name(device)
	ANNAV2.register_telemetry_point("wheel_gamepads", pads)
	_open_trace()
	call_deferred("_report_spawn")

func _report_spawn() -> void:
	var aim_point: Vector3 = GalleryGeometry.CENTER  # estacion entera en la vista inicial
	var desired: Basis = Transform(Basis.IDENTITY, pilot.global_transform.origin).looking_at(aim_point, Vector3.UP).basis
	var rig: Spatial = pilot.camera_rig
	var camera_offset: Basis = rig.global_transform.basis.inverse() * _camera.global_transform.basis
	pilot.input_provider.mouse_delta_accum = Vector2.ZERO
	rig.global_transform.basis = (desired * camera_offset.inverse()).orthonormalized()
	rig.force_update_transform()
	var target: Dictionary = RopeSwing.select_best_anchor(
		pilot.global_transform.origin, -_camera.global_transform.basis.z,
		_anchors, _rope.max_range, _rope.cone_deg)
	print("[FlightWheel] devices=", Input.get_connected_joypads(), " anchor=", target)
	ANNAV2.register_telemetry_point("wheel_spawn_anchor", str(target))

# El Pilot llama al driver en su tick determinista, también al reproducir input.
func advance_spin_frame(dt: float, frame) -> float:
	var before: float = angular_velocity
	var target: float = MAX_OMEGA if rotation_lever.is_active else 0.0
	angular_velocity = move_toward(before, target, MAX_OMEGA * dt / RAMP_SECONDS)
	spin_angle = wrapf(spin_angle + (before + angular_velocity) * 0.5 * dt, 0.0, TAU)
	_update_sky_angle()
	if frame != null:
		_rope.step(pilot, _anchors, -_camera.global_transform.basis.z, frame.rope_grapple, dt,
			false, _previous_grapple, false, false, frame.reel_dir)
		_previous_grapple = frame.rope_grapple
	return angular_velocity

# Registro por tick para diagnosticar en vivo (solo en la escena principal, no en tests).
# Apagado por defecto: requiere ODISEA_WHEEL_TRACE=1; escribe una linea por tick en /tmp.
func _open_trace() -> void:
	if OS.get_environment("ODISEA_WHEEL_TRACE") != "1" or get_tree().current_scene != self:
		return
	# Un archivo por lanzamiento (pid + epoch) para no pisar sesiones anteriores.
	var path := "/tmp/odisea_wheel_trace_%d_%d.log" % [OS.get_process_id(), OS.get_unix_time()]
	_trace = File.new()
	if _trace.open(path, File.WRITE) != OK:
		_trace = null
	else:
		print("[FlightWheel] trace=", path)

func trace_tick(controller, info: Dictionary) -> void:
	if _trace == null:
		return
	_trace_ticks += 1
	var p: Vector3 = controller.global_transform.origin
	var w: float = angular_velocity
	var v: Vector3 = controller.velocity
	var v_in: Vector3 = v + Vector3(0.0, 0.0, w).cross(p)
	var slides: Array = controller.get_spin_physics().contact_names(controller, info["branch"] == "grounded") \
		if controller.has_method("get_spin_physics") else []
	var line := "t=%d w=%.4f branch=%s probe=%s was_gr=%s floor=%s support=%s g=%.2f jump=%s buf=%.2f coy=%.2f lock=%.2f r=%.2f p=(%.2f,%.2f,%.2f) v_rot=%.2f v_in=%.2f slides=%s rope=%s len=%.2f" % [
		_trace_ticks, w, info["branch"], str(info["probe"]), str(info["was_gr"]), str(info["floor"]),
		str(info["support"]), info["g"], str(info["jump_in"]), info["buf"], info["coy"], info["lock"], Vector2(p.x, p.y).length(), p.x, p.y, p.z, v.length(), v_in.length(),
		str(slides), str(_rope.is_attached()), _rope.get_rope().get_rope_length()]
	# Etiqueta la anomalia buscada: "gravedad" (grounded/fricción) sin contacto real.
	if info["branch"] == "grounded" and slides.empty() and not controller.is_on_floor():
		line += " ANOMALY=grounded_no_contact"
	_trace.store_line(line)
	if _trace_ticks % 30 == 0:
		_trace.flush()
		ANNAV2.register_telemetry_point("wheel_trace", line)

func allows_inertial_view() -> bool:
	return not _rope.is_attached()

func _process(_dt: float) -> void:
	if _rope != null and _rope.is_attached():
		_rope.get_rope()._update_visual(pilot.global_transform.origin)

func get_snapshot() -> Dictionary:
	var rope = _rope.get_rope()
	var anchor: Vector3 = rope.get_anchor()
	return {"omega": angular_velocity, "angle": spin_angle,
		"grapple_held": _previous_grapple, "rope_attached": rope.is_attached(),
		"anchor": [anchor.x, anchor.y, anchor.z], "rope_length": rope.get_rope_length()}

func restore_snapshot(data: Dictionary) -> void:
	angular_velocity = float(data["omega"])
	pilot.get_spin_physics().spin_omega = angular_velocity
	spin_angle = float(data["angle"])
	_previous_grapple = bool(data["grapple_held"])
	var rope = _rope.get_rope()
	if data["rope_attached"]:
		var position: Array = data["anchor"]
		rope.attach(Vector3(position[0], position[1], position[2]), pilot.global_transform.origin)
		rope.set_rope_length(float(data["rope_length"]))
	else:
		rope.detach()
	_update_sky_angle()

func _update_sky_angle() -> void:
	# Giro alrededor del Z de la estacion: Basis(BACK) antes de la orientacion fija del cielo.
	var sky := Basis(Vector3.BACK, -spin_angle) * Basis(Vector3(0.0, deg2rad(SKY_YAW_DEG), 0.0))
	$WorldEnvironment.environment.background_sky_rotation_degrees = sky.get_euler() * (180.0 / PI)

func _build_sky() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color(0.02, 0.024, 0.042)
	environment.ambient_light_color = Color(0.67, 0.72, 0.8)
	environment.ambient_light_energy = 0.7
	var image := Image.new()
	if image.load(SkyPath) == OK:
		var texture := ImageTexture.new()
		texture.create_from_image(image, Texture.FLAG_FILTER)
		var sky := PanoramaSky.new()
		sky.panorama = texture
		environment.background_sky = sky
		environment.background_sky_rotation_degrees.y = 136.0
		environment.background_mode = Environment.BG_SKY
	$WorldEnvironment.environment = environment
