extends Spatial

# Capa visual industrial separada para la galería canónica de FlightWheel (SpinFrame).
# Toma medidas exclusivamente del contrato FlightWheelGeometry (sin fallback R10/y2),
# conserva TODAS las mallas funcionales visibles reestilizándolas en sitio, y no añade
# giro propio ni altera colisiones, palanca, anclajes ni cielo Saturno HDR.

const MaterialsScript = preload("res://core_v2/levels/flight_lab/FlightWheelMaterials.gd")
const BuilderScript = preload("res://core_v2/levels/flight_lab/FlightWheelGalleryBuilder.gd")
const Gallery = preload("res://core_v2/levels/flight_lab/FlightWheelGeometry.gd")

const SECTOR_CODES := ["01", "02", "03", "04"]
# Pico solar medido en ringed_gas_giant_planet.hdr: UV (0.2500, 0.5000) -> +X en espacio de PanoramaSky.
const SUN_SKY_DIR := Vector3.RIGHT
const SUN_COLOR := Color(1.0, 0.96, 0.90)
const SUN_ENERGY := 1.95

var _built := false
var _env: Environment = null
var _sun: DirectionalLight = null
var _last_sky_rot := Vector3(INF, INF, INF)

func _ready() -> void:
	call_deferred("_build_art")

func _build_art() -> void:
	if _built:
		return
	var host := get_parent()
	if host == null:
		return
	_built = true

	var cfg := _read_gallery_layout(host)
	var pal := MaterialsScript.build_palette()

	var wheel := host.get_node_or_null("Wheel")
	if wheel != null:
		_restyle_gallery(wheel, cfg, pal)
	_tune_environment(host)
	_setup_sun(host)

	var builder = BuilderScript.new(pal)
	var merged: ArrayMesh = builder.build_all(cfg)
	var mi := MeshInstance.new()
	mi.name = "StaticWheelArt"
	mi.mesh = merged
	add_child(mi)

	_build_sector_plates(cfg)
	_build_work_lights(cfg)

func _process(_delta: float) -> void:
	if _built:
		_sync_sun_to_sky()

func _read_gallery_layout(host: Node) -> Dictionary:
	var wheel := host.get_node_or_null("Wheel")
	var segments: int = int(wheel.SEGMENTS) if (wheel != null and "SEGMENTS" in wheel) else Gallery.SEGMENTS
	var open_front: Array = []
	for i in range(segments):
		if wheel != null and wheel.has_method("is_front_open"):
			if wheel.is_front_open(i):
				open_front.append(i)
		elif i >= 23 and i <= 25:
			open_front.append(i)
	return {
		"center": wheel.CENTER if (wheel != null and "CENTER" in wheel) else Gallery.CENTER,
		"floor_r": float(wheel.FLOOR_RADIUS) if (wheel != null and "FLOOR_RADIUS" in wheel) else Gallery.FLOOR_RADIUS,
		"ceil_r": float(wheel.CEILING_RADIUS) if (wheel != null and "CEILING_RADIUS" in wheel) else Gallery.CEILING_RADIUS,
		"half_depth": float(wheel.HALF_DEPTH) if (wheel != null and "HALF_DEPTH" in wheel) else Gallery.HALF_DEPTH,
		"shell_t": float(wheel.SHELL_THICKNESS) if (wheel != null and "SHELL_THICKNESS" in wheel) else Gallery.SHELL_THICKNESS,
		"segments": segments,
		"lever_mount": wheel.LEVER_MOUNT if (wheel != null and "LEVER_MOUNT" in wheel) else Gallery.LEVER_MOUNT,
		"open_front": open_front,
		"anchors": host._anchors if "_anchors" in host else [],
	}

func _restyle_gallery(wheel: Node, cfg: Dictionary, pal: Dictionary) -> void:
	# Reestiliza en sitio TODAS las mallas de Wheel sin ocultar ninguna malla funcional.
	var finish := {
		"floor": "hull_trim",
		"ceiling": "hull_painted",
		"wall": "hull_painted",
		"mount": "steel_rib",
	}
	var center: Vector3 = cfg["center"]
	var floor_r: float = cfg["floor_r"]
	var mount: Vector3 = cfg["lever_mount"]
	for child in wheel.get_children():
		if not (child is MeshInstance):
			continue
		var mi := child as MeshInstance
		if mi.has_meta("wheel_surface"):
			var key: String = str(mi.get_meta("wheel_surface"))
			if finish.has(key):
				mi.material_override = pal[finish[key]]
		elif mi.mesh is SphereMesh:
			mi.material_override = pal["anchor_core"]
		elif mi.mesh is CubeMesh:
			var size: Vector3 = (mi.mesh as CubeMesh).size
			var p: Vector3 = mi.translation
			var radial_dist: float = Vector2(p.x - center.x, p.y - center.y).length()
			if size.z < 0.12 and size.x < 0.8:
				mi.material_override = pal["hull_ochre"]
			elif abs(p.x - mount.x) < 0.35 and abs(p.z - mount.z) < 0.35 and p.y < mount.y:
				mi.material_override = pal["steel_rib"]
			elif radial_dist >= floor_r:
				mi.material_override = pal["hull_trim"]
			else:
				mi.material_override = pal["hull_painted"]

func _tune_environment(host: Node) -> void:
	# Conserva intacto el cielo Saturno HDR y la rotación del fondo dirigida por FlightWheel.
	var world_env := host.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_env == null or world_env.environment == null:
		return
	var env := world_env.environment
	_env = env
	env.ambient_light_color = Color(0.56, 0.66, 0.80)
	env.ambient_light_energy = 0.72
	env.ambient_light_sky_contribution = 0.35
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.tonemap_exposure = 1.08
	env.glow_enabled = true
	env.glow_bicubic_upscale = true
	env.glow_intensity = 0.36
	env.glow_strength = 0.82
	env.glow_bloom = 0.06
	env.glow_hdr_threshold = 2.45
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT

func _setup_sun(host: Node) -> void:
	_sun = host.get_node_or_null("KeyLight") as DirectionalLight
	if _sun == null:
		return
	_sun.light_color = SUN_COLOR
	_sun.light_energy = SUN_ENERGY
	var gate: Node = get_node_or_null("/root/GLES3VendorGate")
	var low_tier: bool = gate != null and gate.has_method("is_low_tier") and bool(gate.is_low_tier())
	_sun.shadow_enabled = not low_tier
	_sync_sun_to_sky()

func _sync_sun_to_sky() -> void:
	if _sun == null or _env == null:
		return
	var sky_rot: Vector3 = _env.background_sky_rotation
	if sky_rot == _last_sky_rot:
		return
	_last_sky_rot = sky_rot
	var toward_sun: Vector3 = Basis(sky_rot).xform(SUN_SKY_DIR).normalized()
	var travel_dir: Vector3 = -toward_sun
	var up_ref: Vector3 = Vector3.RIGHT if abs(travel_dir.dot(Vector3.UP)) > 0.95 else Vector3.UP
	var basis: Basis = Transform.IDENTITY.looking_at(travel_dir, up_ref).basis
	_sun.transform = Transform(basis, _sun.transform.origin)

func _build_sector_plates(cfg: Dictionary) -> void:
	var holder := Spatial.new()
	holder.name = "SectorPlates"
	add_child(holder)

	var center: Vector3 = cfg["center"]
	var floor_r: float = cfg["floor_r"]
	var ceil_r: float = cfg["ceil_r"]
	var mid_r: float = (floor_r + ceil_r) * 0.5
	var z_front: float = center.z + cfg["half_depth"] + cfg["shell_t"] * 0.5 + 0.08
	var z_back: float = center.z - cfg["half_depth"] - cfg["shell_t"] * 0.5 - 0.08
	var open_front: Array = cfg["open_front"]

	var quad := QuadMesh.new()
	quad.size = Vector2(1.04, 0.72)
	var lintel_quad := QuadMesh.new()
	lintel_quad.size = Vector2(1.12, 0.56)

	for k in range(4):
		var seg_index: int = k * (cfg["segments"] / 4)
		var angle: float = TAU * float(seg_index) / float(cfg["segments"])
		var radial := Vector3(cos(angle), sin(angle), 0.0)
		var mat := MaterialsScript.make_sector_plate_material(SECTOR_CODES[k])
		var is_open: bool = open_front.has(seg_index)

		var front_r: float = (ceil_r - cfg["shell_t"] * 0.42) if is_open else (floor_r - 0.30)
		var front_z: float = z_front + (0.06 if is_open else 0.02)
		var front_pos := Vector3(center.x + radial.x * front_r, center.y + radial.y * front_r, front_z)
		var front := MeshInstance.new()
		front.name = "SectorFront_%s" % SECTOR_CODES[k]
		front.mesh = lintel_quad if is_open else quad
		front.material_override = mat
		front.transform = Transform(Basis.IDENTITY, front_pos)
		front.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		holder.add_child(front)

		var back_pos := Vector3(center.x + radial.x * mid_r, center.y + radial.y * mid_r, z_back)
		var back := MeshInstance.new()
		back.name = "SectorBack_%s" % SECTOR_CODES[k]
		back.mesh = quad
		back.material_override = mat
		back.transform = Transform(Basis(Vector3.UP, PI), back_pos)
		back.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		holder.add_child(back)

func _build_work_lights(cfg: Dictionary) -> void:
	var gate: Node = get_node_or_null("/root/GLES3VendorGate")
	var low_tier: bool = gate != null and gate.has_method("is_low_tier") and bool(gate.is_low_tier())
	if low_tier:
		return
	var holder := Spatial.new()
	holder.name = "WorkLights"
	add_child(holder)

	var center: Vector3 = cfg["center"]
	var mid_r: float = (cfg["floor_r"] + cfg["ceil_r"]) * 0.5
	var anchors: Array = cfg["anchors"]

	# 4 luces cálidas exteriores en bahías cardinales (sin sombra)
	for k in range(4):
		var frame := BuilderScript.segment_frame(cfg, k * (cfg["segments"] / 4), mid_r)
		var fallback: Vector3 = center + (-frame.basis.y) * mid_r + Vector3.BACK * (cfg["half_depth"] + 0.65)
		var anchor_pos: Vector3 = anchors[k] if k < anchors.size() else fallback
		var light := OmniLight.new()
		light.name = "BayWorkLight_%02d" % (k + 1)
		light.light_color = Color(1.0, 0.84, 0.58)
		light.light_energy = 1.85
		light.omni_range = 12.5
		light.omni_attenuation = 1.25
		light.shadow_enabled = false
		light.translation = anchor_pos + Vector3.BACK * 1.45 + frame.basis.y * 0.45
		holder.add_child(light)

	# 4 luces interiores dentro de la galería caminable
	for k in range(4):
		var seg_idx: int = k * (cfg["segments"] / 4) + (cfg["segments"] / 8)
		var frame := BuilderScript.segment_frame(cfg, seg_idx, mid_r)
		var inner_light := OmniLight.new()
		inner_light.name = "GalleryWorkLight_%02d" % (k + 1)
		inner_light.light_color = Color(1.0, 0.88, 0.68)
		inner_light.light_energy = 1.25
		inner_light.omni_range = 11.5
		inner_light.omni_attenuation = 1.25
		inner_light.shadow_enabled = false
		inner_light.translation = frame.origin + frame.basis.y * 0.65
		holder.add_child(inner_light)
