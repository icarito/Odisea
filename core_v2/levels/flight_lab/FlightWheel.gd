extends Spatial

const RopeSwing = preload("res://core_v2/player/traversal/SpinRopeSwingV2.gd")
const RopeInput = preload("res://core_v2/player/traversal/SpinRopeInputV2.gd")
const GravityModes = preload("res://core_v2/systems/GravityModes.gd")
const RingCenter := Vector3(0, 2, -30)
const RingRadius := 10.0
const RingSegments := 32
const SkyPath := "res://assets/hdris/_unused/ringed_gas_giant_planet.hdr"

onready var pilot: KinematicBody = $Pilot
var _previous_mode := -1
var _anchors := []
var _rope: Node
var _camera: Camera
var _previous_grapple := false

func _ready() -> void:
	process_priority = 100
	pilot.input_provider.canonical_move_y = true
	_previous_mode = GravityWorld.get_current_gravity_mode()
	GravityWorld.set_gravity_mode(GravityModes.Mode.ZERO_G)
	pilot.get_node("ControllerManager").set_gravity_mode(GravityModes.Mode.ZERO_G)
	_camera = pilot.find_node("Camera", true, false) as Camera
	_build_ring()
	_build_sky()
	_rope = RopeInput.new()
	_rope.name = "WheelRope"
	_rope.max_range = 65.0
	add_child(_rope)
	_rope.set_physics_process(false)
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	var pads := {}
	for device in Input.get_connected_joypads():
		pads[str(device)] = Input.get_joy_name(device)
	ANNAV2.register_telemetry_point("wheel_gamepads", pads)
	call_deferred("_report_spawn")

func _report_spawn() -> void:
	var zero_g = pilot.get_node("ControllerManager").zero_gravity_controller
	var aim_point: Vector3 = _anchors[3] + Vector3.UP * 3.0
	var desired: Basis = Transform(Basis.IDENTITY, pilot.global_transform.origin).looking_at(aim_point, Vector3.UP).basis
	var local_view: Basis = pilot.camera_basis_prefix.inverse() * pilot.global_transform.basis.inverse() * desired
	var rolled: Basis = local_view * zero_g._get_camera_child_basis().inverse()
	var angles: Vector3 = rolled.get_euler()
	pilot.input_provider.mouse_delta_accum = Vector2.ZERO
	zero_g.restore_snapshot({"yaw": angles.y, "pitch": angles.x, "roll_angle": 0.0,
		"last_rolled_basis": rolled})
	var target: Dictionary = RopeSwing.select_best_anchor(
		pilot.global_transform.origin, -_camera.global_transform.basis.z,
		_anchors, _rope.max_range, _rope.cone_deg)
	print("[FlightWheel] devices=", Input.get_connected_joypads(), " anchor=", target)
	ANNAV2.register_telemetry_point("wheel_spawn_anchor", str(target))

func _exit_tree() -> void:
	if _previous_mode >= 0:
		GravityWorld.set_gravity_mode(_previous_mode)

func _physics_process(dt: float) -> void:
	var frame = pilot.last_input
	if frame == null:
		return
	_rope.step(pilot, _anchors, -_camera.global_transform.basis.z, frame.rope_grapple, dt,
		false, _previous_grapple, false, false, frame.reel_dir)
	_previous_grapple = frame.rope_grapple

func _build_ring() -> void:
	var ring := StaticBody.new()
	ring.name = "Wheel"
	add_child(ring)
	var metal := SpatialMaterial.new()
	metal.albedo_color = Color(0.27, 0.32, 0.36)
	metal.metallic = 0.32
	metal.roughness = 0.8
	var safety := SpatialMaterial.new()
	safety.albedo_color = Color(0.72, 0.43, 0.08)
	var beacon := SpatialMaterial.new()
	beacon.albedo_color = Color(0.16, 0.95, 0.74)
	beacon.emission_enabled = true
	beacon.emission = Color(0.12, 0.94, 0.64)
	for index in range(RingSegments):
		var angle: float = TAU * index / RingSegments
		var radial := Vector3(cos(angle), sin(angle), 0.0)
		var tangent := Vector3(-radial.y, radial.x, 0.0)
		var point: Vector3 = RingCenter + radial * RingRadius
		var basis := Basis(tangent, -radial, Vector3.BACK)
		_add_panel(ring, Transform(basis, point), metal)
		if index % 8 == 0:
			var anchor: Vector3 = point - radial * 0.95 + Vector3.BACK * 0.95
			_anchors.append(anchor)
			var marker := MeshInstance.new()
			var shape := SphereMesh.new()
			shape.radius = 0.34
			shape.height = 0.68
			marker.mesh = shape
			marker.material_override = beacon
			marker.translation = anchor
			add_child(marker)
			var plate := MeshInstance.new()
			var plate_mesh := CubeMesh.new()
			plate_mesh.size = Vector3(0.65, 0.22, 0.06)
			plate.mesh = plate_mesh
			plate.material_override = safety
			plate.transform = Transform(basis, point + Vector3.BACK * 0.93)
			add_child(plate)

func _add_panel(ring: StaticBody, pose: Transform, material: Material) -> void:
	var mesh := CubeMesh.new()
	mesh.size = Vector3(1.94, 1.8, 1.8)
	var panel := MeshInstance.new()
	panel.mesh = mesh
	panel.material_override = material
	panel.transform = pose
	ring.add_child(panel)
	var collision := CollisionShape.new()
	var box := BoxShape.new()
	box.extents = Vector3(0.99, 0.9, 0.9)
	collision.shape = box
	collision.transform = pose
	ring.add_child(collision)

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
