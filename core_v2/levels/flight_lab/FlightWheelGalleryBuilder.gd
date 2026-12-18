extends Reference

# Constructor geométrico modular para la capa visual industrial de FlightWheel.
# Deriva todas sus cotas y ritmos estructurales del diccionario `cfg` leído desde
# FlightWheelGeometry (sin constantes propias de radio, ancho ni segmentos).
# No oculta ni duplica las mallas funcionales; deja libres acceso frontal, palanca,
# anclajes y aberturas de escotillas en el techo caminable.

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
	_build_gallery_and_roof(cfg)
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

func _ring_dist(a: int, b: int, n: int) -> int:
	var d: int = int(abs(a - b)) % n
	return int(min(d, n - d))

func _build_gallery_and_roof(cfg: Dictionary) -> void:
	var segments: int = cfg["segments"]
	var floor_r: float = cfg["floor_r"]
	var ceil_r: float = cfg["ceil_r"]
	var mid_r: float = (floor_r + ceil_r) * 0.5
	var gallery_h: float = floor_r - ceil_r
	var half_d: float = cfg["half_depth"]
	var shell_t: float = cfg["shell_t"]
	var full_d: float = 2.0 * half_d + shell_t
	var open_front: Array = cfg["open_front"]
	var hatches: Array = cfg["hatches"]
	var hatch_size: Vector2 = cfg["hatch_size"]
	var rail_h: float = cfg["rail_h"]
	var rail_t: float = cfg["rail_t"]

	var outer_r: float = floor_r + shell_t * 0.5
	var inner_r: float = ceil_r - shell_t * 0.5
	var w_outer: float = segment_width(outer_r, segments)
	var w_inner: float = segment_width(inner_r, segments)
	var w_wall: float = segment_width(floor_r, segments)
	var quarter: int = max(1, segments / 4)
	var rib_step: int = max(2, int(round(float(segments) / 24.0)))
	var flank_span: int = max(1, quarter / 8)
	var rib_w: float = clamp(gallery_h * 0.085, 0.24, 0.72)
	var rib_d: float = clamp(gallery_h * 0.075, 0.20, 0.62)
	var conduit_t: float = clamp(gallery_h * 0.022, 0.07, 0.18)
	var half_t: float = shell_t * 0.5
	var z_front: float = half_d + half_t
	var z_rail: float = half_d + half_t - rail_t * 0.5

	for i in range(segments):
		var q_off: int = i % quarter
		var q_dist: int = int(min(q_off, quarter - q_off))
		var is_anchor: bool = q_off == 0
		var is_flank: bool = q_dist >= 1 and q_dist <= flank_span
		var is_open: bool = open_front.has(i)
		var is_hatch: bool = hatches.has(i)
		var is_pod: bool = is_hatch if not hatches.empty() else (q_off == quarter / 2)

		var f_mid := segment_frame(cfg, i, mid_r)
		var f_out := segment_frame(cfg, i, outer_r)
		var f_in := segment_frame(cfg, i, inner_r)

		# --- Suelo caminable interior (R=FLOOR_RADIUS, cara +Y de f_out) ---
		var grate_w: float = max(1.0, 2.0 * half_d - 1.35)
		_add_box("grate", f_out, Vector3(0.0, half_t + 0.015, 0.0), Vector3(w_outer - 0.14, 0.02, grate_w))
		var curb_z: float = half_d - 0.42
		var curb_mat := "hull_ochre" if (is_anchor or is_open or is_hatch) else "hull_trim"
		_add_box(curb_mat, f_out, Vector3(0.0, half_t + 0.025, curb_z), Vector3(w_outer - 0.12, 0.04, 0.28))
		_add_box(curb_mat, f_out, Vector3(0.0, half_t + 0.025, -curb_z), Vector3(w_outer - 0.12, 0.04, 0.28))

		# --- Cubierta caminable del techo (cara +Y de f_in mirando al eje) y escotillas ---
		if is_hatch:
			_add_hatch_frame(f_in, w_inner, half_t, half_d, hatch_size)
		else:
			_add_roof_walkway(f_in, w_inner, half_t, half_d, i, segments, rib_step, hatches, hatch_size, rail_h, z_rail)
			if i % rib_step == 2 or is_open:
				_add_box("steel_rib", f_in, Vector3(0.0, -half_t - 0.04, 0.0), Vector3(min(w_inner * 0.68, 1.85), 0.06, 0.48))
				_add_box("lamp", f_in, Vector3(0.0, -half_t - 0.08, 0.0), Vector3(min(w_inner * 0.56, 1.55), 0.04, 0.28))

		# --- Conductos interiores en pared trasera (zona alta, pasillo despejado) ---
		_add_box("chrome", f_mid, Vector3(0.0, gallery_h * 0.34, -half_d + half_t + conduit_t), Vector3(w_wall, conduit_t, conduit_t))
		_add_box("cable", f_mid, Vector3(0.0, gallery_h * 0.25, -half_d + half_t + conduit_t * 0.85), Vector3(w_wall, conduit_t * 0.78, conduit_t * 0.78))

		# --- Cara frontal exterior (+Z): blindaje ocre, seguridad y conductos (sin cruzar acceso) ---
		if not is_open:
			if is_flank:
				_add_box("hull_ochre", f_mid, Vector3(0.0, -gallery_h * 0.08, z_front + 0.05), Vector3(w_wall * 0.88, gallery_h * 0.56, 0.10))
				_add_box("hazard", f_mid, Vector3(0.0, gallery_h * 0.36, z_front + 0.07), Vector3(w_wall * 0.90, clamp(gallery_h * 0.09, 0.24, 0.64), 0.07))
			elif not is_anchor and i % 2 == 1:
				_add_box("hull_trim", f_mid, Vector3(0.0, 0.0, z_front + 0.05), Vector3(w_wall * 0.66, gallery_h * 0.54, 0.08))
			_add_box("chrome", f_mid, Vector3(0.0, -gallery_h * 0.36, z_front + conduit_t), Vector3(w_wall, conduit_t, conduit_t))
			_add_box("cable", f_mid, Vector3(0.0, -gallery_h * 0.28, z_front + conduit_t * 0.85), Vector3(w_wall, conduit_t * 0.78, conduit_t * 0.78))
		else:
			var z_lip: float = z_front + 0.05
			var lip_h: float = max(shell_t * 1.15, gallery_h * 0.07)
			_add_box("hazard", f_in, Vector3(0.0, 0.0, z_lip), Vector3(w_inner - 0.04, lip_h, 0.10))
			_add_box("hazard", f_out, Vector3(0.0, 0.0, z_lip), Vector3(w_outer - 0.04, lip_h, 0.10))

		# Jambas verticales del acceso frontal (en los bordes adyacentes a is_front_open)
		if open_front.has((i + 1) % segments) and not is_open:
			_add_portal_jamb(f_mid, w_wall * 0.46, gallery_h, z_front, rib_w)
		if open_front.has((i + segments - 1) % segments) and not is_open:
			_add_portal_jamb(f_mid, -w_wall * 0.46, gallery_h, z_front, rib_w)

		# Costillas estructurales pesadas (evitando cruzar la boca abierta ni la cubierta caminable)
		if i % rib_step == 0:
			var x_rib: float = -w_wall * 0.48
			var skip_front_rib: bool = is_open or open_front.has((i + segments - 1) % segments)
			_add_gallery_rib(f_mid, f_out, f_in, x_rib, gallery_h, half_d, shell_t, rib_w, rib_d, skip_front_rib)

		# Refuerzos exteriores en estaciones cardinales
		if is_anchor:
			var bolster_h: float = clamp(gallery_h * 0.16, 0.48, 1.35)
			_add_box("steel_rib", f_out, Vector3(0.0, -half_t - bolster_h * 0.5, 0.0), Vector3(w_outer * 1.45, bolster_h, full_d * 0.72))
			_add_box("hull_ochre", f_out, Vector3(0.0, -half_t - bolster_h * 0.62, full_d * 0.36 + 0.05), Vector3(w_outer * 1.15, bolster_h * 0.52, 0.10))

		# Barandas tubulares exteriores continuas
		if not is_anchor and not is_pod:
			var rail_out: float = -half_t - max(0.16, rib_d * 0.45)
			_add_box("chrome", f_out, Vector3(0.0, rail_out, half_d * 0.55), Vector3(w_outer, conduit_t * 0.8, conduit_t * 0.8))
			_add_box("chrome", f_out, Vector3(0.0, rail_out, -half_d * 0.55), Vector3(w_outer, conduit_t * 0.8, conduit_t * 0.8))

		# Pods exteriores de mantenimiento y propulsores en los ángulos diagonales/escotillas
		if is_pod:
			_add_maintenance_pod(f_out, half_t, full_d, gallery_h, w_outer, i, segments)

func _add_roof_walkway(f_in: Transform, w_in: float, half_t: float, half_d: float, idx: int, segments: int, rib_step: int, hatches: Array, hatch_size: Vector2, rail_h: float, z_rail: float) -> void:
	# Rejilla antideslizante central y corredores de borde sobre la cara caminable del techo (+Y)
	var deck_w: float = max(1.0, 2.0 * half_d - 1.5)
	_add_box("grate", f_in, Vector3(0.0, half_t + 0.015, 0.0), Vector3(w_in - 0.10, 0.02, deck_w))
	var runner_z: float = half_d - 0.48
	var near_hatch := false
	for h_idx in hatches:
		if _ring_dist(idx, int(h_idx), segments) <= 2:
			near_hatch = true
			break
	var runner_mat := "hull_ochre" if near_hatch else "hull_trim"
	_add_box(runner_mat, f_in, Vector3(0.0, half_t + 0.022, runner_z), Vector3(w_in - 0.08, 0.03, 0.24))
	_add_box(runner_mat, f_in, Vector3(0.0, half_t + 0.022, -runner_z), Vector3(w_in - 0.08, 0.03, 0.24))

	# Delantal de seguridad adyacente a cada escotilla (en los segmentos vecinos i-1 / i+1)
	if hatches.has((idx + 1) % segments):
		_add_box("hazard", f_in, Vector3(w_in * 0.34, half_t + 0.025, 0.0), Vector3(w_in * 0.32, 0.03, hatch_size.y + 1.5))
		_add_box("lamp", f_in, Vector3(w_in * 0.14, half_t + 0.04, hatch_size.y * 0.5 + 0.45), Vector3(0.55, 0.05, 0.14))
		_add_box("lamp", f_in, Vector3(w_in * 0.14, half_t + 0.04, -(hatch_size.y * 0.5 + 0.45)), Vector3(0.55, 0.05, 0.14))
	if hatches.has((idx + segments - 1) % segments):
		_add_box("hazard", f_in, Vector3(-w_in * 0.34, half_t + 0.025, 0.0), Vector3(w_in * 0.32, 0.03, hatch_size.y + 1.5))
		_add_box("lamp", f_in, Vector3(-w_in * 0.14, half_t + 0.04, hatch_size.y * 0.5 + 0.45), Vector3(0.55, 0.05, 0.14))
		_add_box("lamp", f_in, Vector3(-w_in * 0.14, half_t + 0.04, -(hatch_size.y * 0.5 + 0.45)), Vector3(0.55, 0.05, 0.14))

	# Luces rasantes de borde guiando hacia las escotillas (más densas al acercarse)
	if near_hatch or idx % 3 == 0:
		var light_key := "anchor_core" if near_hatch else "lamp"
		var light_len: float = 0.72 if near_hatch else 0.46
		var guide_z: float = half_d - 0.30
		_add_box(light_key, f_in, Vector3(0.0, half_t + 0.038, guide_z), Vector3(light_len, 0.04, 0.10))
		_add_box(light_key, f_in, Vector3(0.0, half_t + 0.038, -guide_z), Vector3(light_len, 0.04, 0.10))

	# Postes metálicos exteriores de la barandilla (sin invadir el paso interno de la cubierta)
	if idx % rib_step == 0:
		for sz in [-1.0, 1.0]:
			_add_box("steel_rib", f_in, Vector3(0.0, half_t + rail_h * 0.52, sz * (z_rail + 0.09)), Vector3(0.18, rail_h + 0.06, 0.10))

func _add_hatch_frame(f_in: Transform, w_in: float, half_t: float, half_d: float, hatch_size: Vector2) -> void:
	# Enmarca el perímetro EXTERIOR a hatch_size (sin invadir jamás el hueco ni el marco wheel_hatch)
	var hx: float = hatch_size.x * 0.5
	var hz: float = hatch_size.y * 0.5
	var apron_d: float = max(0.35, min(0.85, half_d - hz - 0.55))
	var apron_z: float = hz + 0.22 + apron_d * 0.5

	for sz in [-1.0, 1.0]:
		# Franjas de seguridad a 45° en las bandas axiales (+Z/-Z) sobre el techo
		_add_box("hazard", f_in, Vector3(0.0, half_t + 0.025, sz * apron_z), Vector3(w_in - 0.06, 0.03, apron_d))
		# Brazola de acero baja por fuera del borde cian (no obstruye el paso)
		_add_box("steel_rib", f_in, Vector3(0.0, half_t + 0.08, sz * (hz + 0.24)), Vector3(hatch_size.x + 0.56, 0.14, 0.16))
		# Marco inferior visto desde la galería (-Y de f_in) con tira luminosa cálida
		_add_box("steel_rib", f_in, Vector3(0.0, -half_t - 0.05, sz * (hz + 0.22)), Vector3(hatch_size.x + 0.50, 0.08, 0.24))
		_add_box("lamp", f_in, Vector3(0.0, -half_t - 0.09, sz * (hz + 0.22)), Vector3(hatch_size.x + 0.20, 0.03, 0.12))

	# 4 bolardos esquineros con balizas luminosas (fuera del hueco, muy visibles desde el eje y spawn)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			var cx: float = sx * (hx + 0.24)
			var cz: float = sz * (hz + 0.24)
			_add_box("steel_rib", f_in, Vector3(cx, half_t + 0.24, cz), Vector3(0.24, 0.46, 0.24))
			_add_box("hull_ochre", f_in, Vector3(cx, half_t + 0.28, cz), Vector3(0.28, 0.18, 0.28))
			_add_box("beacon", f_in, Vector3(cx, half_t + 0.52, cz), Vector3(0.20, 0.12, 0.20))

func _add_portal_jamb(f_mid: Transform, x_edge: float, gallery_h: float, z_front: float, rib_w: float) -> void:
	var jw: float = max(0.32, rib_w * 0.9)
	_add_box("steel_rib", f_mid, Vector3(x_edge, 0.0, z_front + 0.12), Vector3(jw, gallery_h + 0.55, jw * 0.85))
	_add_box("hazard", f_mid, Vector3(x_edge, 0.0, z_front + 0.12 + jw * 0.45), Vector3(jw * 0.68, gallery_h * 0.88, 0.06))
	_add_box("lamp", f_mid, Vector3(x_edge, gallery_h * 0.30, z_front + 0.16 + jw * 0.45), Vector3(jw * 0.50, clamp(gallery_h * 0.16, 0.36, 1.25), 0.07))

func _add_gallery_rib(f_mid: Transform, f_out: Transform, f_in: Transform, x_off: float, gallery_h: float, half_d: float, shell_t: float, rib_w: float, rib_d: float, skip_front: bool) -> void:
	var full_d: float = 2.0 * half_d + shell_t
	var z_face: float = half_d + shell_t * 0.5 + rib_d * 0.48
	# Costilla exterior en el casco del suelo (-Y de f_out) y cara trasera (-Z)
	_add_box("steel_rib", f_out, Vector3(x_off, -shell_t * 0.5 - rib_d * 0.5, 0.0), Vector3(rib_w, rib_d, full_d + rib_d * 0.9))
	_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, -z_face), Vector3(rib_w, gallery_h + shell_t * 2.0 + rib_d, rib_d * 0.85))
	# Pilastra interior delgada en pared trasera (no reduce pasillo)
	_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, -half_d + shell_t * 0.5 + 0.08), Vector3(rib_w * 0.55, gallery_h - 0.10, 0.14))
	# Ménsula corta en los bordes axiales del techo (SIN cruzar el paso caminable central del techo)
	for sz in [-1.0, 1.0]:
		_add_box("steel_rib", f_in, Vector3(x_off, 0.0, sz * (half_d + shell_t * 0.5 + rib_d * 0.35)), Vector3(rib_w, shell_t + 0.24, rib_d * 0.7))
	if not skip_front:
		_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, z_face), Vector3(rib_w, gallery_h + shell_t * 2.0 + rib_d, rib_d * 0.85))
		_add_box("steel_rib", f_mid, Vector3(x_off, 0.0, half_d - shell_t * 0.5 - 0.08), Vector3(rib_w * 0.55, gallery_h - 0.10, 0.14))

func _build_lever_trim(cfg: Dictionary) -> void:
	# Collarín de seguridad rasante sobre el pedestal existente (estrictamente debajo de LEVER_MOUNT.y)
	var mount: Vector3 = cfg["lever_mount"]
	var floor_y: float = cfg["center"].y - cfg["floor_r"]
	var h: float = max(0.2, mount.y - floor_y)
	var pedestal_frame := Transform(Basis.IDENTITY, Vector3(mount.x, floor_y + h * 0.5, mount.z))
	_add_box("hull_ochre", pedestal_frame, Vector3(0.0, -h * 0.36, 0.0), Vector3(0.58, 0.22, 1.32))
	_add_box("hazard", pedestal_frame, Vector3(0.0, h * 0.34, 0.64), Vector3(0.46, 0.16, 0.04))

func _add_maintenance_pod(f_out: Transform, outer_face: float, full_d: float, gallery_h: float, w_outer: float, seg_index: int, segments: int) -> void:
	var pod_w: float = max(1.80, w_outer * 1.45)
	var pod_h: float = clamp(gallery_h * 0.26, 0.72, 2.10)
	var pod_d: float = clamp(full_d * 0.64, 1.6, 4.2)
	var y_pod: float = -outer_face - pod_h * 0.5
	_add_box("steel_rib", f_out, Vector3(0.0, y_pod, 0.0), Vector3(pod_w, pod_h, pod_d))
	_add_box("hull_ochre", f_out, Vector3(0.0, y_pod + pod_h * 0.06, pod_d * 0.5 + 0.06), Vector3(pod_w * 0.72, pod_h * 0.46, 0.12))
	_add_box("lamp", f_out, Vector3(0.0, -outer_face - pod_h * 0.22, pod_d * 0.5 + 0.14), Vector3(pod_w * 0.54, max(0.16, pod_h * 0.16), 0.12))
	_add_box("lamp", f_out, Vector3(0.0, -outer_face - pod_h * 0.22, -pod_d * 0.5 - 0.14), Vector3(pod_w * 0.54, max(0.16, pod_h * 0.16), 0.12))
	for side in [-1.0, 1.0]:
		var noz: float = max(0.32, pod_h * 0.42)
		_add_cyl("chrome", f_out, Vector3(side * pod_w * 0.34, y_pod - pod_h * 0.62, 0.0), Basis.IDENTITY, Vector3(noz, noz * 1.05, noz))
		_add_box("steel_rib", f_out, Vector3(side * pod_w * 0.52, y_pod + pod_h * 0.20, 0.0), Vector3(max(0.16, pod_w * 0.08), pod_h * 0.66, pod_d * 0.88))
	_add_box("beacon", f_out, Vector3(0.0, y_pod - pod_h * 0.64, 0.0), Vector3(max(0.28, pod_h * 0.30), max(0.20, pod_h * 0.22), max(0.28, pod_h * 0.30)))
	# Asimetría funcional: mástil de telemetría/baliza en 2 de los 4 pods diagonales
	var half_n: int = segments / 2
	if (seg_index % half_n) == (segments / 8 * 3) % half_n:
		var mast_h: float = max(1.1, gallery_h * 0.42)
		_add_box("chrome", f_out, Vector3(pod_w * 0.26, y_pod - pod_h * 0.5 - mast_h * 0.5, -0.28), Vector3(0.10, mast_h, 0.10))
		_add_box("beacon", f_out, Vector3(pod_w * 0.26, y_pod - pod_h * 0.5 - mast_h - 0.16, -0.28), Vector3(0.32, 0.32, 0.32))

func _build_anchor_hardware(cfg: Dictionary) -> void:
	# Enmarca los núcleos cian canónicos en _anchors (sin ocultarlos ni duplicarlos)
	var anchors: Array = cfg["anchors"]
	var anchor_r: float = cfg["anchor_r"]
	var gallery_h: float = cfg["floor_r"] - cfg["ceil_r"]
	var open_front: Array = cfg["open_front"]
	var wall_front_z: float = cfg["center"].z + cfg["half_depth"] + cfg["shell_t"] * 0.5
	var quarter: int = max(1, cfg["segments"] / 4)

	for k in range(anchors.size()):
		var seg_index: int = (k * quarter) % cfg["segments"]
		var frame := segment_frame(cfg, seg_index, anchor_r)
		var anchor_pos: Vector3 = anchors[k]
		var anchor_frame := Transform(frame.basis, anchor_pos)
		var is_open: bool = open_front.has(seg_index)

		# Collarín mecánico cromado alrededor del núcleo cian canónico (r=0.34)
		_add_box("chrome", anchor_frame, Vector3(0.0, 0.42, 0.0), Vector3(0.96, 0.10, 0.16))
		_add_box("chrome", anchor_frame, Vector3(0.0, -0.42, 0.0), Vector3(0.96, 0.10, 0.16))
		_add_box("chrome", anchor_frame, Vector3(-0.44, 0.0, 0.0), Vector3(0.10, 0.86, 0.16))
		_add_box("chrome", anchor_frame, Vector3(0.44, 0.0, 0.0), Vector3(0.10, 0.86, 0.16))

		if is_open:
			continue

		var stand_off: float = max(0.20, anchor_pos.z - wall_front_z)
		var yoke_z: float = -stand_off * 0.5
		var plate_w: float = clamp(gallery_h * 0.36, 1.25, 2.8)
		var plate_h: float = clamp(gallery_h * 0.28, 1.0, 2.2)
		_add_box("steel_rib", anchor_frame, Vector3(-0.46, 0.0, yoke_z), Vector3(0.16, 0.72, stand_off))
		_add_box("steel_rib", anchor_frame, Vector3(0.46, 0.0, yoke_z), Vector3(0.16, 0.72, stand_off))
		_add_box("steel_rib", anchor_frame, Vector3(0.0, 0.0, -stand_off + 0.08), Vector3(plate_w, plate_h, 0.18))
		for side in [-1.0, 1.0]:
			var lx: float = side * (plate_w * 0.5 + 0.22)
			_add_box("steel_rib", anchor_frame, Vector3(lx, 0.0, -stand_off + 0.14), Vector3(0.34, 0.36, 0.24))
			_add_box("lamp", anchor_frame, Vector3(lx, 0.0, -stand_off + 0.28), Vector3(0.24, 0.24, 0.06))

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
