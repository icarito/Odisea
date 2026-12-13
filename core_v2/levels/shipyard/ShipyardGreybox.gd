extends Spatial

# FD-326 F0 — greybox del andamiaje en zero-G del Astillero orbital: casco a medio
# construir + andamios de vigas con colisión, y los PERNOS DE AMARRE, únicos anclajes
# de cuerda de la pista (franjas amarillo-negras, código industrial diegético).
#
# Geometría simple generada en `_ready()` (sin arte). Módulos deterministas: las vigas
# salen de la parte determinada de la ruta principal del JSON. En F3 esto lo reemplaza
# el kit de arte + bake; el contrato de anclajes (`shipyard_bolt`) se conserva.

const BOLT_GROUP := "shipyard_bolt"
const HULL_COLOR := Color(0.16, 0.18, 0.22)
const BEAM_COLOR := Color(0.3, 0.33, 0.38)
const PLATE_COLOR := Color(0.24, 0.27, 0.31)
const TAPE_YELLOW := Color(0.92, 0.76, 0.12)
const TAPE_BLACK := Color(0.04, 0.04, 0.05)

var _materials: Dictionary = {}

func build(track: Dictionary) -> void:
	_build_materials()
	_build_hull(track)
	_build_main_scaffold(track)
	_build_shortcut_scaffold(track)
	_build_bolts(track)

func _build_materials() -> void:
	_materials["hull"] = _matte(HULL_COLOR)
	_materials["beam"] = _matte(BEAM_COLOR)
	_materials["plate"] = _matte(PLATE_COLOR)
	_materials["tape_yellow"] = _emissive(TAPE_YELLOW, 0.4)
	_materials["tape_black"] = _matte(TAPE_BLACK)

func _matte(color: Color) -> SpatialMaterial:
	var material := SpatialMaterial.new()
	material.albedo_color = color
	material.metallic = 0.35
	material.roughness = 0.72
	return material

func _emissive(color: Color, energy: float) -> SpatialMaterial:
	var material := SpatialMaterial.new()
	material.albedo_color = color
	material.emission_enabled = true
	material.emission = color
	material.emission_energy = energy
	return material

# Casco del Arca a medio construir: dos cunas largas bajo la pista y travesaños. La
# colisión es un StaticBody por cuna, así que golpear el casco frena al pilot.
func _build_hull(track: Dictionary) -> void:
	var hull := Spatial.new()
	hull.name = "Hull"
	add_child(hull)
	var bounds := _bounds(track["routes"][0]["waypoints"])
	var length: float = bounds.get("length", 300.0)
	for side in [-1.0, 1.0]:
		var body := StaticBody.new()
		body.name = "HullKnee_%s" % ("L" if side < 0.0 else "R")
		# El cuerpo lleva el desplazamiento; mesh y forma quedan en el origen local para
		# que la colisión coincida con lo que se ve (no en 0,0,0 atravesando la pista).
		body.transform.origin = Vector3(side * 58.0, -18.0, bounds.get("center_z", 0.0))
		var box := CubeMesh.new()
		box.size = Vector3(26.0, 10.0, length * 0.55)
		box.material = _materials["hull"]
		var mesh := MeshInstance.new()
		mesh.mesh = box
		body.add_child(mesh)
		var shape := CollisionShape.new()
		var box_shape := BoxShape.new()
		box_shape.extents = box.size * 0.5
		shape.shape = box_shape
		body.add_child(shape)
		hull.add_child(body)
	# Paneles sueltos en el interior de las cunas (lectura de "medio construir").
	for z_step in range(6):
		var plate := MeshInstance.new()
		var plate_box := CubeMesh.new()
		plate_box.size = Vector3(100.0, 1.2, 18.0)
		plate_box.material = _materials["plate"]
		plate.mesh = plate_box
		plate.transform.origin = Vector3(0.0, -22.0, -20.0 - float(z_step) * 46.0)
		plate.rotation = Vector3(0.0, float(z_step) * 0.18, 0.0)
		plate.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		hull.add_child(plate)

# Andamio principal: torres de vigas en cada waypoint par de la ruta segura.
func _build_main_scaffold(track: Dictionary) -> void:
	var scaffold := Spatial.new()
	scaffold.name = "ScaffoldMain"
	add_child(scaffold)
	var waypoints: Array = track["routes"][0]["waypoints"]
	for i in range(0, waypoints.size(), 2):
		# Sin plataformas en las torres: un deck bajo el aro se cruza en el vuelo.
		_build_tower(scaffold, waypoints[i], false)

func _build_shortcut_scaffold(track: Dictionary) -> void:
	var shortcut: Array = []
	for route in track["routes"]:
		if String(route["kind"]) == "shortcut":
			shortcut = route["waypoints"]
	if shortcut.empty():
		return
	var scaffold := Spatial.new()
	scaffold.name = "ScaffoldShortcut"
	add_child(scaffold)
	for i in range(1, shortcut.size(), 2):
		_build_tower(scaffold, shortcut[i], false)

# Una torre: poste central + dos vigas cruzadas, con cuerpo estático de colisión.
# Se planta BAJO la ruta (8 m abajo) para que enmarque el aro sin obstruir el paso: el
# aro flota sobre la torre y el andamio se lee alrededor de la pista, no dentro.
func _build_tower(parent: Spatial, at: Vector3, with_platform: bool) -> void:
	var body := StaticBody.new()
	body.name = "Tower"
	# El cuerpo lleva el desplazamiento; hijos en origen local (colisión = lo que se ve).
	body.transform.origin = Vector3(at.x, at.y - 8.0, at.z)
	parent.add_child(body)
	var post := MeshInstance.new()
	var post_mesh := CylinderMesh.new()
	post_mesh.top_radius = 0.6
	post_mesh.bottom_radius = 0.8
	post_mesh.height = 12.0
	post_mesh.material = _materials["beam"]
	post.mesh = post_mesh
	post.transform.origin = Vector3(0.0, 0.0, 0.0)
	body.add_child(post)
	var shape := CollisionShape.new()
	var capsule := CylinderShape.new()
	capsule.radius = 0.9
	capsule.height = 12.0
	shape.shape = capsule
	body.add_child(shape)
	for tilt in [-0.6, 0.6]:
		var beam := MeshInstance.new()
		var beam_mesh := CubeMesh.new()
		beam_mesh.size = Vector3(0.4, 14.0, 0.4)
		beam_mesh.material = _materials["beam"]
		beam.mesh = beam_mesh
		beam.transform.origin = Vector3(tilt * 5.0, 1.5, 0.0)
		beam.rotation = Vector3(0.0, 0.0, tilt * 0.5)
		body.add_child(beam)
	if with_platform:
		var deck := MeshInstance.new()
		var deck_mesh := CubeMesh.new()
		deck_mesh.size = Vector3(11.0, 0.6, 11.0)
		deck_mesh.material = _materials["plate"]
		deck.mesh = deck_mesh
		deck.transform.origin = Vector3(0.0, 6.4, 0.0)
		body.add_child(deck)
		var deck_shape := CollisionShape.new()
		var deck_box := BoxShape.new()
		deck_box.extents = deck_mesh.size * 0.5
		deck_shape.shape = deck_box
		deck_shape.transform.origin = deck.transform.origin
		body.add_child(deck_shape)

# Pernos de amarre: un anclaje de cuerda por aro, delante del aro en su eje. Franjas
# amarillo-negras en el mástil y anillo de agarre; quedan en el grupo `shipyard_bolt`.
func _build_bolts(track: Dictionary) -> void:
	var bolts := Spatial.new()
	bolts.name = "Bolts"
	add_child(bolts)
	for ring in track["rings"]:
		var forward: Vector3 = ring["forward"]
		var center: Vector3 = ring["position"]
		var at: Vector3 = center + forward * (float(ring["radius"]) + 4.0)
		var bolt := Spatial.new()
		bolt.name = "Bolt_%02d" % int(ring["index"])
		bolt.add_to_group(BOLT_GROUP)
		bolt.transform.origin = at
		bolts.add_child(bolt)
		_add_bolt_bar(bolt, at, forward)
		# Placa de amarre sobre el borde del aro: cuelga el mástil del torus visible.
		var plate := MeshInstance.new()
		var plate_mesh := CubeMesh.new()
		plate_mesh.size = Vector3(2.4, 0.3, 2.4)
		plate_mesh.material = _materials["tape_black"]
		plate.mesh = plate_mesh
		plate.transform.origin = center + forward * (float(ring["radius"]) * 0.5)
		bolts.add_child(plate)

# Basis que alinea +Y con `axis` (Godot 3 no tiene Basis(from, to)).
static func align_y(axis: Vector3) -> Basis:
	var y: Vector3 = axis.normalized() if axis.length_squared() > 1e-6 else Vector3.UP
	if Vector3.UP.dot(y) > 0.9999:
		return Basis.IDENTITY
	if Vector3.UP.dot(y) < -0.9999:
		return Basis(Vector3.RIGHT, PI)
	var angle: float = acos(clamp(Vector3.UP.dot(y), -1.0, 1.0))
	return Basis(Vector3.UP.cross(y).normalized(), angle)

# Basis que alinea +Z con `axis` (viga estirable de la línea al siguiente aro).
static func align_z(axis: Vector3) -> Basis:
	var z: Vector3 = axis.normalized() if axis.length_squared() > 1e-6 else Vector3.FORWARD
	if Vector3.FORWARD.dot(z) > 0.9999:
		return Basis.IDENTITY
	if Vector3.FORWARD.dot(z) < -0.9999:
		return Basis(Vector3.UP, PI)
	var angle: float = acos(clamp(Vector3.FORWARD.dot(z), -1.0, 1.0))
	return Basis(Vector3.FORWARD.cross(z).normalized(), angle)

func _add_bolt_bar(bolt: Spatial, at: Vector3, forward: Vector3) -> void:
	var mast := MeshInstance.new()
	var mast_mesh := CylinderMesh.new()
	mast_mesh.top_radius = 0.22
	mast_mesh.bottom_radius = 0.22
	mast_mesh.height = 2.2
	mast_mesh.material = _materials["tape_black"]
	mast.mesh = mast_mesh
	mast.transform = Transform(align_y(forward), at)
	bolt.add_child(mast)
	# Franjas amarillas: tres discos sobre el mástil (lectura de aviso industrial).
	for stripe in range(3):
		var band := MeshInstance.new()
		var band_mesh := CylinderMesh.new()
		band_mesh.top_radius = 0.26
		band_mesh.bottom_radius = 0.26
		band_mesh.height = 0.32
		band_mesh.material = _materials["tape_yellow"]
		band.mesh = band_mesh
		var offset: Vector3 = Vector3(0.0, 0.0, 0.0)
		if abs(forward.y) < 0.9:
			offset = Vector3(0, -0.8 + float(stripe) * 0.8, 0)
		else:
			offset = forward * (-0.8 + float(stripe) * 0.8)
		band.transform = Transform(align_y(forward), at + offset)
		bolt.add_child(band)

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
	return {"length": abs(max_z - min_z) + 60.0, "center_z": center.z}
