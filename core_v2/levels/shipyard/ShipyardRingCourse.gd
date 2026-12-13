extends Spatial

# FD-326 F0 — presentación 3D de una pista del Astillero: aros numerados, pernos de
# amarre, peligro de plasma cíclico y marcador de rumbo. Construye todo por código
# (geometría simple, sin arte) a partir de un `ShipyardTrack` ya validado.
#
# Contrato de legibilidad (`shipyard-race.md` §Legibilidad):
#  - El siguiente aro brilla; el resto se atenúa; una línea tenue une el actual con el siguiente.
#  - La cuerda solo engancha a pernos (franjas amarillo-negras): son los únicos anclajes.
#  - Peligro: la luz de aviso es ámbar y se enciende antes del fuego, que es rojo/blanco caliente.
# Todo visual es función del estado del `ArkRunRaceController` (t_sim y aro actual).

const RaceController = preload("res://core_v2/levels/ark_run/ArkRunRaceController.gd")
const GreyboxScript = preload("res://core_v2/levels/shipyard/ShipyardGreybox.gd")

signal lethal_contact(hazard_id)
const IDLE_RING := Color(0.18, 0.24, 0.3, 1.0)
const NEXT_RING := Color(0.3, 0.95, 1.0, 1.0)
const DONE_RING := Color(0.25, 0.55, 0.32, 1.0)
const WARN_AMBER := Color(1.0, 0.62, 0.08)
const FIRE_RED := Color(1.0, 0.22, 0.1)
const LINE_COLOR := Color(0.55, 0.78, 0.9, 0.22)

var _rings: Array = []          # [{node, material, index}]
var _next_marker: Sprite3D = null
var _bolt_highlight: MeshInstance = null
var _next_line: MeshInstance = null
var _next_line_mesh: CubeMesh = null
var _next_line_material: SpatialMaterial = null
var _plasma: Dictionary = {}    # {warn, fire, collision, material_fire}
var _warn_lights: Array = []    # {node, color_on, base_color}

# Construye la pista sobre este nodo. `track` es el diccionario de ShipyardTrack.
func build(track: Dictionary) -> void:
	_build_rings(track["rings"])
	_build_next_line()
	_build_next_marker()
	_build_hazards(track["hazards"])
	_place_on_course(track)

func _place_on_course(track: Dictionary) -> void:
	update_next(track["rings"][0]["position"], Vector3(0, 0, -1))
	refresh(-1, 0.0, track["hazards"])

# --- Aros ---

func _build_rings(rings: Array) -> void:
	_rings = []
	for ring in rings:
		var material := SpatialMaterial.new()
		material.flags_unshaded = true
		material.params_cull_mode = SpatialMaterial.CULL_DISABLED
		material.albedo_color = IDLE_RING
		material.emission_enabled = true
		material.emission = IDLE_RING
		material.emission_energy = 0.4
		# El torus de Godot 3 es de radio unitario: se modela unitario y se escala al radio
		# del aro (el grosor del tubo también escala, ~4% del radio).
		var radius: float = float(ring["radius"])
		var torus := TorusMesh.new()
		torus.inner_radius = 0.94
		torus.outer_radius = 1.0
		torus.rings = 32
		torus.ring_segments = 10
		torus.material = material
		var mesh := MeshInstance.new()
		mesh.name = "Ring_%02d" % int(ring["index"])
		mesh.mesh = torus
		# +Y del torus = eje del aro; se alinea al vector `forward` de la pista.
		mesh.transform = Transform(GreyboxScript.align_y(ring["forward"]).scaled(Vector3(radius, radius, radius)), ring["position"])
		mesh.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
		add_child(mesh)
		_rings.append({"node": mesh, "material": material, "index": int(ring["index"])})
		_add_ring_number(mesh, int(ring["index"]))

func _add_ring_number(ring_mesh: MeshInstance, index: int) -> void:
	var label := Label3D.new()
	label.name = "Number"
	label.text = str(index)
	label.billboard = SpatialMaterial.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.modulate = NEXT_RING
	# En el plano del aro, sobre el borde: offset en el espacio del aro.
	label.transform.origin = Vector3(0.0, 1.15, -0.4)
	ring_mesh.add_child(label)
	# En los aros numerados el Label3D hereda escala del torus: se fija tamaño de texto por
	# la propiedad de escala del propio nodo (el addon no expone font_size).
	label.scale = Vector3.ONE * 0.9

# --- Línea tenue al siguiente aro ---

func _build_next_line() -> void:
	_next_line_material = SpatialMaterial.new()
	_next_line_material.flags_unshaded = true
	_next_line_material.flags_transparent = true
	_next_line_material.flags_no_depth_test = true
	_next_line_material.albedo_color = LINE_COLOR
	_next_line_material.emission_enabled = true
	_next_line_material.emission = LINE_COLOR
	_next_line_material.emission_energy = 0.6
	_next_line_mesh = CubeMesh.new()
	_next_line_mesh.size = Vector3(0.12, 0.12, 1.0)
	_next_line_mesh.material = _next_line_material
	_next_line = MeshInstance.new()
	_next_line.name = "NextRingLine"
	_next_line.mesh = _next_line_mesh
	_next_line.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(_next_line)

func _build_next_marker() -> void:
	_next_marker = Sprite3D.new()
	_next_marker.name = "NextRingMarker"
	_next_marker.pixel_size = 0.03
	_next_marker.billboard = SpatialMaterial.BILLBOARD_ENABLED
	_next_marker.modulate = NEXT_RING
	_next_marker.visible = false
	add_child(_next_marker)
	# Resaltado del perno bajo el crosshair (antes de enganchar): anillo tenue que se pega
	# al perno objetivo cuando la cuerda puede engancharlo.
	_bolt_highlight = MeshInstance.new()
	_bolt_highlight.name = "BoltHighlight"
	var ring := TorusMesh.new()
	ring.inner_radius = 1.6
	ring.outer_radius = 1.9
	ring.rings = 20
	ring.ring_segments = 8
	var hl_mat := SpatialMaterial.new()
	hl_mat.flags_unshaded = true
	hl_mat.flags_no_depth_test = true
	hl_mat.albedo_color = Color(0.55, 1.0, 0.9, 1.0)
	hl_mat.emission_enabled = true
	hl_mat.emission = Color(0.55, 1.0, 0.9)
	hl_mat.emission_energy = 2.0
	ring.material = hl_mat
	_bolt_highlight.mesh = ring
	_bolt_highlight.visible = false
	_bolt_highlight.cast_shadow = GeometryInstance.SHADOW_CASTING_SETTING_OFF
	add_child(_bolt_highlight)

# --- Peligros: plasma cíclico con aviso ámbar → fuego rojo/blanco ---

func _build_hazards(hazards: Array) -> void:
	for hazard in hazards:
		if String(hazard["type"]) != "cyclic":
			continue
		var root := Spatial.new()
		root.name = "Plasma_%s" % String(hazard["id"])
		root.transform.origin = hazard["center"]
		add_child(root)
		var fire_material := SpatialMaterial.new()
		fire_material.flags_unshaded = true
		fire_material.albedo_color = FIRE_RED
		fire_material.emission_enabled = true
		fire_material.emission = FIRE_RED
		var core := MeshInstance.new()
		var sphere := SphereMesh.new()
		sphere.radius = float(hazard["radius"])
		sphere.height = float(hazard["radius"]) * 2.0
		sphere.material = fire_material
		core.mesh = sphere
		core.visible = false
		root.add_child(core)
		var warn_material := SpatialMaterial.new()
		warn_material.flags_unshaded = true
		warn_material.flags_transparent = true
		warn_material.albedo_color = Color(WARN_AMBER.r, WARN_AMBER.g, WARN_AMBER.b, 0.25)
		warn_material.emission_enabled = true
		warn_material.emission = WARN_AMBER
		var shell := MeshInstance.new()
		var warn_sphere := SphereMesh.new()
		warn_sphere.radius = float(hazard["radius"]) * 1.35
		warn_sphere.height = float(hazard["radius"]) * 2.7
		warn_sphere.material = warn_material
		shell.mesh = warn_sphere
		root.add_child(shell)
		# Zona letal (solo activa mientras quema): el respawn lo maneja ShipyardRace.
		var area := Area.new()
		area.name = "Lethal"
		area.collision_layer = 0
		area.collision_mask = 2 # capa del Pilot: 0b10
		area.monitoring = true
		var shape := CollisionShape.new()
		var sphere_shape := SphereShape.new()
		sphere_shape.radius = float(hazard["radius"])
		shape.shape = sphere_shape
		area.add_child(shape)
		root.add_child(area)
		area.connect("body_entered", self, "_on_plasma_entered")
		_plasma = {"root": root, "core": core, "shell": shell, "fire_material": fire_material,
			"warn_material": warn_material, "area": area, "id": String(hazard["id"])}

func _on_plasma_entered(body: Node) -> void:
	var area: Area = _plasma["area"]
	if not body.is_in_group("player"):
		return
	# Mientras no quema, la zona letal no existe para el jugador (se empuja fuera en refresh).
	if area.monitoring and area.visible:
		emit_signal("lethal_contact", String(_plasma.get("id", "")))

# --- Actualización por frame (presentación) ---

# `ring_index`: último aro alcanzado (-1 = ninguno). `t`: tiempo de simulación acumulado.
func refresh(ring_index: int, t: float, hazards: Array) -> void:
	# `ring_index` es 0-based (-1 = aun en la salida, el siguiente es el aro 1). El numero
	# del aro en la pista es 1-based: se compara sobre la posicion `index - 1`.
	for entry in _rings:
		var pos: int = int(entry["index"]) - 1
		var state: int = 2
		if pos <= ring_index:
			state = 1       # alcanzado
		elif pos == ring_index + 1:
			state = 0       # siguiente (brilla)
		_apply_ring_state(entry, state)
	for hazard in hazards:
		_apply_hazard(hazard, t)

func _apply_ring_state(entry: Dictionary, state: int) -> void:
	var material: SpatialMaterial = entry["material"]
	var label: Label3D = entry["node"].get_node("Number")
	# Estado expuesto para capturas/tests: 0 siguiente, 1 alcanzado, 2 pendiente.
	entry["node"].set_meta("state", state)
	if state == 0: # siguiente
		material.albedo_color = NEXT_RING
		material.emission = NEXT_RING
		material.emission_energy = 1.8
		label.modulate = NEXT_RING
	elif state == 1: # alcanzado
		material.albedo_color = DONE_RING
		material.emission = DONE_RING
		material.emission_energy = 0.25
		label.modulate = Color(DONE_RING.r, DONE_RING.g, DONE_RING.b, 0.35)
	else: # pendiente
		material.albedo_color = IDLE_RING
		material.emission = IDLE_RING
		material.emission_energy = 0.25
		label.modulate = Color(IDLE_RING.r + 0.3, IDLE_RING.g + 0.3, IDLE_RING.b + 0.3, 0.6)

func _apply_hazard(hazard: Dictionary, t: float) -> void:
	if _plasma.empty() or String(hazard["id"]) != String(_plasma["id"]):
		return
	var state: String = RaceController.cyclic_hazard_state(hazard, t)
	var firing: bool = state == "fire"
	var period: float = float(hazard["period"])
	var warning: bool = not firing and \
		RaceController.cyclic_hazard_state(hazard, t + 0.35) == "fire"
	_plasma["core"].visible = firing
	_plasma["area"].monitoring = firing
	var fire_material: SpatialMaterial = _plasma["fire_material"]
	fire_material.emission_energy = 2.4 if firing else 0.0
	var warn_material: SpatialMaterial = _plasma["warn_material"]
	warn_material.emission_energy = 1.6 if warning else 0.12
	warn_material.albedo_color.a = 0.32 if warning else 0.08
	# Shell: parpadeo determinista por periodo (sólo presentación).
	if warning:
		var pulse: float = 0.85 + 0.15 * sin((t / max(period, 0.001)) * TAU * 4.0)
		warn_material.emission_energy *= pulse
	_plasma["shell"].visible = not firing

# Mueve la viga tenue y el marcador hacia el siguiente aro (o se ocultan al terminar).
# La viga se estira (CubeMesh en +Z) y se orienta con `align_y`-style sobre Z: se usa el
# helper del greybox para alinear +Y y se rota a Z.
func update_next(next_position: Vector3, from_position: Vector3) -> void:
	var delta: Vector3 = next_position - from_position
	_next_line.visible = true
	_next_line.global_transform = Transform(GreyboxScript.align_z(delta), from_position + delta * 0.5)
	_next_line_mesh.size = Vector3(0.12, 0.12, max(delta.length(), 0.01))
	_next_marker.visible = true
	_next_marker.global_transform.origin = next_position

func hide_next() -> void:
	_next_marker.visible = false
	_next_line.visible = false

# Pernos: la pista sólo expone los anclajes válidos. Sin `z_hint` elige el más cercano
# dentro de `max_range` (los usados por la cuerda la evalúan con la cámara).
func anchors() -> Array:
	var out: Array = []
	for anchor in get_tree().get_nodes_in_group("shipyard_bolt"):
		if anchor is Spatial:
			out.append((anchor as Spatial).global_transform.origin)
	return out

# Muestra un anillo en el perno que el crosshair tiene como objetivo (o lo oculta si no
# hay ninguno al alcance/alineado). Presentación pura; no altera el enganche.
func set_bolt_target(target: Dictionary) -> void:
	if _bolt_highlight == null:
		return
	if bool(target.get("hit", false)):
		_bolt_highlight.visible = true
		_bolt_highlight.global_transform.origin = target.get("anchor_position", Vector3.ZERO)
	else:
		_bolt_highlight.visible = false

func hide_bolt_target() -> void:
	if _bolt_highlight != null:
		_bolt_highlight.visible = false

func is_plasma_firing() -> bool:
	return not _plasma.empty() and _plasma["core"].visible
