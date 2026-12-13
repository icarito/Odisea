extends Control

# FD-326 F2 — selección de pistas del Astillero (primera escena desde Nueva partida).
# Lista las 5 pistas: sólo la 1 existe y es jugable; las demás quedan como placeholders
# bloqueados. Debajo, el selector de traje (desbloqueado por la mejor medalla). Al
# confirmar, arranca `ShipyardRace.tscn` inyectando pista y traje por SceneManager.

const VirtualMouse = preload("res://core_v2/ui/VirtualMouse.gd")
const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")
const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const RACE_SCENE := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const MENU_SCENE := "res://core_v2/ui/Menu.tscn"
const HEADING_FONT := preload("res://assets/fonts/SixtyFour_Regular_32.tres")
const BODY_FONT := preload("res://assets/fonts/SixtyFour_Regular_20.tres")

const ACCENT := Color(0.35, 0.95, 1.0)
const DIM := Color(0.55, 0.62, 0.7)
const LOCKED := Color(0.4, 0.44, 0.5)

var track_path: String = ""
var suit_id: String = SuitScript.DEFAULT_SUIT
var records = null

var _slots: Array = []
var _suits: Array = []
var _slot_buttons: Array = []
var _suit_buttons: Array = []
var _title: Label = null
var _detail: Label = null
var _start_button: Button = null
var _menu_button: Button = null

func _ready() -> void:
	VirtualMouse.attach_to(self)
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	records = RecordsScript.new()
	_slots = TrackScript.catalog()
	_suits = SuitScript.load_all()
	track_path = TrackScript.first_playable_path()
	suit_id = _initial_suit()
	_hold_full_resolution()
	_build_ui()
	_refresh()
	# Precalentar la pista jugable mientras el jugador elige traje.
	var sm = get_node_or_null("/root/SceneManager")
	if sm != null and sm.has_method("request_scene_preload"):
		sm.request_scene_preload(RACE_SCENE)

func _exit_tree() -> void:
	var sm = get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("hold_full_resolution_ui"):
		sm.hold_full_resolution_ui(self, false)

func _hold_full_resolution() -> void:
	var sm = get_node_or_null("/root/SettingsManager")
	if sm != null and sm.has_method("hold_full_resolution_ui"):
		sm.hold_full_resolution_ui(self, true)

# --- Construcción ---

func _build_ui() -> void:
	var bg := ColorRect.new()
	bg.name = "Background"
	bg.color = Color(0.01, 0.015, 0.03, 1.0)
	bg.anchor_right = 1.0
	bg.anchor_bottom = 1.0
	add_child(bg)

	var margin := MarginContainer.new()
	margin.name = "Margin"
	margin.anchor_right = 1.0
	margin.anchor_bottom = 1.0
	margin.add_constant_override("margin_left", 64)
	margin.add_constant_override("margin_right", 64)
	margin.add_constant_override("margin_top", 48)
	margin.add_constant_override("margin_bottom", 48)
	add_child(margin)

	var root_box := VBoxContainer.new()
	root_box.add_constant_override("separation", 22)
	margin.add_child(root_box)

	_title = _label("SELECCIÓN DE PISTA", HEADING_FONT, ACCENT)
	root_box.add_child(_title)

	# Lista de 5 slots.
	var slots_row := HBoxContainer.new()
	slots_row.name = "Slots"
	slots_row.add_constant_override("separation", 18)
	root_box.add_child(slots_row)
	for slot in _slots:
		var button := _make_slot_button(slot)
		slot_buttons_add(slots_row, button)

	# Selector de traje.
	var suit_title := _label("TRAJE", BODY_FONT, DIM)
	root_box.add_child(suit_title)
	var suits_row := HBoxContainer.new()
	suits_row.name = "Suits"
	suits_row.add_constant_override("separation", 14)
	root_box.add_child(suits_row)
	for suit in _suits:
		var button := _make_suit_button(suit)
		_suit_buttons.append(button)
		suits_row.add_child(button)

	_detail = _label("", BODY_FONT, DIM)
	_detail.name = "Detail"
	root_box.add_child(_detail)

	var spacer := Control.new()
	spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_child(spacer)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.add_constant_override("separation", 16)
	root_box.add_child(actions)
	_start_button = _make_action("CORRER", "_on_start")
	actions.add_child(_start_button)
	_menu_button = _make_action("MENÚ", "_on_menu")
	actions.add_child(_menu_button)

func slot_buttons_add(parent: Control, button: Button) -> void:
	_slot_buttons.append(button)
	parent.add_child(button)

func _make_slot_button(slot: Dictionary) -> Button:
	var button := Button.new()
	button.name = "Slot%d" % int(slot["slot"])
	button.rect_min_size = Vector2(180, 150)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.toggle_mode = true
	button.focus_mode = Control.FOCUS_ALL
	if not bool(slot["playable"]):
		button.disabled = true
	button.connect("pressed", self, "_on_slot_pressed", [String(slot["path"])])
	return button

func _make_suit_button(suit) -> Button:
	var button := Button.new()
	button.name = "Suit_%s" % String(suit.id)
	button.rect_min_size = Vector2(150, 54)
	button.toggle_mode = true
	button.connect("pressed", self, "_on_suit_pressed", [String(suit.id)])
	return button

func _make_action(text: String, method: String) -> Button:
	var button := Button.new()
	button.text = text
	button.rect_min_size = Vector2(160, 48)
	button.connect("pressed", self, method)
	return button

func _label(text: String, font: Font, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_font_override("font", font)
	label.add_color_override("font_color", color)
	return label

# --- Estado ---

func _initial_suit() -> String:
	var best: String = records.best_medal_any() if records != null else TrackScript.MEDAL_NONE
	# Preferir el último traje usado si sigue desbloqueado; si no, el estándar.
	var remembered: String = records.last_suit() if records != null else SuitScript.DEFAULT_SUIT
	for suit in _suits:
		if String(suit.id) == remembered and SuitScript.is_unlocked_with(suit, best):
			return remembered
	return SuitScript.DEFAULT_SUIT

func _unlocked_medal() -> String:
	return records.best_medal_any() if records != null else TrackScript.MEDAL_NONE

func _refresh() -> void:
	var best := _unlocked_medal()
	for i in range(_slot_buttons.size()):
		var slot: Dictionary = _slots[i]
		var button: Button = _slot_buttons[i]
		button.pressed = String(slot["path"]) == track_path and bool(slot["playable"])
		if bool(slot["playable"]):
			var slot_track: Dictionary = TrackScript.load_file(String(slot["path"]))["track"]
			var best_time: float = records.best_time(String(slot_track.get("id", "")))
			var medal: String = records.best_medal(String(slot_track.get("id", "")))
			var lines := [String(slot["title"]), "Pista %d" % int(slot["slot"])]
			if best_time < INF:
				lines.append("%.1f s · %s" % [best_time, TrackScript.medal_display_name(medal)])
			else:
				lines.append("Sin récord")
			button.text = "\n".join(lines)
		else:
			button.text = "%s\n%s" % [String(slot["title"]), String(slot["subtitle"])]
			button.add_color_override("font_color", LOCKED)
			button.add_color_override("font_color_disabled", LOCKED)
	for suit in _suits:
		var button: Button = _suit_button(String(suit.id))
		if button == null:
			continue
		var unlocked: bool = SuitScript.is_unlocked_with(suit, best)
		button.pressed = unlocked and String(suit.id) == suit_id
		button.disabled = not unlocked
		var text := String(suit.display_name)
		if not unlocked:
			text += "  ·  %s" % TrackScript.medal_display_name(suit.unlock_medal)
		button.text = text
	_refresh_detail(best)
	_start_button.disabled = track_path == "" or suit_id == ""

func _refresh_detail(best: String) -> void:
	var track: Dictionary = TrackScript.load_file(track_path)["track"]
	var suit := SuitScript.load_suit(suit_id)
	var parts := []
	parts.append("Traje: %s — %s" % [String(suit.display_name), String(suit.description)])
	var medals := "Medallas: bronce %.0f s · plata %.0f s · oro %.0f s" % [
		TrackScript.medal_threshold(track, "bronze"),
		TrackScript.medal_threshold(track, "silver"),
		TrackScript.medal_threshold(track, "gold"),
	]
	parts.append(medals)
	if best == TrackScript.MEDAL_NONE:
		parts.append("Consigue una medalla para desbloquear más trajes")
	_detail.text = "\n".join(parts)

func _suit_button(suit_id_wanted: String) -> Button:
	for button in _suit_buttons:
		if String(button.name) == "Suit_%s" % suit_id_wanted:
			return button
	return null

# --- Acciones ---

func _on_slot_pressed(path: String) -> void:
	if path == "":
		return
	track_path = path
	_refresh()

func _on_suit_pressed(wanted: String) -> void:
	suit_id = wanted
	_refresh()

func _on_start() -> void:
	if track_path == "" or suit_id == "":
		return
	records.set_last_suit(suit_id)
	records.save_to_disk()
	var sm = get_node_or_null("/root/SceneManager")
	var params := {"transition": "loading", "suit_id": suit_id, "track_path": track_path,
		"loading_message": "Cargando pista..."}
	if sm != null and sm.has_method("goto_scene"):
		sm.goto_scene(RACE_SCENE, params)
	else:
		get_tree().change_scene(RACE_SCENE)

func _on_menu() -> void:
	var sm = get_node_or_null("/root/SceneManager")
	if sm != null and sm.has_method("goto_scene"):
		sm.goto_scene(MENU_SCENE, {"transition": "loading"})
	else:
		get_tree().change_scene(MENU_SCENE)
