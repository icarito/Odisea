extends Reference

# Constructor geométrico puro de revestimiento industrial para la galería canónica de FlightWheel.
# No duplica ni oculta las mallas funcionales de FlightWheelGeometry (suelo R=12, techo R=9,
# muros y pedestal): únicamente añade costillas, rejillas, conductos, pórtico de acceso,
# pods de mantenimiento y herrajes de anclaje adaptados a las medidas canónicas.

var _pal: Dictionary
var _acc: Dictionary = {}
var _unit_box: CubeMesh
var _unit_cyl: CylinderMesh

func _init(palette: Dictionary) -> void:
	_pal = palette
	_unit_box = CubeMesh.new()
	_unit_box.size = Vector3.ONE
	_unit_cyl = CylinderMesh.new()
	_unit_cyl.top_radius = 0.5
	_unit_cyl.bottom_radius = 0.5
	_unit_cyl.height = 1.0
	_unit_cyl.radial_segments = 10
	_unit_cyl.rings = 1

static func segment_frame(cfg: Dictionary, index: int, radius: float) -> Transform:
	var angle: float = TAU * float(index) / float(cfg["segments"])
	var radial := Vector3(cos(angle), sin(angle), 0.0)
	var tangent := Vector3(-radial.y, radial.x, 0.0)
	return Transform(Basis(tangent, -radial, Vector3.BACK), cfg["center"] + radial * radius)

static func segment_width(radius: float, segments: int) -> float:
	return 2.0 * radius * tan(PI / float(segments)) + 0.04

func build_all(cfg: Dictionary) -> ArrayMesh:
	_acc.clear()
	_build_gallery_dressing(cfg)
	_build_lever_trim(cfg)
	_build_anchor_hardware(cfg)
	return _commit()

func _add_mesh(mat_key: String, mesh: Mesh, xf: Transform) -> void:
	if not _pal.has(mat_key):
		return
	if not _acc.has(mat_key):
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		_acc[mat_key] = st
	(_acc[mat_key] as SurfaceTool).append_from(mesh, 0, xf)

func _add_box(mat_key: String, frame: Transform, offset: Vector3, size: Vector3) -> void:
	_add_mesh(mat_key, _unit_box, frame * Transform(Basis.IDENTITY.scaled(size), offset))

func _add_cyl(mat_key: String, frame: Transform, offset: Vector3, basis: Basis, size: Vector3) -> void:
	_add_mesh(mat_key, _unit_cyl, frame * Transform(basis.scaled(size), offset))

func _build_gallery_dressing(cfg: Dictionary) -> void:
	var segments: int = cfg["segments"]
	var floor_r: float = cfg["floor_r"]
	var ceil_r: float = cfg["ceil_r"]
	var mid_r: float = (floor_r + ceil_r) * 0.5
	var gallery_h: float = floor_r - ceil_r
	var half_d: float = cfg["half_depth"]
	var shell_t: float = cfg["shell_t"]
	var full_d: float = 2.0 * half_d + shell_t
	var open_front: Array = cfg["open_front"]

	var outer_r: float = floor_r + shell_t * 0.5
	var inner_r: float = ceil_r - shell_t * 0.5
	var w_outer: float = segment_width(outer_r, segments)
	var w_inner: float = segment_width(inner_r, segments)
	var w_wall: float = segment_width(floor_r, segments)

	for i in range(segments):
		var mod8: int = i % 8
		var is_anchor: bool = mod8 == 0
		var is_flank: bool = mod8 == 1 or mod8 == 7
		var is_pod: bool = mod8 == 4
		var is_open: bool = open_front.has(i)

		var f_mid := segment_frame(cfg, i, mid_r)
		var f_out := segment_frame(cfg, i, outer_r)
		var f_in := segment_frame(cfg, i, inner_r)

		# Rejilla metálica y bordillos rasantes sobre el suelo interior (R=12m, sin z-fighting)
		var floor_face: float = shell_t * 0.5
		_add_box("grate", f_out, Vector3(0.0, floor_face + 0.015, 0.0), Vector3(w_outer - 0.14, 0.02, max(1.0, 2.0 * half_d - 1.15)))
		var curb_z: float = half_d - 0.36
		var curb_mat := "hull_ochre" if (is_anchor or is_open) else "hull_trim"
		_add_box(curb_mat, f_out, Vector3(0.0, floor_face + 0.025, curb_z), Vector3(w_outer - 0.12, 0.04, 0.22))
		_add_box(curb_mat, f_out, Vector3(0.0, floor_face + 0.025, -curb_z), Vector3(w_outer - 0.12, 0.04, 0.22))

		# Luminarias de obra rasantes en el techo interior (R=9m, no reducen altura libre)
		if i % 4 == 2 or is_open:
			_add_box("steel_rib", f_in, Vector3(0.0, -floor_face - 0.025, 0.0), Vector3(0.98, 0.04, 0.34))
			_add_box("lamp", f_in, Vector3(0.0, -floor_face - 0.055, 0.0), Vector3(0.78, 0.03, 0.20))

		# Conductos de servicio pegados a la pared interior trasera (zona alta, paso 100% libre)
		_add_box("chrome", f_mid, Vector3(0.0, gallery_h * 0.34, -half_d + shell_t * 0.5 + 0.06), Vector3(w_wall, 0.08, 0.08))
		_add_box("cable", f_mid, Vector3(0.0, gallery_h * 0.24, -half_d + shell_t * 0.5 + 0.05), Vector3(w_wall, 0.06, 0.06))

		# Cara frontal exterior (+Z): blindaje ocre, franjas de seguridad y conductos (nunca en boca 23..25)
		var z_front: float = half_d + shell_t * 0.5
		if not is_open:
			if is_flank:
				_add_box("hull_ochre", f_mid, Vector3(0.0, -0.25, z_front + 0.04), Vector3(w_wall * 0.84, gallery_h * 0.54, 0.08))
				_add_box("hazard", f_mid, Vector3(0.0, gallery_h * 0.36, z_front + 0.05), Vector3(w_wall * 0.86, 0.26, 0.06))
			elif not is_anchor and i % 2 == 1:
				_add_box("hull_trim", f_mid, Vector3(0.0, 0.0, z_front + 0.04), Vector3(w_wall * 0.64, gallery_h * 0.52, 0.07))
			_add_box("chrome", f_mid, Vector3(0.0, -gallery_h * 0.36, z_front + 0.06), Vector3(w_wall, 0.08, 0.08))
			_add_box("cable", f_mid, Vector3(0.0, -gallery_h * 0.26, z_front + 0.05), Vector3(w_wall, 0.06, 0.06))
		else:
			# Enmarcado de seguridad en dintel (techo) y umbral (suelo) del acceso inferior
			var z_lip: float = z_front + 0.04
			_add_box("hazard", f_in, Vector3(0.0, 0.0, z_lip), Vector3(w_inner - 0.04, shell_t * 0.92, 0.08))
			_add_box("hazard", f_out, Vector3(0.0, 0.0, z_lip), Vector3(w_outer - 0.04, shell_t * 0.92, 0.08))

		# Jambas verticales de seguridad flanqueando la boca abierta (i=22 lado +X, i=26 lado -X)
		if open_front.has((i + 1) % segments) and not is_open:
			_add_portal_jamb(f_mid, w_wall * 0.46, gallery_h, z_front)
		if open_front.has((i + segments - 1) % segments) and not is_open:
			_add_portal_jamb(f_mid, -w_wall * 0.46, gallery_h, z_front)

		# Costillas estructurales pesadas cada 2 módulos (sin cruzar la abertura 23..25)
		if i % 2 == 0:
			var x_rib: float = -w_wall * 0.48
			var skip_front_rib: bool = is_open or open_front.has((i + segments - 1) % segments)
			_add_gallery_rib(f_mid, f_out, f_in, x_rib, gallery_h, half_d, shell_t, skip_front_rib)

		# Refuerzos estructurales exteriores en las 4 estaciones cardinales
		if is_anchor:
			_add_box("steel_rib", f_out, Vector3(0.0, -floor_face - 0.24, 0.0), Vector3(w_outer * 0.86, 0.48, full_d * 0.68))
			_add_box("hull_ochre", f_out, Vector3(0.0, -floor_face - 0.30, full_d * 0.34 + 0.04), Vector3(w_outer * 0.64, 0.28, 0.08))

		# Barandas tubulares exteriores continuas entre costillas y pods
		if not is_anchor and not is_pod:
			_add_box("chrome", f_out, Vector3(0.0, -floor_face - 0.14, half_d * 0.55), Vector3(w_outer, 0.05, 0.05))
			_add_box("chrome", f_out, Vector3(0.0, -floor_face - 0.14, -half_d * 0.55), Vector3(w_outer, 0.05, 0.05))

		# Pods diagonales de mantenimiento, propulsores y focos de obra en el perímetro exterior
		if is_pod:
			_add_maintenance_pod(f_out, floor_face, full_d, i)

func _add_portal_jamb(f_mid: Transform, x_edge: float, gallery_h: float, z_front: float) -> void:
	_add_box("steel_rib", f_mid, Vector3(x_edge, 0.0, z_front + 0.06), Vector3(0.26, gallery_h + 0.34, 0.22))
	_add_box("hazard", f_mid, Vector3(x_edge, 0.0, z_front + 0.18), Vector3(0.18, gallery_h * 0.86, 0.04))
	_add_box("lamp", f_mid, Vector3(x_edge, gallery_h * 0.32, z_front + 0.21), Vector3(0.14, 0.36, 0.05))

func _add_gallery_rib(f_mid: Transform, f_out: Transform, f_in: Transform, x_off: float, gallery_h: float, half_d: float, shell_t: float, skip_front: bool) -> void:
	var full_d: float = 2.0 * half_d + shell_t
	var z_face: float = half_d + shell_t * 0.5 + 0.09
	_add_box("steel_rib", f_out, Vector3(x_off, -shell_t * 0.5 - 0.11, 0.0), Vector3(0.24, 0.22, full_d + 0.22))
	_add_box("steel_rib", f_in, Vector3(x_off, shell_t * 0.5 + 0.09, 0.0), Vector3(0.22, 0.18, full_d + 0.18))
	_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, -z_face), Vector3(0.22, gallery_h + shell_t * 2.0 + 0.24, 0.18))
	_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, -half_d + shell_t * 0.5 + 0.06), Vector3(0.16, gallery_h - 0.08, 0.10))
	if not skip_front:
		_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, z_face), Vector3(0.22, gallery_h + shell_t * 2.0 + 0.24, 0.18))
		_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, half_d - shell_t * 0.5 - 0.06), Vector3(0.16, gallery_h - 0.08, 0.10))

func _build_lever_trim(cfg: Dictionary) -> void:
	# Collarín de seguridad rasante sobre el pedestal existente (estrictamente por debajo de LEVER_MOUNT.y)
	var mount: Vector3 = cfg["lever_mount"]
	var floor_y: float = cfg["center"].y - cfg["floor_r"]
	var h: float = max(0.2, mount.y - floor_y)
	var pedestal_frame := Transform(Basis.IDENTITY, Vector3(mount.x, floor_y + h * 0.5, mount.z))
	_add_box("hull_ochre", pedestal_frame, Vector3(0.0, -h * 0.36, 0.0), Vector3(0.58, 0.22, 1.32))
	_add_box("hazard", pedestal_frame, Vector3(0.0, h * 0.34, 0.64), Vector3(0.46, 0.16, 0.04))

func _add_maintenance_pod(f_out: Transform, outer_face: float, full_d: float, seg_index: int) -> void:
	var y_pod: float = -outer_face - 0.34
	var pod_d: float = min(2.4, full_d * 0.62)
	_add_box("steel_rib", f_out, Vector3(0.0, y_pod, 0.0), Vector3(1.80, 0.68, pod_d))
	_add_box("hull_ochre", f_out, Vector3(0.0, y_pod + 0.04, pod_d * 0.5 + 0.04), Vector3(1.30, 0.30, 0.08))
	_add_box("lamp", f_out, Vector3(0.0, -outer_face - 0.12, pod_d * 0.5 + 0.10), Vector3(0.92, 0.14, 0.10))
	_add_box("lamp", f_out, Vector3(0.0, -outer_face - 0.12, -pod_d * 0.5 - 0.10), Vector3(0.92, 0.14, 0.10))
	for side in [-1.0, 1.0]:
		_add_cyl("chrome", f_out, Vector3(side * 0.60, y_pod - 0.42, 0.0), Basis.IDENTITY, Vector3(0.30, 0.32, 0.30))
		_add_box("steel_rib", f_out, Vector3(side * 0.96, y_pod + 0.16, 0.0), Vector3(0.14, 0.44, pod_d * 0.88))
	_add_box("beacon", f_out, Vector3(0.0, y_pod - 0.44, 0.0), Vector3(0.24, 0.16, 0.24))
	if seg_index == 12 or seg_index == 28:
		_add_box("chrome", f_out, Vector3(0.46, y_pod - 0.86, -0.24), Vector3(0.06, 1.05, 0.06))
		_add_box("beacon", f_out, Vector3(0.46, y_pod - 1.42, -0.24), Vector3(0.15, 0.15, 0.15))

func _build_anchor_hardware(cfg: Dictionary) -> void:
	# Enmarca los núcleos cian canónicos existentes en _anchors (no los oculta ni duplica)
	var anchors: Array = cfg["anchors"]
	var mid_r: float = (cfg["floor_r"] + cfg["ceil_r"]) * 0.5
	var open_front: Array = cfg["open_front"]
	var wall_front_z: float = cfg["center"].z + cfg["half_depth"] + cfg["shell_t"] * 0.5

	for k in range(4):
		var seg_index: int = k * (cfg["segments"] / 4)
		var frame := segment_frame(cfg, seg_index, mid_r)
		var fallback: Vector3 = cfg["center"] + (-frame.basis.y) * mid_r + Vector3.BACK * (cfg["half_depth"] + 0.65)
		var anchor_pos: Vector3 = anchors[k] if k < anchors.size() else fallback
		var anchor_frame := Transform(frame.basis, anchor_pos)
		var is_open: bool = open_front.has(seg_index)

		# Collarín mecánico cromado alrededor del núcleo cian canónico
		_add_box("chrome", anchor_frame, Vector3(0.0, 0.38, 0.0), Vector3(0.88, 0.08, 0.14))
		_add_box("chrome", anchor_frame, Vector3(0.0, -0.38, 0.0), Vector3(0.88, 0.08, 0.14))
		_add_box("chrome", anchor_frame, Vector3(-0.41, 0.0, 0.0), Vector3(0.08, 0.78, 0.14))
		_add_box("chrome", anchor_frame, Vector3(0.41, 0.0, 0.0), Vector3(0.08, 0.78, 0.14))

		if is_open:
			continue

		var stand_off: float = max(0.18, anchor_pos.z - wall_front_z)
		var yoke_z: float = -stand_off * 0.5
		_add_box("steel_rib", anchor_frame, Vector3(-0.43, 0.0, yoke_z), Vector3(0.14, 0.64, stand_off))
		_add_box("steel_rib", anchor_frame, Vector3(0.43, 0.0, yoke_z), Vector3(0.14, 0.64, stand_off))
		_add_box("steel_rib", anchor_frame, Vector3(0.0, 0.0, -stand_off + 0.06), Vector3(1.18, 0.92, 0.14))
		for side in [-1.0, 1.0]:
			_add_box("steel_rib", anchor_frame, Vector3(side * 0.76, 0.0, -stand_off + 0.10), Vector3(0.20, 0.22, 0.16))
			_add_box("lamp", anchor_frame, Vector3(side * 0.76, 0.0, -stand_off + 0.19), Vector3(0.14, 0.14, 0.05))

func _commit() -> ArrayMesh:
	var merged := ArrayMesh.new()
	var keys: Array = _acc.keys()
	keys.sort()
	for key in keys:
		var st: SurfaceTool = _acc[key]
		st.index()
		st.commit(merged)
		merged.surface_set_material(merged.get_surface_count() - 1, _pal[key])
	_acc.clear()
	return merged
