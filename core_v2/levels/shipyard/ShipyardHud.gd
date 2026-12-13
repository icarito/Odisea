extends CanvasLayer

# FD-326 F0 — HUD mínimo del Astillero (greybox). Timer, récord, aro N/10, estado del
# peligro y Δv. Presentación pura: lee `ArkRunRaceController`; no toca gameplay.
# F2 reemplaza esto con el HUD de carreras (top bar y resultados). No comparte archivos
# con el HUD de Ark Run (F1).

const FONT_DATA := preload("res://assets/fonts/Ac437_OlivettiThin_8x16.ttf")

var _timer: Label = null
var _rings: Label = null
var _status: Label = null
var _hints: Label = null
var _hints_time := 0.0
var _hints_active := true

func _ready() -> void:
	layer = 10
	var column := VBoxContainer.new()
	column.name = "Column"
	column.rect_min_size = Vector2(260, 0)
	column.add_constant_override("separation", 4)
	column.margin_left = 20
	column.margin_top = 18
	add_child(column)
	_timer = _make_label(column, "Timer", 26)
	_rings = _make_label(column, "Rings", 20)
	_status = _make_label(column, "Status", 18)
	# Glifos mínimos de control (sin frases), mapeo ZeroG original. Se ocultan al primer
	# movimiento o a los ~6 s.
	_hints = Label.new()
	_hints.name = "Hints"
	var font := DynamicFont.new()
	font.font_data = FONT_DATA
	font.size = 18
	_hints.add_font_override("font", font)
	_hints.add_color_override("font_color", Color(0.7, 0.85, 0.95, 0.9))
	_hints.add_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	# Sin punto suelto al final; texto limpio.
	_hints.text = "WASD · Mouse · J/K · Space/Ctrl · E"
	# Anclado ABAJO-IZQUIERDA por anchors (sigue el alto real del viewport al redimensionar,
	# no un margin_top calculado una sola vez).
	_hints.anchor_left = 0.0
	_hints.anchor_right = 0.0
	_hints.anchor_top = 1.0
	_hints.anchor_bottom = 1.0
	_hints.margin_left = 20
	_hints.margin_right = 1200
	_hints.margin_top = -50
	_hints.margin_bottom = -24
	add_child(_hints)

func _make_label(parent: Control, node_name: String, size: int) -> Label:
	var label := Label.new()
	label.name = node_name
	var font := DynamicFont.new()
	font.font_data = FONT_DATA
	font.size = size
	label.add_font_override("font", font)
	label.add_color_override("font_color", Color(0.82, 0.95, 1.0))
	label.add_color_override("font_shadow_color", Color(0, 0, 0, 0.7))
	label.add_constant_override("shadow_offset_x", 2)
	label.add_constant_override("shadow_offset_y", 2)
	parent.add_child(label)
	return label

# `data`: {race, ring_index, ring_total, hazard_state, dv_ratio, finished}
func refresh(data: Dictionary) -> void:
	var race = data.get("race")
	var running: bool = race != null and bool(race.running)
	var t: float = float(race.t_run) if race != null else 0.0
	var best: float = float(race.best_time_sec) if race != null else INF
	var text := "%.1f s" % t
	if not running:
		text = "META" if bool(data.get("finished", false)) else "LISTO"
	if best < INF:
		text += "   ·  récord %.1f s" % best
	_timer.text = text
	var ring_total: int = int(data.get("ring_total", 0))
	if bool(data.get("finished", false)):
		_rings.text = "META  ·  %d aros" % ring_total
	elif int(data.get("ring_index", 0)) <= 0:
		_rings.text = "A la salida  ·  ARO 1 / %d" % ring_total
	else:
		_rings.text = "ARO %d / %d" % [int(data.get("ring_index", 0)), ring_total]
	# Lenguaje de peligro (shipyard-race.md §3): vent = ámbar, fire = rojo. El aviso ámbar
	# previo al fuego lo da el propio plasma (shell pulsante) en el mundo; el HUD refleja
	# el estado real del ciclo.
	var firing: bool = String(data.get("hazard_state", "vent")) == "fire"
	# Sin turbo/Δv en la pista (vuelo ZeroG original): sólo el estado del plasma.
	_status.text = "PLASMA: %s" % ["ROJO" if firing else "ámbar"]
	_status.add_color_override("font_color",
		Color(1.0, 0.35, 0.2) if firing else Color(1.0, 0.68, 0.2))

# Pista de controles: visible al entrar, se apaga al primer movimiento (`moved`) o tras
# ~6 s. Sin frases, sólo los glifos (regla "poco texto").
func tick_hints(dt: float, moved: bool) -> void:
	if not _hints_active:
		return
	_hints_time += max(dt, 0.0)
	if moved or _hints_time > 6.0:
		_hints_active = false
		if _hints != null:
			_hints.visible = false
