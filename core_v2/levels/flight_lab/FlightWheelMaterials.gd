extends Reference

# Materiales PBR reutilizados de Odisea y texturas industriales deterministas
# (rayas de seguridad a 45° y placas numeradas 01..04) para FlightWheelArt.

const RUSTY_DIFF := "res://assets/textures/Rusty Metal Grid/1k/textures/rusty_metal_grid_diff_1k.png"
const RUSTY_NOR := "res://assets/textures/Rusty Metal Grid/1k/textures/rusty_metal_grid_nor_gl_1k.png"
const RUSTY_ROUGH := "res://assets/textures/Rusty Metal Grid/1k/textures/rusty_metal_grid_rough_1k.png"
const RUSTY_AO := "res://assets/textures/Rusty Metal Grid/1k/textures/rusty_metal_grid_ao_1k.png"

const HANGAR_DIFF := "res://assets/textures/Hangar Concrete Floor/1k/textures/hangar_concrete_floor_diff_1k.png"
const HANGAR_NOR := "res://assets/textures/Hangar Concrete Floor/1k/textures/hangar_concrete_floor_nor_gl_1k.png"
const HANGAR_ROUGH := "res://assets/textures/Hangar Concrete Floor/1k/textures/hangar_concrete_floor_rough_1k.png"

const PANEL_DIFF := "res://addons/qodot/textures/pbr/military-panel.png"
const PANEL_NOR := "res://addons/qodot/textures/pbr/military-panel/military-panel_normal.png"
const PANEL_ROUGH := "res://addons/qodot/textures/pbr/military-panel/military-panel_roughness.png"
const PANEL_METAL := "res://addons/qodot/textures/pbr/military-panel/military-panel_metallic.png"

const GRATE_TEX := "res://textures/trenchbroom/steel_grate_platform.png"
const MAT_CHROME := "res://core_v2/levels/shipyard/art/M_chrome.material"
const MAT_CABLE := "res://core_v2/levels/shipyard/art/M_cable.material"

const DIGITS := {
	"0": [
		"01110",
		"11011",
		"10001",
		"10011",
		"10101",
		"11001",
		"10001",
		"11011",
		"01110",
	],
	"1": [
		"00110",
		"01110",
		"11010",
		"00010",
		"00010",
		"00010",
		"00010",
		"00010",
		"11111",
	],
	"2": [
		"01110",
		"11011",
		"00001",
		"00011",
		"00110",
		"01100",
		"11000",
		"10001",
		"11111",
	],
	"3": [
		"01110",
		"11011",
		"00001",
		"00110",
		"00110",
		"00001",
		"10001",
		"11011",
		"01110",
	],
	"4": [
		"00011",
		"00111",
		"01101",
		"11001",
		"10001",
		"11111",
		"00001",
		"00001",
		"00001",
	],
}

static func build_palette() -> Dictionary:
	var pal := {}
	pal["hull_painted"] = _make_rusty_metal(Color(0.76, 0.84, 0.86), 0.44, 0.70, Vector3(0.42, 0.42, 0.42))
	pal["hull_ochre"] = _make_rusty_metal(Color(0.96, 0.56, 0.13), 0.28, 0.66, Vector3(0.46, 0.46, 0.46))
	pal["hull_trim"] = _make_panel_material(Color(0.86, 0.89, 0.92), 0.60, 0.60)
	pal["steel_rib"] = _make_forged_steel(Color(0.42, 0.46, 0.52), 0.70, 0.50)
	pal["grate"] = _make_grate_material()
	pal["hazard"] = _make_hazard_material()
	pal["chrome"] = _load_or_fallback(MAT_CHROME, Color(0.74, 0.78, 0.82), 0.88, 0.26)
	pal["cable"] = _load_or_fallback(MAT_CABLE, Color(0.14, 0.16, 0.18), 0.22, 0.82)
	pal["lamp"] = _make_emissive(Color(1.0, 0.92, 0.72), Color(1.0, 0.82, 0.46), 3.0)
	pal["beacon"] = _make_emissive(Color(1.0, 0.34, 0.08), Color(1.0, 0.26, 0.04), 2.8)
	pal["anchor_core"] = _make_emissive(Color(0.16, 0.99, 0.82), Color(0.12, 0.96, 0.78), 3.0)
	return pal

static func make_sector_plate_material(code: String) -> SpatialMaterial:
	var tex := _generate_sector_texture(code)
	var mat := SpatialMaterial.new()
	mat.albedo_texture = tex
	mat.metallic = 0.35
	mat.roughness = 0.60
	mat.emission_enabled = true
	mat.emission = Color(0.14, 0.14, 0.14)
	mat.emission_texture = tex
	mat.emission_energy = 0.45
	return mat

static func _make_rusty_metal(tint: Color, metallic: float, roughness: float, scale: Vector3) -> SpatialMaterial:
	var mat := SpatialMaterial.new()
	mat.albedo_color = tint
	mat.albedo_texture = load(RUSTY_DIFF) as Texture
	mat.normal_enabled = true
	mat.normal_texture = load(RUSTY_NOR) as Texture
	mat.normal_scale = 0.80
	mat.roughness = roughness
	mat.roughness_texture = load(RUSTY_ROUGH) as Texture
	mat.ao_enabled = true
	mat.ao_texture = load(RUSTY_AO) as Texture
	mat.ao_light_affect = 0.55
	mat.metallic = metallic
	mat.uv1_triplanar = true
	mat.uv1_scale = scale
	return mat

static func _make_forged_steel(tint: Color, metallic: float, roughness: float) -> SpatialMaterial:
	var mat := SpatialMaterial.new()
	mat.albedo_color = tint
	mat.albedo_texture = load(HANGAR_DIFF) as Texture
	mat.normal_enabled = true
	mat.normal_texture = load(HANGAR_NOR) as Texture
	mat.normal_scale = 0.70
	mat.roughness = roughness
	mat.roughness_texture = load(HANGAR_ROUGH) as Texture
	mat.metallic = metallic
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.55, 0.55, 0.55)
	return mat

static func _make_panel_material(tint: Color, metallic: float, roughness: float) -> SpatialMaterial:
	var mat := SpatialMaterial.new()
	mat.albedo_color = tint
	mat.albedo_texture = load(PANEL_DIFF) as Texture
	mat.normal_enabled = true
	mat.normal_texture = load(PANEL_NOR) as Texture
	mat.normal_scale = 0.85
	mat.roughness = roughness
	mat.roughness_texture = load(PANEL_ROUGH) as Texture
	mat.metallic = metallic
	mat.metallic_texture = load(PANEL_METAL) as Texture
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(0.55, 0.55, 0.55)
	return mat

static func _make_grate_material() -> SpatialMaterial:
	var mat := SpatialMaterial.new()
	mat.albedo_color = Color(0.54, 0.58, 0.62)
	mat.albedo_texture = load(GRATE_TEX) as Texture
	mat.metallic = 0.74
	mat.roughness = 0.46
	mat.uv1_triplanar = true
	mat.uv1_scale = Vector3(1.15, 1.15, 1.15)
	return mat

static func _make_hazard_material() -> SpatialMaterial:
	# Proporción ancha (384x64) para que en franjas ~6:1 las diagonales queden nítidas a 45°.
	var w := 384
	var h := 64
	var img := Image.new()
	img.create(w, h, false, Image.FORMAT_RGBA8)
	img.lock()
	var yellow := Color(0.94, 0.68, 0.08)
	var black := Color(0.10, 0.11, 0.13)
	for y in range(h):
		for x in range(w):
			var band: int = int(floor(float(x + y) / 24.0)) % 2
			var c: Color = yellow if band == 0 else black
			var wear: float = _hash01(x, y)
			if wear > 0.88:
				c = c.linear_interpolate(Color(0.32, 0.28, 0.24), 0.42)
			elif y < 4 or y >= h - 4:
				c = c.darkened(0.45)
			img.set_pixel(x, y, c)
	img.unlock()
	var tex := ImageTexture.new()
	tex.create_from_image(img, Texture.FLAG_MIPMAPS | Texture.FLAG_REPEAT | Texture.FLAG_FILTER)
	var mat := SpatialMaterial.new()
	mat.albedo_texture = tex
	mat.metallic = 0.24
	mat.roughness = 0.66
	return mat

static func _generate_sector_texture(code: String) -> ImageTexture:
	var w := 224
	var h := 160
	var img := Image.new()
	img.create(w, h, false, Image.FORMAT_RGBA8)
	img.lock()
	var bg := Color(0.13, 0.15, 0.18)
	var border := Color(0.30, 0.34, 0.38)
	var accent := Color(0.96, 0.56, 0.12)
	var ink := Color(0.94, 0.92, 0.86)
	for y in range(h):
		for x in range(w):
			var c: Color = bg
			var n: float = _hash01(x / 2, y / 2)
			c = c.darkened(n * 0.14)
			if x < 6 or x >= w - 6 or y < 6 or y >= h - 6:
				c = border
			if y >= 10 and y < 24 and x >= 12 and x < w - 12:
				c = accent.darkened(n * 0.14)
			if y >= h - 20 and y < h - 10 and x >= 12 and x < w - 12:
				c = accent.darkened(0.24 + n * 0.12)
			img.set_pixel(x, y, c)
	for rx in [16, w - 17]:
		for ry in [32, h - 32]:
			_fill_rect(img, rx - 3, ry - 3, 6, 6, Color(0.48, 0.52, 0.58))
	var scale_x := 14
	var scale_y := 11
	var glyph_w: int = 5 * scale_x
	var gap := 16
	var total_w: int = code.length() * glyph_w + (code.length() - 1) * gap
	var start_x: int = int((w - total_w) / 2)
	var start_y := 33
	for ci in range(code.length()):
		var ch: String = code.substr(ci, 1)
		if not DIGITS.has(ch):
			continue
		var rows: Array = DIGITS[ch]
		var ox: int = start_x + ci * (glyph_w + gap)
		for r in range(rows.size()):
			var row: String = rows[r]
			for col in range(row.length()):
				if row.substr(col, 1) == "1":
					_fill_stencil_cell(img, ox + col * scale_x, start_y + r * scale_y, scale_x, scale_y, ink)
	img.unlock()
	var tex := ImageTexture.new()
	tex.create_from_image(img, Texture.FLAG_MIPMAPS | Texture.FLAG_FILTER)
	return tex

static func _fill_rect(img: Image, x0: int, y0: int, rw: int, rh: int, col: Color) -> void:
	for y in range(y0, y0 + rh):
		for x in range(x0, x0 + rw):
			img.set_pixel(x, y, col)

static func _fill_stencil_cell(img: Image, x0: int, y0: int, rw: int, rh: int, col: Color) -> void:
	for y in range(y0, y0 + rh):
		for x in range(x0, x0 + rw):
			if _hash01(x, y) > 0.94:
				continue
			img.set_pixel(x, y, col.darkened(_hash01(x + 17, y + 31) * 0.08))

static func _load_or_fallback(path: String, albedo: Color, metallic: float, roughness: float) -> Material:
	if ResourceLoader.exists(path):
		var loaded := load(path) as Material
		if loaded != null:
			return loaded
	var mat := SpatialMaterial.new()
	mat.albedo_color = albedo
	mat.metallic = metallic
	mat.roughness = roughness
	return mat

static func _make_emissive(albedo: Color, emission: Color, energy: float) -> SpatialMaterial:
	var mat := SpatialMaterial.new()
	mat.albedo_color = albedo
	mat.metallic = 0.1
	mat.roughness = 0.22
	mat.emission_enabled = true
	mat.emission = emission
	mat.emission_energy = energy
	return mat

static func _hash01(x: int, y: int) -> float:
	var h: int = (x * 374761393 + y * 668265263) ^ ((x + y) * 1274126177)
	h = (h ^ (h >> 13)) * 1274126177
	return float((h ^ (h >> 16)) & 0xFF) / 255.0
