extends Spatial

# Capa visual industrial separada para FlightWheel (astillero orbital de mantenimiento).
# No toca colisiones, física, controles, cámara, spawn ni las posiciones de _anchors.

const MaterialsScript = preload("res://core_v2/levels/flight_lab/FlightWheelMaterials.gd")

const Gallery = preload("res://core_v2/levels/flight_lab/FlightWheelGeometry.gd")
const SECTOR_CODES := ["01", "02", "03", "04"]

var _pal: Dictionary = {}
var _acc: Dictionary = {}
var _unit_box: CubeMesh
var _unit_sphere: SphereMesh
var _built := false

func _ready() -> void:
	call_deferred("_build_art")

func _build_art() -> void:
	if _built:
		return
	var host := get_parent()
	if host == null:
		return
	_built = true
	_pal = MaterialsScript.build_palette()
	_init_primitives()

	_restyle_gallery(host.get_node("Wheel"))
	_tune_environment(host)
	_build_modular_ring()
	_build_anchor_assemblies(host._anchors)
	_commit_static_art()
	_build_sector_plates()
	_build_work_lights(host._anchors)

func _init_primitives() -> void:
	_unit_box = CubeMesh.new()
	_unit_box.size = Vector3.ONE
	_unit_sphere = SphereMesh.new()
	_unit_sphere.radius = 0.5
	_unit_sphere.height = 1.0
	_unit_sphere.radial_segments = 16
	_unit_sphere.rings = 10

# El revestimiento hereda el volumen del collider y deja visibles el suelo,
# el techo, los mamparos y el montaje real de la palanca.
func _restyle_gallery(wheel: Node) -> void:
	var finish := {"floor": "hull_trim", "ceiling": "hull_painted", "wall": "hull_painted", "mount": "hull_ochre"}
	for child in wheel.get_children():
		if not child is MeshInstance:
			continue
		var mesh := child as MeshInstance
		if mesh.has_meta("wheel_surface"):
			mesh.material_override = _pal[finish[mesh.get_meta("wheel_surface")]]
		elif mesh.mesh is SphereMesh:
			mesh.visible = false

func _tune_environment(host: Node) -> void:
	var world_env := host.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env == null or world_env.environment == null:
		return
	var env := world_env.environment
	env.ambient_light_color = Color(0.60, 0.68, 0.80)
	env.ambient_light_energy = 0.52
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.06
	env.glow_enabled = true
	env.glow_bicubic_upscale = true
	env.glow_intensity = 0.36
	env.glow_strength = 0.82
	env.glow_bloom = 0.06
	# Umbral alto para que el bloom realce solo focos y núcleos cian, sin cuadrar estrellas del HDRI.
	env.glow_hdr_threshold = 1.95
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

func _add_mesh(mat_key: String, mesh: Mesh, xf: Transform) -> void:
	if not _pal.has(mat_key):
		return
	if not _acc.has(mat_key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_acc[mat_key] = st
	(_acc[mat_key] as SurfaceTool).append_from(mesh, 0, xf)

func _add_box(mat_key: String, frame: Transform, offset: Vector3, size: Vector3) -> void:
	var local := Transform(Basis.IDENTITY.scaled(size), offset)
	_add_mesh(mat_key, _unit_box, frame * local)

func _segment_frame(radius: float, index: int) -> Transform:
	var angle: float = TAU * float(index) / float(Gallery.SEGMENTS)
	var radial := Vector3(cos(angle), sin(angle), 0.0)
	var tangent := Vector3(-radial.y, radial.x, 0.0)
	return Transform(Basis(tangent, -radial, Vector3.BACK), Gallery.CENTER + radial * radius)

func _build_modular_ring() -> void:
	var skin_radius: float = Gallery.FLOOR_RADIUS + Gallery.SHELL_THICKNESS
	var wall_radius: float = (Gallery.FLOOR_RADIUS + Gallery.CEILING_RADIUS) * 0.5
	var face: float = Gallery.HALF_DEPTH + Gallery.SHELL_THICKNESS * 0.5
	for index in range(Gallery.SEGMENTS):
		var shell := _segment_frame(skin_radius, index)
		_add_box("steel_rib", shell, Vector3(0.0, -0.045, 0.0), Vector3(0.15, 0.11, 2.0 * Gallery.HALF_DEPTH))
		for side in [-1.0, 1.0]:
			_add_box("chrome", shell, Vector3(0.0, -0.05, side * (face - 0.08)), Vector3(2.40, 0.10, 0.11))
		var wall := _segment_frame(wall_radius, index)
		_add_box("hull_trim", wall, Vector3(0.0, 0.0, -face - 0.035), Vector3(1.92, 2.65, 0.08))
		if Gallery.is_front_open(index):
			continue
		_add_box("hull_trim", wall, Vector3(0.0, 0.0, face + 0.035), Vector3(1.92, 2.65, 0.08))
		if index % 4 == 0:
			_add_box("hull_ochre", wall, Vector3(0.0, -0.73, face + 0.08), Vector3(1.68, 0.44, 0.06))
		# Marcadores en los dos flancos del acceso, sobre los mamparos sólidos.
		if Gallery.is_front_open(index - 1) or Gallery.is_front_open(index + 1):
			_add_box("hazard", wall, Vector3(0.0, 0.0, face + 0.09), Vector3(0.48, 2.18, 0.05))
			_add_box("lamp", wall, Vector3(0.0, 1.18, face + 0.09), Vector3(0.52, 0.12, 0.05))

func _build_anchor_assemblies(anchors: Array) -> void:
	for index in range(anchors.size()):
		var anchor: Vector3 = anchors[index]
		var frame := _segment_frame(0.0, index * 8)
		var mount := Transform(frame.basis, anchor)
		for side in [-1.0, 1.0]:
			_add_box("chrome", mount, Vector3(0.0, side * 0.36, 0.0), Vector3(0.84, 0.08, 0.14))
			_add_box("chrome", mount, Vector3(side * 0.39, 0.0, 0.0), Vector3(0.08, 0.74, 0.14))
		_add_mesh("anchor_core", _unit_sphere, Transform(Basis.IDENTITY.scaled(Vector3.ONE * 0.64), anchor))

func _commit_static_art() -> void:
	if _acc.empty():
		return
	var merged := ArrayMesh.new()
	var keys: Array = _acc.keys()
	keys.sort()
	for key in keys:
		var st: SurfaceTool = _acc[key]
		st.index()
		st.commit(merged)
		merged.surface_set_material(merged.get_surface_count() - 1, _pal[key])
	_acc.clear()
	var mi := MeshInstance.new()
	mi.name = "StaticWheelArt"
	mi.mesh = merged
	add_child(mi)

func _build_sector_plates() -> void:
	var holder := Spatial.new()
	holder.name = "SectorPlates"
	add_child(holder)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.06, 0.76)
	for k in range(4):
		var frame := _segment_frame(Gallery.FLOOR_RADIUS - 0.62, k * 8)
		var face: float = Gallery.HALF_DEPTH + Gallery.SHELL_THICKNESS * 0.5 + 0.14
		var pos_front: Vector3 = frame.origin + Vector3.BACK * face
		var pos_back: Vector3 = frame.origin - Vector3.BACK * face
		if Gallery.is_front_open(k * 8):
			# La placa 04 queda en el borde del suelo, por debajo de la abertura.
			pos_front -= frame.basis.y * 0.75
		var mat := MaterialsScript.make_sector_plate_material(SECTOR_CODES[k])

		var front := MeshInstance.new()
		front.name = "SectorFront_%s" % SECTOR_CODES[k]
		front.mesh = quad
		front.material_override = mat
		front.transform = Transform(Basis.IDENTITY, pos_front)
		front.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		holder.add_child(front)

		var back := MeshInstance.new()
		back.name = "SectorBack_%s" % SECTOR_CODES[k]
		back.mesh = quad
		back.material_override = mat
		back.transform = Transform(Basis(Vector3.UP, PI), pos_back)
		back.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		holder.add_child(back)

func _build_work_lights(anchors: Array) -> void:
	var gate: Node = get_node_or_null("/root/GLES3VendorGate")
	var low_tier: bool = gate != null and gate.has_method("is_low_tier") and bool(gate.is_low_tier())
	if low_tier:
		return
	var holder := Spatial.new()
	holder.name = "WorkLights"
	add_child(holder)
	# 4 luces cálidas locales de obra (sin sombra) iluminando las bahías y el relieve metálico
	for k in range(anchors.size()):
		var frame := _segment_frame(0.0, k * 8)
		var anchor_pos: Vector3 = anchors[k]
		var light := OmniLight.new()
		light.name = "BayWorkLight_%02d" % (k + 1)
		light.light_color = Color(1.0, 0.84, 0.58)
		light.light_energy = 1.55
		light.omni_range = 9.0
		light.omni_attenuation = 1.35
		light.shadow_enabled = false
		light.translation = anchor_pos + Vector3.BACK * 1.45 + frame.basis.y * 0.55
		holder.add_child(light)
