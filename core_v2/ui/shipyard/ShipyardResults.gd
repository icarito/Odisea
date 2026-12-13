extends CanvasLayer

# FD-326 F2 — pantalla de resultados de una corrida del Astillero. Overlay sobre la pista
# (no cambia de escena: no hay corte). Muestra tiempo, medalla y récord con narrativa
# mínima; ofrece reintentar, siguiente pista (si existe) y menú. Títulos en SixtyFour.
# Presentación pura: la escena conecta las señales a la lógica de carrera.

signal retry_pressed()
signal next_pressed()
signal menu_pressed()

const HEADING_FONT := preload("res://assets/fonts/SixtyFour_Regular_32.tres")
const BODY_FONT := preload("res://assets/fonts/SixtyFour_Regular_20.tres")

const ACCENT := Color(0.35, 0.95, 1.0)
const DIM := Color(0.6, 0.66, 0.74)
const MEDAL_COLORS := {
	"gold": Color(1.0, 0.82, 0.28),
	"silver": Color(0.78, 0.82, 0.88),
	"bronze": Color(0.82, 0.55, 0.32),
	"none": Color(0.55, 0.6, 0.66),
}

var _panel: PanelContainer = null
var _time_label: Label = null
var _medal_label: Label = null
var _record_label: Label = null
var _narrative: Label = null
var _next_button: Button = null
var _has_next := false

func _ready() -> void:
	layer = 20
	visible = false
	var anchor := Control.new()
	anchor.name = "Anchor"
	anchor.anchor_right = 1.0
	anchor.anchor_bottom = 1.0
	anchor.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(anchor)

	_panel = PanelContainer.new()
	_panel.name = "Panel"
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.margin_left = -260
	_panel.margin_right = 260
	_panel.margin_top = -170
	_panel.margin_bottom = 170
	anchor.add_child(_panel)

	var column := VBoxContainer.new()
	column.add_constant_override("separation", 12)
	_panel.add_child(column)
	column.add_child(_label("RESULTADO", HEADING_FONT, ACCENT))
	_time_label = _label("", HEADING_FONT, Color(0.92, 0.96, 1.0))
	column.add_child(_time_label)
	_medal_label = _label("", BODY_FONT, ACCENT)
	column.add_child(_medal_label)
	_record_label = _label("", BODY_FONT, DIM)
	column.add_child(_record_label)
	_narrative = _label("", BODY_FONT, DIM)
	_narrative.autowrap = true
	_narrative.rect_min_size = Vector2(500, 0)
	column.add_child(_narrative)
	var actions := HBoxContainer.new()
	actions.add_constant_override("separation", 14)
	column.add_child(actions)
	actions.add_child(_action("REINTENTAR", "_on_retry"))
	_next_button = _action("SIGUIENTE", "_on_next")
	actions.add_child(_next_button)
	actions.add_child(_action("MENÚ", "_on_menu"))

func _label(text: String, font: Font, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_font_override("font", font)
	label.add_color_override("font_color", color)
	return label

func _action(text: String, method: String) -> Button:
	var button := Button.new()
	button.text = text
	button.rect_min_size = Vector2(150, 44)
	button.connect("pressed", self, method)
	return button

# `summary` viene de `ShipyardRace._on_race_finished`: {time_sec, medal, medal_name,
# previous_time, improved, record, suit_id, track_id, track_title}. `has_next` indica si
# existe otra pista jugable (F2: no).
func show_result(summary: Dictionary, has_next: bool = false) -> void:
	_has_next = has_next
	var time_sec := float(summary.get("time_sec", 0.0))
	_time_label.text = _format_time(time_sec)
	var medal := String(summary.get("medal", "none"))
	var medal_name := String(summary.get("medal_name", "Sin medalla"))
	_medal_label.text = medal_name.to_upper()
	_medal_label.add_color_override("font_color", MEDAL_COLORS.get(medal, MEDAL_COLORS["none"]))
	var previous := float(summary.get("previous_time", INF))
	var improved := bool(summary.get("improved", false))
	if improved and previous < INF:
		_record_label.text = "Nuevo récord (anterior %.1f s)" % previous
	elif previous < INF:
		_record_label.text = "Récord: %.1f s" % previous
	else:
		_record_label.text = ""
	_narrative.text = _narrative_for(medal, improved)
	_next_button.visible = has_next
	visible = true
	# El primer botón toma foco para gamepad/teclado.
	var first := _first_action_button()
	if first != null:
		first.grab_focus()
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)

func hide_result() -> void:
	visible = false

func is_showing() -> bool:
	return visible

func _narrative_for(medal: String, improved: bool) -> String:
	# Narrativa mínima de Odisea: voz fría y burocrática de la IA, sin héroe ni celebración.
	match medal:
		"gold":
			return "Odisea: registro de oro. Ruta óptima confirmada. Mantén el casco en pie." if improved \
				else "Odisea: registro de oro. Margen suficiente."
		"silver":
			return "Odisea: registro aceptable. Hay un atajo que no tomaste."
		"bronze":
			return "Odisea: registro mínimo. La próxima vuelta debe ser más corta."
		_:
			return "Odisea: vuelta fuera de medalla. Repite hasta dominar la ruta."

func _first_action_button() -> Button:
	for child in _panel.get_child(0).get_children():
		if child is Button and child.visible and not child.disabled:
			return child
	for node in _panel.get_child(0).get_children():
		if node is HBoxContainer:
			for child in node.get_children():
				if child is Button and child.visible:
					return child
	return null

func _format_time(seconds: float) -> String:
	if seconds >= INF or seconds <= 0.0:
		return "--.- s"
	var minutes := int(seconds / 60.0)
	var rest := seconds - float(minutes) * 60.0
	if minutes > 0:
		return "%d:%04.1f" % [minutes, rest]
	return "%.1f s" % rest

func _on_retry() -> void:
	hide_result()
	emit_signal("retry_pressed")

func _on_next() -> void:
	hide_result()
	emit_signal("next_pressed")

func _on_menu() -> void:
	emit_signal("menu_pressed")
