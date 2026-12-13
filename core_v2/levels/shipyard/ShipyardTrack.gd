extends Reference
class_name ShipyardTrack

# FD-326 F0 — formato de pista del Astillero orbital (`.operator-shared/specs/
# shipyard-race.md`). JSON puro y determinista: sin nodos, sin tiempo de pared.
# Lo consume `ShipyardRingCourse` para la presentación 3D y los tests para el
# contrato del formato.

const SCHEMA_VERSION := 1
const DEFAULT_RING_RADIUS := 6.0
# Quinteto de arrays si el JSON describe un peligro sin `axis` ni `frame`.
const IDENTITY_FRAME := [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0]

# FD-326 F2 — catálogo de las 5 pistas del Astillero (una por slot de la selección de
# pistas). F0 solo entregó la 1; las demás quedan como placeholders bloqueados hasta F4.
# El loader es generalizado: agregar una pista = dejar su JSON en `tracks/` y quitar
# `available`/`locked` del slot (o poner la ruta). Las pistas bloqueadas no se cargan.
const TRACKS_DIR := "res://core_v2/levels/shipyard/tracks"
const TRACK_01_PATH := TRACKS_DIR + "/track_01_andamio.json"
# Contrato de legibilidad de medallas (§2): sin medalla por debajo de bronce.
const MEDAL_ORDER := ["bronze", "silver", "gold"]
const MEDAL_NONE := "none"

# Slots de la selección de pistas. `path` es el JSON de la pista; `title`/`subtitle` se
# muestran aunque el JSON todavía no exista (placeholder bloqueado).
const TRACK_SLOTS := [
	{"slot": 1, "path": TRACK_01_PATH, "title": "Andamio", "subtitle": "Pernos de amarre", "locked": false},
	{"slot": 2, "path": "", "title": "Anillo habitacional", "subtitle": "Próximamente", "locked": true},
	{"slot": 3, "path": "", "title": "Banco de motores", "subtitle": "Próximamente", "locked": true},
	{"slot": 4, "path": "", "title": "Exterior del casco", "subtitle": "Próximamente", "locked": true},
	{"slot": 5, "path": "", "title": "Dique de fuga", "subtitle": "Próximamente", "locked": true},
]

static func _v3(value, fallback: Vector3) -> Vector3:
	if typeof(value) != TYPE_ARRAY or (value as Array).size() < 3:
		return fallback
	return Vector3(float(value[0]), float(value[1]), float(value[2]))

# Lee y valida una pista. Devuelve {ok, errors, track}. `track` siempre trae las claves
# aun con errores (lo mejor posible) para que el greybox cargue y el error se vea.
static func parse(text: String) -> Dictionary:
	var json := JSON.parse(text)
	if json.error != OK:
		return {"ok": false, "errors": ["JSON inválido: %s" % json.error_string], "track": _empty()}
	var data = json.result
	if typeof(data) != TYPE_DICTIONARY:
		return {"ok": false, "errors": ["La pista debe ser un objeto JSON"], "track": _empty()}
	return from_dictionary(data)

static func load_file(path: String) -> Dictionary:
	var file := File.new()
	if file.open(path, File.READ) != OK:
		return {"ok": false, "errors": ["No se pudo abrir %s" % path], "track": _empty()}
	var text: String = file.get_as_text()
	file.close()
	var result: Dictionary = parse(text)
	result["path"] = path
	return result

static func from_dictionary(data: Dictionary) -> Dictionary:
	var errors: Array = []
	if int(data.get("schema_version", -1)) != SCHEMA_VERSION:
		errors.append("schema_version distinto de %d" % SCHEMA_VERSION)

	var track := _empty()
	track["id"] = String(data.get("id", ""))
	track["title"] = String(data.get("title", ""))
	track["zone"] = String(data.get("zone", ""))
	track["length_m"] = float(data.get("length_m", 0.0))
	track["gravity_mode"] = String(data.get("gravity_mode", "SPIN_REAL"))
	track["player_up"] = _v3(data.get("player_up"), Vector3.UP).normalized()
	track["spawn"] = _read_spawn(data.get("spawn"), errors)
	track["rings"] = _read_rings(data.get("rings"), errors)
	track["routes"] = _read_routes(data.get("routes"), errors)
	track["hazards"] = _read_hazards(data.get("hazards"), errors)
	track["medals"] = _read_medals(data.get("medals"), errors)
	if track["id"] == "":
		errors.append("falta `id`")
	if track["rings"].size() < 2:
		errors.append("una pista necesita al menos 2 aros")
	if errors.empty():
		_audit_route_coverage(track, errors)
	return {"ok": errors.empty(), "errors": errors, "track": track}

static func _empty() -> Dictionary:
	return {"id": "", "title": "", "zone": "", "length_m": 0.0, "gravity_mode": "SPIN_REAL",
		"player_up": Vector3.UP, "spawn": {}, "rings": [], "routes": [], "hazards": [], "medals": {}}

static func _read_spawn(value, errors: Array) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		errors.append("falta `spawn`")
		return {"position": Vector3.ZERO, "forward": Vector3(0, 0, -1)}
	return {
		"position": _v3(value.get("position"), Vector3.ZERO),
		"forward": _v3(value.get("forward"), Vector3(0, 0, -1)).normalized(),
	}

static func _read_rings(value, errors: Array) -> Array:
	if typeof(value) != TYPE_ARRAY:
		errors.append("falta `rings`")
		return []
	var rings: Array = []
	for entry in value:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var index: int = int(entry.get("index", -1))
		if index != rings.size() + 1:
			errors.append("aros fuera de orden: se esperaba %d y llegó %d" % [rings.size() + 1, index])
		rings.append({
			"index": index,
			"position": _v3(entry.get("position"), Vector3.ZERO),
			"radius": float(entry.get("radius", DEFAULT_RING_RADIUS)),
			"forward": _v3(entry.get("forward"), Vector3(0, 0, -1)).normalized(),
			"route": String(entry.get("route", "main")),
		})
	return rings

static func _read_routes(value, errors: Array) -> Array:
	if typeof(value) != TYPE_ARRAY:
		errors.append("falta `routes`")
		return []
	var routes: Array = []
	for entry in value:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var waypoints: Array = []
		for point in entry.get("waypoints", []):
			waypoints.append(_v3(point, Vector3.ZERO))
		routes.append({"id": String(entry.get("id", "")), "kind": String(entry.get("kind", "main")),
			"waypoints": waypoints})
	return routes

static func _read_hazards(value, errors: Array) -> Array:
	if typeof(value) != TYPE_ARRAY:
		return []
	var hazards: Array = []
	for entry in value:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var kind: String = String(entry.get("type", ""))
		var hazard := {
			"id": String(entry.get("id", "")),
			"type": kind,
			"center": _v3(entry.get("center"), Vector3.ZERO),
			"radius": float(entry.get("radius", 2.0)),
		}
		if kind == "cyclic":
			hazard["period"] = max(float(entry.get("period", 4.0)), 0.001)
			hazard["fire_fraction"] = clamp(float(entry.get("fire_fraction", 0.5)), 0.0, 1.0)
			hazard["offset"] = float(entry.get("offset", 0.0))
		else:
			errors.append("tipo de peligro desconocido: '%s'" % kind)
		hazards.append(hazard)
	return hazards

static func _read_medals(value, errors: Array = []) -> Dictionary:
	if typeof(value) != TYPE_DICTIONARY:
		if errors != null:
			errors.append("falta `medals`")
		return {}
	var medals := {}
	for key in MEDAL_ORDER:
		if not value.has(key):
			if errors != null:
				errors.append("medalla `%s` faltante" % key)
			continue
		var seconds := float(value[key])
		if seconds <= 0.0:
			if errors != null:
				errors.append("medalla `%s` inválida (debe ser > 0 s)" % key)
			continue
		medals[String(key)] = seconds
	return medals

# El atajo nunca saltea un aro obligatorio: toda ruta arranca junto al aro 1 (el spawn
# puede estar unos metros antes del primer aro) y el atajo CRUZA el plano de cada aro
# intermedio dentro del aro (cruzar el plano no basta: hay que pasar por el aro).
static func _audit_route_coverage(track: Dictionary, errors: Array) -> void:
	var routes: Array = track["routes"]
	var shortcut: Dictionary = {}
	for route in routes:
		if String(route["kind"]) == "shortcut":
			shortcut = route
		elif not shortcut.empty():
			errors.append("una sola ruta de atajo por pista")
	for i in range(routes.size()):
		var waypoints: Array = routes[i]["waypoints"]
		if waypoints.empty():
			errors.append("ruta '%s' sin waypoints" % String(routes[i]["id"]))
			continue
		if not _starts_near_ring(waypoints[0], track["rings"]):
			errors.append("ruta '%s' no arranca junto al aro 1" % String(routes[i]["id"]))
	if shortcut.empty():
		return
	for ring in track["rings"]:
		if not passes_ring(shortcut["waypoints"], ring):
			errors.append("el atajo saltea el aro %d" % int(ring["index"]))

# La salida de una ruta está más cerca del aro 1 que de cualquier aro posterior.
static func _starts_near_ring(start: Vector3, rings: Array) -> bool:
	if rings.size() < 2:
		return true
	var to_first: float = start.distance_to(rings[0]["position"])
	for i in range(1, rings.size()):
		if start.distance_to(rings[i]["position"]) < to_first:
			return false
	return true

static func _distance_to_polyline(point: Vector3, points: Array) -> float:
	var best := INF
	for i in range(points.size()):
		var a: Vector3 = points[i]
		if i == points.size() - 1:
			best = min(best, point.distance_to(a))
			continue
		var b: Vector3 = points[i + 1]
		best = min(best, point.distance_to(_closest_on_segment(point, a, b)))
	return best

# ¿La polilínea atraviesa el aro? Algún segmento cruza el plano del aro y el punto de
# cruce cae dentro del disco (radio del aro).
static func passes_ring(points: Array, ring: Dictionary) -> bool:
	var center: Vector3 = ring["position"]
	var normal: Vector3 = (ring["forward"] as Vector3).normalized()
	var radius: float = float(ring.get("radius", DEFAULT_RING_RADIUS))
	for i in range(points.size() - 1):
		var a: Vector3 = points[i]
		var b: Vector3 = points[i + 1]
		var da: float = (a - center).dot(normal)
		var db: float = (b - center).dot(normal)
		if (da > 0.0) == (db > 0.0) and abs(da) > 1e-6 and abs(db) > 1e-6:
			continue
		var span: float = da - db
		var t: float = 0.0 if abs(span) < 1e-9 else clamp(da / span, 0.0, 1.0)
		var crossing: Vector3 = a + (b - a) * t
		if (crossing - center).length() <= radius:
			return true
	return false

static func _closest_on_segment(point: Vector3, a: Vector3, b: Vector3) -> Vector3:
	var ab: Vector3 = b - a
	var len2: float = ab.length_squared()
	if len2 < 1e-9:
		return a
	var t: float = clamp((point - a).dot(ab) / len2, 0.0, 1.0)
	return a + ab * t

# --- Consultas para la escena y los tests ---

static func ring_count(track: Dictionary) -> int:
	return track["rings"].size()

# Categorias de medalla que el JSON trae (sobre las que se calibrará en F4).
static func medal_keys(track: Dictionary) -> Array:
	var keys: Array = track["medals"].keys()
	keys.sort()
	return keys

static func hazard_ids(track: Dictionary) -> Array:
	var ids: Array = []
	for hazard in track["hazards"]:
		ids.append(String(hazard["id"]))
	return ids

# --- FD-326 F2: catálogo de pistas (selección de pistas) ---

# Slots de la selección: copia defensiva del catálogo con `playable` resuelto (el JSON
# existe en disco y el slot no está bloqueado). Así las pistas 2..5 quedan de placeholder
# y la 1 jugable sin tocar la UI al entrar una pista nueva en F4.
static func catalog() -> Array:
	var slots: Array = []
	for entry in TRACK_SLOTS:
		var path: String = String(entry.get("path", ""))
		var locked: bool = bool(entry.get("locked", false))
		# Las pistas son JSON (no un `.tres`): `ResourceLoader.exists` da false para datos,
		# así que la existencia real se chequea en disco.
		var playable: bool = (not locked) and path != "" and File.new().file_exists(path)
		slots.append({
			"slot": int(entry.get("slot", 0)),
			"path": path,
			"title": String(entry.get("title", "")),
			"subtitle": String(entry.get("subtitle", "")),
			"locked": locked,
			"playable": playable,
		})
	return slots

# La primera pista jugable del catálogo (pista 1 en F2); "" si ninguna carga.
static func first_playable_path() -> String:
	for slot in catalog():
		if bool(slot["playable"]):
			return String(slot["path"])
	return ""

# La pista con ese path (para título/medallas desde la selección y los resultados), o {}.
static func find_slot_by_path(path: String) -> Dictionary:
	for slot in catalog():
		if String(slot["path"]) == path:
			return slot
	return {}

# --- FD-326 F2: medallas por tiempo (bronce/plata/oro, provisionales de F0) ---

# Umbral de medalla para una categoría; INF si la pista no la trae (nunca se gana).
static func medal_threshold(track: Dictionary, key: String) -> float:
	var medals: Dictionary = track.get("medals", {})
	if medals.has(key):
		return float(medals[key])
	return INF

# Medalla de un tiempo: la mejor cuya marca el tiempo alcanza (`.tres` más rápida primero).
# Sin tiempo o sin alcanzar bronce devuelve MEDAL_NONE. Determinista: solo comparaciones.
static func classify_medal(track: Dictionary, time_sec: float) -> String:
	if time_sec <= 0.0 or time_sec >= INF:
		return MEDAL_NONE
	var best := MEDAL_NONE
	for key in MEDAL_ORDER:
		var threshold: float = medal_threshold(track, key)
		if time_sec <= threshold:
			best = String(key)
	return best

# Rango ordinal de una medalla para comparar (0 = sin medalla, 1 = bronce, 2 = plata,
# 3 = oro). Sirve al desbloqueo de trajes: "plata u oro en la pista 1", etc.
static func medal_rank(key: String) -> int:
	return MEDAL_ORDER.find(key) + 1

static func medal_display_name(key: String) -> String:
	match key:
		"bronze":
			return "Bronce"
		"silver":
			return "Plata"
		"gold":
			return "Oro"
		_:
			return "Sin medalla"
