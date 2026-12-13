extends Resource
class_name ShipyardSuit

# FD-326 F2 — trajes del Astillero. Cada traje es un estilo de juego, NO una mejora
# estricta: cambia sólo perillas que ya existen (cuerda, propulsor, control aéreo y
# empuje/masa recibido), con compensaciones para que ninguno domine. Los valores viven
# en un `.tres` por traje para balancear sin tocar código.
#
# Perillas aplicadas por `ShipyardRace`:
#  - rope_max_len / rope_reel_speed / rope_reel_accel  → cuerda (SpinRopeInputV2/SwingV2)
#  - thruster_dv_max                                   → Δv total del propulsor (SpinRealPhysicsV2)
#  - air_control                                       → escala de la Δv por tick (respuesta del propulsor)
#  - push_received                                     → cuánto lo empujan viento/barridos (add_spin_external_accel)
#  - mass                                              → masa conceptual (contrapeso del empuje recibido)

export(String) var id := "standard"
export(String) var display_name := "Estándar"
export(String) var description := "Equilibrado. La referencia de todos los trajes."
# Cuerda.
export(float) var rope_max_len := 70.0
export(float) var rope_reel_speed := 36.0
export(float) var rope_reel_accel := 55.0
# Propulsor.
export(float) var thruster_dv_max := 18.0
export(float) var air_control := 1.0
# Empuje recibido (viento/barridos) y masa conceptual. push_received < 1 = resiste más.
export(float) var push_received := 1.0
export(float) var mass := 1.0
# Desbloqueo: medalla mínima global (la mejor medalla obtenida en cualquier pista). El
# primer traje (estándar) está disponible desde el inicio (rank 0 = sin requisito).
export(String) var unlock_medal := "none"

# Catálogo de trajes (orden de la UI). La escena los carga desde sus `.tres`.
const SUITS_DIR := "res://core_v2/levels/shipyard/suits"
const SUIT_PATHS := {
	"standard": SUITS_DIR + "/suit_standard.tres",
	"agile": SUITS_DIR + "/suit_agile.tres",
	"heavy": SUITS_DIR + "/suit_heavy.tres",
	"engineer": SUITS_DIR + "/suit_engineer.tres",
}
const SUIT_ORDER := ["standard", "agile", "heavy", "engineer"]
const DEFAULT_SUIT := "standard"

static func load_suit(suit_id: String) -> ShipyardSuit:
	var path: String = String(SUIT_PATHS.get(suit_id, ""))
	if path == "":
		path = String(SUIT_PATHS[DEFAULT_SUIT])
	return load(path) as ShipyardSuit

static func load_all() -> Array:
	var suits: Array = []
	for suit_id in SUIT_ORDER:
		var suit := load_suit(suit_id)
		if suit != null:
			suits.append(suit)
	return suits

# La medalla obtenida (`best_medal`) alcanza el requisito del traje (`unlock_medal`).
static func is_unlocked_with(suit: ShipyardSuit, best_medal: String) -> bool:
	if suit == null:
		return false
	var TrackScript = load("res://core_v2/levels/shipyard/ShipyardTrack.gd")
	var required: int = TrackScript.medal_rank(suit.unlock_medal)
	return TrackScript.medal_rank(best_medal) >= required
