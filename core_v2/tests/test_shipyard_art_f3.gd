extends GdUnitTestSuite

# FD-326 F3 — el arte viste el greybox SIN tocar el contrato de juego:
#  - la escena sigue con los 10 aros, sus zonas de peligro y los anclajes `shipyard_bolt`;
#  - la colisión sólida (StaticBody del greybox) no cambia: los cuerpos siguen ahí aunque
#    su malla visual esté oculta;
#  - el arte existe (kit estático fundido, MultiMesh de vigas, chispas CPUParticles, cielo)
#    y NO invade el cilindro libre de cada aro (lo que rompería el vuelo).

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"

func _fresh_scene() -> Node:
	var scene = load(ScenePath).instance()
	add_child(scene)
	scene.set_physics_process(false)
	return scene

func _count_class(root: Node, cls: String) -> int:
	var n := 0
	if root.is_class(cls):
		n += 1
	for c in root.get_children():
		n += _count_class(c, cls)
	return n

func test_kit_bolts_are_actually_drawn_at_each_anchor() -> void:
	# P1 de review: _build_bolts debía correr ANTES de _commit_static(); si no, el perno de
	# kit se acumulaba y no se dibujaba, y al ocultar el mástil del greybox los 10 anclajes
	# quedaban invisibles. Verificación: hay vértices del StaticKit cerca de CADA anclaje.
	var scene = _fresh_scene()
	var verts: Array = _static_kit_vertices(scene.get_node("ShipyardArt/StaticKit"))
	assert_int(verts.size()).is_greater(0)
	var anchors := get_tree().get_nodes_in_group("shipyard_bolt")
	assert_int(anchors.size()).is_equal(10)
	for anchor in anchors:
		var at: Vector3 = (anchor as Spatial).global_transform.origin
		var near := 0
		for v in verts:
			if (v as Vector3).distance_to(at) < 2.5:
				near += 1
		assert_int(near).override_failure_message(
			"sin perno de kit dibujado en el anclaje %s (vértices cerca=%d)" % [anchor.name, near]
		).is_greater(0)
	remove_child(scene)
	scene.free()

func test_art_resources_are_export_safe() -> void:
	# P1 de review: si .mesh/.material viven bajo un directorio con .gdignore, el exportador
	# de Godot 3 los salta y el arte queda invisible en Android/web/Anbernic. Contrato: el
	# directorio de PRODUCTOS (art/) NO tiene .gdignore; las fuentes (.glb) viven en art/src/
	# con .gdignore. Cada producto debe ser cargable por ResourceLoader.
	var out_dir := "res://core_v2/levels/shipyard/art/"
	var src_dir := out_dir + "src/"
	assert_bool(Directory.new().file_exists(ProjectSettings.globalize_path(out_dir + ".gdignore"))).is_false()
	assert_bool(Directory.new().file_exists(ProjectSettings.globalize_path(src_dir + ".gdignore"))).is_true()
	for piece in ["bracing_deck", "scaffold_tower", "hull_knee", "hull_frame",
			"gantry_crane", "robot_arm", "work_lamp", "bolt_rig"]:
		var mesh_path: String = out_dir + piece + ".mesh"
		assert_bool(ResourceLoader.exists(mesh_path)).override_failure_message(
			"falta o no carga %s" % mesh_path).is_true()
	for m in ["beam", "frame", "safety", "trim", "deck", "chrome", "lamp", "beacon",
			"hull", "hull_raw", "screen", "cable"]:
		var mat_path: String = out_dir + "M_" + m + ".material"
		if ResourceLoader.exists(mat_path):
			var res: Material = load(mat_path) as Material
			assert_object(res).is_not_null()
			assert_bool(res is SpatialMaterial or res is ShaderMaterial).is_true()
	# Los materiales de chapa/vigas son PBR triplanar (ShaderMaterial con shipyard_pbr.shader).
	var hull_mat: Material = load(out_dir + "M_hull.material") as Material
	assert_bool(hull_mat is ShaderMaterial).is_true()
	assert_object((hull_mat as ShaderMaterial).shader).is_not_null()

func test_sparks_rearm_after_restart() -> void:
	# P2 de review: la fase de chispas es función pura de t (bucket = int(t/periodo)). Tras
	# una corrida larga (t=60) y un reinicio (t vuelve a 0), avanzar 1 s debe volver a
	# disparar: el contador de disparos sube aunque t sea mucho menor que en la corrida larga.
	var scene = _fresh_scene()
	var art = scene.get_node("ShipyardArt")
	assert_int(art.spark_count()).is_greater(0)
	art.refresh(60.0)
	var after_long: int = art.spark_dispatches()
	assert_int(after_long).is_greater(0)
	# Reinicio: t_sim vuelve a 0; avanzar unos segundos debe rearmar y volver a disparar.
	art.refresh(0.0)
	art.refresh(1.0)
	var after_restart: int = art.spark_dispatches()
	assert_int(after_restart).is_greater(after_long)
	remove_child(scene)
	scene.free()

func _static_kit_vertices(mi: MeshInstance) -> Array:
	var out: Array = []
	for s in range(mi.mesh.get_surface_count()):
		out.append_array(mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX])
	return out

func test_ten_bolt_anchors_still_exist() -> void:
	var scene = _fresh_scene()
	var bolts := get_tree().get_nodes_in_group("shipyard_bolt")
	assert_int(bolts.size()).is_equal(10)
	for bolt in bolts:
		assert_bool(bolt is Spatial).is_true()
	remove_child(scene)
	scene.free()

func test_greybox_static_collision_is_intact() -> void:
	var scene = _fresh_scene()
	var greybox = scene.get_node("Greybox")
	# Dos cunas + una torre por waypoint par: la colisión no puede desaparecer con el arte.
	var bodies: int = _count_class(greybox, "StaticBody")
	assert_int(bodies).is_greater_equal(3)
	# Los cuerpos del casco conservan su forma de colisión.
	var hull = greybox.get_node_or_null("Hull")
	assert_object(hull).is_not_null()
	for body in hull.get_children():
		if body is StaticBody:
			assert_int(_count_class(body, "CollisionShape")).is_greater_equal(1)
	remove_child(scene)
	scene.free()

func test_art_layers_exist() -> void:
	var scene = _fresh_scene()
	var art = scene.get_node_or_null("ShipyardArt")
	assert_object(art).is_not_null()
	# Kit estático fundido por material (pocos draws) y no una pieza por nodo.
	var static_kit = art.get_node_or_null("StaticKit")
	assert_object(static_kit).is_not_null()
	assert_int((static_kit as MeshInstance).mesh.get_surface_count()).is_between(4, 16)
	# Vigas repetidas en UN MultiMesh.
	var mm = art.get_node_or_null("MM_Beams")
	assert_object(mm).is_not_null()
	assert_int((mm as MultiMeshInstance).multimesh.instance_count).is_greater(0)
	# Chispas: CPUParticles (GLES2 no dibuja GPU particles).
	assert_int(art.spark_count()).is_greater_equal(1)
	assert_int(_count_class(art.get_node("ArtSparks"), "CPUParticles")).is_equal(art.spark_count())
	# Cielo del astillero.
	assert_object(art.get_node_or_null("ArtSky")).is_not_null()
	remove_child(scene)
	scene.free()

func test_greybox_visuals_are_hidden_but_collision_kept() -> void:
	var scene = _fresh_scene()
	# La malla visual del greybox (cajones de casco y vigas de torre) queda oculta: el kit la
	# reemplaza. El anclaje del perno (Spatial) sigue existiendo en el grupo.
	var greybox = scene.get_node("Greybox")
	for group_name in ["Hull", "ScaffoldMain", "ScaffoldShortcut"]:
		var group = greybox.get_node_or_null(group_name)
		assert_object(group).is_not_null()
		assert_int(_visible_meshes(group)).is_equal(0)
	# Los anclajes no fueron borrados.
	assert_int(get_tree().get_nodes_in_group("shipyard_bolt").size()).is_equal(10)
	remove_child(scene)
	scene.free()

func test_art_does_not_intrude_ring_cylinders() -> void:
	# Legibilidad: ningún vértice del kit estático ni de las vigas (MultiMesh) entra en el
	# cilindro de 4 m alrededor del centro de cada aro (el paso del jugador). El kit enmarca
	# por debajo/lateral; si un cambio de layout lo mete en el paso, este test lo frena.
	var scene = _fresh_scene()
	var art = scene.get_node("ShipyardArt")
	var rings: Array = scene.track["rings"]
	var verts: Array = []
	var static_kit : MeshInstance = art.get_node("StaticKit")
	for s in range(static_kit.mesh.get_surface_count()):
		var arr = static_kit.mesh.surface_get_arrays(s)
		verts.append_array(arr[Mesh.ARRAY_VERTEX])
	var worst := INF
	var worst_ring := -1
	for ring in rings:
		var c: Vector3 = ring["position"]
		for v in verts:
			var d: float = (v as Vector3).distance_to(c)
			if d < worst:
				worst = d
				worst_ring = int(ring["index"])
	assert_float(worst).override_failure_message(
		"kit entra en el paso del aro %d (d=%.2f m)" % [worst_ring, worst]).is_greater_equal(4.0)
	# Los conos de luz tampoco pueden meterse en el volumen de paso de un aro: se muestrea el
	# eje del cono (ápice→base). Si un foco apunta a través de un aro, este test lo frena.
	var cones = art.get_node_or_null("ArtLightCones")
	if cones != null:
		for cone in cones.get_children():
			var t: Transform = (cone as MeshInstance).global_transform
			var half: float = (cone as MeshInstance).mesh.height * 0.5
			# Eje local +Y (ápice) → -Y (base); se muestrea de ápice a base en mundo.
			for k in range(0, 11):
				var t01 := float(k) / 10.0
				var p: Vector3 = t.origin + t.basis.y * (half * (1.0 - 2.0 * t01))
				for ring in rings:
					var c: Vector3 = ring["position"]
					assert_float(p.distance_to(c)).override_failure_message(
						"cono de luz cruza el paso del aro %d" % int(ring["index"])
					).is_greater(4.0)
	remove_child(scene)
	scene.free()

func test_sun_shadows_disabled_in_low_tier() -> void:
	# P1: en tier LOW (Anbernic/Mali G31) el sol NO puede proyectar sombras (faults + fps).
	# El gate apaga sombras al entrar el nodo, pero el Sun entra antes que ShipyardArt.build();
	# el arte no debe reactivarlas. Se fuerza el gate a LOW y se reconstruye la escena.
	var gate = get_node_or_null("/root/GLES3VendorGate")
	assert_object(gate).is_not_null()
	var prev := bool(gate.force_gate)
	gate.force_gate = true
	var scene = load(ScenePath).instance()
	add_child(scene)
	var sun = scene.get_node_or_null("Sun")
	assert_object(sun).is_not_null()
	assert_bool((sun as DirectionalLight).shadow_enabled).override_failure_message(
		"el sol tiene sombras en tier LOW (debe respetar GLES3VendorGate)").is_false()
	remove_child(scene)
	scene.free()
	gate.force_gate = prev

func _visible_meshes(n: Node) -> int:
	var c := 0
	if n is MeshInstance and (n as MeshInstance).visible:
		c += 1
	for ch in n.get_children():
		c += _visible_meshes(ch)
	return c
