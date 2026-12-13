extends SceneTree

# bake_shipyard_kit.gd — Hornea el kit modular del Astillero orbital (FD-326 F3).
#
# Fuente:   core_v2/levels/shipyard/art/src/<pieza>.glb  (.gdignore; Blender 4.5.6, tools/shipyard_art/)
# Producto: core_v2/levels/shipyard/art/<pieza>.mesh       ArrayMesh (una superficie por
#                                                          MATERIAL; la colisión NO sale
#                                                          de acá)
#           core_v2/levels/shipyard/art/M_<nombre>.material SpatialMaterial compartido entre
#                                                          piezas, creado solo si falta (se
#                                                          afina a mano en Godot sin que el
#                                                          bake lo pise)
#
# El GLB se lee con PackedSceneGLTF (la carpeta lleva .gdignore): no hay artefactos .import
# que trackear ni GLB en el pck; el juego consume los .mesh/.material horneados.
#
# Presupuesto: por pieza se funden TODOS los `MeshInstance` hijos; cada material es una
# superficie (los ~8 materiales del kit → ≤8 draw calls por pieza, no uno por objeto).
#
# UV2 (lightmap): se intenta unwrap en headless con ArrayMesh.lightmap_unwrap(). En el build
# `platform=server` de CI la rasterizadora del unwrap puede no existir; si falla, la pieza se
# hornea sin UV2 y la iluminación queda en sol direccional + emisión (se avisa en el log).
#
# Run: "$(sh tools/godot_bin.sh)" --path . --no-window -s tools/bake_shipyard_kit.gd

# Fuente (.glb) bajo art/src/ (carpeta .gdignore: no entra al pck ni genera .import).
# Producto (.mesh/.material) en art/ normal: recursos nativos que SÍ se exportan.
const SRC_DIR := "res://core_v2/levels/shipyard/art/src/"
const OUT_DIR := "res://core_v2/levels/shipyard/art/"
const MAT_DIR := OUT_DIR
const PIECES := ["bracing_deck", "scaffold_tower", "hull_knee", "hull_frame",
	"gantry_crane", "robot_arm", "work_lamp", "bolt_rig", "hull_backdrop"]
const LIGHTMAP_TEXEL := 4.0


func _init() -> void:
	call_deferred("_run")


func _run() -> void:
	var failures := 0
	for piece in PIECES:
		if not _bake(piece):
			failures += 1
	if failures > 0:
		push_error("[bake_shipyard] %d piezas fallaron" % failures)
		quit(1)
		return
	print("[bake_shipyard] OK %d piezas" % PIECES.size())
	quit(0)


func _bake(piece: String) -> bool:
	var glb := SRC_DIR + piece + ".glb"
	var src: Node = null
	if ClassDB.class_has_method("PackedSceneGLTF", "import_gltf_scene"):
		src = ClassDB.instance("PackedSceneGLTF").import_gltf_scene(ProjectSettings.globalize_path(glb))
	if src == null:
		push_error("[bake_shipyard] no pude leer %s (correr tools/shipyard_art/build.sh)" % glb)
		return false
	# materiales compartidos primero, para agrupar superficies por material.
	var by_material := {}
	for mi in _all_meshes(src):
		for s in range(mi.mesh.get_surface_count()):
			var shared: Material = _shared_material(mi.mesh.surface_get_material(s))
			if not by_material.has(shared.resource_path):
				by_material[shared.resource_path] = {"mat": shared, "arrays": []}
			var xf := _relative(mi, src)
			by_material[shared.resource_path]["arrays"].append(_flip_arrays(mi.mesh.surface_get_arrays(s), xf))
	src.free()
	if by_material.empty():
		push_error("[bake_shipyard] %s sin superficies" % piece)
		return false
	var merged := ArrayMesh.new()
	var keys: Array = by_material.keys()
	keys.sort()
	for key in keys:
		var flat: Array = by_material[key]["arrays"]
		merged.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _concat_arrays(flat))
		merged.surface_set_material(merged.get_surface_count() - 1, by_material[key]["mat"])
		merged.surface_set_name(merged.get_surface_count() - 1, String(by_material[key]["mat"].resource_name))
	var uv2_ok: bool = merged.lightmap_unwrap(Transform(), LIGHTMAP_TEXEL) == OK
	merged.set_lightmap_size_hint(Vector2(256, 256))
	var out := OUT_DIR + piece + ".mesh"
	merged.take_over_path(out)
	var ok: bool = ResourceSaver.save(out, merged) == OK
	var tris: int = merged.get_faces().size() / 3
	print("[bake_shipyard] %s: %d materiales, %d tris, uv2=%s" % [piece, merged.get_surface_count(), tris, str(uv2_ok)])
	return ok


# Texturas PBR del repo (packs 1k ya versionados). El kit usa triplanar (shipyard_pbr.shader)
# para no re-UVear box-prims: las chapas usan el pack de tuberías (azul-gris oxidado), las
# vigas/celosías el fire escape (acero oscuro gastado), etc.
const PACK_FE01 := "res://assets/models/Modular Fire Escape/1k/textures/modular_fire_escape_01_%s_1k.jpg"
const PACK_FE02 := "res://assets/models/Modular Fire Escape/1k/textures/modular_fire_escape_02_%s_1k.jpg"
const PACK_PIP1 := "res://assets/models/Modular Industrial Pipes 01/1k/textures/modular_industrial_pipes_01_group01_%s_1k.jpg"
const PACK_PIP2 := "res://assets/models/Modular Industrial Pipes 01/1k/textures/modular_industrial_pipes_01_group02_%s_1k.jpg"
const PBR_SHADER := "res://core_v2/levels/shipyard/shaders/shipyard_pbr.shader"

# nombre material → {diff, nor, scale(m por tile), metallic, rough, tint Color}
# Los materiales con emisión (lamp/beacon/screen) o sin textura (cable/chrome/safety)
# conservan SpatialMaterial (barato y legible).
const PBR_MATS := {
	"hull":      {"diff": PACK_PIP1, "nor": PACK_PIP1, "scale": 6.0, "metallic": 0.55, "rough": 0.62, "tint": Color(0.72, 0.78, 0.84)},
	"hull_raw":  {"diff": PACK_PIP2, "nor": PACK_PIP2, "scale": 5.0, "metallic": 0.5, "rough": 0.72, "tint": Color(0.85, 0.80, 0.74)},
	"beam":      {"diff": PACK_FE02, "nor": PACK_FE02, "scale": 3.0, "metallic": 0.85, "rough": 0.5, "tint": Color(0.62, 0.64, 0.66)},
	"frame":     {"diff": PACK_FE01, "nor": PACK_FE01, "scale": 2.5, "metallic": 0.9, "rough": 0.42, "tint": Color(0.72, 0.74, 0.78)},
	"deck":      {"diff": PACK_FE02, "nor": PACK_FE02, "scale": 2.0, "metallic": 0.4, "rough": 0.7, "tint": Color(0.5, 0.54, 0.58)},
	"trim":      {"diff": PACK_FE01, "nor": PACK_FE01, "scale": 3.0, "metallic": 0.7, "rough": 0.45, "tint": Color(0.4, 0.42, 0.45)},
}


# Material compartido M_<nombre>.material. Los de PBR_MATS son ShaderMaterial triplanar con
# texturas de los packs; el resto se deriva del GLB como antes. Solo se crea si falta (afinar
# en Godot no se pisa en re-bakes, salvo que se borre el .material).
func _shared_material(from_gltf: Material) -> Material:
	var mat_name := "M_kit"
	if from_gltf != null and from_gltf.resource_name != "":
		var rn: String = from_gltf.resource_name
		mat_name = rn if rn.begins_with("M_") else "M_" + rn
	var path: String = MAT_DIR + mat_name + ".material"
	if ResourceLoader.exists(path):
		var existing: Material = load(path) as Material
		existing.take_over_path(path)
		return existing
	var made: Material
	if PBR_MATS.has(mat_name.substr(2)):
		made = _make_pbr(mat_name, PBR_MATS[mat_name.substr(2)])
	else:
		var sm := SpatialMaterial.new()
		sm.resource_name = mat_name
		if from_gltf is SpatialMaterial:
			_copy_material(from_gltf, sm)
		made = sm
	made.resource_name = mat_name
	ResourceSaver.save(path, made)
	made.take_over_path(path)
	return made


func _make_pbr(mat_name: String, spec: Dictionary) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = load(PBR_SHADER)
	m.set_shader_param("albedo_tex", load(spec["diff"] % "diff"))
	m.set_shader_param("normal_tex", load(spec["nor"] % "nor"))
	m.set_shader_param("tex_scale", 1.0 / float(spec["scale"]))
	m.set_shader_param("metallic", spec["metallic"])
	m.set_shader_param("roughness", spec["rough"])
	m.set_shader_param("tint", spec["tint"])
	m.set_shader_param("normal_strength", 1.0)
	return m


func _copy_material(from: SpatialMaterial, to: SpatialMaterial) -> void:
	to.albedo_color = from.albedo_color
	to.albedo_texture = from.albedo_texture
	to.metallic = from.metallic
	to.metallic_specular = from.metallic_specular
	to.roughness = from.roughness
	to.emission_enabled = from.emission_enabled
	to.emission = from.emission
	to.emission_energy = from.emission_energy
	to.flags_unshaded = from.flags_unshaded
	to.flags_transparent = from.flags_transparent
	to.flags_do_not_receive_shadows = from.flags_do_not_receive_shadows


func _all_meshes(n: Node) -> Array:
	var out: Array = []
	if n is MeshInstance and (n as MeshInstance).mesh != null:
		out.append(n)
	for c in n.get_children():
		out.append_array(_all_meshes(c))
	return out


func _relative(node: Node, top: Node) -> Transform:
	var t := Transform()
	var cur: Node = node
	while cur != null and cur != top:
		t = (cur as Spatial).transform * t
		cur = cur.get_parent()
	return t


# --- Winding ---
# El kit modela con g2b() que espeja en Y (Blender): el GLB llega con winding invertido
# respecto de sus normales y, en Godot 3, eso deja las caras de espaldas y la luz no las
# toca ("winding invertido mata la luz"). Se invierte cada triángulo (indices 1<->2) y se
# transforma a world (Transform del kit: solo rota/traslada/escala positiva).
func _flip_arrays(arrays: Array, xf: Transform) -> Array:
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var verts: PoolVector3Array = arrays[Mesh.ARRAY_VERTEX]
	if xf != Transform():
		for i in range(verts.size()):
			verts[i] = xf.xform(verts[i])
	out[Mesh.ARRAY_VERTEX] = verts
	var nrm = arrays[Mesh.ARRAY_NORMAL]
	if nrm != null and xf != Transform():
		var nn: PoolVector3Array = nrm
		for i in range(nn.size()):
			nn[i] = xf.basis.xform(nn[i])
		nrm = nn
	out[Mesh.ARRAY_NORMAL] = nrm
	out[Mesh.ARRAY_TANGENT] = arrays[Mesh.ARRAY_TANGENT]
	out[Mesh.ARRAY_TEX_UV] = arrays[Mesh.ARRAY_TEX_UV]
	out[Mesh.ARRAY_TEX_UV2] = arrays[Mesh.ARRAY_TEX_UV2]
	out[Mesh.ARRAY_COLOR] = arrays[Mesh.ARRAY_COLOR]
	var idx = arrays[Mesh.ARRAY_INDEX]
	if idx != null and idx.size() > 0:
		var flipped := PoolIntArray()
		flipped.resize(idx.size())
		for t in range(idx.size() / 3):
			flipped[t * 3] = idx[t * 3]
			flipped[t * 3 + 1] = idx[t * 3 + 2]
			flipped[t * 3 + 2] = idx[t * 3 + 1]
		out[Mesh.ARRAY_INDEX] = flipped
	else:
		var seq := PoolIntArray()
		seq.resize(verts.size())
		for i in range(verts.size()):
			seq[i] = i
		for t in range(verts.size() / 3):
			var tmp := seq[t * 3 + 1]
			seq[t * 3 + 1] = seq[t * 3 + 2]
			seq[t * 3 + 2] = tmp
		out[Mesh.ARRAY_INDEX] = seq
	return out


# Concatena varias Arrays de superficie (mismo material) con índices rebasados.
func _concat_arrays(chunks: Array) -> Array:
	var out := []
	out.resize(Mesh.ARRAY_MAX)
	var v := PoolVector3Array()
	var n := PoolVector3Array()
	var tans := PoolRealArray()
	var uv := PoolVector2Array()
	var uv2 := PoolVector2Array()
	var col := PoolColorArray()
	var idx := PoolIntArray()
	var base := 0
	var has_n := false
	var has_tans := false
	var has_uv := false
	var has_uv2 := false
	var has_col := false
	for chunk in chunks:
		var cv: PoolVector3Array = chunk[Mesh.ARRAY_VERTEX]
		v.append_array(cv)
		if chunk[Mesh.ARRAY_NORMAL] != null:
			has_n = true
			n.append_array(chunk[Mesh.ARRAY_NORMAL])
		if chunk[Mesh.ARRAY_TANGENT] != null:
			has_tans = true
			tans.append_array(chunk[Mesh.ARRAY_TANGENT])
		if chunk[Mesh.ARRAY_TEX_UV] != null:
			has_uv = true
			uv.append_array(chunk[Mesh.ARRAY_TEX_UV])
		if chunk[Mesh.ARRAY_TEX_UV2] != null:
			has_uv2 = true
			uv2.append_array(chunk[Mesh.ARRAY_TEX_UV2])
		if chunk[Mesh.ARRAY_COLOR] != null:
			has_col = true
			col.append_array(chunk[Mesh.ARRAY_COLOR])
		var ci: PoolIntArray = chunk[Mesh.ARRAY_INDEX]
		for i in range(ci.size()):
			idx.append(ci[i] + base)
		base += cv.size()
	out[Mesh.ARRAY_VERTEX] = v
	out[Mesh.ARRAY_NORMAL] = n if has_n else null
	out[Mesh.ARRAY_TANGENT] = tans if has_tans else null
	out[Mesh.ARRAY_TEX_UV] = uv if has_uv else null
	out[Mesh.ARRAY_TEX_UV2] = uv2 if has_uv2 else null
	out[Mesh.ARRAY_COLOR] = col if has_col else null
	out[Mesh.ARRAY_INDEX] = idx
	return out
