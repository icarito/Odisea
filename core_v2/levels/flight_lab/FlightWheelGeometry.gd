extends StaticBody

# Dimensiones en el marco corrotante de SpinFrame. El eje atraviesa XY=(0,0).
# Centro a 120 m del spawn: la estacion (R=50) entra entera en la vista inicial.
const CENTER := Vector3(0, 0, -120)
const FLOOR_RADIUS := 50.0
# Altura de galeria (suelo-techo) y ancho axial: el corte es relativo al suelo.
const GALLERY_HEIGHT := 7.7
const CEILING_RADIUS := FLOOR_RADIUS - GALLERY_HEIGHT
const HALF_DEPTH := 3.0
const SEGMENTS := 96
# Palanca y anclajes viven justo delante de la cara frontal (+Z), en el borde del acceso.
const LEVER_HEIGHT := 1.45
const LEVER_MOUNT := Vector3(0, -(FLOOR_RADIUS - LEVER_HEIGHT), CENTER.z + HALF_DEPTH + 0.55)
const ANCHOR_RADIUS := (FLOOR_RADIUS + CEILING_RADIUS) * 0.5
const ANCHOR_Z_OFFSET := HALF_DEPTH + 0.65
const SHELL_THICKNESS := 0.28
# Escotillas en el techo, entre anclajes (angulos en grados desde +X, antihorario). Tamano en
# (tangencial, axial) y centradas en el segmento; deben caber en un segmento de techo (~2.8 m).
# El techo es caminable por su cara que mira al eje (la centrifuga empuja hacia el techo).
const HATCH_ANGLES := [45.0, 135.0, 225.0, 315.0]
const HATCH_SIZE := Vector2(2.5, 2.5)
# Barandilla en los dos bordes axiales de la cara caminable del techo (con colision).
# El suelo se prolonga hacia el frente en el acceso para que la palanca (y quien la usa) pise suelo.
const FRONT_APRON := 1.6
const RAIL_HEIGHT := 0.8
const RAIL_THICKNESS := 0.15

static func is_hatch(index: int) -> bool:
	for angle in HATCH_ANGLES:
		if int(round(angle / 360.0 * SEGMENTS)) % SEGMENTS == index:
			return true
	return false

static func is_front_open(index: int) -> bool:
	# Tres tramos centrados en el fondo (-Y) de la cara frontal.
	return abs(index - SEGMENTS * 3 / 4) <= 1

func build() -> Array:
	var metal := SpatialMaterial.new()
	metal.albedo_color = Color(0.27, 0.32, 0.36)
	metal.metallic = 0.32
	metal.roughness = 0.8
	var safety := SpatialMaterial.new()
	safety.albedo_color = Color(0.72, 0.43, 0.08)
	var beacon := SpatialMaterial.new()
	beacon.albedo_color = Color(0.16, 0.95, 0.74)
	beacon.emission_enabled = true
	beacon.emission = Color(0.12, 0.94, 0.64)
	var anchors := []
	for index in range(SEGMENTS):
		var angle: float = TAU * index / SEGMENTS
		var radial := Vector3(cos(angle), sin(angle), 0.0)
		var tangent := Vector3(-radial.y, radial.x, 0.0)
		var basis := Basis(tangent, -radial, Vector3.BACK)
		_add_shell(basis, radial, FLOOR_RADIUS + SHELL_THICKNESS * 0.5, metal, "floor",
			FRONT_APRON if is_front_open(index) else 0.0)
		if is_hatch(index):
			_add_hatch_ceiling(basis, radial, metal, beacon)
		else:
			_add_shell(basis, radial, CEILING_RADIUS - SHELL_THICKNESS * 0.5, metal, "ceiling")
		_add_ceiling_rails(basis, radial, safety)
		_add_wall(basis, radial, -HALF_DEPTH, metal)
		# Tres tramos abiertos hacia el piloto en la parte baja de la cara frontal.
		if not is_front_open(index):
			_add_wall(basis, radial, HALF_DEPTH, metal)
		if index % (SEGMENTS / 4) == 0:
			var anchor: Vector3 = CENTER + radial * ANCHOR_RADIUS + Vector3.BACK * ANCHOR_Z_OFFSET
			anchors.append(anchor)
			_add_anchor(anchor, basis, beacon, safety)
	var mount_height: float = FLOOR_RADIUS + LEVER_MOUNT.y
	var mount_center: Vector3 = LEVER_MOUNT - Vector3.UP * mount_height * 0.5
	_add_box(Transform(Basis.IDENTITY, mount_center), Vector3(0.5, mount_height, 1.25), metal, "mount")
	return anchors

func _segment_width(radius: float) -> float:
	return 2.0 * radius * tan(PI / SEGMENTS) + 0.04

func _add_shell(basis: Basis, radial: Vector3, radius: float, material: Material, surface: String, front_extra: float = 0.0) -> void:
	var size := Vector3(_segment_width(radius), SHELL_THICKNESS, 2.0 * HALF_DEPTH + SHELL_THICKNESS + front_extra)
	_add_box(Transform(basis, CENTER + radial * radius + Vector3.BACK * front_extra * 0.5), size, material, surface)

# Segmento de techo con un hueco HATCH_SIZE: dos tiras axiales y dos tangenciales.
func _add_hatch_ceiling(basis: Basis, radial: Vector3, material: Material, beacon: Material) -> void:
	var radius: float = CEILING_RADIUS - SHELL_THICKNESS * 0.5
	var tangent: Vector3 = basis.x
	var seg_w: float = _segment_width(radius)
	var depth: float = 2.0 * HALF_DEPTH + SHELL_THICKNESS
	var strip_d: float = (depth - HATCH_SIZE.y) * 0.5
	var strip_w: float = (seg_w - HATCH_SIZE.x) * 0.5
	var origin: Vector3 = CENTER + radial * radius
	for sign_z in [-1.0, 1.0]:
		var dz: float = sign_z * (HATCH_SIZE.y * 0.5 + strip_d * 0.5)
		_add_box(Transform(basis, origin + Vector3.BACK * dz), Vector3(seg_w, SHELL_THICKNESS, strip_d), material, "ceiling")
	for sign_x in [-1.0, 1.0]:
		var dx: float = sign_x * (HATCH_SIZE.x * 0.5 + strip_w * 0.5)
		_add_box(Transform(basis, origin + tangent * dx), Vector3(strip_w, SHELL_THICKNESS, HATCH_SIZE.y), material, "ceiling")
	# Marco luminoso solo visual, en la cara que mira al eje (sin colision).
	var rim_pos: Vector3 = CENTER + radial * (CEILING_RADIUS - SHELL_THICKNESS - 0.02)
	var half := HATCH_SIZE * 0.5
	for edge in [[Vector3(0, 0, half.y), Vector3(HATCH_SIZE.x + 0.3, 0.08, 0.3)], [Vector3(0, 0, -half.y), Vector3(HATCH_SIZE.x + 0.3, 0.08, 0.3)],
			[tangent * half.x, Vector3(0.3, 0.08, HATCH_SIZE.y)], [-tangent * half.x, Vector3(0.3, 0.08, HATCH_SIZE.y)]]:
		var mesh := CubeMesh.new()
		mesh.size = edge[1]
		var frame := MeshInstance.new()
		frame.mesh = mesh
		frame.material_override = beacon
		frame.set_meta("wheel_hatch", true)
		frame.transform = Transform(basis, rim_pos + edge[0])
		add_child(frame)

# Barandillas sobre la cara del techo que mira al eje, en z = +-(HALF_DEPTH + grosor/2).
func _add_ceiling_rails(basis: Basis, radial: Vector3, material: Material) -> void:
	var top: float = CEILING_RADIUS - SHELL_THICKNESS
	var edge: float = HALF_DEPTH + SHELL_THICKNESS * 0.5 - RAIL_THICKNESS * 0.5
	var size := Vector3(_segment_width(top), RAIL_HEIGHT, RAIL_THICKNESS)
	for sign_z in [-1.0, 1.0]:
		var pose := Transform(basis, CENTER + radial * (top - RAIL_HEIGHT * 0.5) + Vector3.BACK * sign_z * edge)
		var shape := BoxShape.new()
		shape.extents = size * 0.5
		var collision := CollisionShape.new()
		collision.shape = shape
		collision.transform = pose
		add_child(collision)
		var mesh := CubeMesh.new()
		mesh.size = size
		var rail := MeshInstance.new()
		rail.mesh = mesh
		rail.material_override = material
		rail.set_meta("wheel_rail", true)
		rail.transform = pose
		add_child(rail)

func _add_wall(basis: Basis, radial: Vector3, depth: float, material: Material) -> void:
	var radius: float = (FLOOR_RADIUS + CEILING_RADIUS) * 0.5
	var size := Vector3(_segment_width(FLOOR_RADIUS), FLOOR_RADIUS - CEILING_RADIUS, SHELL_THICKNESS)
	_add_box(Transform(basis, CENTER + radial * radius + Vector3.BACK * depth), size, material, "wall")

func _add_box(pose: Transform, size: Vector3, material: Material, surface: String) -> void:
	var shape := BoxShape.new()
	shape.extents = size * 0.5
	var collision := CollisionShape.new()
	collision.shape = shape
	collision.transform = pose
	add_child(collision)
	var mesh := CubeMesh.new()
	mesh.size = size
	var panel := MeshInstance.new()
	panel.mesh = mesh
	panel.material_override = material
	panel.set_meta("wheel_surface", surface)
	panel.transform = pose
	add_child(panel)

func _add_anchor(position: Vector3, basis: Basis, beacon: Material, safety: Material) -> void:
	var marker := MeshInstance.new()
	var sphere := SphereMesh.new()
	sphere.radius = 0.34
	sphere.height = 0.68
	marker.mesh = sphere
	marker.material_override = beacon
	marker.translation = position
	add_child(marker)
	var plate := MeshInstance.new()
	var plate_mesh := CubeMesh.new()
	plate_mesh.size = Vector3(0.65, 0.22, 0.06)
	plate.mesh = plate_mesh
	plate.material_override = safety
	plate.transform = Transform(basis, position - basis.y * 0.46)
	add_child(plate)
