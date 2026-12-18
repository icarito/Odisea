extends Button
class_name TouchActionButton

const UIScaleCompensator = preload("res://core_v2/ui/UIScaleCompensator.gd")

export(String) var action_name := ""
# Si es true, el boton arranca "gris" (modulate atenuado) y solo se enciende
# mientras el jugador tiene un interactuable en rango (PlayerControllerV2
# interactable_in_range/out_of_range). Reemplaza al shader de highlight/
# proximity que antes duplicaba meshes por cada prop en rango.
export(bool) var dims_when_unavailable := false
# Boton que se maneja como joystick (el del HUD): mientras el dedo siga apoyado la accion sigue
# apretada aunque salga del boton, y drag_vector dice cuanto se arrastro desde donde se apoyo.
# Con eso el modo HUD apunta el dial: apoyar, arrastrar, soltar para elegir.
export(bool) var drag_to_aim := false
# F1: un tap = un pulso. El botón se aprieta y se suelta en el acto (nunca queda la acción
# sostenida), para botones de comando tipo RESTART donde el flanco es toda la semántica.
export(bool) var touch_once := false
var drag_vector := Vector2.ZERO
var _press_position := Vector2.ZERO

const _DIM_MODULATE := Color(0.5, 0.5, 0.5, 0.6)
const _ACTIVE_MODULATE := Color(1, 1, 1, 1)

var _touch_index := -1
var _player: Node = null

func _ready() -> void:
	add_to_group("touch_control")
	# El HUD pausa el arbol al presionar: este boton necesita recibir el release
	# para no dejar hud_mode apretado.
	if drag_to_aim:
		pause_mode = Node.PAUSE_MODE_PROCESS
	# _process() se auto-habilita porque el script lo define (Godot 3.x), asi que
	# hay que apagarlo explicitamente para los botones que no dimean: si no,
	# igual encuentran al player y se conectan a sus senales de interactuable.
	set_process(dims_when_unavailable)
	if dims_when_unavailable:
		modulate = _DIM_MODULATE
	# Sin esto, tocar el boton le da foco de teclado/gamepad y Godot dibuja el
	# StyleBox "focus" del tema por defecto (un rectangulo recto) encima del
	# StyleBox redondeado del boton hasta que otro control se lo saca. Estos
	# botones son solo touch, no navegan por foco.
	focus_mode = Control.FOCUS_NONE
	# El motor emula un mouse a partir del touch (input_devices/pointing/
	# emulate_mouse_from_touch, en true por defecto), y ese mouse emulado nunca
	# "sale" del boton al levantar el dedo -no hay a donde moverlo-, asi que el
	# boton queda trabado en estado hover indefinidamente despues de cada toque.
	# Como ningun boton define su propio StyleBox de hover, cae al del tema por
	# defecto: un rectangulo recto sin el corner_radius de "normal"/"pressed",
	# que es exactamente el "se vuelve cuadrado" reportado. Copiar el estilo de
	# "normal" a "hover" (si no hay uno propio) evita ese fallback en cualquier
	# boton que use este script.
	if not has_stylebox_override("hover") and has_stylebox_override("normal"):
		add_stylebox_override("hover", get_stylebox("normal"))
	if not has_stylebox_override("disabled") and has_stylebox_override("normal"):
		add_stylebox_override("disabled", get_stylebox("normal"))
	# Touch: el dedo sobre el botón deja el estado "hover_pressed" (que tiene su propio
	# StyleBox). Mismo truco que con "hover": se copia el de "pressed" para no caer al tema.
	if not has_stylebox_override("hover_pressed"):
		add_stylebox_override("hover_pressed",
			get_stylebox("pressed") if has_stylebox_override("pressed") else get_stylebox("normal"))
	# Mismo problema con el color de letra: el tema default usa un tostado de bajo
	# contraste para "normal" y CIAN para "hover" (Theme/retro_scifi.tres), y el hover
	# trabado (ver arriba) deja el ultimo boton tocado con el texto cian pegado. Un
	# blanco fijo en los cuatro estados da contraste parejo contra cualquier color de
	# fondo de boton y elimina el cambio de color al quedar en hover.
	for state in ["font_color", "font_color_hover", "font_color_pressed", "font_color_hover_pressed",
			"font_color_disabled"]:
		if not has_color_override(state):
			add_color_override(state, Color.white)

func _process(_delta: float) -> void:
	# El player no existe todavia al momento del _ready() de este boton (orden
	# de instanciacion de la escena), asi que reintenta hasta encontrarlo y
	# despues se apaga solo.
	if is_instance_valid(_player):
		set_process(false)
		return
	var players := get_tree().get_nodes_in_group("player")
	if players.size() > 0:
		_player = players[0]
		_player.connect("interactable_in_range", self, "_on_interactable_in_range")
		_player.connect("interactable_out_of_range", self, "_on_interactable_out_of_range")
		set_process(false)

func _on_interactable_in_range(_text: String) -> void:
	modulate = _ACTIVE_MODULATE

func _on_interactable_out_of_range() -> void:
	modulate = _DIM_MODULATE

func _input(event: InputEvent) -> void:
	if not visible:
		return
	
	if event is InputEventScreenTouch:
		if event.pressed:
			if UIScaleCompensator.point_in_control(self, event.position) and _touch_index == -1:
				_touch_index = event.index
				_press_position = event.position
				drag_vector = Vector2.ZERO
				if touch_once:
					_touch_index = -1
					_pulse_once()
				else:
					_press()
				get_tree().set_input_as_handled()
		elif event.index == _touch_index:
			cancel_touch()
			get_tree().set_input_as_handled()
	
	elif event is InputEventScreenDrag:
		if event.index == _touch_index:
			if drag_to_aim:
				drag_vector = event.position - _press_position
				return
			if not UIScaleCompensator.point_in_control(self, event.position):
				cancel_touch()

func is_touch_held() -> bool:
	return _touch_index != -1

func cancel_touch() -> void:
	if is_touch_held():
		_release()
		_touch_index = -1

func _press() -> void:
	pressed = true
	_set_action_pressed(true)
	# El modo HUD distingue un hold del boton tactil (sin stick que volver al centro) del de mando
	# o mouse, para que soltar sobre el hub lo confirme en touch.
	if action_name == "hud_mode":
		var mobile = get_node_or_null("/root/MobileUIManager")
		if mobile != null and mobile.has_method("note_hud_touch"):
			mobile.note_hud_touch()

func _release() -> void:
	pressed = false
	drag_vector = Vector2.ZERO
	_set_action_pressed(false)

# Tap de comando: el pulso lo sostiene MobileUIManager hasta el próximo tick de física (el
# action_press directo seguido de release en el mismo frame se anularía). El estado visual baja ya.
func _pulse_once() -> void:
	pressed = false
	drag_vector = Vector2.ZERO
	if action_name == "":
		return
	var mobile = get_node_or_null("/root/MobileUIManager")
	if mobile != null and mobile.has_method("pulse_touch_action"):
		mobile.pulse_touch_action(action_name)
		return
	# Sin el autoload (tests aislados): se mantiene el press; el caller libera al leer.
	Input.action_press(action_name)

func _set_action_pressed(is_pressed: bool) -> void:
	if action_name == "":
		return
	# El provider suprime tool_fire_primary mientras el puntero es "de touch" (el click fantasma
	# del X server); esta marca dice que la accion viene de un boton explicito y no del fantasma.
	var mobile = get_node_or_null("/root/MobileUIManager")
	if mobile != null and mobile.has_method("note_touch_action"):
		mobile.note_touch_action(action_name, is_pressed)
	if action_name != "hud_mode":
		if is_pressed:
			Input.action_press(action_name)
		else:
			Input.action_release(action_name)
		return
	var event := InputEventAction.new()
	event.action = action_name
	event.pressed = is_pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()
