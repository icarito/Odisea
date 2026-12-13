extends ColorRect

const VirtualMouse = preload("res://core_v2/ui/VirtualMouse.gd")

onready var resume_button = find_node("Resume")
onready var restart_button = find_node("Restart")
onready var options_button = find_node("Options")
onready var main_menu_button = find_node("MainMenu")
onready var quit_button = find_node("Quit")
onready var version_label = find_node("VersionLabel")
onready var options_menu = get_node_or_null("OptionsMenu")

var _minimal: bool = false
var _cursor: Control = null

func _ready():
	# El cursor cuelga de la raiz pero solo vive mientras este menu esta visible.
	_cursor = VirtualMouse.attach_to(get_tree().root, self)
	_connect_signals()
	_update_version_label()
	# Ni HTML5 ni iOS deben mostrar "salir": en la web no hay a donde salir, y en iOS
	# Apple desaconseja explicitamente que una app se cierre sola (ademas el boton no
	# funcionaba alla). Si se agrega otra plataforma sin cierre, va en esta lista y en
	# la gemela de Menu.gd.
	_apply_platform_visibility()
	if resume_button:
		resume_button.grab_focus()

func _apply_platform_visibility():
	if quit_button and OS.get_name() in ["HTML5", "iOS"]:
		quit_button.visible = false

# Sin foco de ventana el menú se reduce al título "PAUSA" sobre el juego, para
# poder tomar capturas limpias. PauseManager lo restaura con el primer input.
func set_minimal(on: bool) -> void:
	_minimal = on
	# Mientras esta reducido a "PAUSA" no pide el cursor: entrar en pausa pasiva con Start no
	# debe liberar ni mostrar el mouse. Vuelve a pedirlo al expandirse (movimiento de mouse/stick).
	_set_cursor_requester(not on)
	var title = find_node("Title")
	if title == null:
		return
	if on and is_instance_valid(options_menu):
		options_menu.hide()
	for n in title.get_parent().get_children():
		n.visible = n == title or not on
	if not on:
		_apply_platform_visibility()
	color.a = 0.0 if on else 0.588235

# El cursor compartido solo vive mientras alguna UI visible lo pide. El menu minimal no cuenta:
# asi el Start de la pausa pasiva no lo libera ni lo muestra antes de que haya movimiento.
func _set_cursor_requester(wanted: bool) -> void:
	if not is_instance_valid(_cursor):
		return
	if wanted:
		_cursor.add_requester(self)
	else:
		_cursor.remove_requester(self)

func _update_version_label():
	if version_label:
		var VersionLabelHelper = load("res://core_v2/ui/VersionLabel.gd")
		if VersionLabelHelper:
			version_label.text = VersionLabelHelper.get_formatted_version()

func _connect_signals():
	resume_button.connect("pressed", self, "_on_resume_pressed")
	restart_button.connect("pressed", self, "_on_restart_pressed")
	options_button.connect("pressed", self, "_on_options_pressed")
	main_menu_button.connect("pressed", self, "_on_main_menu_pressed")
	quit_button.connect("pressed", self, "_on_quit_pressed")

func _on_resume_pressed():
	var pm = get_node_or_null("/root/PauseManager")
	if pm:
		pm.resume()

func _on_restart_pressed():
	var pm = get_node_or_null("/root/PauseManager")
	if pm:
		pm.resume()
	get_tree().reload_current_scene()

func _on_options_pressed():
	if not is_instance_valid(options_menu):
		options_menu = get_node_or_null("OptionsMenu")
	if not is_instance_valid(options_menu):
		return
	options_menu.show()
	if options_menu.has_method("on_show"):
		options_menu.on_show()

func _on_main_menu_pressed():
	var pm = get_node_or_null("/root/PauseManager")
	if pm:
		pm.resume()
	# Menu.tscn arranca su propia BGM ("Tin Cosmos.mp3") por fuera de AudioManager;
	# sin este reset, la BGM de la zona en la que estaba el jugador (reanudada por
	# pm.resume() de arriba) seguia sonando encima.
	var audio_mgr = get_node_or_null("/root/AudioManager")
	if audio_mgr:
		audio_mgr.reset()
	# Menú dentro del mundo: si hay un overlay del menú principal vivo (instanciado por
	# BootLoader en modo overlay), mostrarlo en lugar de cambiar a la escena Menu.
	var world_menu := _find_world_menu_overlay()
	if is_instance_valid(world_menu):
		world_menu.visible = true
		return
	get_tree().change_scene("res://scenes/Menu.tscn")

func _find_world_menu_overlay() -> Node:
	var tree := get_tree()
	if tree == null:
		return null
	var candidates := []
	if is_instance_valid(tree.current_scene):
		candidates.append_array(tree.current_scene.get_children())
	# El overlay del menú cuelga de la raíz (/root) para sobrevivir al swap de escenas.
	candidates.append_array(tree.root.get_children())
	for node in candidates:
		if node.name == "Menu" and node.has_method("configure_world_overlay") and bool(node.get("overlay_mode")):
			return node
	return null

func _on_quit_pressed():
	get_tree().quit()

func on_show():
	# on_show() can run before _ready() (e.g. PauseManager opens the menu in the same
	# frame it adds it to the tree), so options_menu (onready) may still be unset.
	if not is_instance_valid(options_menu):
		options_menu = get_node_or_null("OptionsMenu")
	if is_instance_valid(options_menu):
		options_menu.hide()
	if is_instance_valid(resume_button):
		resume_button.grab_focus()

func _input(event):
	var options_open: bool = is_instance_valid(options_menu) and options_menu.visible
	if visible and not options_open and not _minimal:
		if _is_back_event(event):
			_on_resume_pressed()
			get_tree().set_input_as_handled()
			return
		# Clic IZQUIERDO fuera del panel: no elige nada, vuelve a la pausa pasiva.
		if event is InputEventMouseButton and event.pressed and event.button_index == BUTTON_LEFT \
				and not _is_point_inside_menu(event.position):
			var pm = get_node_or_null("/root/PauseManager")
			if pm and pm.has_method("enter_passive_pause_menu_hidden"):
				pm.enter_passive_pause_menu_hidden()
			get_tree().set_input_as_handled()

# "Back" del menu: ui_cancel (Esc, back de Android, boton derecho) o el boton de cara B (btn 1),
# que en las UI hace de volver. Select (JOY_SELECT) tambien es ui_cancel pero NO reanuda (alterna
# el puntero) y el boton derecho solo suelta el mouse.
# F1: el saltar del gameplay pasó a A (btn 0); B queda EXCLUSIVO de la UI como "volver", fijado
# aquí por índice para no depender del mapeo de "jump" (que ya no es B).
const BACK_BUTTON_INDEX := 1  # JOY_B
func _is_back_event(event: InputEvent) -> bool:
	if event is InputEventJoypadButton:
		var idx := (event as InputEventJoypadButton).button_index
		if idx == JOY_SELECT:
			return false
		return idx == BACK_BUTTON_INDEX or event.is_action_pressed("ui_cancel")
	return event.is_action_pressed("ui_cancel") and not event is InputEventMouseButton

# El panel del menu es el contenedor del titulo; fuera de su rect el clic es "afuera".
func _is_point_inside_menu(pos: Vector2) -> bool:
	var title = find_node("Title")
	if title == null:
		return true
	var panel = title.get_parent()
	if not (panel is Control):
		return true
	return (panel as Control).get_global_rect().has_point(pos)
