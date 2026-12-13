extends Spatial

# FD-326 F3 — viste el greybox del andamiaje con el kit industrial (GLB horneado) SIN
# tocar su colisión ni el contrato de juego. La fuente de verdad de la geometría sólida
# sigue siendo `ShipyardGreybox.gd`: acá solo se agrega malla decorativa alrededor.
#
# PRESUPUESTO (≤150 draws, ≤200k verts): TODO el kit colocado se funde en UN ArrayMesh
# con UNA superficie por material (acumulador SurfaceTool), igual que el bake de Ark Run.
# Resultado: ~12 MeshInstance (1 por material) en lugar de ~80 piezas × 3-7 materiales.
# Vigas repetidas en 1 MultiMesh; chispas en 1 CPUParticles; cielo en 1 esfera (shader).
#
# Qué coloca:
#  - Casco a medio construir en DOS cunas a los costados de la ruta (±HULL_SIDE, bajo),
#    con cuadernas cruzando bajo la pista.
#  - Pasarela de trabajo fuera del borde de cada aro, torres bajo aros pares, pórticos de
#    grúa junto a los aros altos, brazos de soldadura y focos de obra.
#  - Perno de kit en CADA anclaje `shipyard_bolt` (el anclaje de gameplay no cambia).
#  - Vigas maestras/travesaños en MultiMesh.
#  - Chispas CPUParticles deterministas (GLES2 no dibuja GPU particles).
#  - Cielo: planeta + estrellas (1 esfera con sky shader).
#
# Legibilidad: el kit enmarca por DEBAJO/LATERAL; nada entra en el cilindro libre de 3 m
# de cada aro. Sin luces dinámicas: sol direccional de la escena + emisión horneada.

const GreyboxScript = preload("res://core_v2/levels/shipyard/ShipyardGreybox.gd")
const ART_DIR := "res://core_v2/levels/shipyard/art/"
const HULL_SIDE := 58.0        # igual que el StaticBody del greybox (HullKnee_L/R)
const HULL_DROP := 18.0        # misma profundidad que el colisionador del greybox
const SPARK_INTERVAL := 0.12   # segundos entre emisiones de chispas

var _t_sim := 0.0
var _sparks: Array = []        # [{emitter, next, index}]
var _mesh_cache: Dictionary = {}
var _materials: Dictionary = {}
var _acc: Dictionary = {}      # material_path -> {mat, st}  (acumulador del estático)
var _sky: MeshInstance = null
var _lamp_cones: Array = []  # [{origin, dir}] para los conos de luz volumétricos falsos

func build(track: Dictionary) -> void:
	_load_materials()
	_configure_sun()
	_build_sky()
	_build_hull(track)
	_build_route_dressing(track)
	# Perno de kit + estático ANTES de commitear: si se acumulaba después de
	# `_commit_static()` el perno no se dibujaba y los 10 anclajes quedaban invisibles.
	_build_bolts(track)
	_commit_static()
	_build_mm_beams(track)
	# Sólo se ocultan mástiles/placas de perno del greybox DESPUÉS de dibujar el perno de kit.
	_hide_legacy_visuals()
	_hide_legacy_bolt_visuals()
	_build_sparks(track)
	_build_light_cones()

# Sol direccional de la escena (ya existente, NO se agrega una luz nueva): se lo orienta
# para que raye el casco desde arriba/frente en lugar de quedar casi rasante al piso de
# las cunas, que dejaba el arte a oscuras en la vista del piloto.
func _configure_sun() -> void:
	var sun := get_parent().get_node_or_null("Sun") as DirectionalLight
	if sun == null:
		return
	# La luz viaja de arriba/frente hacia abajo/atrás (el -Z del nodo es la dirección).
	var dir := Vector3(0.25, -1.0, 0.35).normalized()
	var basis := Transform.IDENTITY.looking_at(dir, Vector3.UP).basis
	sun.transform = Transform(basis, sun.transform.origin)
	sun.light_energy = 1.7
	sun.light_color = Color(1.0, 0.96, 0.90)
	# Contraste luz-sombra SOLO fuera del tier LOW. GLES3VendorGate apaga las sombras al
	# entrar el nodo, pero el Sun ya entró antes que este `build()`; reactivarlas en LOW
	# (Anbernic/Mali G31) provocó faults y caídas de fps. El gate manda: si es LOW, no sombra.
	var gate: Node = get_node_or_null("/root/GLES3VendorGate")
	var low_tier: bool = gate != null and gate.has_method("is_low_tier") and bool(gate.is_low_tier())
	sun.shadow_enabled = not low_tier
	# El arte es el único dueño del ambient de la pista (ShipyardRace ya no lo pisa).
	_apply_ambient(0.95, low_tier)

# Ambient de la pista (única fuente de relleno). Se usa SOLO ambient, no una 2ª luz
# direccional: una segunda luz agrega un pase de iluminación a toda la geometría y duplicaba
# los vértices visibles (rompía el presupuesto ≤200k). El ambient levanta la cara en sombra
# del casco sin ese costo; el sol (1 pase, con sombra fuera de LOW) da el contraste.
func _apply_ambient(energy: float, _low_tier: bool) -> void:
	var env := get_parent().get_node_or_null("WorldEnvironment")
	if env != null and env.environment != null:
		env.environment.ambient_light_energy = energy
		env.environment.ambient_light_color = Color(0.5, 0.58, 0.72)

# --- Materiales / mallas -------------------------------------------------------------

func _mesh(piece: String) -> Mesh:
	if not _mesh_cache.has(piece):
		_mesh_cache[piece] = load(ART_DIR + piece + ".mesh")
	return _mesh_cache[piece]

func _mat(name: String) -> Material:
	var path: String = ART_DIR + "M_" + name + ".material"
	if not ResourceLoader.exists(path):
		return null
	return load(path) as Material

func _load_materials() -> void:
	for n in ["beam", "frame", "safety", "trim", "deck", "chrome", "lamp", "beacon",
			"hull", "hull_raw", "screen", "cable"]:
		var m := _mat(n)
		if m != null:
			_materials[n] = m

# Acumula una pieza en el estático: cada superficie del .mesh va al SurfaceTool del
# material de esa superficie, transformada al marco del nivel.
func _place(piece: String, xf: Transform) -> void:
	var mesh := _mesh(piece)
	if mesh == null:
		return
	for s in range(mesh.get_surface_count()):
		var mat: Material = mesh.surface_get_material(s)
		if mat == null:
			continue
		var key: String = mat.resource_path
		if not _acc.has(key):
			var st := SurfaceTool.new()
			st.begin(Mesh.PRIMITIVE_TRIANGLES)
			_acc[key] = {"mat": mat, "st": st}
		_acc[key]["st"].append_from(mesh, s, xf)

# Vuelca el acumulador en un ArrayMesh (una superficie por material) y lo publica como
# UN MeshInstance. Ese es el cuerpo visual del kit: ~#materiales draw calls.
func _commit_static() -> void:
	if _acc.empty():
		return
	var merged := ArrayMesh.new()
	var keys: Array = _acc.keys()
	keys.sort()
	for key in keys:
		var st: SurfaceTool = _acc[key]["st"]
		st.index()
		st.commit(merged)
		merged.surface_set_material(merged.get_surface_count() - 1, _acc[key]["mat"])
	_acc.clear()
	var mi := MeshInstance.new()
	mi.name = "StaticKit"
	mi.mesh = merged
	mi.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(mi)

# --- Casco ---------------------------------------------------------------------------

# Dos cunas de casco a los costados (misma ubicación que el greybox) y cuadernas que
# cruzan bajo la ruta: nunca a la altura de los aros ni dentro del paso.
func _build_hull(track: Dictionary) -> void:
	var waypoints: Array = track["routes"][0]["waypoints"]
	var bounds := _bounds(waypoints)
	# El kit recubre el cajón de colisión del greybox (mismo centro y, misma anchura) y se
	# extiende sólo sobre el recorrido real de la pista (+margen), no sobre el largo inflado
	# del colisionador: menos triángulos para el mismo encuadre. Algunos tramos faltan
	# (chapa pendiente) para que se lea "a medio construir".
	var seg_len := 32.0
	# Pista exacta (sin margen extra de un segmento por lado) para quedar bajo el budget de
	# vértices: el casco enmarca la ruta, no necesita sobresalir.
	var z_start: float = float(bounds["min_z"])
	var z_end: float = float(bounds["max_z"])
	var count: int = max(1, int(ceil((z_end - z_start) / seg_len)))
	var length: float = z_end - z_start
	var i := 0
	var z := z_start + seg_len * 0.5
	while i < count:
		# Hueco de chapa en un tramo cada 4 (lectura de casco a medio construir).
		if i % 3 != 2:
			for side in [-1.0, 1.0]:
				_place("hull_knee", Transform(Basis.IDENTITY, Vector3(side * HULL_SIDE, -HULL_DROP, z)))
		i += 1
		z += seg_len
	# Telón: el casco del Arca a medio construir como silueta grande y legible desde la pista.
	# Se ubica AL COSTADO y por debajo de la ruta (no obstruye el paso) y en escala ~1:1 con
	# la nave, para dar fondo y escala al Astillero. Su lado abierto mira a la pista.
	var center_z: float = (z_start + z_end) * 0.5
	var backdrop_at := Vector3(-HULL_SIDE * 2.2, -HULL_DROP + 6.0, center_z)
	_place("hull_backdrop", Transform(Basis(Vector3.UP, PI * 0.5), backdrop_at))

# --- Pasarelas, torres, grúas, brazos, focos -------------------------------------------

func _build_route_dressing(track: Dictionary) -> void:
	var rings: Array = track["rings"]
	for i in range(rings.size()):
		var ring: Dictionary = rings[i]
		var c: Vector3 = ring["position"]
		var radius: float = float(ring["radius"])
		var fwd: Vector3 = (ring["forward"] as Vector3).normalized()
		var side: Vector3 = fwd.cross(Vector3.UP)
		if side.length_squared() < 1e-4:
			side = Vector3.RIGHT
		side = side.normalized()
		var deck_basis := Basis(side, Vector3.UP, -fwd)
		# Pasarela JUSTO por fuera del borde del aro (no tapa el paso).
		var deck_at: Vector3 = c + side * (radius + 4.5) - Vector3.UP * 2.0
		_place("bracing_deck", Transform(deck_basis, deck_at))
		if i % 2 == 0:
			var tower_at: Vector3 = c - side * (radius + 2.0) - Vector3.UP * 9.0
			_place("scaffold_tower", Transform(Basis.IDENTITY, tower_at))
		var crane_at: Vector3 = c - side * (radius + 16.0) - Vector3.UP * 9.0
		if i in [2, 6, 8]:
			_place("gantry_crane", Transform(deck_basis, crane_at))
		if i % 2 == 1:
			var arm_at: Vector3 = deck_at + Vector3.UP * 0.3 + side * 0.6
			_place("robot_arm", Transform(deck_basis, arm_at))
		var lamp_at: Vector3 = deck_at - side * 1.2
		_place("work_lamp", Transform(Basis(-side, Vector3.UP, fwd), lamp_at))
		# Foco de obra: la cabeza está a ~3 m; el haz alumbra la PASARELA (el área de trabajo),
		# apuntando hacia abajo y un poco hacia el aro. Nunca apunta a través del aro: el cono
		# queda del lado de la pasarela y jamás cruza el volumen de paso de un aro.
		var lamp_head: Vector3 = lamp_at + Vector3.UP * 3.0
		_lamp_cones.append({"origin": lamp_head, "dir": (deck_at - lamp_head + side * 0.4).normalized(), "len": 5.0})
		if i in [2, 6, 8]:
			# Foco del pórtico colgando: alumbra la la pasarela/lado del andamio, hacia abajo.
			var crane_lamp: Vector3 = crane_at + Vector3(0.0, 10.4, 0.0)
			_lamp_cones.append({"origin": crane_lamp, "dir": (deck_at - crane_lamp).normalized(), "len": 7.0})

# --- MultiMesh: vigas repetidas -------------------------------------------------------

# Una viga maestra por aro (bajo el aro, orientada con el avance) y un travesaño en cada
# waypoint: 1 MultiMesh (+1 draw call) en lugar de N cajas.
func _build_mm_beams(track: Dictionary) -> void:
	var beams: Array = []
	for ring in track["rings"]:
		var c: Vector3 = ring["position"]
		var radius: float = float(ring["radius"])
		var fwd: Vector3 = (ring["forward"] as Vector3).normalized()
		var side: Vector3 = fwd.cross(Vector3.UP)
		if side.length_squared() < 1e-4:
			side = Vector3.RIGHT
		side = side.normalized()
		var at: Vector3 = c - Vector3.UP * (radius + 2.0)
		beams.append(Transform(Basis(side, Vector3.UP, -fwd).scaled(Vector3(0.4, 0.4, radius * 2.0 + 3.0)), at))
	if beams.empty():
		return
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.color_format = MultiMesh.COLOR_NONE
	mm.mesh = _beam_mesh()
	mm.instance_count = beams.size()
	for i in range(beams.size()):
		mm.set_instance_transform(i, beams[i])
	var mmi := MultiMeshInstance.new()
	mmi.name = "MM_Beams"
	mmi.multimesh = mm
	mmi.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(mmi)

func _beam_mesh() -> Mesh:
	if _mesh_cache.has("__beam_box"):
		return _mesh_cache["__beam_box"]
	var box := CubeMesh.new()
	box.size = Vector3.ONE
	box.material = _materials.get("beam", null)
	_mesh_cache["__beam_box"] = box
	return box

# --- Pernos ---------------------------------------------------------

# El perno de kit se dibuja en cada anclaje de gameplay (Spatial en `shipyard_bolt`).
# Los mástiles/discos de malla del greybox quedan OCULTOS (sus Spatial siguen intactos:
# el contrato de la cuerda no cambia); el perno de kit los reemplaza visualmente.
func _build_bolts(track: Dictionary) -> void:
	for node in get_tree().get_nodes_in_group("shipyard_bolt"):
		if not (node is Spatial):
			continue
		_place("bolt_rig", Transform(Basis.IDENTITY, (node as Spatial).global_transform.origin))

# El greybox F0 dibuja cajones de casco y vigas de torre que el kit ya reemplaza: se ocultan
# sus MeshInstance (la colisión del StaticBody queda intacta). Anclajes del perno y placa se
# conservan. Es el mismo principio que los pernos: colisión = fuente de verdad.
func _hide_legacy_visuals() -> void:
	var greybox := get_parent().get_node_or_null("Greybox")
	if greybox == null:
		return
	for group_name in ["Hull", "ScaffoldMain", "ScaffoldShortcut"]:
		var group := greybox.get_node_or_null(group_name)
		if group != null:
			_hide_meshes(group)

# Oculta todo MeshInstance del subárbol (deja StaticBody/CollisionShape/Spatial intactos).
func _hide_meshes(n: Node) -> void:
	if n is MeshInstance:
		(n as MeshInstance).visible = false
	for c in n.get_children():
		_hide_meshes(c)

func _hide_legacy_bolt_visuals() -> void:
	var greybox := get_parent().get_node_or_null("Greybox")
	var bolts := greybox.get_node_or_null("Bolts") if greybox != null else null
	if bolts != null:
		_hide_meshes(bolts)

# --- Chispas (CPUParticles, deterministas) --------------------------------------------

# Un emisor por pórtico de grúa: la chispa de soldadura del brazo. Se dispara según t_sim
# (no por frame) y no toca estado de juego.
func _build_sparks(track: Dictionary) -> void:
	var sparks := Spatial.new()
	sparks.name = "ArtSparks"
	add_child(sparks)
	var rings: Array = track["rings"]
	for i in [2, 6, 8]:
		if i >= rings.size():
			continue
		var ring: Dictionary = rings[i]
		var c: Vector3 = ring["position"]
		var fwd: Vector3 = (ring["forward"] as Vector3).normalized()
		var side: Vector3 = fwd.cross(Vector3.UP)
		if side.length_squared() < 1e-4:
			side = Vector3.RIGHT
		var at: Vector3 = c - side.normalized() * (float(ring["radius"]) + 16.0)
		var p := CPUParticles.new()
		p.name = "Sparks_%02d" % (i + 1)
		p.amount = 20
		p.lifetime = 0.9
		p.one_shot = true
		p.explosiveness = 0.85
		p.emitting = false
		p.local_coords = false
		p.mesh = _spark_mesh()
		p.direction = Vector3.UP
		p.spread = 70.0
		p.initial_velocity = 7.0
		p.initial_velocity_random = 0.5
		p.gravity = Vector3(0.0, -6.0, 0.0)
		p.color = Color(1.0, 0.72, 0.32)
		p.transform.origin = at + Vector3.UP * 5.0
		sparks.add_child(p)
		_sparks.append({"emitter": p, "last_bucket": -1, "dispatches": 0, "index": i})

func _spark_mesh() -> Mesh:
	if _mesh_cache.has("__spark"):
		return _mesh_cache["__spark"]
	var q := QuadMesh.new()
	q.size = Vector2(0.08, 0.08)
	var mat := SpatialMaterial.new()
	mat.flags_unshaded = true
	mat.flags_transparent = true
	mat.albedo_color = Color(1.0, 0.7, 0.3, 0.9)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.55, 0.2)
	mat.emission_energy = 2.0
	q.material = mat
	_mesh_cache["__spark"] = q
	return q

# --- Ciclo de presentación (llamado desde ShipyardRace.tick) ---------------------------

# `t` = t_sim acumulado. La fase es una función PURA de `t` (bucket = int(t/periodo)): al
# reiniciar la carrera `t_sim` vuelve a 0 y el bucket también, así que las chispas se
# rearman solas (un contador que sólo avanza dejaría mudas las chispas tras cada reinicio).
# Determinista y sin reloj de pared; no altera el estado de la carrera.
func refresh(t: float) -> void:
	for entry in _sparks:
		var period: float = SPARK_INTERVAL * (2.0 + float(int(entry["index"]) % 3))
		var bucket: int = int(floor(t / period))
		if bucket != int(entry["last_bucket"]):
			entry["last_bucket"] = bucket
			entry["dispatches"] = int(entry["dispatches"]) + 1
			(entry["emitter"] as CPUParticles).restart()

# --- Cielo: planeta + estrellas -------------------------------------------------------

func _build_sky() -> void:
	_sky = MeshInstance.new()
	_sky.name = "ArtSky"
	var sphere := SphereMesh.new()
	sphere.radius = 3500.0
	sphere.height = 7000.0
	sphere.radial_segments = 32
	sphere.rings = 16
	var mat := ShaderMaterial.new()
	mat.shader = load("res://core_v2/levels/shipyard/shaders/shipyard_sky.shader")
	sphere.material = mat
	_sky.mesh = sphere
	_sky.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(_sky)

# El cielo sigue al visualizador activo (esfera enorme, no se recorre en vuelo).
func _process(_delta: float) -> void:
	if _sky == null or not is_inside_tree():
		return
	var cam := get_viewport().get_camera()
	if cam != null:
		_sky.global_transform.origin = cam.global_transform.origin

# --- Helpers ---------------------------------------------------------------------------

func _bounds(points: Array) -> Dictionary:
	var min_z := INF
	var max_z := -INF
	var center := Vector3.ZERO
	for point in points:
		var p: Vector3 = point
		min_z = min(min_z, p.z)
		max_z = max(max_z, p.z)
		center += p
	if not points.empty():
		center /= float(points.size())
	# Mismas medidas que el colisionador del greybox: length +60 como margen.
	return {"min_z": min_z, "max_z": max_z, "length": abs(max_z - min_z) + 60.0, "center_z": center.z}

# Consulta para tests/telemetría: piezas del kit fundidas en el estático.
func static_surface_count() -> int:
	var mi := get_node_or_null("StaticKit") as MeshInstance
	return mi.mesh.get_surface_count() if mi != null and mi.mesh != null else 0

func spark_count() -> int:
	return _sparks.size()

# Disparos acumulados de todas las chispas (observable para tests: sube con t, se rearma
# al rebobinar t).
func spark_dispatches() -> int:
	var n := 0
	for entry in _sparks:
		n += int(entry["dispatches"])
	return n

func bolt_visuals_hidden() -> int:
	var greybox := get_parent().get_node_or_null("Greybox")
	var bolts := greybox.get_node_or_null("Bolts") if greybox != null else null
	if bolts == null:
		return 0
	var n := 0
	for anchor in bolts.get_children():
		for child in anchor.get_children():
			if child is MeshInstance and not (child as MeshInstance).visible:
				n += 1
	return n


# --- Conos de luz volumétricos falsos ------------------------------------------------

# Un cono aditivo (shipyard_lightcone.shader) en cada foco: finge el haz en el aire. Solo
# presentación; ~1 draw por cono, pocos focos.
func _build_light_cones() -> void:
	if _lamp_cones.empty():
		return
	var holder := Spatial.new()
	holder.name = "ArtLightCones"
	add_child(holder)
	var shader: Shader = load("res://core_v2/levels/shipyard/shaders/shipyard_lightcone.shader")
	if shader == null:
		return
	for cone in _lamp_cones:
		var origin: Vector3 = cone["origin"]
		var dir: Vector3 = cone["dir"]
		var length: float = float(cone.get("len", 5.0))
		var mesh := CylinderMesh.new()
		mesh.top_radius = 0.08        # ápice en +Y (en el foco)
		mesh.bottom_radius = 1.15     # base (se abre hacia el área iluminada)
		mesh.height = length
		mesh.radial_segments = 10
		mesh.rings = 1
		var mat := ShaderMaterial.new()
		mat.shader = shader
		mat.set_shader_param("cone_height", length)
		mesh.material = mat
		var mi := MeshInstance.new()
		mi.mesh = mesh
		# CylinderMesh: +Y = ápice (top_radius). Queremos el ápice EN el foco y la base hacia
		# donde alumbra (dir). Entonces +Y local debe apuntar hacia atrás del haz (-dir):
		# align_y(-dir). El centro va medio alto delante del foco, a lo largo de dir.
		var basis := GreyboxScript.align_y(-dir)
		var center := origin + dir * (length * 0.5)
		mi.transform = Transform(basis, center)
		mi.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		mi.material_override = mat
		holder.add_child(mi)
