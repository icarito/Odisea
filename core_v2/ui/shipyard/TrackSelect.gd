extends Control

# FD-326 F2 — selección de pistas del Astillero (primera escena desde Nueva partida).
# Lista las 5 pistas: sólo la 1 existe y es jugable; las demás quedan como placeholders
# bloqueados. Debajo, el selector de traje (desbloqueado por la mejor medalla). Al
# confirmar, arranca `ShipyardRace.tscn` inyectando pista y traje por SceneManager.

const VirtualMouse = preload("res://core_v2/ui/VirtualMouse.gd")
const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")
const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const LockIconScript = preload("res://core_v2/ui/shipyard/ShipyardLockIcon.gd")
const RACE_SCENE := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const MENU_SCENE := "res://core_v2/ui/Menu.tscn"
const HEADING_FONT := preload("res://assets/fonts/SixtyFour_Regular_32.tres")
const BODY_FONT := preload("res://assets/fonts/SixtyFour_Regular_20.tres")

const ACCENT := Color(0.35, 0.95, 1.0)
const DIM := Color(0.55, 0.62, 0.7)

# Ruta de récords ('' = default user://shipyard_records.json). Los tests la fijan a un
# archivo temporal ANTES de add_child para no leer/escribir los récords del jugador.
export(String) var records_path := ""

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
	add_to_group("no_suitos_hud")
	VirtualMouse.attach_to(self)
	Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
	records = RecordsScript.new(records_path if records_path != "" else RecordsScript.DEFAULT_PATH)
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
	margin.add_constant_override("margin_left", 28)
	margin.add_constant_override("margin_right", 28)
	margin.add_constant_override("margin_top", 20)
	margin.add_constant_override("margin_bottom", 18)
	add_child(margin)

	var root_box := VBoxContainer.new()
	root_box.add_constant_override("separation", 12)
	margin.add_child(root_box)

	_title = _label("SELECCIÓN DE PISTA", HEADING_FONT, ACCENT)
	root_box.add_child(_title)

	# Lista de 5 slots.
	var slots_row := HBoxContainer.new()
	slots_row.name = "Slots"
	slots_row.add_constant_override("separation", 12)
	root_box.add_child(slots_row)
	for slot in _slots:
		var button := _make_slot_button(slot)
		slot_buttons_add(slots_row, button)

	# Selector de traje.
	var suit_title := _label("TRAJE", BODY_FONT, DIM)
	root_box.add_child(suit_title)
	var suits_row := HBoxContainer.new()
	suits_row.name = "Suits"
	suits_row.add_constant_override("separation", 10)
	root_box.add_child(suits_row)
	for suit in _suits:
		var button := _make_suit_button(suit)
		_suit_buttons.append(button)
		suits_row.add_child(button)

	_detail = _label("", BODY_FONT, DIM)
	_detail.name = "Detail"
	_detail.autowrap = true
	_detail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_child(_detail)

	var actions := HBoxContainer.new()
	actions.name = "Actions"
	actions.add_constant_override("separation", 14)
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
	# Sin ancho mínimo fijo: los 5 slots se reparten el ancho disponible (EXPAND_FILL) y
	# caben aun en 640x480 sin cortarse. El texto se recorta si no entra.
	button.rect_min_size = Vector2(1, 104)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.toggle_mode = true
	button.focus_mode = Control.FOCUS_ALL
	if not bool(slot["playable"]):
		button.disabled = true
		button.add_child(_make_lock_icon())
	button.connect("pressed", self, "_on_slot_pressed", [String(slot["path"])])
	return button

func _make_lock_icon() -> Control:
	var lock = LockIconScript.new()
	lock.name = "Lock"
	lock.anchor_left = 0.5
	lock.anchor_right = 0.5
	lock.anchor_top = 0.5
	lock.anchor_bottom = 0.5
	lock.margin_left = -14
	lock.margin_right = 14
	lock.margin_top = -14
	lock.margin_bottom = 14
	return lock

func _make_suit_button(suit) -> Button:
	var button := Button.new()
	button.name = "Suit_%s" % String(suit.id)
	button.rect_min_size = Vector2(112, 44)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.toggle_mode = true
	button.connect("pressed", self, "_on_suit_pressed", [String(suit.id)])
	return button

func _make_action(text: String, method: String) -> Button:
	var button := Button.new()
	button.text = text
	button.rect_min_size = Vector2(132, 38)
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
			var lines := [String(slot["title"])]
			if best_time < INF:
				lines.append(_medal_glyph(medal) + " %.1f s" % best_time)
			button.text = "\n".join(lines)
			button.add_color_override("font_color", Color(0.82, 0.95, 1.0))
		else:
			# Bloqueada: tarjeta atenuada con candado, sin texto.
			button.text = ""
			button.modulate = Color(0.42, 0.42, 0.46, 0.55)
	for suit in _suits:
		var button: Button = _suit_button(String(suit.id))
		if button == null:
			continue
		var unlocked: bool = SuitScript.is_unlocked_with(suit, best)
		button.pressed = unlocked and String(suit.id) == suit_id
		button.disabled = not unlocked
		# Nombre + medalla requerida (glifo compacto), sin descripción.
		var text := String(suit.display_name)
		if not unlocked:
			text += " " + _medal_glyph(suit.unlock_medal)
		button.text = text
	_refresh_detail()
	_start_button.disabled = track_path == "" or suit_id == ""

# Glifo compacto de medalla (sin fuentes de emoji): círculo lleno/hueco o guion.
# bronce = ●, plata = ◍, oro = ◉ ; sin medalla = ·. Se dibuja con un carácter simple.
func _medal_glyph(medal: String) -> String:
	match medal:
		"gold":
			return "◉"
		"silver":
			return "◍"
		"bronze":
			return "●"
		_:
			return "·"

func _refresh_detail() -> void:
	# Una sola línea compacta con los umbrales de medalla; sin descripción ni hints.
	var track: Dictionary = TrackScript.load_file(track_path)["track"]
	_detail.text = "%s %.0f   %s %.0f   %s %.0f" % [
		_medal_glyph("gold"), TrackScript.medal_threshold(track, "gold"),
		_medal_glyph("silver"), TrackScript.medal_threshold(track, "silver"),
		_medal_glyph("bronze"), TrackScript.medal_threshold(track, "bronze"),
	]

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
