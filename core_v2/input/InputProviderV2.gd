extends Reference
class_name InputProviderV2

enum Mode {
	LIVE,
	REPLAY
}

var mode = Mode.LIVE
var playback_buffer := []
var playback_index := 0
var mouse_delta_accum := Vector2()
# El HUD latea aca el slot cuyo widget se acciono; se consume y limpia por frame para que quede
# grabado en el stream (y el replay lo reproduzca).
var hud_widget_activate_slot := -1
var zoom_delta_accum := 0.0
# FD-325 B: acumulador de reel de la rueda. get_input() lo combina con LT y el botón
# táctil RETRAER en InputDataV2.reel_dir en LIVE y lo limpia.
# En REPLAY se reproduce del stream grabado. Vive en el provider (no en la escena) para que el
# reel deje de ir por fuera del grabado y el replay/fantasma lo reproduzcan.
var reel_delta_accum := 0.0
# Latch del auto-sprint analogico (histeresis 0.85/0.7): evita el flicker de sprint
# cuando la deflexion del stick virtual ronda el umbral.
var _auto_sprint_engaged := false
var move_response_curve: Curve
var camera_response_curve: Curve
var hardware_input_enabled := true
# D-pad como camara (camera_left/right/up/down). El modo HUD lo apaga en su propio proveedor.
var digital_camera_enabled := true

var joy_look_sensitivity := 15.0
var joy_move_sensitivity := 1.0
# FlightWheel mantiene la traslación Y en los ejes SDL aun con vista invertida.
var canonical_move_y := false
var hardware_look_sensitivity := 1.0
var touch_camera_sensitivity := 0.003
const JOY_DEADZONE := 0.2
const RIGHT_STICK_LOOK_GAIN := 0.5
const DIGITAL_ZOOM_SENSITIVITY := 0.1

# D-pad: aceleracion progresiva hasta un tope. La rampa avanza por tick consumido
# (determinista, nunca por frames dibujados) y vuelve a 1.0 al soltar. El tope, el paso y
# la curva de aceleracion se configuran desde PlayerControllerV2. Solo afecta a la rama
# digital (D-pad).
var digital_camera_max_scale := 2.5
var digital_camera_ramp_per_tick := 0.03
var digital_camera_accel_curve: Curve
var _digital_camera_ramp := 0.0

var _touch_camera_drag := Vector2.ZERO
var _touch_camera_zoom := 0.0
var _axis_profile_resolved := false
var _cursor_node_cache = null

# Puntero liberado por el juego (no por una UI): el juego prendio el cursor virtual para
# navegar sin controlar al personaje. Distinto de una UI que pide el cursor (menu, HUD,
# popup): ahi _wanted_by_requester() es true y el input debe seguir llegando.
func _gameplay_pointer_release_suppressed() -> bool:
	var tree = Engine.get_main_loop() as SceneTree
	if tree == null or tree.paused:
		return false
	# El modo HUD es una UI: su provider debe seguir leyendo el hardware.
	var suit = tree.root.get_node_or_null("SuitOS")
	if suit != null and suit.has_method("is_hud_mode_active") and suit.is_hud_mode_active():
		return false
	var cursor = _cursor_node_cache
	if cursor == null or not is_instance_valid(cursor):
		cursor = null
		var group = tree.get_nodes_in_group("virtual_mouse")
		if not group.empty():
			cursor = group[0]
		_cursor_node_cache = cursor
	if cursor == null:
		return false
	if not bool(cursor.get("_released")):
		return false
	if cursor.has_method("_wanted_by_requester") and bool(cursor.call("_wanted_by_requester")):
		return false
	return true
var _touch_ui_hint_resolved := false
var _touch_ui_hint := false
# Espejo de la preferencia del jugador (Opciones -> Invertir X / Invertir Y), solo
# para diagnostico remoto. La correccion real la aplica axis_inversion().
var _invert_joy_move_x := false
var _invert_joy_move_y := false
var _invert_joy_look_x := false
var _invert_joy_look_y := false
var handheld_axis_correction_enabled := false
var handheld_axis_profile := "none"

# FD-325: los gatillos LT/RT son gameplay (thruster_boost / rope_grapple) y no deben accionar
# los slots del HUD en gameplay. En modo HUD los 4 slots siguen completos. Ver la decisión de
# SuitOS.triggers_reserved_for_gameplay (default true) para apagarlo si un nivel lo necesita.
# Slots 1-based cuyo hombro es un gatillo: slot_2 = L2, slot_4 = R2.
const HUD_TRIGGER_SLOTS := [2, 4]
const ROPE_REEL_TOUCH := "rope_reel_touch"

# FD-325: ultimo dispositivo que entrego input vivo. Solo presentacion (badge de anclaje,
# prompts de UI); no viaja en InputDataV2 ni en el replay.
const INPUT_DEVICE_KEYBOARD := "keyboard"
const INPUT_DEVICE_GAMEPAD := "gamepad"
const INPUT_DEVICE_TOUCH := "touch"
var last_input_device := INPUT_DEVICE_KEYBOARD
var _device_action_cache := []
# F1: flancos pendientes de los reinicios (nunca se serializan al replay).
var restart_last_ring_held := false
var restart_total_held := false
var _restart_edge_last_ring := false
var _restart_edge_total := false
# Estado crudo del hardware en el tick anterior (para el flanco). Solo vive acá: no entra a
# InputDataV2 ni al replay, así que la decisión de reiniciar jamás depende de él en un replay.
var _restart_prev_ring := false
var _restart_prev_total := false
# FD-325: L1 libre-en-vuelo convertido a boost este tick; suprime el flanco de reinicio en el
# mismo tick (`_poll_restart_island` corre al final de `_read_live_input`).
var _l1_boost_consumed := false
# F1: modificador de sprint (Shift, la L3 del pad) leído como estado y NO como acción: `run`
# conserva su electrónica histórica (Sprint dedicado), mientras el mapa oficial pone el sprint en la
# deflexión del stick (InputProviderV2 ya hace eso). Se expone para validar el contrato.
func sprint_modifier_held() -> bool:
	return _action_pressed("run")

# El engine numera los pads en el orden en que los descubre y ese orden cambia
# entre plataformas: en FRT/SDL un pad virtual (p. ej. el que crea un remapper de
# usuarios) puede quedar despues del dispositivo crudo, y en X11 al reves. En vez
# de hardcodear el device 0, agarramos el primer pad conectado; si no hay ninguno
# devolvemos -1 y los ejes leen 0.
var _primary_joypad := -1

func note_joy_event(event: InputEvent) -> void:
	if (event is InputEventJoypadButton and event.pressed) \
			or (event is InputEventJoypadMotion and abs(event.axis_value) > JOY_DEADZONE):
		_primary_joypad = event.device

func _primary_joy() -> int:
	return _primary_joypad if Input.get_connected_joypads().has(_primary_joypad) else -1

func _joy_axis(axis: int) -> float:
	var d := _primary_joy()
	return Input.get_joy_axis(d, axis) if d >= 0 else 0.0

# SDL/Godot normaliza los gatillos en ejes propios. El botón digital es
# respaldo; un driver que emite eje y botón juntos conserva la proporción.
static func reel_trigger_strength(axis_value: float, digital_pressed: bool) -> float:
	if axis_value > JOY_DEADZONE:
		return clamp((axis_value - JOY_DEADZONE) / (1.0 - JOY_DEADZONE), 0.0, 1.0)
	return 1.0 if digital_pressed and axis_value <= 0.0 else 0.0

func _left_trigger_axis() -> float:
	var device := _primary_joy()
	if device >= 0:
		return reel_trigger_strength(Input.get_joy_axis(device, JOY_ANALOG_L2),
			Input.is_joy_button_pressed(device, JOY_L2))
	# Sin mando primario elegido todavia: cualquier mando conectado puede recoger cuerda.
	# JOY_ANALOG_L2 = LT; botón 6 = L2 digital. El botón no pisa un eje analógico activo.
	var value: float = 0.0
	for d in Input.get_connected_joypads():
		value = max(value, reel_trigger_strength(Input.get_joy_axis(d, JOY_ANALOG_L2),
			Input.is_joy_button_pressed(d, JOY_L2)))
	return value

# FD-325: L1 (btn 4) = propulsor EN VUELO LIBRE de FlightWheel (SPIN_REAL con controles de
# vuelo y sin contacto) y en zero-G. El InputMap no se duplica: L1 sigue mapeado a `slot_1` y
# `restart_last_ring` y el contexto se resuelve aquí. En la carrera del Astillero
# (`restart_last_ring`) y en el Ark Run (`slot_1`) L1 conserva su acción actual; ganan ellos
# por contexto. Teclado sin cambios (Espacio = boost). Sólo la tecla cruda del gamepad (no un
# `Input.action_press(...)` de touch/tests) se convierte.
func _resolve_flight_l1_button(d: InputDataV2) -> void:
	if d.thruster_boost or not _gamepad_l1_pressed():
		return
	var boosted: bool = _action_pressed("slot_1") or _action_pressed("restart_last_ring")
	if not boosted:
		return
	if not _in_flight_context() or _race_context_active():
		return
	# Fuera de vuelo libre la carrera/Ark Run ya decidieron: no se toca el slot ni el reinicio.
	# En vuelo L1 sólo propulsa: no publica slot_1 ni deja el flanco de reinicio.
	d.thruster_boost = true
	d.hud_slot = 0
	_l1_boost_consumed = true

func _gamepad_l1_pressed() -> bool:
	for device in Input.get_connected_joypads():
		if Input.is_joy_button_pressed(device, JOY_L):
			return true
	return false

# Vuelo libre = zero-G (cualquier tick) o SPIN_REAL con controles de vuelo y sin contacto
# con la rueda. En suelo el jugador resuelve `_floor_contact()` (is_on_floor() fuera de la rueda).
func _in_flight_context() -> bool:
	var loop = Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return false
	for p in (loop as SceneTree).get_nodes_in_group("player"):
		if not is_instance_valid(p):
			continue
		if _player_in_flight(p):
			return true
	return false

func _player_in_flight(p) -> bool:
	var cm = p.get("_cm_cache")
	if cm == null or not is_instance_valid(cm):
		cm = p.get_node_or_null("ControllerManager")
	if cm != null and int(cm.get("current_mode")) == int(cm.Mode.ZERO_GRAVITY):
		return true
	if p.has_method("is_spin_real_active") and bool(p.call("is_spin_real_active")):
		var physics = p.get("spin_real_physics")
		if physics != null and is_instance_valid(physics) \
				and bool(physics.get("flight_controls_enabled")) \
				and p.has_method("_floor_contact"):
			return not bool(p.call("_floor_contact"))
	return false

# La escena de carrera (ShipyardRace) y el Ark Run tienen su propio dueño de L1
# (`restart_last_ring` / `slot_1`). Se detectan subiendo desde el pilot: la pista del Astillero
# está en el grupo `no_suitos_hud`; el Ark Run monta `RaceHudRoot` / `ArkRunWiring`.
func _race_context_active() -> bool:
	var loop = Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return false
	for p in (loop as SceneTree).get_nodes_in_group("player"):
		if not is_instance_valid(p):
			continue
		var node: Node = p
		while node != null:
			if node.is_in_group("no_suitos_hud") \
					or node.get_node_or_null("ArkRunWiring") != null \
					or node.get_node_or_null("RaceHudRoot") != null:
				return true
			node = node.get_parent()
	return false

func _init() -> void:
	pass


# En una pantalla tactil de escritorio cada toque llega TAMBIEN como mouse real (ver
# MobileUIManager.is_pointer_from_touch): el click fantasma prendia tool_fire_primary con cada
# arrastre del joystick y el motion movia la camara doble, porque el arrastre ya entra por
# add_touch_camera_drag(). Nada en el evento lo delata; lo unico que lo delata es que hay un dedo
# apoyado, y eso lo sabe MobileUIManager. Aca vive el acceso porque es el unico punto por donde
# el gameplay lee el mouse (polling de acciones y mouse_delta_accum).
static func pointer_is_from_touch() -> bool:
	var loop = Engine.get_main_loop()
	if loop == null or loop.root == null:
		return false
	var mgr = loop.root.get_node_or_null("MobileUIManager")
	return is_instance_valid(mgr) and mgr.has_method("is_pointer_from_touch") \
		and mgr.is_pointer_from_touch()


# Un TouchActionButton marca la accion que sintetiza (MobileUIManager.note_touch_action): es un
# boton explicito, no el puntero fantasma que el X server emula del mismo toque. Solo entonces
# se deja pasar tool_fire_primary aunque is_pointer_from_touch() sea true.
static func touch_action_is_explicit(action_name: String) -> bool:
	var loop = Engine.get_main_loop()
	if loop == null or loop.root == null:
		return false
	var mgr = loop.root.get_node_or_null("MobileUIManager")
	return is_instance_valid(mgr) and mgr.has_method("is_touch_action_explicit") \
		and mgr.is_touch_action_explicit(action_name)


# F1 touch: el arrastre de cámara, el joystick y los botones del esquema táctil ya son _input de
# MobileUIManager (pensados para ir ANTES que este provider). Se pregunta si hay un control táctil
# apoyado (su propio _touch_index) para no clasificar como teclado el "input vivo" sintetizado por
# Input.action_press: un tap de salto no debe encender los hints de teclado. Método de instancia
# (no static) a propósito: en este build el static sí resuelve Engine.get_main_loop(); se deja
# como instancia para que la lectura viva junto al estado del proveedor y sea testeable.
func touch_control_is_held() -> bool:
	var loop = Engine.get_main_loop()
	if loop == null or loop.root == null:
		return false
	var mgr = loop.root.get_node_or_null("MobileUIManager")
	return is_instance_valid(mgr) and mgr.has_method("any_touch_control_held") \
		and mgr.any_touch_control_held()


# F1: reinicios sin slot del HUD. `restart_last_ring` (Backspace/L1) y `restart_total` (F5/R1)
# se publican como flanco de subida (`consume_restart_*` / `take_restart_intent`) y como OR
# booleano para el consumidor simple. NUNCA entran a InputDataV2 ni al replay: son una acción de
# velocidad cero (teletransporte al aro), no un estado que la simulación vuelva a leer; grabarlos
# rompería el golden hash del replay. Se leen como polling de acción, no como evento `_input`,
# por el mismo motivo que el resto del mapa.
#
# El flanco se registra en el polling de `_read_live_input()`: así ve incluso un reinicio tecleado
# mientras el árbol estaba pausado (el método del loop que lo consume puede no correr en pausa).
# Se mantiene pendiente hasta que alguien lo consume, así una lectura de más (HUD con pause-mode
# process, UI y loop compartiendo proveedor) no pierde ni re-dispara el teletransporte.
func _poll_restart_island() -> void:
	var ring_held: bool = _action_pressed("restart_last_ring") and not _l1_boost_consumed
	_l1_boost_consumed = false
	var total_held: bool = _action_pressed("restart_total")
	if ring_held and not _restart_prev_ring:
		_restart_edge_last_ring = true
	if total_held and not _restart_prev_total:
		_restart_edge_total = true
	_restart_prev_ring = ring_held
	_restart_prev_total = total_held
	restart_last_ring_held = ring_held or _restart_edge_last_ring
	restart_total_held = total_held or _restart_edge_total


# Lee y limpia el flanco de "reiniciar desde el último aro".
func consume_restart_last_ring() -> bool:
	var edge: bool = _restart_edge_last_ring
	_restart_edge_last_ring = false
	restart_last_ring_held = _action_pressed("restart_last_ring")
	return edge


# Lee y limpia el flanco de "reiniciar la corrida completa".
func consume_restart_total() -> bool:
	var edge: bool = _restart_edge_total
	_restart_edge_total = false
	restart_total_held = _action_pressed("restart_total")
	return edge


# Atajo del consumidor de carrera: si se pidieron ambos en el mismo tick, gana el total (más
# fuerte: rearma todo). Devuelve "" si no hay pedido pendiente.
func take_restart_intent() -> String:
	if consume_restart_total():
		return "total"
	if consume_restart_last_ring():
		return "last_ring"
	return ""


const _TECH_SWEEP_ACTIONS := ["jump", "run", "crouch", "interact", "focus", "tool_fire_primary",
	"tool_fire_secondary", "cargol_ability", "hud_mode", "nav_assist", "rope_grapple", "thruster_boost",
	"zero_g_roll_left", "zero_g_roll_right", "restart_last_ring", "restart_total"]

#
# Nunca suelta una acción que un botón táctil mantiene explícitamente (PROPULSOR/CUERDA/SALTO con el
# dedo apoyado): eso deja el botón apretado en pantalla con `_touch_index` puesto pero la acción en
# off, y rompe "mantener para empujar". Los botones ya llaman note_touch_action(action, true).
func release_stale_hardware_actions() -> void:
	for action in _TECH_SWEEP_ACTIONS:
		if InputMap.has_action(action) and not touch_action_is_explicit(action):
			Input.action_release(action)
	# Las previas quedan apoyadas: un reinicio que el grab de X11 se comió no vuelve a dispararse
	# (sin flanco); cuando el jugador suelta y vuelve a tocar, hay flanco de nuevo. Se prefiere
	# perder un reinicio a disparar teletransportes que el jugador no pidió.
	_restart_prev_ring = true
	_restart_prev_total = true


# Universal input getter
# Ultimo input entregado por get_input() en este frame. Existe para que otros sistemas
# (consolas, menus de prop) puedan LEER el input del frame sin consumirlo: get_input()
# avanza playback_index, asi que llamarlo desde fuera del bucle del jugador se comia
# entradas del buffer y desincronizaba la reproduccion entera.
var last_input: InputDataV2 = null
# AutopilotInputV2 opcional (Transit-Run, modo asistido). null = comportamiento de siempre.
var autopilot = null
# FD-324 F4: el slot del Autonavegador (o TAB) conduce mientras se mantiene. Sólo se
# avisa a SuitOS cuando cambia, y nunca en replay ni con el input bloqueado.
var _last_nav_assist_held := false


func peek_input() -> InputDataV2:
	return last_input


func get_input() -> InputDataV2:
	if mode == Mode.REPLAY:
		if playback_index < playback_buffer.size():
			var entry = playback_buffer[playback_index]
			var d = InputDataV2.new()
			if typeof(entry) == TYPE_DICTIONARY and entry.has("input"):
				d.from_dict(entry["input"])
			else:
				d.from_dict(entry)
			playback_index += 1
			last_input = d
			return d
		else:
			# Buffer ended, return null to signal end of replay
			return null
	else:
		last_input = _read_live_input()
		# Modo asistido: va DESPUES de leer el hardware (el humano gana en el mismo tick) y
		# antes de que nadie grabe el frame. No corre con el input bloqueado ni con el puntero
		# liberado.
		if autopilot != null and hardware_input_enabled and not _gameplay_pointer_release_suppressed():
			# nav_assist (TAB o el slot R1 del Autonavegador) no viaja en el stream: lo que se
			# graba es lo que el autonavegador escribe en el frame, suficiente para reproducirlo.
			var nav_held: bool = _action_pressed("nav_assist") or _hud_slot_is_nav_assist(last_input)
			autopilot.apply(last_input, nav_held)
			_note_nav_assist(nav_held)
		return last_input


func _q(v):
	return round(v * 1000.0) / 1000.0

# Delta de camara (mismo espacio que el mouse: +y inclina hacia ARRIBA) desde los ejes
# crudos del stick derecho. `JOY_AXIS_3` = -1 con el stick arriba (SDL), asi que se niega;
# la preferencia invert_y NO se aplica aqui (la aplica una sola vez `axis_inv` al final).
static func look_delta_from_joy(joy_x: float, joy_y: float) -> Vector2:
	return Vector2(joy_x, -joy_y)

static func right_stick_response(stick: Vector2) -> Vector2:
	var raw: float = stick.length()
	if raw <= JOY_DEADZONE + 0.000001:
		return Vector2.ZERO
	var magnitude: float = clamp((raw - JOY_DEADZONE) / (1.0 - JOY_DEADZONE), 0.0, 1.0)
	return stick.normalized() * magnitude * (0.35 + 0.65 * magnitude)

func _apply_curve(v: Vector2, curve: Curve) -> Vector2:
	if not curve:
		return v
	
	var length = v.length()
	if length < 0.001:
		return Vector2.ZERO
		
	# Normalize input length 0-1 for curve lookup
	# Assuming joystick input is roughly 0-1.
	length = clamp(length, 0.0, 1.0)
	var curved_length = curve.interpolate(length)
	
	return v.normalized() * curved_length


func set_touch_ui_hint(active: bool) -> void:
	_touch_ui_hint_resolved = true
	_touch_ui_hint = active

func invalidate_touch_ui_hint() -> void:
	_touch_ui_hint_resolved = false

func _has_touch_ui() -> bool:
	if not _touch_ui_hint_resolved:
		_touch_ui_hint_resolved = true
		_touch_ui_hint = OS.has_touchscreen_ui_hint() or OS.get_name() == "Android" or OS.get_name() == "iOS"
		if not _touch_ui_hint and Engine.get_main_loop() and Engine.get_main_loop().root:
			var mobile_mgr = Engine.get_main_loop().root.get_node_or_null("MobileUIManager")
			if is_instance_valid(mobile_mgr) and mobile_mgr.has_method("is_touch_active"):
				_touch_ui_hint = mobile_mgr.is_touch_active()
	return _touch_ui_hint


# Target de interaccion actual del primer jugador vivo (grupo "player"). null si no hay
# ninguno: ahi el clic izquierdo dispara el tool equipado, no interactua.
func _current_interactable():
	var loop = Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return null
	var players = (loop as SceneTree).get_nodes_in_group("player")
	for p in players:
		if not is_instance_valid(p):
			continue
		var target = p.get("_current_interactable")
		if target != null and is_instance_valid(target):
			return target
	return null


func _is_digital_move_vector(v: Vector2) -> bool:
	# Keyboard-style movement yields exact 0/1 action strengths.
	# We use this to avoid forcing sprint on desktop keyboard movement.
	var x = abs(v.x)
	var y = abs(v.y)
	var x_is_digital = is_equal_approx(x, 0.0) or is_equal_approx(x, 1.0)
	var y_is_digital = is_equal_approx(y, 0.0) or is_equal_approx(y, 1.0)
	return x_is_digital and y_is_digital



# Inversion manual de los ejes analogos (Opciones -> Invertir X / Invertir Y).
# Un firmware que reporta los ejes al reves lo hace en los dos sticks a la vez, asi
# que la MISMA preferencia corrige movimiento y camara. No se detecta por dispositivo:
# la huella no es fiable y el paquete tiene que ser universal. Default: sin invertir.
# Se resuelve sin instancia porque VirtualMouse/RemoteControlHome leen las acciones
# cursor_* del InputMap directo (no pasan por step()) y necesitan el mismo signo.
static func axis_inversion() -> Vector2:
	var sm = _settings_manager()
	var ix := false
	var iy := false
	if sm != null:
		if "invert_x" in sm:
			ix = bool(sm.invert_x)
		if "invert_y" in sm:
			iy = bool(sm.invert_y)
	return Vector2(-1.0 if ix else 1.0, -1.0 if iy else 1.0)

static func wants_axis_inversion() -> bool:
	var inv := axis_inversion()
	return inv.x < 0.0 or inv.y < 0.0

static func _settings_manager():
	var loop = Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return null
	var root = (loop as SceneTree).root
	if root == null:
		return null
	return root.get_node_or_null("SettingsManager")

func _ensure_axis_profile_resolved() -> void:
	var inv := axis_inversion()
	var has_x := inv.x < 0.0
	var has_y := inv.y < 0.0
	_axis_profile_resolved = true
	handheld_axis_correction_enabled = has_x or has_y
	handheld_axis_profile = "manual_invert_xy" if (has_x and has_y) else ("manual_invert_x" if has_x else ("manual_invert_y" if has_y else "none"))
	_invert_joy_move_x = has_x
	_invert_joy_move_y = has_y and not canonical_move_y
	_invert_joy_look_x = has_x
	_invert_joy_look_y = has_y


func _action_strength(action_name: String) -> float:
	if not InputMap.has_action(action_name):
		return 0.0
	return Input.get_action_strength(action_name)


func _action_pressed(action_name: String) -> bool:
	if not InputMap.has_action(action_name):
		return false
	return Input.is_action_pressed(action_name)


func _action_just_pressed(action_name: String) -> bool:
	if not InputMap.has_action(action_name):
		return false
	return Input.is_action_just_pressed(action_name)


# FD-324 F4: el slot donde el jugador fijó el Autonavegador también conduce mientras se
# mantiene, sin un frame de input nuevo. El slot sale del stream (hud_slot), así que el
# replay re-deriva el mismo hold; SuitOS sólo aporta qué pantalla está en ese slot.
# FD-325: solo el slot del Autonavegador conduce (nunca un gatillo), y se respeta la supresión
# de hombros del SuitOS (en ese estado no hay hold que seguir).
func _hud_slot_is_nav_assist(d: InputDataV2) -> bool:
	if d == null or int(d.hud_slot) <= 0:
		return false
	var suit = _suit_os()
	if suit == null or not suit.has_method("is_nav_assist_slot"):
		return false
	if "shoulder_slots_suppressed" in suit and bool(suit.get("shoulder_slots_suppressed")):
		return false
	return bool(suit.is_nav_assist_slot(int(d.hud_slot) - 1))


# FD-325: en gameplay los slots de gatillo (slot_2 = L2, slot_4 = R2) NO se publican cuando
# SuitOS reserva los gatillos para gameplay; en hud_mode el overlay los usa completos.
func _slot_publishes_in_gameplay(n: int) -> bool:
	if not HUD_TRIGGER_SLOTS.has(n):
		return true
	var suit = _suit_os()
	if suit == null:
		return true
	if suit.has_method("is_hud_mode_active") and bool(suit.is_hud_mode_active()):
		return true
	if suit.has_method("triggers_are_reserved_for_gameplay"):
		return not bool(suit.triggers_are_reserved_for_gameplay())
	return true


func _note_active_device(d: InputDataV2) -> void:
	var device := _classify_active_device(d)
	if device != "":
		last_input_device = device


# Clasificación pura de la fuente viva del frame (sin escribir estado): "" si no hubo actividad.
# La extracción del dedo táctil vive acá para poder probarla por dispositivo sin carreras del
# bucle del jugador sobre el MISMO proveedor.
func _classify_active_device(d: InputDataV2) -> String:
	if _gamepad_activity():
		return INPUT_DEVICE_GAMEPAD
	if _keyboard_activity(d):
		# Un dedo apoyado en un control tactil sintetiza Input.action_press, que es
		# indistinguible de teclado por la accion sola: la marca de control táctil
		# (léase MobileUIManager, antes que este provider en _input) decide. El mouse
		# real sigue contando como teclado aunque quede la ventana del fantasma del X11.
		var real_mouse: bool = d != null and (d.hardware_mouse_active
			or d.mouse_delta.length_squared() > 0.0001 or d.zoom_delta != 0.0)
		if real_mouse or not touch_control_is_held():
			return INPUT_DEVICE_KEYBOARD
		return INPUT_DEVICE_TOUCH
	if pointer_is_from_touch():
		return INPUT_DEVICE_TOUCH
	return ""


func _gamepad_activity() -> bool:
	for device in Input.get_connected_joypads():
		for axis in [JOY_AXIS_0, JOY_AXIS_1, JOY_AXIS_2, JOY_AXIS_3,
				JOY_AXIS_4, JOY_AXIS_5, JOY_ANALOG_L2, JOY_ANALOG_R2]:
			if abs(Input.get_joy_axis(device, axis)) > JOY_DEADZONE:
				return true
	return false


# Usa la muestra ya armada `d`, no los acumuladores: mouse_delta_accum/zoom_delta_accum ya
# se vaciaron al leer este frame.
func _keyboard_activity(d: InputDataV2) -> bool:
	if d != null and (d.hardware_mouse_active or d.mouse_delta.length_squared() > 0.0001
			or d.zoom_delta != 0.0):
		return true
	for action in _tracked_actions():
		if _action_pressed(action):
			return true
	if Input.is_mouse_button_pressed(BUTTON_LEFT) or Input.is_mouse_button_pressed(BUTTON_RIGHT):
		return true
	return false


# Acciones de teclado/raton que no pasan por el stick. Se arma una vez.
func _tracked_actions() -> Array:
	if _device_action_cache.empty():
		_device_action_cache = ["jump", "run", "crouch", "interact", "focus",
			"rotate_left", "rotate_right", "tool_fire_primary", "tool_fire_secondary",
			"cargol_ability", "hud_mode", "nav_assist", "rope_grapple", "thruster_boost",
			"slot_1", "slot_2", "slot_3", "slot_4"]
	return _device_action_cache


# Ultimo dispositivo vivo ("keyboard" / "gamepad" / "touch"). Presentacion, no gameplay.
func get_active_input_device() -> String:
	return last_input_device


func _note_nav_assist(held: bool) -> void:
	if held == _last_nav_assist_held:
		return
	_last_nav_assist_held = held
	var suit = _suit_os()
	if suit != null and suit.has_method("note_nav_assist"):
		suit.note_nav_assist(held)


func _suit_os():
	var loop = Engine.get_main_loop()
	if loop == null or not (loop is SceneTree):
		return null
	return (loop as SceneTree).root.get_node_or_null("SuitOS")


func _read_live_input() -> InputDataV2:
	var d = InputDataV2.new()

	if hardware_input_enabled:
		_ensure_axis_profile_resolved()
		var axis_inv := axis_inversion()
		var move_inversion := Vector2(axis_inv.x, 1.0 if canonical_move_y else axis_inv.y)

		var raw_move_vec = Vector2(
			_action_strength("move_right") - _action_strength("move_left"),
			_action_strength("move_backward") - _action_strength("move_forward")
		)
		# Las acciones move_* tambien leen el stick, y pueden ser el unico camino si el
		# runtime no expone get_joy_axis. Se invierten igual, salvo el vector digital de
		# teclado (0/1 exactos), para que la correccion cubra las dos fuentes.
		if not _is_digital_move_vector(raw_move_vec):
			raw_move_vec = raw_move_vec * move_inversion

		d.jump = _action_pressed("jump")
		d.sprint = _action_pressed("run")
		d.thruster_boost = _action_pressed("thruster_boost")
		d.crouch = _action_pressed("crouch")
		d.interact = _action_just_pressed("interact")
		d.interact_held = _action_pressed("interact")
		d.focus = _action_just_pressed("focus")
		d.rotate_left = _action_pressed("rotate_left")
		d.rotate_right = _action_pressed("rotate_right")
		d.roll_left = _action_pressed("zero_g_roll_left")
		d.roll_right = _action_pressed("zero_g_roll_right")
		# tool_fire_primary es la unica accion en el boton izquierdo, que es el que aprieta el
		# puntero fantasma del touch en cada toque. Se suprime salvo que venga de un boton tactil
		# explicito (FireButton), que la sintetiza con Input.action_press.
		d.tool_fire_primary = _action_pressed("tool_fire_primary") \
			and (not pointer_is_from_touch() or touch_action_is_explicit("tool_fire_primary"))
		d.tool_fire_secondary = _action_pressed("tool_fire_secondary")
		d.cargol_ability = _action_pressed("cargol_ability")
		# Cuerda grabada: hold + flanco, para que el replay con gancho no diverja.
		d.rope_grapple = _action_pressed("rope_grapple")
		d.rope_grapple_pressed = _action_just_pressed("rope_grapple")
		# C2: el clic COMPARTIDO (botón izquierdo) cede ante interact cuando hay un interactuable
		# apuntado/en prompt (target vivo). La prioridad es de ese clic compartido: controles
		# independientes (E, botón de gamepad, touch) no se cancelan entre sí, así que solo se
		# suprime el disparo si la fuente viva del interact es el propio botón izquierdo.
		if (d.interact or d.interact_held) and _current_interactable() != null \
				and Input.is_mouse_button_pressed(BUTTON_LEFT):
			d.tool_fire_primary = false
		d.hud_mode = _action_pressed("hud_mode")
		d.hud_slot = 0
		for n in range(1, 5): # HudSlots.COUNT; la primera sostenida gana
			if _slot_publishes_in_gameplay(n) and _action_pressed("slot_%d" % n):
				d.hud_slot = n
				break
		# La cruceta, que en modo HUD no es camara: pasos por la lista del dial y del drawer.
		# Las flechas (ui_up/ui_down, built-in) son el equivalente de teclado de la cruceta:
		# ya viven en el InputMap y ningun otro sistema de gameplay las lee.
		d.hud_nav = 0
		if _action_pressed("camera_up") or _action_pressed("ui_up"):
			d.hud_nav = -1
		elif _action_pressed("camera_down") or _action_pressed("ui_down"):
			d.hud_nav = 1
		d.hud_widget_activate_slot = hud_widget_activate_slot
		hud_widget_activate_slot = -1
		_resolve_flight_l1_button(d)

		# --- JOYSTICK SPRINT (Physical) ---
		var joy_move_x = _joy_axis(JOY_AXIS_0) * move_inversion.x
		var joy_move_y = _joy_axis(JOY_AXIS_1) * move_inversion.y
		var joy_move = Vector2(
			joy_move_x,
			joy_move_y
		)
		var move_source_vec = raw_move_vec
		if joy_move.length() > JOY_DEADZONE:
			move_source_vec = joy_move
			d.analog_move_active = true
		elif raw_move_vec.length() > 0.001:
			# El joystick virtual empuja las MISMAS acciones que el teclado, solo que con
			# fuerza analogica, asi que un vector no digital delata al stick. A deflexion
			# maxima entrega 1.0 exacto y pasaria por teclado: en un dispositivo tactil no
			# hay teclado con el que confundirlo, todo movimiento es del stick de pantalla.
			d.analog_move_active = _has_touch_ui() or not _is_digital_move_vector(raw_move_vec)
		d.move_vec = _apply_curve(move_source_vec, move_response_curve)
		d.move_vec *= joy_move_sensitivity
		d.move_vec.x = _q(d.move_vec.x)
		d.move_vec.y = _q(d.move_vec.y)
		if joy_move.length() > 0.8:
			d.sprint = true
		
		# --- VIRTUAL/ANALOG AUTO SPRINT ---
		# Keep auto sprint for analog-like input, but do not force sprint for digital keyboard vectors.
		# Con histeresis: en el borde (~0.85) la deflexion del stick oscila y hace titilar
		# sprint frame a frame; el flicker alternaba return_to_neutral del head-look del
		# animador y se veia como wobble de la cabeza en fps bajos.
		if not _is_digital_move_vector(move_source_vec):
			var move_speed: float = d.move_vec.length()
			if move_speed > 0.85:
				_auto_sprint_engaged = true
			elif move_speed < 0.7:
				_auto_sprint_engaged = false
			if _auto_sprint_engaged:
				d.sprint = true

		# Acumula y consume mouse_delta localmente
		var mouse_d = Vector2(_q(mouse_delta_accum.x), _q(-mouse_delta_accum.y))
		mouse_d *= hardware_look_sensitivity
		d.hardware_mouse_active = mouse_d.length() > 0.1

		# --- JOYSTICK CAMERA (Right Stick) ---
		# Signo Y: JOY_AXIS_3 vale -1 con el stick hacia ARRIBA (convencion SDL/hardware), y
		# `PlayerControllerV2` inclina con `pitch -= mouse_delta.y`. Por eso aqui se niega: el
		# stick arriba debe dar mouse_delta.y > 0 (camara hacia arriba, igual que D-pad y mouse).
		# NO invertir de nuevo: `_invert_joy_look_y` es solo el espejo de Opciones y la inversion
		# real (invert_y) se aplica una sola vez al final con `axis_inv`.
		var joy_look_x = _joy_axis(JOY_AXIS_2)
		var joy_look_y = _joy_axis(JOY_AXIS_3)
		var joy_look = look_delta_from_joy(joy_look_x, joy_look_y)
		if joy_look.length() > JOY_DEADZONE:
			joy_look = _apply_curve(right_stick_response(joy_look), camera_response_curve)
			mouse_d += joy_look * joy_look_sensitivity * RIGHT_STICK_LOOK_GAIN

		# --- D-PAD CAMERA (Digital) ---
		# En juego el D-pad es camara (izq/der gira, arriba/abajo inclina; +Y es arriba, como el
		# stick). En el modo HUD el overlay la apaga: ahi el D-pad navega la UI (ui_*).
		if digital_camera_enabled:
			var digital_look := Vector2(
				_action_strength("camera_right") - _action_strength("camera_left"),
				_action_strength("camera_up") - _action_strength("camera_down")
			)
			# Mismo resguardo que el zoom digital: hay handhelds que comparten indices entre el
			# click del stick y el D-pad, asi que con el stick de movimiento activo no inclina.
			if joy_move.length() > 0.4:
				digital_look.y = 0.0
			if digital_look.length_squared() > 0.001:
				_digital_camera_ramp = min(_digital_camera_ramp + digital_camera_ramp_per_tick, 1.0)
			else:
				_digital_camera_ramp = 0.0
			var ramp: float = _digital_camera_ramp
			if digital_camera_accel_curve:
				ramp = clamp(digital_camera_accel_curve.interpolate(_digital_camera_ramp), 0.0, 1.0)
			var digital_scale: float = lerp(1.0, digital_camera_max_scale, ramp)
			mouse_d += digital_look * joy_look_sensitivity * digital_scale

		# --- TOUCH CAMERA (from TouchCameraControls) ---
		if _touch_camera_drag.length_squared() > 0.001:
			mouse_d += _touch_camera_drag
			_touch_camera_drag = Vector2.ZERO

		# La inversion manual abarca el control completo (mouse, stick, D-pad y arrastre
		# tactil): si el firmware da vuelta un stick, tambien da vuelta la camara.
		d.mouse_delta = Vector2(mouse_d.x * axis_inv.x, mouse_d.y * axis_inv.y)

		# --- ZOOM ---
		var digital_zoom = (_action_strength("zoom_out") - _action_strength("zoom_in")) * DIGITAL_ZOOM_SENSITIVITY
		
		# Robustness: Many handhelds/controllers overlap Stick Click with D-pad indices.
		# If the movement stick is active, we ignore digital (button-based) zoom to avoid accidents.
		if joy_move.length() > 0.4:
			digital_zoom = 0.0
			
		d.zoom_delta = zoom_delta_accum + digital_zoom + _touch_camera_zoom
		_touch_camera_zoom = 0.0

		# --- REEL DE CUERDA (FD-325 B) ---
		# Reel unificado: la rueda (add_rope_reel) y el gatillo izquierdo LT (retrae,
		# proporcional al gatillo) se combinan aquí y viajan en el stream. La escena de cuerda
		# decide si aplica el reel (sólo con cuerda enganchada); sin cuerda se ignora.
		# LT = recoger (−), rueda arriba = recoger (−), rueda abajo = alargar (+).
		d.reel_dir = reel_delta_accum - _left_trigger_axis()
		if touch_action_is_explicit(ROPE_REEL_TOUCH) and _action_pressed(ROPE_REEL_TOUCH):
			d.reel_dir -= 1.0

	# Limpiamos los acumuladores real aquí SIEMPRE para evitar fugas si se re-activa
	mouse_delta_accum = Vector2()
	zoom_delta_accum = 0.0
	reel_delta_accum = 0.0

	# Gate global: puntero liberado por el juego en gameplay (no HUD, no pausa, sin UI que lo
	# pida). Se anulan SOLO los intents de gameplay, para que el hardware no llegue a ningun
	# control (jugador, Cargol, herramientas). El cursor virtual se mueve por las acciones
	# cursor_* fuera de este proveedor, y los campos de HUD (hud_nav/hud_slot/hud_mode) se
	# conservan porque no son control de personaje. Recapturar (clic izquierdo) lo levanta solo.
	if _gameplay_pointer_release_suppressed():
		_zero_gameplay_intents(d)

	# FD-325: ultimo dispositivo vivo (solo presentacion). Va al final, con los acumuladores
	# ya consumidos, para no contar como actividad un mouse_delta que nadie uso.
	if hardware_input_enabled:
		_note_active_device(d)
		# F1: flancos de reinicio. Polling puro, fuera de InputDataV2 (no viaja al replay).
		_poll_restart_island()

	return d

# Neutraliza el control de personaje/herramientas sin tocar los campos de HUD.
func _zero_gameplay_intents(d: InputDataV2) -> void:
	d.move_vec = Vector2.ZERO
	d.analog_move_active = false
	d.jump = false
	d.sprint = false
	d.thruster_boost = false
	d.crouch = false
	d.interact = false
	d.interact_held = false
	d.focus = false
	d.rotate_left = false
	d.rotate_right = false
	d.roll_left = false
	d.roll_right = false
	d.tool_fire_primary = false
	d.tool_fire_secondary = false
	d.cargol_ability = false
	d.mouse_delta = Vector2.ZERO
	d.zoom_delta = 0.0
	d.reel_dir = 0.0
	d.rope_grapple = false
	d.rope_grapple_pressed = false
	d.fov_override = -1.0
	d.hardware_mouse_active = false


func set_replay_data(data: Array):
	playback_buffer = data
	playback_index = 0
	mode = Mode.REPLAY

func set_live_mode():
	playback_buffer.clear()
	playback_index = 0
	mode = Mode.LIVE

func add_touch_camera_drag(delta: Vector2) -> void:
	_touch_camera_drag += delta
	if delta.length_squared() > 0.0001:
		last_input_device = INPUT_DEVICE_TOUCH

func add_touch_camera_zoom(delta: float) -> void:
	_touch_camera_zoom += delta
	if delta != 0.0:
		last_input_device = INPUT_DEVICE_TOUCH

# FD-325 B: entrada de reel acumulativo (rueda del mouse; también admite entradas externas).
# Signo: <0 recoge, >0 alarga. Se combina con LT en get_input() y viaja en el stream
# (InputDataV2.reel_dir), así el replay/fantasma reproducen el reel.
func add_rope_reel(delta: float) -> void:
	reel_delta_accum += delta
