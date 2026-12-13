extends Spatial

# Capa visual industrial separada para FlightWheel (astillero orbital de mantenimiento).
# No toca colisiones, física, controles, cámara, spawn ni las posiciones de _anchors.

const MaterialsScript = preload("res://core_v2/levels/flight_lab/FlightWheelMaterials.gd")

const DEFAULT_CENTER := Vector3(0.0, 2.0, -30.0)
const DEFAULT_RADIUS := 10.0
const DEFAULT_SEGMENTS := 32
const SECTOR_CODES := ["01", "02", "03", "04"]

var _pal: Dictionary = {}
var _acc: Dictionary = {}
var _unit_box: CubeMesh
var _unit_cyl: CylinderMesh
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

	var center: Vector3 = host.RingCenter if "RingCenter" in host else DEFAULT_CENTER
	var radius: float = float(host.RingRadius) if "RingRadius" in host else DEFAULT_RADIUS
	var segments: int = int(host.RingSegments) if "RingSegments" in host else DEFAULT_SEGMENTS
	var anchors: Array = host._anchors if "_anchors" in host else []

	_hide_greybox_visuals(host)
	_tune_environment(host)
	_build_modular_ring(center, radius, segments)
	_build_anchor_assemblies(center, radius, segments, anchors)
	_commit_static_art()
	_build_sector_plates(center, radius, segments)
	_build_work_lights(center, radius, segments, anchors)

func _init_primitives() -> void:
	_unit_box = CubeMesh.new()
	_unit_box.size = Vector3.ONE
	_unit_cyl = CylinderMesh.new()
	_unit_cyl.top_radius = 0.5
	_unit_cyl.bottom_radius = 0.5
	_unit_cyl.height = 1.0
	_unit_cyl.radial_segments = 10
	_unit_cyl.rings = 1
	_unit_sphere = SphereMesh.new()
	_unit_sphere.radius = 0.5
	_unit_sphere.height = 1.0
	_unit_sphere.radial_segments = 16
	_unit_sphere.rings = 10

func _hide_greybox_visuals(host: Node) -> void:
	var wheel := host.get_node_or_null("Wheel")
	if wheel != null:
		for child in wheel.get_children():
			if child is MeshInstance:
				(child as MeshInstance).visible = false
	for child in host.get_children():
		if child is MeshInstance:
			(child as MeshInstance).visible = false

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

func _add_cyl(mat_key: String, frame: Transform, offset: Vector3, basis: Basis, size: Vector3) -> void:
	var local := Transform(basis.scaled(size), offset)
	_add_mesh(mat_key, _unit_cyl, frame * local)

func _segment_frame(center: Vector3, radius: float, segments: int, index: int) -> Transform:
	var angle: float = TAU * float(index) / float(segments)
	var radial := Vector3(cos(angle), sin(angle), 0.0)
	var tangent := Vector3(-radial.y, radial.x, 0.0)
	var point: Vector3 = center + radial * radius
	return Transform(Basis(tangent, -radial, Vector3.BACK), point)

func _build_modular_ring(center: Vector3, radius: float, segments: int) -> void:
	for i in range(segments):
		var frame := _segment_frame(center, radius, segments, i)
		var mod8: int = i % 8
		var is_anchor: bool = mod8 == 0
		var is_flank: bool = mod8 == 1 or mod8 == 7
		var is_pod: bool = mod8 == 4

		# Núcleo modular con junta marcada entre segmentos
		var core_mat := "hull_trim" if is_anchor else "hull_painted"
		_add_box(core_mat, frame, Vector3.ZERO, Vector3(1.88, 1.66, 1.66))

		# Labios estructurales interior (+Y) y exterior (-Y)
		var rim_mat := "hull_ochre" if (is_anchor or is_flank) else "hull_trim"
		_add_box(rim_mat, frame, Vector3(0.0, 0.84, 0.0), Vector3(1.78, 0.14, 1.76))
		_add_box("hull_trim", frame, Vector3(0.0, -0.84, 0.0), Vector3(1.78, 0.14, 1.76))

		# Panel frontal / blindaje de bahía y franjas de seguridad a 45°
		if is_flank:
			_add_box("hull_ochre", frame, Vector3(0.0, -0.18, 0.86), Vector3(1.66, 0.94, 0.10))
			_add_box("hazard", frame, Vector3(0.0, 0.72, 0.89), Vector3(1.68, 0.24, 0.07))
			_add_box("hazard", frame, Vector3(0.0, 0.72, -0.89), Vector3(1.68, 0.24, 0.07))
			_add_box("chrome", frame, Vector3(0.0, 0.94, 0.56), Vector3(1.42, 0.06, 0.06))
		elif not is_anchor:
			_add_box("grate", frame, Vector3(0.0, 0.915, 0.0), Vector3(1.62, 0.03, 1.18))
			_add_box("steel_rib", frame, Vector3(0.0, 0.92, 0.66), Vector3(1.70, 0.06, 0.10))
			_add_box("steel_rib", frame, Vector3(0.0, 0.92, -0.66), Vector3(1.70, 0.06, 0.10))
			if i % 2 == 1:
				_add_box("hull_trim", frame, Vector3(0.0, 0.0, 0.86), Vector3(1.24, 0.88, 0.08))

		# Conductos perimetrales funcionales y baranda tubular exterior de servicio
		_add_box("chrome", frame, Vector3(0.0, -0.56, 0.90), Vector3(1.96, 0.08, 0.08))
		_add_box("cable", frame, Vector3(0.0, -0.42, 0.88), Vector3(1.96, 0.07, 0.07))
		_add_box("cable", frame, Vector3(0.0, 0.44, -0.88), Vector3(1.96, 0.08, 0.08))
		if not is_anchor and not is_pod:
			_add_box("chrome", frame, Vector3(0.0, -1.06, 0.58), Vector3(1.96, 0.05, 0.05))
			_add_box("chrome", frame, Vector3(0.0, -1.06, -0.58), Vector3(1.96, 0.05, 0.05))

		# Costillas estructurales pesadas cada 2 módulos
		if i % 2 == 0:
			_add_rib_collar(frame, -0.96, 0.22)

		# Estación de anclaje reforzada (doble costilla + cuna exterior)
		if is_anchor:
			_add_rib_collar(frame, -0.86, 0.24)
			_add_rib_collar(frame, 0.86, 0.24)
			_add_box("hazard", frame, Vector3(0.0, 0.88, 0.28), Vector3(1.48, 0.07, 0.24))
			_add_box("steel_rib", frame, Vector3(0.0, -1.16, 0.0), Vector3(1.74, 0.48, 1.38))
			_add_box("hull_ochre", frame, Vector3(0.0, -1.24, 0.71), Vector3(1.32, 0.28, 0.08))
			_add_box("steel_rib", frame, Vector3(0.0, -0.26, 0.90), Vector3(1.24, 0.96, 0.08))

		# Pods diagonales de mantenimiento, propulsores y focos de obra
		if is_pod:
			_add_maintenance_pod(frame, i)

func _add_rib_collar(frame: Transform, x_off: float, width: float) -> void:
	_add_box("steel_rib", frame, Vector3(x_off, 0.0, 0.91), Vector3(width, 1.96, 0.18))
	_add_box("steel_rib", frame, Vector3(x_off, 0.0, -0.91), Vector3(width, 1.96, 0.18))
	_add_box("steel_rib", frame, Vector3(x_off, 0.91, 0.0), Vector3(width, 0.16, 1.98))
	_add_box("steel_rib", frame, Vector3(x_off, -0.94, 0.0), Vector3(width + 0.04, 0.24, 2.02))

func _add_maintenance_pod(frame: Transform, seg_index: int) -> void:
	_add_box("steel_rib", frame, Vector3(0.0, -1.22, 0.0), Vector3(1.62, 0.66, 1.34))
	_add_box("hull_ochre", frame, Vector3(0.0, -1.18, 0.70), Vector3(1.18, 0.30, 0.08))
	# Focos de trabajo industriales (frente y dorso) pegados al casco
	_add_box("lamp", frame, Vector3(0.0, -0.96, 0.78), Vector3(0.86, 0.14, 0.10))
	_add_box("lamp", frame, Vector3(0.0, -0.96, -0.78), Vector3(0.86, 0.14, 0.10))
	for side in [-1.0, 1.0]:
		_add_cyl("chrome", frame, Vector3(side * 0.54, -1.62, 0.0), Basis.IDENTITY, Vector3(0.28, 0.30, 0.28))
		_add_box("steel_rib", frame, Vector3(side * 0.88, -1.04, 0.0), Vector3(0.14, 0.42, 1.18))
	_add_box("beacon", frame, Vector3(0.0, -1.66, 0.0), Vector3(0.22, 0.16, 0.22))
	# Sutil asimetría funcional: mástil de telemetría/baliza en pods 12 y 28
	if seg_index == 12 or seg_index == 28:
		_add_box("chrome", frame, Vector3(0.42, -2.02, -0.22), Vector3(0.06, 0.95, 0.06))
		_add_box("beacon", frame, Vector3(0.42, -2.52, -0.22), Vector3(0.14, 0.14, 0.14))

func _build_anchor_assemblies(center: Vector3, radius: float, segments: int, anchors: Array) -> void:
	for k in range(4):
		var seg_index: int = k * 8
		var frame := _segment_frame(center, radius, segments, seg_index)
		var anchor_pos: Vector3 = anchors[k] if k < anchors.size() else frame.xform(Vector3(0.0, 0.95, 0.95))
		var anchor_frame := Transform(frame.basis, anchor_pos)

		# Yugo estructural anclado al borde interno-frontal del casco
		_add_box("steel_rib", frame, Vector3(-0.46, 0.78, 0.78), Vector3(0.16, 0.44, 0.46))
		_add_box("steel_rib", frame, Vector3(0.46, 0.78, 0.78), Vector3(0.16, 0.44, 0.46))
		_add_box("steel_rib", frame, Vector3(0.0, 0.62, 0.82), Vector3(1.08, 0.20, 0.34))

		# Aro mecánico cromado alrededor del núcleo cian
		_add_box("chrome", anchor_frame, Vector3(0.0, 0.36, 0.0), Vector3(0.84, 0.08, 0.14))
		_add_box("chrome", anchor_frame, Vector3(0.0, -0.36, 0.0), Vector3(0.84, 0.08, 0.14))
		_add_box("chrome", anchor_frame, Vector3(-0.39, 0.0, 0.0), Vector3(0.08, 0.74, 0.14))
		_add_box("chrome", anchor_frame, Vector3(0.39, 0.0, 0.0), Vector3(0.08, 0.74, 0.14))

		# Núcleo luminoso de anclaje exactamente en anchor_pos
		_add_mesh("anchor_core", _unit_sphere, Transform(Basis.IDENTITY.scaled(Vector3.ONE * 0.64), anchor_pos))

		# Dos focos compactos de trabajo flanqueando la bahía de anclaje
		for side in [-1.0, 1.0]:
			_add_box("steel_rib", frame, Vector3(side * 0.68, 0.38, 0.93), Vector3(0.22, 0.20, 0.16))
			_add_box("lamp", frame, Vector3(side * 0.68, 0.38, 1.02), Vector3(0.16, 0.12, 0.05))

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

func _build_sector_plates(center: Vector3, radius: float, segments: int) -> void:
	var holder := Spatial.new()
	holder.name = "SectorPlates"
	add_child(holder)
	var quad := QuadMesh.new()
	quad.size = Vector2(1.06, 0.76)
	for k in range(4):
		var angle: float = TAU * float(k * 8) / float(segments)
		var radial := Vector3(cos(angle), sin(angle), 0.0)
		# Desplazamiento radial exterior limpio: deja margen generoso respecto al anclaje cian en 01..04.
		var radial_offset: float = 0.32 if (k % 2 == 0) else 0.24
		var pos_front: Vector3 = center + radial * (radius + radial_offset) + Vector3.BACK * 0.96
		var pos_back: Vector3 = center + radial * (radius + radial_offset) - Vector3.BACK * 0.96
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

func _build_work_lights(center: Vector3, radius: float, segments: int, anchors: Array) -> void:
	var gate: Node = get_node_or_null("/root/GLES3VendorGate")
	var low_tier: bool = gate != null and gate.has_method("is_low_tier") and bool(gate.is_low_tier())
	if low_tier:
		return
	var holder := Spatial.new()
	holder.name = "WorkLights"
	add_child(holder)
	# 4 luces cálidas locales de obra (sin sombra) iluminando las bahías y el relieve metálico
	for k in range(4):
		var frame := _segment_frame(center, radius, segments, k * 8)
		var anchor_pos: Vector3 = anchors[k] if k < anchors.size() else frame.xform(Vector3(0.0, 0.95, 0.95))
		var light := OmniLight.new()
		light.name = "BayWorkLight_%02d" % (k + 1)
		light.light_color = Color(1.0, 0.84, 0.58)
		light.light_energy = 1.55
		light.omni_range = 9.0
		light.omni_attenuation = 1.35
		light.shadow_enabled = false
		light.translation = anchor_pos + Vector3.BACK * 1.45 + frame.basis.y * 0.55
		holder.add_child(light)
