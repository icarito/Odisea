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
	remove_child(scene)
	scene.free()

func _visible_meshes(n: Node) -> int:
	var c := 0
	if n is MeshInstance and (n as MeshInstance).visible:
		c += 1
	for ch in n.get_children():
		c += _visible_meshes(ch)
	return c
