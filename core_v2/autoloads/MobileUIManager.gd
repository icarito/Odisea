extends CanvasLayer

const MobileUI = preload("res://core_v2/ui/MobileUI.tscn")
# FD-316 (tareas GG/II): en tier LOW los controles tactiles no se dibujan hasta el primer
# toque real (el Anbernic usa pad fisico y el hint del SO mentia). Interruptor propio
# ODISEA_LOW_UI_TOUCH_LAZY (default ON); el maestro ODISEA_LOW_UI_OPT sigue mandando.
const LowUiOptScript = preload("res://core_v2/systems/LowUiOpt.gd")

# El modo tactil se prende con un toque y se apaga por inactividad (touch_idle_timeout). Lo escucha
# quien se oculta junto con los controles tactiles (los widgets del HUD, SuitOSWidgetHost).
signal touch_active_changed(active)

export(float) var touch_idle_timeout := 15.0
const TOUCH_POINTER_GRACE_MSEC := 250
# En desktop el jugador tiene el mouse a mano: el modo tactil se suelta enseguida. El timeout
# largo del export sigue siendo el del telefono, donde solo sirve para auto-ocultar la UI.
const DESKTOP_TOUCH_IDLE_TIMEOUT := 2.0
# El puntero fantasma del touch tambien manda motion; el mouse de verdad se mueve de a mas de
# un par de pixeles, el fantasma en modo capturado se movia de a uno.
const MOUSE_WAKE_PIXELS := 2.0
# Un toque corto en una zona vacia (ni control tactil, ni widget, ni algo con que interactuar)
# oculta la UI tactil como si hubiera pasado el tiempo de inactividad: el jugador despeja la
# pantalla a proposito. Arrastrar o cualquier otra actividad la vuelve a mostrar. Mismos umbrales
# que el tap de interactuar de PlayerControllerV2.
const CLEAR_TAP_MAX_MSEC := 350
const CLEAR_TAP_MAX_DISTANCE := 24.0
# Fade de la UI tactil: apagado lento (el jugador despeja la pantalla), encendido
# rapido (responder al toque sin latencia percibida). Se anima modulate.a del
# Container; en tier LOW es instantaneo (ver _is_ui_fade_enabled).
const UI_FADE_IN_TIME := 0.15
const UI_FADE_OUT_TIME := 0.5

var _mobile_ui: CanvasLayer = null
var _touch_camera: TouchCameraControls = null
var _is_mobile := false
var _is_touch_active := false
# Tarea HH: llego al menos un InputEventScreenTouch real. No se usa OS.has_touchscreen_ui_hint()
# como gate porque miente: en el Anbernic (FRT/SDL, RG351V sin pantalla tactil) devuelve true y
# los controles tactiles quedaban instanciados como overdraw puro en tier LOW. Seam para tests:
# se puede pisar para simular que ya hubo un toque.
var _touch_seen := false
var _touch_idle_timer := 0.0
var _touch_pointer_until := 0
var _touch_trackers := [] # controles tactiles que llevan su propio _touch_index
var _mouse_capture_suspended := false
var _is_cinematic_active := false
var _cinematic_manager: Node = null
var _is_zero_g := false
var _spin_controls_active := false
# F1: esquema táctil de CARRERA (switch "race_touch"). Lo activa una escena de carrera al entrar
# (set_race_touch_layout / set_spin_controls_active(true, "race_touch")) y se restaura al salir.
# En modo carrera el joystick queda para movimiento, el arrastre derecho para la cámara, el
# bloque de J/Crouch/HUD/Fuego se oculta y en el borde derecho aparecen CUERDA/PROPULSOR (columna)
# + SALTO, y un tap sobre el área de juego salta. Toca SOLO la capa táctil: no altera acciones.
var _race_touch_layout := false
var _touch_held_prev := false
# F1: pulsos de tap (salto/comandos). action_name -> ticks de física restantes apretada. Ver
# pulse_touch_action(): un press+release en el mismo frame se anularía en Godot 3.
const PULSE_PHYSICS_TICKS := 2
var _touch_pulses := {}
var _tracked_controller_manager: Node = null
var _clear_tap_index := -1
var _clear_tap_start := Vector2.ZERO
var _clear_tap_msec := 0
var _clear_tap_was_active := false
# Estado del fade del Container: alpha actual, destino y velocidad (1/seg).
var _ui_alpha := 1.0
var _ui_fade_target := 1.0
var _ui_fade_speed := 0.0

func _ready() -> void:
	layer = 100
	
	# Solo Android/iOS son tactiles por plataforma y arrancan mobile de una. El resto de
	# plataformas con pantalla tactil —o que MIENTEN diciendo que la tienen, como el Anbernic
	# FRT/SDL— se activan recien con el primer InputEventScreenTouch real (ver _input mas
	# abajo). No se consulta OS.has_touchscreen_ui_hint(): en el Anbernic daba true sin
	# pantalla tactil y dejaba los controles como overdraw puro en tier LOW.
	_is_mobile = OS.get_name() == "Android" or OS.get_name() == "iOS"
	_is_touch_active = _is_mobile
	_touch_idle_timer = 0.0
	
	if _is_mobile:
		_spawn_mobile_ui()
	
	_connect_cinematic_manager()
	_refresh_mobile_ui_visibility()
	set_process(true)

func _input(event: InputEvent) -> void:
	# Antes de que este mismo toque prenda el modo tactil: solo se despeja lo que ya estaba a la vista.
	var was_touch_active := _is_touch_active
	if event is InputEventScreenTouch or event is InputEventScreenDrag:
		_touch_seen = true
		_touch_idle_timer = 0.0
		_touch_pointer_until = OS.get_ticks_msec() + TOUCH_POINTER_GRACE_MSEC
		var ui_was_visible := is_instance_valid(_mobile_ui) and _mobile_ui.visible
		# Los controles hijos (joystick, botones, cámara) están ANTES que este autoload en _input
		# y consumen el evento: el primer toque sobre una zona activa no llega hasta acá. Si ya
		# hay un dedo apoyado, el modo táctil se prende igual (idempotente; sin re-inyectar).
		if not _is_touch_active:
			_activate_touch()
		_suspend_mouse_capture()
		# Lección X11 (grab del puntero secuestra la secuencia táctil y se pierden los releases):
		# al APOYAR un dedo nuevo (ScreenTouch press), cualquier tecla/pad que quedó trabado como
		# "sostenido" se libera. NO en cada ScreenDrag: un arrastre del dedo que sostiene un botón
		# (p. ej. PROPULSOR) llegaría acá y soltaría su acción, dejándolo apretado en pantalla pero
		# sin efecto. El provider además salta las acciones que un botón mantiene explícitamente.
		if event is InputEventScreenTouch:
			if event.pressed:
				_release_stale_hardware_actions()
			_track_clear_tap(event, was_touch_active)
			_reinject_first_touch(event, ui_was_visible)
	elif event is InputEventMouseMotion and _is_touch_active and not _is_mobile:
		# Histeresis: el mouse de verdad recupera el mando en el acto, sin esperar el timeout.
		# El puntero fantasma del touch tambien manda motion, asi que se descarta con la ventana
		# del dedo (y con el umbral, por si llega un motion suelto justo despues).
		if not is_pointer_from_touch() and event.relative.length() > MOUSE_WAKE_PIXELS:
			_deactivate_touch()
			_restore_mouse_capture()

# Con la UI oculta, el toque la muestra (y ahi queda); con la UI a la vista, la oculta.
func _track_clear_tap(event: InputEventScreenTouch, was_touch_active: bool) -> void:
	if event.pressed:
		if _clear_tap_index == -1 and _is_empty_screen_point(event.position):
			_clear_tap_index = event.index
			_clear_tap_start = event.position
			_clear_tap_msec = OS.get_ticks_msec()
			_clear_tap_was_active = was_touch_active
		return
	if event.index != _clear_tap_index:
		return
	_clear_tap_index = -1
	if _clear_tap_was_active and OS.get_ticks_msec() - _clear_tap_msec <= CLEAR_TAP_MAX_MSEC \
			and event.position.distance_to(_clear_tap_start) <= CLEAR_TAP_MAX_DISTANCE \
			and not _player_has_interactable():
		_deactivate_touch()

# Tarea HH: en web/desktop tactil la UI nace con este mismo toque, asi que los controles no
# existian cuando el evento paso por la GUI y el primer toque se perderia (solo revelaria la UI).
# Se re-inyecta UNA vez para que llegue a su control (joystick/boton). Android/iOS ya tenian la
# UI y no se re-inyecta nada para no duplicar el toque; un toque en zona vacia tampoco (ese solo
# muestra la UI). La re-inyeccion vuelve a entrar aca, pero con la UI ya visible no se repite.
func _reinject_first_touch(event: InputEventScreenTouch, ui_was_visible: bool) -> void:
	if not event.pressed or _is_mobile or ui_was_visible:
		return
	if not is_instance_valid(_mobile_ui) or not _mobile_ui.visible:
		return
	if not is_point_on_touch_controls(event.position):
		return
	var tree := get_tree()
	if tree == null or tree.root == null:
		return
	# SceneTree.input_event() espera coordenadas de VENTANA y las re-escala a viewport (relacion
	# window_size/size del root). El evento que llega a _input ya viene en espacio de viewport,
	# asi que se le deshace esa escala para que el toque re-inyectado caiga donde el jugador lo
	# apoyo (importa con render_scale / content scale, como en el Anbernic).
	var reinjected: InputEventScreenTouch = event.duplicate() as InputEventScreenTouch
	if reinjected == null:
		return
	var window := Vector2(OS.window_size)
	var viewport_size := tree.root.size
	if window.x > 0.0 and window.y > 0.0 and viewport_size.x > 0.0 and viewport_size.y > 0.0:
		reinjected.position = Vector2(event.position.x * window.x / viewport_size.x,
			event.position.y * window.y / viewport_size.y)
	tree.input_event(reinjected)

# Nada que tocar ahi: ni un control tactil ni un widget de slot.
func _is_empty_screen_point(point: Vector2) -> bool:
	if is_point_on_touch_controls(point):
		return false
	for host in get_tree().get_nodes_in_group("hud_widget_host"):
		if host.widget_at(point):
			return false
	return true

# Con algo al alcance el toque es "interactuar" (PlayerControllerV2): no despeja la pantalla.
func _player_has_interactable() -> bool:
	var session = get_node_or_null("/root/SessionManager")
	var player = session.get("player") if session != null else null
	return is_instance_valid(player) and is_instance_valid(player.get("_current_interactable"))

# Solo apaga el MODO tactil (UI y pistas). El grab NO se devuelve aca a proposito: si volviera
# con el timeout, la proxima pulsacion se perderia otra vez -es el bug que arregla
# _suspend_mouse_capture()- porque el grab se roba la secuencia antes de que nadie la vea. El
# puntero se recupera cuando se mueve el mouse de verdad, que es cuando hace falta.
func _deactivate_touch() -> void:
	_is_touch_active = false
	# Ningun control tactil puede quedar apoyado al apagarse el modo (idle, clear-tap o mouse real
	# recuperando el mando), asi que tampoco puede quedar una accion explicita colgada.
	_explicit_touch_actions.clear()
	emit_signal("touch_active_changed", false)
	_reset_move_joystick()
	_notify_input_provider_touch_active(false)
	_refresh_mobile_ui_visibility()


func _activate_touch() -> void:
	# _is_mobile queda intacto: es "la plataforma es Android/iOS", no "hay touch ahora".
	# Esto tambien lo llama _process cuando joystick o botones consumieron el evento antes de
	# que este autoload lo viera: si ya los estan usando, deben reaparecer en ese mismo frame.
	_touch_idle_timer = 0.0
	if _touch_ui_suppressed():
		_is_touch_active = false
		return
	if _is_touch_active:
		_refresh_mobile_ui_visibility()
		return
	_is_touch_active = true
	emit_signal("touch_active_changed", true)
	if not is_instance_valid(_mobile_ui):
		_spawn_mobile_ui()
	_notify_input_provider_touch_active(true)
	_refresh_mobile_ui_visibility()


# Capturar el mouse (MOUSE_MODE_CAPTURED) hace XGrabPointer, y con un grab de puntero activo X11
# le entrega la secuencia tactil al cliente que tiene el grab: al oyente de touch le llega un
# TouchEnd apenas el dedo se mueve, asi que el joystick se resetea solo -"se pierde el touch al
# arrastrar"- y el resto del gesto aparece como motion de mouse. En modo tactil no hace falta
# capturar: HIDDEN esconde el cursor SIN grab (solo CAPTURED y CONFINED* graban), asi el arrastre
# llega completo. SessionManager._wants_mouse_capture() deja de reafirmar mientras dure.
func _suspend_mouse_capture() -> void:
	if _is_mobile:
		return # Android/iOS nunca captura; ahi no hay grab que soltar
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_HIDDEN)
		_mouse_capture_suspended = true


func is_mouse_capture_suspended() -> bool:
	return _mouse_capture_suspended


func _restore_mouse_capture() -> void:
	if not _mouse_capture_suspended:
		return
	_mouse_capture_suspended = false
	if Input.get_mouse_mode() == Input.MOUSE_MODE_HIDDEN:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _any_touch_control_held() -> bool:
	for ctrl in _touch_trackers:
		if is_instance_valid(ctrl) and ctrl._touch_index != -1:
			return true
	return false

# Espejo público del dedo apoyado: InputProviderV2 lo usa para no clasificar como teclado el input
# sintetizado por un botón táctil (Input.action_press) y para el badge de dispositivo.
func any_touch_control_held() -> bool:
	return _any_touch_control_held()

# Lección del grab de X11 / Android back: cuando el touch toma el control, no debe quedar ninguna
# tecla/pad "sostenida" a medias. Delega en el proveedor activo (exclusivo de su capa de input).
func _release_stale_hardware_actions() -> void:
	var provider = _get_active_input_provider()
	if provider and provider.has_method("release_stale_hardware_actions"):
		provider.release_stale_hardware_actions()


func _collect_touch_trackers(node: Node) -> void:
	if "_touch_index" in node:
		_touch_trackers.append(node)
	for child in node.get_children():
		_collect_touch_trackers(child)


# El servidor X emula un puntero a partir del touch y NO lo suprime: XI2 solo lo hace si el
# cliente pide los eventos tactiles en el dispositivo master, y Godot los pide en XIAllDevices.
# Asi que cada toque en una pantalla tactil de escritorio llega ADEMAS como click y motion de
# mouse REAL (device 0: ni el device ni el evento lo delatan; el emulado propio de Godot, que si
# trae device -1, ni siquiera dispara acciones porque el InputMap filtra por device). Eso prendia
# tool_fire_primary -la unica accion en el boton izquierdo- con cada arrastre del joystick, y
# movia la camara doble, porque el arrastre ya entra por TouchCameraControls.
# Lo unico que delata al fantasma es que hay un dedo apoyado. Es una ventana de tiempo y no un
# contador de dedos a proposito: con el arbol pausado este _input no corre, y un contador se
# quedaria trabado en "hay un dedo" para siempre. La gracia cubre que el click del X server
# llega un toque despues del TouchEnd.
func is_pointer_from_touch() -> bool:
	return OS.get_ticks_msec() < _touch_pointer_until


func _notify_input_provider_touch_active(active: bool) -> void:
	var provider = _get_active_input_provider()
	if provider and provider.has_method("set_touch_ui_hint"):
		provider.set_touch_ui_hint(active)

func _spawn_mobile_ui() -> void:
	if _mobile_ui:
		return
	if _touch_ui_suppressed():
		# Tarea HH: sin touch real en tier LOW no se instancia siquiera la escena.
		return
	_mobile_ui = MobileUI.instance()
	add_child(_mobile_ui)
	# El root del .tscn nace visible=true; la visibilidad real la decide el refresh.
	_mobile_ui.visible = false
	_snap_ui_alpha(0.0)
	_touch_trackers.clear()
	_collect_touch_trackers(_mobile_ui)
	
	_apply_spin_controls_state()
	_touch_camera = _get_touch_camera_control()
	if _touch_camera:
		_touch_camera.connect("camera_drag", self, "_on_camera_drag")
		_touch_camera.connect("camera_zoom", self, "_on_camera_zoom")
	
	_refresh_mobile_ui_visibility()

func _apply_spin_controls_state() -> void:
	var controls = _get_spin_controls()
	if controls != null and controls.has_method("set_spin_controls_active"):
		controls.set_spin_controls_active(_spin_controls_active)

func _connect_cinematic_manager() -> void:
	_cinematic_manager = get_node_or_null("/root/CinematicManager")
	if not is_instance_valid(_cinematic_manager):
		_is_cinematic_active = false
		return
	if not _cinematic_manager.is_connected("cinematic_started", self, "_on_cinematic_started"):
		_cinematic_manager.connect("cinematic_started", self, "_on_cinematic_started")
	if not _cinematic_manager.is_connected("cinematic_stopped", self, "_on_cinematic_stopped"):
		_cinematic_manager.connect("cinematic_stopped", self, "_on_cinematic_stopped")
	_is_cinematic_active = _is_script_cinematic_active()

func _is_script_cinematic_active() -> bool:
	if not is_instance_valid(_cinematic_manager):
		return false
	var active_requests = _cinematic_manager.get("_active_requests")
	if typeof(active_requests) != TYPE_DICTIONARY:
		return false
	for request_id in active_requests.keys():
		var request = active_requests.get(request_id)
		if request and str(request.source) == "legacy_direct":
			return true
	return false

func _refresh_mobile_ui_visibility() -> void:
	# Tarea HH: en tier LOW sin un touch real visto los controles no se dibujan (ni interceptan
	# toques). Interruptor propio (ODISEA_LOW_UI_TOUCH_LAZY); fuera de LOW o apagado se comporta
	# como siempre.
	if _touch_ui_suppressed():
		if is_instance_valid(_mobile_ui):
			_mobile_ui.visible = false
			_snap_ui_alpha(0.0)
		return
	# Also hide while paused: the touch controls (CanvasLayer 10/100) render above
	# the PauseMenu (CanvasLayer 50) and would otherwise intercept the touches meant
	# for the pause buttons, leaving the player unable to operate the menu on Android.
	_is_cinematic_active = _is_script_cinematic_active() or _is_script_input_block_active() or _is_replay_active()
	if not is_instance_valid(_mobile_ui):
		return
	var non_playable := _is_non_playable_scene()
	var paused := get_tree().paused
	var show_skip := _is_touch_active and _is_script_cinematic_active() and not non_playable and not paused
	# During a legacy cinematic (input blocked), show only the skip button so the
	# player can skip. Camera-zone-only cinematics keep the full UI (handled below).
	if show_skip:
		_mobile_ui.visible = true
		_snap_ui_alpha(1.0)
		_mobile_ui.set_skip_visible(true)
		_mobile_ui.set_zero_g_mode(false)
		_set_gameplay_controls_visible(false)
		_reset_move_joystick()
		return
	var should_show := _is_touch_active and not _is_cinematic_active and not non_playable and not paused
	# Pausa, cinemática o escena no jugable sacan la UI del medio YA: queda encima del
	# PauseMenu y no puede interceptar sus toques. El fade es solo para el apagado
	# normal del modo táctil (timeout, clear tap, mouse real).
	var instant := paused or _is_cinematic_active or non_playable
	_apply_mobile_ui_visibility(should_show, instant)
	if should_show:
		_mobile_ui.set_skip_visible(false)
		_mobile_ui.set_zero_g_mode(_is_zero_g)
		_set_gameplay_controls_visible(true)

# Aplica el estado deseado respetando el fade. `instant` (y el tier LOW) saltan la
# animación: el alpha va directo al destino y el visible se fija de una.
func _apply_mobile_ui_visibility(should_show: bool, instant: bool) -> void:
	if not is_instance_valid(_mobile_ui):
		return
	if should_show:
		_mobile_ui.visible = true
		if instant or not _is_ui_fade_enabled():
			_snap_ui_alpha(1.0)
		elif _ui_fade_target != 1.0:
			_ui_fade_target = 1.0
			_ui_fade_speed = 1.0 / UI_FADE_IN_TIME
		return
	if not _mobile_ui.visible:
		return
	# Empieza el ocultado: el joystick puede haber quedado con el dedo apoyado (el
	# árbol se pausa o una cinemática toma el control en medio del arrastre), así que
	# se resetea una sola vez, en la transición.
	var was_hiding := _ui_fade_target == 0.0
	if instant or not _is_ui_fade_enabled():
		_snap_ui_alpha(0.0)
		_mobile_ui.visible = false
	else:
		_ui_fade_target = 0.0
		_ui_fade_speed = 1.0 / UI_FADE_OUT_TIME
	if not was_hiding:
		_reset_move_joystick()

# El fade de la UI tactil es cosmético: en tier LOW (Mali/flat) se salta para no
# pagar el blend por frame. El gate ausente (tests aislados) deja el fade activo.
func _is_ui_fade_enabled() -> bool:
	var gate = get_node_or_null("/root/GLES3VendorGate")
	if gate == null:
		return true
	return not bool(gate.is_low_tier())

# Tarea HH: sin un InputEventScreenTouch real visto, los controles tactiles no se dibujan ni se
# procesan (ni se instancian). Android/iOS se saben tactiles por plataforma y arrancan activos.
# Interruptor propio (ODISEA_LOW_UI_TOUCH_LAZY, default ON en LOW): no cambia el aspecto.
# Fuera de LOW no cambia nada. `_touch_seen` es el seam para tests.
func _touch_ui_suppressed() -> bool:
	return LowUiOptScript.touch_lazy() and not _is_mobile and not _touch_seen

func _mobile_ui_container() -> Control:
	if not is_instance_valid(_mobile_ui):
		return null
	return _mobile_ui.get_node_or_null("Container") as Control

func _set_ui_alpha(alpha: float) -> void:
	var container := _mobile_ui_container()
	if container != null:
		container.modulate.a = alpha

# Fija el alpha sin animar (fin de fade, tier LOW, spawn, replay).
func _snap_ui_alpha(alpha: float) -> void:
	_ui_alpha = clamp(alpha, 0.0, 1.0)
	_ui_fade_target = _ui_alpha
	_ui_fade_speed = 0.0
	_set_ui_alpha(_ui_alpha)

func _step_mobile_ui_fade(delta: float) -> void:
	if _ui_alpha == _ui_fade_target:
		return
	var step := _ui_fade_speed * delta
	if _ui_alpha < _ui_fade_target:
		_ui_alpha = min(_ui_alpha + step, _ui_fade_target)
	else:
		_ui_alpha = max(_ui_alpha - step, _ui_fade_target)
	_set_ui_alpha(_ui_alpha)
	# Terminado el fade out, recién ahí se deja de dibujar (y de interceptar toques).
	if _ui_alpha == _ui_fade_target and _ui_fade_target == 0.0 and is_instance_valid(_mobile_ui):
		_mobile_ui.visible = false


func _reset_move_joystick() -> void:
	if not is_instance_valid(_mobile_ui):
		return
	var joystick = _mobile_ui.get_node_or_null("Container/MoveJoystick")
	if is_instance_valid(joystick):
		joystick.reset()

func _set_gameplay_controls_visible(enabled: bool) -> void:
	if not is_instance_valid(_mobile_ui):
		return
	var container = _mobile_ui.get_node_or_null("Container")
	if not container:
		return
	for child in container.get_children():
		# ArkRunTouchControls se gobierna por set_spin_controls_active(), no por este toggle.
		if child.name == "ArkRunTouchControls":
			continue
		# F1 race_touch: el bloque de acción de siempre (J, Crouch, HUD, Fuego) no tiene lugar en
		# una carrera y sus toques pelearían con CUERDA/PROPULSOR y el tap de salto. El joystick
		# (nav/izquierda) y el arrastre de cámara (fondo) se quedan.
		if child.name == "ActionButtons":
			child.visible = enabled and not _race_touch_layout
			continue
		if child.name != "ZeroGButtons" and child.name != "SkipButton":
			child.visible = enabled

func _is_replay_active() -> bool:
	var session = get_node_or_null("/root/SessionManager")
	return is_instance_valid(session) and bool(session.get("is_replaying"))

func _is_non_playable_scene() -> bool:
	var current_scene = get_tree().current_scene
	if not current_scene:
		return false
	var filename: String = current_scene.filename
	return filename.find("Menu.tscn") != -1 or filename.find("Boot.tscn") != -1

# Force the touch UI hidden right now, independent of _process. The replay
# player pauses the SceneTree, which stops this autoload's _process, so the
# per-frame refresh can't be relied on to hide controls during replay; the
# player calls this directly when it takes over.
func set_replay_mode(active: bool) -> void:
	if active and is_instance_valid(_mobile_ui):
		# El replay pausa el árbol: no corre _process, así que no hay fade posible.
		_snap_ui_alpha(0.0)
		_mobile_ui.visible = false
	else:
		_refresh_mobile_ui_visibility()

# FD-325 T2: los controles tactiles de Ark Run (IMPULSO/CUERDA/AUTONAV) solo existen en escenas
# SPIN_REAL (ArkRun / SpinLab). La escena llama esto al entrar/salir; el resto del tiempo el nodo
# queda oculto y no ensucia Dome_Intro ni RingHub. Con la UI sin instanciar solo se recuerda el
# flag: _spawn_mobile_ui() lo aplica al crear los controles.
# `layout` ∈ {"default", "race_touch"}. "default" = el esquema del vertical slice (FD-325 T2);
# "race_touch" (F1) = esquema de carrera standalone. La escena guarda el estado anterior que leyó
# (is_spin_controls_active() / is_race_touch_layout()) y lo repone al salir; así dos escenas que se
# anidan no se pisan el modo.
func set_spin_controls_active(active: bool, layout: String = "") -> void:
	_spin_controls_active = active
	if active and layout != "":
		_race_touch_layout = layout == "race_touch"
	var controls = _get_spin_controls()
	if controls != null and controls.has_method("set_spin_controls_active"):
		controls.set_spin_controls_active(active)
	if controls != null and controls.has_method("set_race_touch_layout"):
		controls.set_race_touch_layout(_race_touch_layout)

# Solo cambia el LAYOUT usando el esquema de carrera ya activo (sin apagarlo). Lo usa el botón
# táctil de reinicio y los tests; las escenas usan set_spin_controls_active(true, "race_touch").
func set_race_touch_layout(layout: String) -> void:
	_race_touch_layout = layout == "race_touch"
	var controls = _get_spin_controls()
	if controls != null and controls.has_method("set_race_touch_layout"):
		controls.set_race_touch_layout(_race_touch_layout)
	_refresh_mobile_ui_visibility()

func is_race_touch_layout() -> bool:
	return _race_touch_layout

func update_spin_touch_state(data: Dictionary) -> void:
	var controls = _get_spin_controls()
	if controls != null and controls.has_method("update_spin_touch_state"):
		controls.update_spin_touch_state(data)

func is_spin_controls_active() -> bool:
	return _spin_controls_active

func _get_spin_controls() -> Node:
	if not is_instance_valid(_mobile_ui):
		return null
	return _mobile_ui.get_node_or_null("Container/ArkRunTouchControls")

# Tap = un pulso de una acción. En Godot 3 un action_press + action_release en el MISMO frame deja
# la acción en false; y el gameplay lee la acción en SU _physics_process, cuyo orden frente a este
# autoload no es confiable. Por eso el pulso queda apretado y se suelta tras PULSE_PHYSICS_TICKS
# ticks de física (2): al menos un tick completo de gameplay (player/provider) lo lee como flanco.
# Determinista: no depende del orden de coroutine/idle/physics ni del orden de autoloads.
func pulse_touch_action(action_name: String) -> void:
	if action_name == "" or not InputMap.has_action(action_name):
		return
	Input.action_press(action_name)
	_touch_pulses[action_name] = PULSE_PHYSICS_TICKS
	note_touch_action(action_name, true)

func _physics_process(_delta: float) -> void:
	if _touch_pulses.empty():
		return
	for action in _touch_pulses.keys():
		var left: int = int(_touch_pulses[action]) - 1
		if left <= 0:
			Input.action_release(action)
			note_touch_action(action, false)
			_touch_pulses.erase(action)
		else:
			_touch_pulses[action] = left

func _process(delta: float) -> void:
	_step_mobile_ui_fade(delta)
	# Los controles tactiles se COMEN el evento: set_input_as_handled() corta el grupo _input
	# (SceneTree::_call_input_pause sale del bucle) y este autoload es el PADRE de todos ellos,
	# o sea el ultimo en la fila. Arrastrando el joystick, _input() de aca no ve un solo touch:
	# ni se abria la ventana del puntero fantasma ni se reseteaba el idle-timeout (a los 15 s de
	# arrastre continuo la UI movil se apagaba sola). Se les pregunta a ellos, que llevan el dedo
	# apoyado en su propio _touch_index.
	var held_now := _any_touch_control_held()
	if held_now and not _touch_held_prev:
		# Primer frame con un control táctil apoyado. Aunque el control consumió el evento y nunca
		# llegó a _input(), el grab de X11 pudo comerse los releases de tecla/pad: se limpian acá.
		_release_stale_hardware_actions()
	_touch_held_prev = held_now
	if held_now:
		_touch_idle_timer = 0.0
		_touch_pointer_until = OS.get_ticks_msec() + TOUCH_POINTER_GRACE_MSEC
		_suspend_mouse_capture()
		if not _is_touch_active:
			_activate_touch()
	if _is_touch_active:
		_touch_idle_timer += delta
		if _touch_idle_timer >= (touch_idle_timeout if _is_mobile else DESKTOP_TOUCH_IDLE_TIMEOUT):
			_deactivate_touch()

	if not is_instance_valid(_mobile_ui):
		return
	_track_player_controller_manager()
	_refresh_mobile_ui_visibility()

# Called by PauseManager on pause/resume. The autoload inherits PAUSE_MODE_STOP, so
# its _process is frozen while the tree is paused and can't refresh visibility on its
# own; the pause flow drives the hide explicitly here.
func refresh_for_pause() -> void:
	_refresh_mobile_ui_visibility()

func _is_script_input_block_active() -> bool:
	var input_provider = _get_active_input_provider()
	if input_provider == null:
		return false
	return not bool(input_provider.hardware_input_enabled)

func _on_cinematic_started(_rig_id: String = "") -> void:
	_refresh_mobile_ui_visibility()

func _on_cinematic_stopped() -> void:
	_refresh_mobile_ui_visibility()

func _get_touch_camera_control() -> TouchCameraControls:
	if not _mobile_ui:
		return null
	var container = _mobile_ui.get_node_or_null("Container")
	if not container:
		return null
	return container.get_node_or_null("TouchCameraArea")

func _on_camera_drag(delta: Vector2) -> void:
	var input_provider = _get_active_input_provider()
	if input_provider:
		input_provider.add_touch_camera_drag(delta)

func _on_camera_zoom(delta: float) -> void:
	var input_provider = _get_active_input_provider()
	if input_provider:
		input_provider.add_touch_camera_zoom(delta)

func _track_player_controller_manager() -> void:
	var session = get_node_or_null("/root/SessionManager")
	# is_instance_valid y no "not session.player": un jugador liberado (cambio de escena, o un test
	# que lo dejo asignado) no es null, y usarlo tiraba SCRIPT ERROR en cada cuadro.
	if not session or not is_instance_valid(session.player):
		return
	var player = session.player
	var cm = player.get_node_or_null("ControllerManager")
	if not is_instance_valid(cm) or cm == _tracked_controller_manager:
		return
	if is_instance_valid(_tracked_controller_manager):
		if _tracked_controller_manager.is_connected("controller_changed", self, "_on_controller_changed"):
			_tracked_controller_manager.disconnect("controller_changed", self, "_on_controller_changed")
	_tracked_controller_manager = cm
	_tracked_controller_manager.connect("controller_changed", self, "_on_controller_changed")
	var cur_mode = cm.get("current_mode")
	_is_zero_g = (cur_mode == 1)

func _on_controller_changed(mode: int) -> void:
	_is_zero_g = (mode == 1)
	_refresh_mobile_ui_visibility()

func _get_active_input_provider():
	var session = get_node_or_null("/root/SessionManager")
	if not session or not is_instance_valid(session.player):
		return null
	var player = session.player
	if not ("input_provider" in player):
		return null
	return player.input_provider

func is_mobile() -> bool:
	return _is_mobile

func is_touch_active() -> bool:
	return _is_touch_active

# El punto cae sobre un control virtual (joystick, botones de accion, de gravedad cero, saltar
# cinematica). TouchCameraArea no cuenta: cubre la pantalla entera y es el fondo que arrastra
# la camara, no un control. Lo usa quien quiere quedarse con un toque SIN apagar los controles
# (el dial del control remoto), mirando donde empieza.
func is_point_on_touch_controls(point: Vector2) -> bool:
	if not is_instance_valid(_mobile_ui) or not _mobile_ui.visible:
		return false
	var container = _mobile_ui.get_node_or_null("Container")
	if container == null:
		return false
	for ctrl in container.get_children():
		if not (ctrl is Control) or ctrl.name == "TouchCameraArea" or not ctrl.is_visible_in_tree():
			continue
		# Mismo calculo de rect que _expand_overlay_margins (cuenta la escala global: la del nodo y
		# la del Container, que UIScaleCompensator encoge por render_scale y resolucion).
		var scale: Vector2 = ctrl.get_global_transform().get_scale()
		var size := Vector2(ctrl.rect_size.x * abs(scale.x), ctrl.rect_size.y * abs(scale.y))
		if Rect2(ctrl.rect_global_position, size).has_point(point):
			return true
	return false

# Cuanto se arrastro el dedo sobre el boton del HUD desde donde se apoyo (cero sin dedo). Lo
# leen el modo HUD del host y el del control remoto para apuntar el dial como con un joystick.
func hud_button_drag() -> Vector2:
	if not is_instance_valid(_mobile_ui):
		return Vector2.ZERO
	var button = _mobile_ui.get_node_or_null("Container/ActionButtons/HUDButton")
	if button == null or not ("drag_vector" in button):
		return Vector2.ZERO
	return button.drag_vector

# El boton tactil del HUD avisa al apretarlo; el modo HUD lo consume en el release del hold para
# saber que ese hold no vino del stick ni del mouse (ver HudModeOverlay._release_tab_hold).
var _hud_touch_pending := false

# Un TouchActionButton explicito sintetiza su accion con Input.action_press MIENTRAS hay un dedo
# apoyado, que es exactamente la ventana en que el juego suprime tool_fire_primary por el click
# fantasma que el X server emula de cada toque (ver is_pointer_from_touch). Sin esta marca el
# boton de disparo quedaria anulado; con ella el provider distingue "boton explicito" de
# "click fantasma sobre el joystick/area de juego" sin reabrir el bug.
var _explicit_touch_actions := {}

func note_touch_action(action_name: String, pressed: bool) -> void:
	if action_name == "":
		return
	if pressed:
		_explicit_touch_actions[action_name] = true
	else:
		_explicit_touch_actions.erase(action_name)

func is_touch_action_explicit(action_name: String) -> bool:
	return _explicit_touch_actions.has(action_name)

func note_hud_touch() -> void:
	_hud_touch_pending = true

func consume_hud_touch() -> bool:
	var pending := _hud_touch_pending
	_hud_touch_pending = false
	return pending

func get_reserved_overlay_margins(padding: float = 16.0) -> Dictionary:
	var margins = {
		"left": 0.0,
		"top": 0.0,
		"right": 0.0,
		"bottom": 0.0
	}
	if not is_instance_valid(_mobile_ui) or not _mobile_ui.visible:
		return margins

	var viewport_size = get_viewport().get_visible_rect().size
	margins = _expand_overlay_margins(margins, _mobile_ui.get_node_or_null("Container/MoveJoystick"), viewport_size, padding)
	margins = _expand_overlay_margins(margins, _mobile_ui.get_node_or_null("Container/ActionButtons"), viewport_size, padding)
	return margins

func _expand_overlay_margins(margins: Dictionary, ctrl: Control, viewport_size: Vector2, padding: float) -> Dictionary:
	if not is_instance_valid(ctrl) or not ctrl.is_visible_in_tree():
		return margins

	var top_left = ctrl.rect_global_position
	var scale = ctrl.get_global_transform().get_scale()
	var size = Vector2(ctrl.rect_size.x * abs(scale.x), ctrl.rect_size.y * abs(scale.y))
	var bottom_right = top_left + size

	margins["bottom"] = max(float(margins.get("bottom", 0.0)), max(0.0, viewport_size.y - top_left.y + padding))
	if bottom_right.x <= viewport_size.x * 0.5:
		margins["left"] = max(float(margins.get("left", 0.0)), bottom_right.x + padding)
	if top_left.x >= viewport_size.x * 0.5:
		margins["right"] = max(float(margins.get("right", 0.0)), viewport_size.x - top_left.x + padding)
	return margins
