extends SceneTree

# measure_shipyard.gd — capturas y medición de performance de la pista 1 del Astillero.
#
# Levanta ShipyardRace.tscn recién instanciada (sin input), calienta shaders con las
# cámara/vistas reales, y devuelve:
#   * capturas PNG (SHOT_DIR) desde los puntos de vista pedidos,
#   * tabla de perf (FD-324 §7): wall FPS, process/physics ms, draws, objetos, vértices,
#     nodos y memoria; con A/B/A (medir base sin arte, arte, base otra vez) si se pide.
#
# Run (headless render sobre Mesa/Intel, disipa sin ventana):
#   SHOT_DIR=/tmp/shots SHOT_POINTS="a:6,4,30:12,0,0|b:12,4,4:26,4,-36" \
#   ABBA=1 "$(sh tools/godot_bin.sh)" --path . --no-window -s tools/measure_shipyard.gd
#
# Entorno:
#   SHOT_DIR     carpeta de PNG (vacío = sin capturas)
#   SHOT_POINTS  "nombre:ex,ey,ez:tx,ty,tz|..." (cámaras de debug)
#   ABBA         1 = mide arte (A) → oculta ShipyardArt (B) → arte otra vez (A)
#   NO_ART       1 = captura el ANTES (greybox F0 sin kit: oculta ShipyardArt y muestra las
#                mallas visuales del greybox que F3 oculta), para comparativas antes/después
#   WARMUP       120 (frames de precalentamiento por vista; 600 mitiga la carga del host)
#   SAMPLES      300 (frames muestreados)
#   RES          "1280x720"
#   TITLE        etiqueta de la corrida en la tabla

const SCENE := "res://core_v2/levels/shipyard/ShipyardRace.tscn"

var _vp: Viewport
var _cam: Camera

func _init() -> void:
	call_deferred("_run")

func _run() -> void:
	var packed: PackedScene = load(SCENE)
	var root: Node = packed.instance()
	get_root().add_child(root)
	for _i in range(30):
		yield(self, "idle_frame")

	# Se mide/captura en el VIEWPORT PRINCIPAL (el camino real del juego). Un Viewport hijo
	# con own_world=false renderiza ADEMÁS de la ventana y duplicaba draws/vértices en el
	# contador de VisualServer: los números no reflejaban lo que ve el jugador.
	var res := _res()
	_vp = get_root().get_viewport()
	_vp.size = res
	_cam = Camera.new()
	_cam.fov = 70.0
	_cam.far = 4000.0
	_cam.current = true
	root.add_child(_cam)

	var points := _points()
	# Primera vista por defecto: panorama de la salida hacia los aros.
	if points.empty():
		points = [{"name": "overview", "eye": Vector3(6, 4, 30), "look": Vector3(12, 0, 0)}]

	# Calentar los shaders de todas las vistas (el frame 1 no paga compilación).
	var warm: int = int(OS.get_environment("WARMUP")) if OS.get_environment("WARMUP") != "" else 120
	for p in points:
		_cam.look_at_from_position(p["eye"], p["look"], Vector3.UP)
		for _i in range(warm):
			yield(self, "idle_frame")

	if OS.get_environment("NO_ART") == "1":
		# "Antes": sin kit y con la malla visual del greybox F0 visible (como se veía en F0).
		var art_node := root.get_node_or_null("ShipyardArt")
		if art_node != null:
			art_node.visible = false
		var gb := root.get_node_or_null("Greybox")
		if gb != null:
			_show_all_meshes(gb)

	var art := root.get_node_or_null("ShipyardArt")
	for p in points:
		_cam.look_at_from_position(p["eye"], p["look"], Vector3.UP)
		if OS.get_environment("ABBA") == "1":
			var a1 = yield(_sample("%s A arte" % p["name"]), "completed")
			if art != null:
				art.visible = false
			var b = yield(_sample("%s B greybox" % p["name"]), "completed")
			if art != null:
				art.visible = true
			var a2 = yield(_sample("%s A2" % p["name"]), "completed")
			_report([a1, b, a2])
		else:
			var only = yield(_sample("%s %s" % [p["name"], _title()]), "completed")
			_report([only])

	if OS.get_environment("SHOT_DIR") != "":
		var dir: String = OS.get_environment("SHOT_DIR")
		Directory.new().make_dir_recursive(dir)
		for p in points:
			_cam.look_at_from_position(p["eye"], p["look"], Vector3.UP)
			for _i in range(12):
				yield(self, "idle_frame")
			yield(VisualServer, "frame_post_draw")
			var img: Image = _vp.get_texture().get_data()
			img.flip_y()
			var path := "%s/%s.png" % [dir, p["name"]]
			print("[shot] %s err=%d" % [path, img.save_png(path)])
	quit()

func _sample(label: String) -> Dictionary:
	var warmup: int = int(OS.get_environment("WARMUP")) if OS.get_environment("WARMUP") != "" else 120
	var samples: int = int(OS.get_environment("SAMPLES")) if OS.get_environment("SAMPLES") != "" else 300
	if Engine.target_fps != 0:
		Engine.target_fps = 0
	for _i in range(warmup):
		yield(self, "idle_frame")
	yield(VisualServer, "frame_post_draw")
	var t0 := OS.get_ticks_usec()
	var proc := 0.0
	var phys := 0.0
	for _i in range(samples):
		yield(self, "idle_frame")
		proc += Performance.get_monitor(Performance.TIME_PROCESS)
		phys += Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)
	var wall := float(OS.get_ticks_usec() - t0) / 1000000.0
	var draws := VisualServer.get_render_info(VisualServer.INFO_DRAW_CALLS_IN_FRAME)
	var objs := VisualServer.get_render_info(VisualServer.INFO_OBJECTS_IN_FRAME)
	var verts := VisualServer.get_render_info(VisualServer.INFO_VERTICES_IN_FRAME)
	return {
		"label": label,
		"fps": float(samples) / max(wall, 0.0001),
		"process_ms": proc / float(samples) * 1000.0,
		"physics_ms": phys / float(samples) * 1000.0,
		"draws": draws, "objects": objs, "vertices": verts,
		"nodes": int(Performance.get_monitor(Performance.OBJECT_NODE_COUNT)),
		"mem_mb": Performance.get_monitor(Performance.MEMORY_STATIC) / (1024.0 * 1024.0),
	}

func _report(rows: Array) -> void:
	print("PERF_TABLE scene=%s title=%s" % [SCENE, _title()])
	for r in rows:
		print("PERF %-14s fps=%6.1f proc=%5.2f phys=%5.2f draws=%4d objects=%5d verts=%7d nodes=%5d mem=%5.1fMB" % [
			r["label"], r["fps"], r["process_ms"], r["physics_ms"], r["draws"], r["objects"],
			r["vertices"], r["nodes"], r["mem_mb"]])

func _show_all_meshes(n: Node) -> void:
	if n is MeshInstance:
		(n as MeshInstance).visible = true
	for c in n.get_children():
		_show_all_meshes(c)

func _title() -> String:
	var t := OS.get_environment("TITLE")
	return t if t != "" else "shipyard-f3"

func _res() -> Vector2:
	var s := OS.get_environment("RES")
	if s == "":
		return Vector2(1280, 720)
	var parts: PoolStringArray = s.split("x")
	return Vector2(float(parts[0]), float(parts[1]))

func _points() -> Array:
	var out: Array = []
	var spec := OS.get_environment("SHOT_POINTS")
	if spec == "":
		return out
	for chunk in spec.split("|"):
		var f: PoolStringArray = chunk.split(":")
		if f.size() != 3:
			continue
		out.append({"name": f[0], "eye": _vec3(f[1]), "look": _vec3(f[2])})
	return out

func _vec3(s: String) -> Vector3:
	var p: PoolStringArray = s.split(",")
	return Vector3(float(p[0]), float(p[1]), float(p[2]))
