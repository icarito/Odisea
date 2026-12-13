extends StaticBody

# Dimensiones en el marco corrotante de SpinFrame. El eje atraviesa XY=(0,0).
const CENTER := Vector3(0, 0, -30)
const FLOOR_RADIUS := 12.0
# Techo a 4.3: el salto a 8 rpm sube la camara de tercera persona hasta r=5.22 (pies a 8.12,
# medido sin techo); 4.3 deja 0.92 m libres, 0.62 m tras el radio de camara (~0.3).
const CEILING_RADIUS := 4.3
const HALF_DEPTH := 3.0
const SEGMENTS := 32
# Palanca y anclajes viven justo delante de la cara frontal (+Z), en el borde del acceso.
const LEVER_MOUNT := Vector3(0, -10.55, CENTER.z + HALF_DEPTH + 0.55)
const ANCHOR_RADIUS := (FLOOR_RADIUS + CEILING_RADIUS) * 0.5
const ANCHOR_Z_OFFSET := HALF_DEPTH + 0.65
const SHELL_THICKNESS := 0.28

static func is_front_open(index: int) -> bool:
	return index >= 23 and index <= 25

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
		_add_shell(basis, radial, FLOOR_RADIUS + SHELL_THICKNESS * 0.5, metal, "floor")
		_add_shell(basis, radial, CEILING_RADIUS - SHELL_THICKNESS * 0.5, metal, "ceiling")
		_add_wall(basis, radial, -HALF_DEPTH, metal)
		# Tres tramos abiertos hacia el piloto en la parte baja de la cara frontal.
		if not is_front_open(index):
			_add_wall(basis, radial, HALF_DEPTH, metal)
		if index % 8 == 0:
			var anchor: Vector3 = CENTER + radial * ANCHOR_RADIUS + Vector3.BACK * ANCHOR_Z_OFFSET
			anchors.append(anchor)
			_add_anchor(anchor, basis, beacon, safety)
	var mount_height: float = FLOOR_RADIUS + LEVER_MOUNT.y
	var mount_center: Vector3 = LEVER_MOUNT - Vector3.UP * mount_height * 0.5
	_add_box(Transform(Basis.IDENTITY, mount_center), Vector3(0.5, mount_height, 1.25), metal, "mount")
	return anchors

func _segment_width(radius: float) -> float:
	return 2.0 * radius * tan(PI / SEGMENTS) + 0.04

func _add_shell(basis: Basis, radial: Vector3, radius: float, material: Material, surface: String) -> void:
	var size := Vector3(_segment_width(radius), SHELL_THICKNESS, 2.0 * HALF_DEPTH + SHELL_THICKNESS)
	_add_box(Transform(basis, CENTER + radial * radius), size, material, surface)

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
