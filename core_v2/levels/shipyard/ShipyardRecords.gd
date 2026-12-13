extends Reference
class_name ShipyardRecords

# FD-326 F2 — récords locales del Astillero: por pista guarda el mejor tiempo, la medalla
# que ese tiempo otorga y el fantasma (traza del mejor intento), más el último traje
# elegido. Persiste en `user://` como JSON versionado.
#
# Contrato:
#  - Determinista: leer/escribir no usa tiempo de pared ni azar; el fantasma es la traza
#    muestreada por `ArkRunRaceController` (posiciones+bases a t fijos).
#  - Versionado: `schema_version` distinto se descarta (se vuelve a empezar) en vez de
#    migrar mal. Un archivo corrupto se ignora (se trata como vacío) sin romper el juego.
#  - Testeable: la ruta del archivo es parametrizable (`path`), así los tests usan un
#    archivo temporal y no ensucian el `user://` real.

const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")

const SCHEMA_VERSION := 1
const DEFAULT_PATH := "user://shipyard_records.json"
const DEFAULT_SUIT := "standard"
# Tope de muestras del fantasma que se persiste: una vuelta de ~60 s a 0.1 s de muestreo
# son ~600; guardamos de sobra sin inflar el archivo.
const MAX_GHOST_SAMPLES := 4000

var path: String = DEFAULT_PATH
var _data: Dictionary = {}

func _init(records_path: String = DEFAULT_PATH) -> void:
	path = records_path
	load_from_disk()

# --- Carga / guardado (versionado) ---

func load_from_disk() -> bool:
	_data = _empty()
	var file := File.new()
	if not file.file_exists(path):
		return false
	if file.open(path, File.READ) != OK:
		return false
	var text := file.get_as_text()
	file.close()
	var parsed := JSON.parse(text)
	if parsed.error != OK or typeof(parsed.result) != TYPE_DICTIONARY:
		return false
	var raw: Dictionary = parsed.result
	if int(raw.get("schema_version", -1)) != SCHEMA_VERSION:
		return false # Versión ajena o vieja: se ignora y se rearma al guardar.
	_data["last_suit"] = _sanitize_suit(String(raw.get("last_suit", DEFAULT_SUIT)))
	var tracks = raw.get("tracks", {})
	if typeof(tracks) == TYPE_DICTIONARY:
		for track_id in tracks.keys():
			var entry = tracks[track_id]
			if typeof(entry) != TYPE_DICTIONARY:
				continue
			# Una entrada con time_sec inválido/INF/≤0 está corrupta: se descarta ESA entrada
			# (no se guarda como récord fantasma) sin perder el resto de las pistas del archivo.
			var raw_time = entry.get("time_sec", INF)
			var raw_type: int = typeof(raw_time)
			if raw_type != TYPE_REAL and raw_type != TYPE_INT:
				continue
			var time_sec := float(raw_time)
			# ≤0, INF/NaN: entrada corrupta, se descarta sin afectar al resto del archivo.
			if time_sec <= 0.0 or time_sec >= INF or time_sec != time_sec:
				continue
			_data["tracks"][String(track_id)] = _sanitize_entry(entry)
	return true

func save_to_disk() -> bool:
	var file := File.new()
	if file.open(path, File.WRITE) != OK:
		return false
	file.store_string(JSON.print(_data, "  "))
	file.close()
	return true

func clear() -> void:
	_data = _empty()

# --- Consultas ---

func get_best(track_id: String) -> Dictionary:
	var tracks: Dictionary = _data["tracks"]
	if not tracks.has(track_id):
		return {"time_sec": INF, "medal": TrackScript.MEDAL_NONE, "suit": "", "ghost": []}
	return (tracks[track_id] as Dictionary).duplicate(true)

func best_time(track_id: String) -> float:
	return float(get_best(track_id)["time_sec"])

func best_medal(track_id: String) -> String:
	return String(get_best(track_id)["medal"])

func best_suit(track_id: String) -> String:
	return String(get_best(track_id)["suit"])

func best_ghost(track_id: String) -> Array:
	return (get_best(track_id)["ghost"] as Array).duplicate(true)

func has_record(track_id: String) -> bool:
	return (_data["tracks"] as Dictionary).has(track_id)

func last_suit() -> String:
	return String(_data["last_suit"])

func set_last_suit(suit_id: String) -> void:
	_data["last_suit"] = _sanitize_suit(suit_id)

# La mejor medalla (mayor rango) sobre todas las pistas: base del desbloqueo global de
# trajes. Devuelve TrackScript.MEDAL_NONE si no hay ninguna.
func best_medal_any() -> String:
	var best := TrackScript.MEDAL_NONE
	for track_id in (_data["tracks"] as Dictionary).keys():
		var medal := String((_data["tracks"][track_id] as Dictionary).get("medal", TrackScript.MEDAL_NONE))
		if TrackScript.medal_rank(medal) > TrackScript.medal_rank(best):
			best = medal
	return best

# --- Registro de una corrida ---

# Registra una corrida si mejora el récord de la pista. `ghost` es la traza del mejor
# intento (lista de {t, position, basis}); `suit_id` queda grabado con el récord (y como
# último traje usado). Devuelve {improved, previous_time, time_sec, medal, record}.
# No escribe disco: el llamador decide cuándo `save_to_disk()`.
func submit_run(track: Dictionary, time_sec: float, ghost: Array, suit_id: String) -> Dictionary:
	var track_id := String(track.get("id", ""))
	_data["last_suit"] = _sanitize_suit(suit_id)
	if track_id == "" or time_sec <= 0.0 or time_sec >= INF:
		return {"improved": false, "previous_time": INF, "time_sec": time_sec,
			"medal": TrackScript.MEDAL_NONE, "record": false}
	var medal := TrackScript.classify_medal(track, time_sec)
	var previous := best_time(track_id)
	# Sin récord previo, `previous` es INF y `time_sec < INF` ⇒ improved=true (rama única).
	var improved := time_sec < previous
	if improved:
		_data["tracks"][track_id] = {
			"time_sec": time_sec,
			"medal": medal,
			"suit": _sanitize_suit(suit_id),
			"ghost": _sanitize_ghost(ghost),
		}
	return {"improved": improved, "previous_time": previous, "time_sec": time_sec,
		"medal": medal, "record": improved}

# --- Solo serialización determinista (para comparar archivos en tests/telemetría) ---

func to_dictionary() -> Dictionary:
	return _data.duplicate(true)

func to_json() -> String:
	return JSON.print(_data, "  ")

# --- Internos ---

func _empty() -> Dictionary:
	return {"schema_version": SCHEMA_VERSION, "last_suit": DEFAULT_SUIT, "tracks": {}}

func _sanitize_suit(suit_id: String) -> String:
	return suit_id if suit_id != "" else DEFAULT_SUIT

func _sanitize_entry(entry: Dictionary) -> Dictionary:
	var time_sec := float(entry.get("time_sec", INF))
	var medal := String(entry.get("medal", TrackScript.MEDAL_NONE))
	if TrackScript.medal_rank(medal) <= 0:
		medal = TrackScript.MEDAL_NONE
	return {
		"time_sec": time_sec,
		"medal": medal,
		"suit": _sanitize_suit(String(entry.get("suit", DEFAULT_SUIT))),
		"ghost": _coerce_stored_ghost(entry.get("ghost", [])),
	}

# En disco el fantasma ya viaja serializado (`[[t,[p],[m]]...]`). Al leerlo no se
# re-sanitiza por el camino Dictionary (eso descartaría todo): se valida su forma y se
# copia tal cual; sólo se normaliza si viniera como traza "viva" (lista de Dictionary).
func _coerce_stored_ghost(ghost) -> Array:
	if typeof(ghost) != TYPE_ARRAY:
		return []
	var out: Array = []
	var count: int = min((ghost as Array).size(), MAX_GHOST_SAMPLES)
	for i in range(count):
		var sample = ghost[i]
		if typeof(sample) == TYPE_DICTIONARY:
			# Traza no serializada (p. ej. un fixture): se normaliza como al grabar.
			var normalized: Array = _sanitize_ghost([sample])
			if not normalized.empty():
				out.append(normalized[0])
			continue
		if typeof(sample) != TYPE_ARRAY:
			continue
		var row: Array = sample
		if row.size() < 3 or typeof(row[1]) != TYPE_ARRAY or typeof(row[2]) != TYPE_ARRAY:
			continue
		if (row[1] as Array).size() < 3 or (row[2] as Array).size() < 9:
			continue
		out.append(row)
	return out

# La traza viaja como pares [t, [px,py,pz], [bx.R, ... 9 flotantes]] para un JSON estricto
# y estable (sin depender de cómo serialice el motor un Vector3/Basis).
func _sanitize_ghost(ghost) -> Array:
	if typeof(ghost) != TYPE_ARRAY:
		return []
	var out: Array = []
	var count: int = min((ghost as Array).size(), MAX_GHOST_SAMPLES)
	for i in range(count):
		var sample = ghost[i]
		if typeof(sample) != TYPE_DICTIONARY:
			continue
		var pos = sample.get("position", Vector3.ZERO)
		var basis = sample.get("basis", Basis.IDENTITY)
		if typeof(pos) != TYPE_VECTOR3 or typeof(basis) != TYPE_BASIS:
			continue
		out.append([float(sample.get("t", 0.0)), _vec_to_array(pos), _basis_to_array(basis)])
	return out

func _vec_to_array(v: Vector3) -> Array:
	return [v.x, v.y, v.z]

func _basis_to_array(b: Basis) -> Array:
	return [b.x.x, b.x.y, b.x.z, b.y.x, b.y.y, b.y.z, b.z.x, b.z.y, b.z.z]

# Reconstruye la traza de un récord a la forma que consume `ArkRunRaceController`
# (lista de {t, position, basis}). Una traza vacía devuelve [].
static func ghost_to_samples(stored: Array) -> Array:
	var out: Array = []
	for sample in stored:
		if typeof(sample) != TYPE_ARRAY or (sample as Array).size() < 3:
			continue
		var t := float(sample[0])
		var p = sample[1]
		var m = sample[2]
		if typeof(p) != TYPE_ARRAY or (p as Array).size() < 3:
			continue
		if typeof(m) != TYPE_ARRAY or (m as Array).size() < 9:
			continue
		var position := Vector3(float(p[0]), float(p[1]), float(p[2]))
		# Basis por columnas (misma convención que Basis.x/y/z).
		var basis := Basis(
			Vector3(float(m[0]), float(m[1]), float(m[2])),
			Vector3(float(m[3]), float(m[4]), float(m[5])),
			Vector3(float(m[6]), float(m[7]), float(m[8]))).orthonormalized()
		out.append({"t": t, "position": position, "basis": basis})
	return out
