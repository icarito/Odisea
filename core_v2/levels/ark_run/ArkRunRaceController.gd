extends Spatial
class_name ArkRunRaceController

# FD-324 F6 — cronometro determinista, reinicio instantaneo y fantasma del mejor
# intento desde replay. Presentacion pura: acumula delta de simulacion y poses;
# no toca fisica, no recarga la escena y no escribe .oys.
#
# FD-326 F0 — lista ORDENADA de aros (carreras del astillero). Extiende lo anterior:
# sin aros (`set_rings([])`) el comportamiento es el de siempre (cierre en Motor).
# Con aros, `observe_rings()` cierra la carrera al pasar el ultimo; `last_ring_index`
# es el respawn (ultimo aro alcanzado) y `respawn_requested` lo reproduce la escena.
# Tambien modela peligros ciclicos deterministas de la pista (funcion de t_sim).

const EPSILON := 1e-9

signal race_started()
signal race_finished(summary)
signal best_improved(summary)
signal restart_requested()
signal ghost_saved(trace)
signal ring_passed(index, ring)
signal rings_completed(summary)
signal respawn_requested(ring_index, position)
signal hazard_state_changed(hazard_id, state)

export(float) var engine_z_max := -940.0
export(float) var sample_interval := 0.1
export(float) var reference_time_sec := 0.0
export(float) var margin_threshold_pct := 25.0
export(bool) var build_ghost_visual := true

var t_run := 0.0
var running := false
var finished := false
var best_time_sec := INF
var last_time_sec := INF
var margin_pct := 0.0
var ghost_trace: Array = []
# FD-326: aros ordenados [{index, position, radius}] y progreso de la corrida actual.
var rings: Array = []
# Indice del ultimo aro alcanzado: -1 = todavía en el spawn (respawn al punto de salida).
var last_ring_index := -1
var respawn_count := 0
var _current_trace: Array = []
var _next_sample_time := 0.0
var _run_count := 0
var _last_hazard_states: Dictionary = {}
var _ghost_mesh: MeshInstance = null
var _ghost_material: SpatialMaterial = null

func start_run() -> void:
	if not running:
		_begin()

func _begin() -> void:
	t_run = 0.0
	running = true
	finished = false
	last_time_sec = INF
	_current_trace = []
	_next_sample_time = 0.0
	last_ring_index = -1
	respawn_count = 0
	_run_count += 1
	emit_signal("race_started")

# Avanza el cronometro, muestrea la pose y cierra si la posicion entra en Motor.
func tick(dt: float, pos: Vector3, basis: Basis = Basis.IDENTITY) -> Dictionary:
	if not running:
		return {"running": false, "t_run": t_run, "finished": finished}
	if dt > 0.0:
		t_run += dt
	if t_run + EPSILON >= _next_sample_time:
		_record_pose(t_run, pos, basis)
		_next_sample_time += max(sample_interval, 1e-3)
	if pos.z <= engine_z_max:
		return finish_run(basis)
	return {"running": true, "t_run": t_run, "finished": false}

func observe(pos: Vector3, basis: Basis = Basis.IDENTITY) -> Dictionary:
	if running and pos.z <= engine_z_max:
		return finish_run(basis)
	return {"running": running, "t_run": t_run, "finished": finished}

# Cierre por distancia al destino del Motor (centro de la placa 0), además del umbral z:
# el Motor es 100% alcanzable aunque el pilot no llegue a cruzar `engine_z_max`.
func observe_target(pos: Vector3, target: Vector3, radius: float,
		basis: Basis = Basis.IDENTITY) -> Dictionary:
	if running and pos.distance_to(target) <= max(radius, 0.0):
		return finish_run(basis)
	return {"running": running, "t_run": t_run, "finished": finished}

func finish_run(basis: Basis = Basis.IDENTITY) -> Dictionary:
	if not running:
		return _summary(false)
	last_time_sec = t_run
	running = false
	finished = true
	var improved := last_time_sec < best_time_sec
	if improved:
		best_time_sec = last_time_sec
		ghost_trace = _current_trace.duplicate(true)
		if build_ghost_visual:
			_ensure_ghost_visual()
	_update_margin()
	var summary := _summary(improved)
	if improved:
		emit_signal("best_improved", summary)
		emit_signal("ghost_saved", ghost_trace)
	emit_signal("race_finished", summary)
	return summary

# Apoyo para escenas que no cierran por z (carreras de aros): solo avanza y muestrea.
func advance(dt: float, pos: Vector3, basis: Basis = Basis.IDENTITY) -> Dictionary:
	if not running:
		return {"running": false, "t_run": t_run, "finished": finished}
	if dt > 0.0:
		t_run += dt
	if t_run + EPSILON >= _next_sample_time:
		_record_pose(t_run, pos, basis)
		_next_sample_time += max(sample_interval, 1e-3)
	return {"running": true, "t_run": t_run, "finished": false}

# --- FD-326: aros ordenados, respawn y peligros ciclicos ---

func set_rings(ring_list: Array) -> void:
	rings = ring_list.duplicate(true)

func has_finish_condition() -> bool:
	return not rings.empty()

# Primer aro pendiente de la lista; null si ya se completaron todos.
func next_ring():
	if last_ring_index + 1 < rings.size():
		return rings[last_ring_index + 1]
	return null

func next_ring_index() -> int:
	return int(clamp(last_ring_index + 1, 0, max(0, rings.size() - 1)))

# Avance con aros: acumula `dt` de simulacion, recorre en orden y cierra la carrera al
# pasar el ultimo. Los aros cruzados fuera de orden no cuentan (el atajo no saltea
# obligatorios). La escena llama esto una vez por tick con el dt fijo de fisica.
func observe_rings(pos: Vector3, basis: Basis = Basis.IDENTITY, dt: float = 0.0) -> Dictionary:
	advance(dt, pos, basis)
	if not running:
		return {"running": false, "t_run": t_run, "finished": finished}
	while last_ring_index + 1 < rings.size():
		var ring: Dictionary = rings[last_ring_index + 1]
		var center: Vector3 = ring.get("position", Vector3.ZERO)
		var radius: float = max(float(ring.get("radius", 6.0)), 0.001)
		if pos.distance_to(center) > radius:
			break
		last_ring_index += 1
		emit_signal("ring_passed", last_ring_index, ring)
	if last_ring_index >= rings.size() - 1:
		var summary: Dictionary = finish_run(basis)
		emit_signal("rings_completed", summary)
		return summary
	return {"running": true, "t_run": t_run, "finished": false}

# Posicion de respawn: ultimo aro alcanzado; antes del primero, el punto de salida.
func respawn_position(spawn: Vector3) -> Vector3:
	if last_ring_index < 0 or last_ring_index >= rings.size():
		return spawn
	var center: Vector3 = rings[last_ring_index].get("position", spawn)
	var radius: float = max(float(rings[last_ring_index].get("radius", 6.0)), 0.001)
	# Retoma en el borde del aro mirando hacia el siguiente: queda fuera del volumen de
	# paso (no vuelve a disparar el mismo aro) y con rumbo ya resuelto hacia adelante.
	var toward: Vector3 = Vector3.ZERO
	if last_ring_index + 1 < rings.size():
		toward = (rings[last_ring_index + 1].get("position", center) - center)
	if toward.length_squared() > EPSILON:
		return center + toward.normalized() * (radius + 1.0)
	return center

# Pide respawn instantaneo: el cronometro sigue corriendo (castigo = tiempo perdido).
# No rearma el cronometro ni toca el fantasma.
func request_respawn(spawn: Vector3) -> Dictionary:
	respawn_count += 1
	var target: Vector3 = respawn_position(spawn)
	emit_signal("respawn_requested", last_ring_index, target)
	return {"ring_index": last_ring_index, "position": target, "respawning": true}

# Estado de un peligro ciclico a tiempo `t`: [0,1) dentro del periodo, en el fuego si
# `u >= fire_fraction`. Determinista: solo funcion de t y del diccionario del peligro.
static func cyclic_hazard_state(hazard: Dictionary, t: float) -> String:
	var period: float = max(float(hazard.get("period", 4.0)), 0.001)
	var fire_fraction: float = clamp(float(hazard.get("fire_fraction", 0.5)), 0.0, 1.0)
	var phase: float = posmod(t + float(hazard.get("offset", 0.0)), period) / period
	return "fire" if phase >= 1.0 - fire_fraction else "vent"

# Lee todos los peligros ciclicos de la pista a `t` y avisa los cambios de estado.
func poll_hazards(hazard_list: Array, t: float) -> Dictionary:
	var states := {}
	for hazard in hazard_list:
		var id: String = String(hazard.get("id", ""))
		var state: String = cyclic_hazard_state(hazard, t)
		states[id] = state
		if _last_hazard_states.has(id) and String(_last_hazard_states[id]) != state:
			emit_signal("hazard_state_changed", id, state)
		_last_hazard_states[id] = state
	return states

# FD-326: reinicio total de una pista con aros (Backspace). Rearma cronómetro y aros;
# conserva mejor tiempo y fantasma como `restart_run`.
func reset_for_track() -> void:
	running = false
	finished = false
	t_run = 0.0
	last_time_sec = INF
	_current_trace = []
	_next_sample_time = 0.0
	_last_hazard_states = {}
	_begin()

# Reinicio instantaneo sin recargar la escena: conserva mejor tiempo y fantasma,
# pide reposicionar a Elias y rearma el cronometro en 0.
func restart_run() -> void:
	running = false
	finished = false
	t_run = 0.0
	last_time_sec = INF
	_current_trace = []
	_next_sample_time = 0.0
	emit_signal("restart_requested")
	_begin()

# --- Fantasma (replay del mejor intento) ---

func get_ghost_pose(t: float) -> Dictionary:
	if ghost_trace.empty():
		return {"available": false, "position": Vector3.ZERO, "basis": Basis.IDENTITY, "t": t}
	var first: Dictionary = ghost_trace[0]
	var last: Dictionary = ghost_trace[ghost_trace.size() - 1]
	if t <= float(first["t"]):
		return _pose_from(first, t)
	if t >= float(last["t"]):
		return _pose_from(last, t)
	for index in range(1, ghost_trace.size()):
		var next: Dictionary = ghost_trace[index]
		if float(next["t"]) < t:
			continue
		var prev: Dictionary = ghost_trace[index - 1]
		var span: float = float(next["t"]) - float(prev["t"])
		var f: float = 0.0 if span <= EPSILON else (t - float(prev["t"])) / span
		var pos: Vector3 = (prev["position"] as Vector3).linear_interpolate(next["position"], f)
		var basis: Basis = (prev["basis"] as Basis).slerp(next["basis"], f).orthonormalized()
		return {"available": true, "position": pos, "basis": basis, "t": t}
	return _pose_from(last, t)

func update_ghost_visual(t: float) -> bool:
	if ghost_trace.empty():
		_set_ghost_visible(false)
		return false
	_ensure_ghost_visual()
	var pose: Dictionary = get_ghost_pose(t)
	_ghost_mesh.global_transform = Transform(pose["basis"], pose["position"])
	_ghost_mesh.visible = true
	return true

func _pose_from(sample: Dictionary, t: float) -> Dictionary:
	return {"available": true, "position": sample["position"], "basis": sample["basis"], "t": t}

func _record_pose(time: float, pos: Vector3, basis: Basis) -> void:
	_current_trace.append({"t": time, "position": pos, "basis": basis.orthonormalized()})

func has_ghost_trace() -> bool:
	return not ghost_trace.empty()
func ghost_sample_count() -> int:
	return ghost_trace.size()
func has_ghost_visual() -> bool:
	return _ghost_mesh != null
func get_ghost_material() -> SpatialMaterial:
	return _ghost_material

func _ensure_ghost_visual() -> void:
	if _ghost_mesh != null:
		return
	_ghost_material = SpatialMaterial.new()
	_ghost_material.flags_unshaded = true
	_ghost_material.flags_transparent = true
	_ghost_material.albedo_color = Color(0.35, 0.95, 1.0, 0.32)
	_ghost_material.emission_enabled = true
	_ghost_material.emission = Color(0.2, 0.9, 1.0)
	_ghost_material.emission_energy = 1.1
	_ghost_mesh = MeshInstance.new()
	_ghost_mesh.name = "GhostVisual"
	var capsule := CapsuleMesh.new()
	capsule.radius = 0.35
	capsule.mid_height = 1.1
	capsule.material = _ghost_material
	_ghost_mesh.mesh = capsule
	_ghost_mesh.visible = false
	add_child(_ghost_mesh)

func _set_ghost_visible(value: bool) -> void:
	if _ghost_mesh != null:
		_ghost_mesh.visible = value

# --- Margen vs. autonavegador (decision #7) ---

func set_reference_time(seconds: float) -> void:
	reference_time_sec = seconds
	_update_margin()

func _update_margin() -> void:
	margin_pct = 0.0
	if reference_time_sec > 0.0 and best_time_sec < INF:
		margin_pct = 100.0 * (reference_time_sec - best_time_sec) / reference_time_sec

func meets_margin() -> bool:
	return margin_pct >= margin_threshold_pct

func _summary(improved: bool) -> Dictionary:
	return {"t_run": last_time_sec, "last_time_sec": last_time_sec, "best_time_sec": best_time_sec,
		"margin_pct": margin_pct, "improved": improved, "meets_margin": meets_margin(),
		"samples": ghost_trace.size(), "run_count": _run_count}
