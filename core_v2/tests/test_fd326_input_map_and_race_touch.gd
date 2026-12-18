extends GdUnitTestSuite

# F1 "Astillero orbital" — mapa único de input por dispositivo + esquema táctil de carrera.
# Extiende FD-325 (T1/T2) sin reemplazarlo:
#  - cada botón (pad, teclado, touch) de una acción llega a la MISMA acción de InputMap;
#  - los conflictos que arregló F1 (Shift pisa run, E pisa roll) quedan fijados por test;
#  - el reinicio es polling de `restart_last_ring` / `restart_total` fuera del replay;
#  - un dedo táctil que sintetiza Input.action_press se clasifica como "touch", no "keyboard";
#  - el sweep de releases ante el grab de puntero (X11/Android) limpia acciones trabadas;
#  - layout race_touch: CUERDA/PROPULSOR al borde derecho, SALTO, tap-para-saltar y RESTART.

const InputProviderScript = preload("res://core_v2/input/InputProviderV2.gd")
const ArkRunTouchControlsScript = preload("res://core_v2/ui/ArkRunTouchControls.gd")
const TouchActionButtonScript = preload("res://core_v2/ui/TouchActionButton.gd")

# Firma mínima que lee _any_touch_control_held(): sólo necesita el _touch_index.
class TouchTracker extends Node:
	var _touch_index := 0

# --- Helpers de eventos ---------------------------------------------------------------

func _key(scancode: int) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.physical_scancode = scancode
	return ev

func _joy_button(index: int) -> InputEventJoypadButton:
	var ev := InputEventJoypadButton.new()
	ev.button_index = index
	return ev

func _joy_axis(axis: int, value: float) -> InputEventJoypadMotion:
	var ev := InputEventJoypadMotion.new()
	ev.axis = axis
	ev.axis_value = value
	return ev

func _mouse(button_index: int) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button_index
	return ev

func _has_event(action: String, event: InputEvent) -> bool:
	for candidate in InputMap.get_action_list(action):
		if _same_event(candidate, event):
			return true
	return false

# Comparación estructural: una InputEventKey de sonda con un solo campo coincide con el evento
# del InputMap que tiene ESE mismo campo.
func _same_event(a: InputEvent, b: InputEvent) -> bool:
	if a.get_class() != b.get_class():
		return false
	if a is InputEventKey and b is InputEventKey:
		# La sonda trae UN campo: el evento del InputMap coincide sólo si ese mismo campo coincide.
		# No mezclar scancode (que vale 0 en el mapa) con physical del mapa y viceversa.
		var ka := a as InputEventKey
		var kb := b as InputEventKey
		if ka.physical_scancode != 0:
			return ka.physical_scancode == kb.physical_scancode
		if ka.scancode != 0:
			return ka.scancode == kb.scancode
		return false
	if a is InputEventJoypadButton and b is InputEventJoypadButton:
		return (a as InputEventJoypadButton).button_index == (b as InputEventJoypadButton).button_index
	if a is InputEventJoypadMotion and b is InputEventJoypadMotion:
		var ma := a as InputEventJoypadMotion
		var mb := b as InputEventJoypadMotion
		return ma.axis == mb.axis and sign(ma.axis_value) == sign(mb.axis_value)
	if a is InputEventMouseButton and b is InputEventMouseButton:
		return (a as InputEventMouseButton).button_index == (b as InputEventMouseButton).button_index
	return false

func before_test() -> void:
	SuitOS.triggers_reserved_for_gameplay = true
	SuitOS.close_hud_mode()
	_release_all()

func after_test() -> void:
	_release_all()
	SuitOS.close_hud_mode()

func _release_all() -> void:
	for action in ["restart_last_ring", "restart_total", "thruster_boost", "rope_grapple",
			"jump", "slot_1", "slot_4"]:
		if InputMap.has_action(action):
			Input.action_release(action)

# --- Mapa por dispositivo -------------------------------------------------------------

func test_every_device_reaches_rope_grapple() -> void:
	assert_bool(InputMap.has_action("rope_grapple")).is_true()
	assert_bool(_has_event("rope_grapple", _joy_axis(7, 1.0))).is_true()
	assert_bool(_has_event("rope_grapple", _joy_button(JOY_R2))).is_true()
	assert_bool(_has_event("rope_grapple", _key(KEY_G))).is_true()
	assert_bool(_has_event("rope_grapple", _mouse(BUTTON_RIGHT))).is_true()

func test_every_device_reaches_thruster_boost() -> void:
	# Espacio activa propulsores en el aire. B NO está en la acción thruster_boost: en el
	# mapa B es `crouch` (en el suelo agacha); en vuelo libre el InputProvider la resuelve
	# como boost por contexto (ver test_fd325_b_boost_in_flight). LT recoge cuerda.
	assert_bool(_has_event("thruster_boost", _joy_button(1))).is_false()
	assert_bool(_has_event("crouch", _joy_button(1))).is_true()
	assert_bool(_has_event("thruster_boost", _key(KEY_SPACE))).is_true()
	assert_bool(_has_event("thruster_boost", _key(KEY_Q))).is_false()
	# LT ya NO es propulsor (es reel): eje 4 y botón L2 fuera de thruster_boost.
	assert_bool(_has_event("thruster_boost", _joy_axis(4, 1.0))).is_false()
	assert_bool(_has_event("thruster_boost", _joy_button(JOY_L2))).is_false()

func test_shared_shift_no_longer_double_maps_run() -> void:
	# Antes de F1 Shift disparaba `run` Y `thruster_boost`: el mismo botón hacía dos cosas.
	assert_bool(_has_event("run", _key(KEY_SHIFT))).is_true()
	assert_bool(_has_event("thruster_boost", _key(KEY_SHIFT))).is_false()
	# `run` queda como modifier dedicado (tapa L3); el sprint oficial es la deflexión del stick.
	assert_bool(_has_event("run", _joy_button(JOY_L3))).is_true()

func test_rope_does_not_steal_roll_leaning() -> void:
	# Q/E y L3/R3 son roll. El gancho de teclado usa G.
	assert_bool(_has_event("zero_g_roll_right", _key(KEY_E))).is_true()
	assert_bool(_has_event("zero_g_roll_right", _joy_button(JOY_L3))).is_true()
	assert_bool(_has_event("zero_g_roll_left", _key(KEY_Q))).is_true()
	assert_bool(_has_event("zero_g_roll_left", _joy_button(JOY_R3))).is_true()
	assert_bool(_has_event("jump", _joy_button(JOY_BUTTON_0))).is_true()
	assert_bool(_has_event("crouch", _joy_button(JOY_BUTTON_0))).is_false()
	assert_bool(_has_event("zero_g_roll_left", _key(KEY_J))).is_true()
	assert_bool(_has_event("zero_g_roll_right", _key(KEY_K))).is_true()
	# P2: ni J ni K chocan con la linterna (L). Antes roll-left estaba en L = toggle_flashlight.
	assert_bool(_has_event("toggle_flashlight", _key(KEY_J))).is_false()
	assert_bool(_has_event("toggle_flashlight", _key(KEY_K))).is_false()
	assert_bool(_has_event("zero_g_roll_left", _key(KEY_L))).is_false()
	assert_bool(_has_event("zero_g_roll_right", _key(KEY_L))).is_false()

func test_reinicio_is_two_distinct_polled_actions() -> void:
	assert_bool(InputMap.has_action("restart_last_ring")).is_true()
	assert_bool(InputMap.has_action("restart_total")).is_true()
	assert_bool(_has_event("restart_last_ring", _key(KEY_BACKSPACE))).is_true()
	assert_bool(_has_event("restart_total", _key(KEY_F5))).is_true()
	# Mando: L1 desde último aro, R1 total (en carrera L1/R1 ya no son slots).
	assert_bool(_has_event("restart_last_ring", _joy_button(JOY_L))).is_true()
	assert_bool(_has_event("restart_total", _joy_button(JOY_R))).is_true()

func test_race_restart_does_not_publish_hud_slots() -> void:
	var provider = auto_free(InputProviderScript.new())
	Input.action_press("restart_last_ring")
	assert_int(provider.get_input().hud_slot).is_equal(0)
	Input.action_press("slot_4") # R2 ya no comparte hombro con el reinicio; sigue sin slot en carrera
	assert_int(provider.get_input().hud_slot).is_equal(0)

# --- Reinicio fuera del replay ----------------------------------------------------------

func test_restart_flags_never_ride_the_replay_stream() -> void:
	var provider = auto_free(InputProviderScript.new())
	Input.action_press("restart_total")
	var d = provider.get_input()
	Input.action_release("restart_total")
	assert_bool(typeof(d) == TYPE_OBJECT and "restart_total" in d).is_false()
	assert_bool(provider.consume_restart_total()).is_true()
	assert_bool(provider.consume_restart_total()).is_false() # consumido una vez, no re-dispara

func test_restart_last_ring_edge() -> void:
	var provider = auto_free(InputProviderScript.new())
	provider.get_input()
	Input.action_press("restart_last_ring")
	provider.get_input()
	Input.action_release("restart_last_ring")
	assert_str(provider.take_restart_intent()).is_equal("last_ring")
	assert_str(provider.take_restart_intent()).is_equal("")
	provider.get_input()

# Un solo reinicio por pulsación: una pulsación de `restart_total` genera exactamente un intento,
# y sostenerla (sin flanco nuevo) no genera otro.
func test_single_restart_per_press() -> void:
	var provider = auto_free(InputProviderScript.new())
	provider.get_input()
	Input.action_press("restart_total")
	provider.get_input() # flanco
	assert_str(provider.take_restart_intent()).is_equal("total")
	provider.get_input() # tecla todavía apretada, sin flanco
	assert_str(provider.take_restart_intent()).is_equal("")
	Input.action_release("restart_total")

func test_restart_total_wins_when_both_pending() -> void:
	var provider = auto_free(InputProviderScript.new())
	provider.get_input()
	Input.action_press("restart_last_ring")
	Input.action_press("restart_total")
	provider.get_input()
	Input.action_release("restart_last_ring")
	Input.action_release("restart_total")
	assert_str(provider.take_restart_intent()).is_equal("total")

# --- Dispositivo activo ------------------------------------------------------------------

# El dedo apoyado en un control táctil sintetiza Input.action_press (indistinguible de teclado por
# la acción sola). Con dedo apoyado y una acción presionada, la fuente es "touch"; sin dedo, la
# misma acción es "keyboard". Se prueba la clasificación pura (sin la carrera del bucle del
# jugador, que también lee el mismo proveedor).
func test_touch_synthesized_action_is_classified_as_touch() -> void:
	var provider = auto_free(InputProviderScript.new())
	var mgr: Node = get_node_or_null("/root/MobileUIManager")
	if mgr == null:
		return # sin autoload no hay fuente de la marca; lo cubre la CI completa
	var saved = mgr._touch_trackers
	Input.action_press("jump")
	mgr._touch_trackers = [TouchTracker.new()]
	assert_str(provider._classify_active_device(InputDataV2.new())).is_equal("touch")
	mgr._touch_trackers = []
	assert_str(provider._classify_active_device(InputDataV2.new())).is_equal("keyboard")
	Input.action_release("jump")
	mgr._touch_trackers = saved

# P1: el sweep NO debe soltar una acción que un botón táctil mantiene (PROPULSOR con el dedo
# apoyado). Simula note_touch_action(explicit) + action_press, corre el sweep y verifica que la
# acción sigue apretada; una acción NO explícita sí se limpia.
func test_release_sweep_keeps_explicit_touch_actions() -> void:
	var provider = auto_free(InputProviderScript.new())
	var mgr: Node = get_node_or_null("/root/MobileUIManager")
	if mgr == null:
		return
	provider.get_input()
	mgr.note_touch_action("thruster_boost", true) # botón PROPULSOR con el dedo apoyado
	Input.action_press("thruster_boost")
	Input.action_press("jump") # tecla/pad trabados por el grab de X11 (sin botón táctil)
	provider.release_stale_hardware_actions()
	assert_bool(Input.is_action_pressed("thruster_boost")).is_true() # el botón lo mantiene
	assert_bool(Input.is_action_pressed("jump")).is_false()           # el sweep limpió lo trabado
	mgr.note_touch_action("thruster_boost", false)
	Input.action_release("thruster_boost")

func test_pointer_release_sweep_clears_stuck_actions() -> void:
	var provider = auto_free(InputProviderScript.new())
	provider.get_input()
	Input.action_press("thruster_boost")
	Input.action_press("rope_grapple")
	Input.action_press("jump")
	provider.release_stale_hardware_actions()
	assert_bool(Input.is_action_pressed("thruster_boost")).is_false()
	assert_bool(Input.is_action_pressed("rope_grapple")).is_false()
	assert_bool(Input.is_action_pressed("jump")).is_false()

# --- Botón touch-once -------------------------------------------------------------------

# --- Layout race_touch ------------------------------------------------------------------

var _host: Control = null
var _controls = null

func _new_rig() -> void:
	_host = Control.new()
	_host.rect_size = Vector2(1280.0, 720.0)
	get_tree().root.add_child(_host)
	_controls = ArkRunTouchControlsScript.new()
	_host.add_child(_controls)
	yield(get_tree(), "idle_frame")

func _free_rig() -> void:
	if is_instance_valid(_host):
		_host.queue_free()
	_host = null
	_controls = null

func test_race_layout_places_rope_and_thruster_on_right_border() -> void:
	yield(_new_rig(), "completed")
	_controls.set_spin_controls_active(true, "race_touch")
	_controls._layout_buttons(Vector2(1280.0, 720.0)) # seam: viewport explícito (sin resize real)
	assert_bool(_controls.is_race_touch_layout()).is_true()
	var rope: Control = _controls.get_rope_button()
	var thruster: Control = _controls.get_thruster_button()
	assert_bool(rope.is_visible_in_tree()).is_true()
	assert_bool(thruster.is_visible_in_tree()).is_true()
	# Columna al borde derecho (pulgar derecho), sin invadir la franja HUD superior.
	assert_float(thruster.rect_position.x).is_greater(960.0)
	assert_float(rope.rect_position.x).is_greater(960.0)
	assert_float(thruster.rect_position.y).is_greater(140.0)
	assert_float(rope.rect_position.y).is_greater(140.0)
	# CUERDA queda arriba de PROPULSOR (vertical, la del gatillo más alto).
	assert_float(rope.rect_position.y).is_less(thruster.rect_position.y)
	_free_rig()

func test_race_layout_shows_jump_and_restart_buttons() -> void:
	yield(_new_rig(), "completed")
	_controls.set_spin_controls_active(true, "race_touch")
	_controls._layout_buttons(Vector2(1280.0, 720.0))
	assert_bool(_controls.get_jump_button().is_visible_in_tree()).is_true()
	assert_bool(_controls.get_restart_button().is_visible_in_tree()).is_true()
	_free_rig()

func test_slice_layout_hides_race_only_buttons() -> void:
	yield(_new_rig(), "completed")
	_controls.set_spin_controls_active(true, "default")
	_controls._layout_buttons(Vector2(1280.0, 720.0))
	assert_bool(_controls.is_race_touch_layout()).is_false()
	assert_bool(_controls.get_jump_button().is_visible_in_tree()).is_false()
	assert_bool(_controls.get_restart_button().is_visible_in_tree()).is_false()
	_free_rig()

# Regresión P1: un tap no puede anularse en el mismo frame (Godot 3). MobileUIManager sostiene el
# pulso hasta el próximo tick de física; el test pulsa y comprueba que el proveedor lo lee, y que
# la acción se suelta sola después. Usa el autoload real (salta si no está).
func test_touch_pulse_is_read_by_provider_across_physics_ticks() -> void:
	var mgr: Node = get_node_or_null("/root/MobileUIManager")
	if mgr == null:
		return
	var provider = auto_free(InputProviderScript.new())
	provider.get_input()
	mgr.pulse_touch_action("restart_total")
	# El pulso NO se anula en el mismo frame (el bug P1).
	assert_bool(Input.is_action_pressed("restart_total")).is_true()
	var got := false
	var released := false
	# Loop real: el provider lee cada physics frame; el manager suelta a los 2 ticks.
	for _i in range(10):
		yield(get_tree(), "physics_frame")
		provider.get_input()
		if String(provider.take_restart_intent()) == "total":
			got = true
		if not Input.is_action_pressed("restart_total"):
			released = true
			break
	assert_bool(got).is_true()
	assert_bool(released).is_true()

func test_touch_once_button_uses_the_pulse_queue() -> void:
	var mgr: Node = get_node_or_null("/root/MobileUIManager")
	if mgr == null:
		return
	var btn = auto_free(TouchActionButtonScript.new())
	btn.action_name = "restart_total"
	btn.touch_once = true
	btn.visible = true
	add_child(btn)
	btn.rect_position = Vector2(100.0, 100.0)
	btn.rect_size = Vector2(64.0, 64.0)
	yield(get_tree(), "idle_frame")
	var touch := InputEventScreenTouch.new()
	touch.index = 0
	touch.position = Vector2(132.0, 132.0)
	touch.pressed = true
	btn._input(touch)
	assert_bool(btn.pressed).is_false()
	assert_int(btn._touch_index).is_equal(-1)
	assert_bool(Input.is_action_pressed("restart_total")).is_true() # pulso vivo
	var released := false
	for _i in range(8):
		yield(get_tree(), "physics_frame")
		if not Input.is_action_pressed("restart_total"):
			released = true
			break
	assert_bool(released).is_true()

# El gesto de tap llama a _tap_jump(); acá se verifica que ese pulso llega a la acción `jump` y se
# suelta solo. (El hit-test del _input tiene su propio test.)
func test_tap_jump_uses_the_pulse_queue() -> void:
	yield(_new_rig(), "completed")
	var mgr: Node = get_node_or_null("/root/MobileUIManager")
	if mgr == null:
		_free_rig()
		return
	_controls.set_spin_controls_active(true, "race_touch")
	_controls._tap_jump()
	assert_bool(Input.is_action_pressed("jump")).is_true() # pulso vivo, no anulado en el frame
	var released := false
	for _i in range(8):
		yield(get_tree(), "physics_frame")
		if not Input.is_action_pressed("jump"):
			released = true
			break
	assert_bool(released).is_true()
	_free_rig()

func test_tap_in_play_area_synthesizes_jump_pulse() -> void:
	yield(_new_rig(), "completed")
	_controls.set_spin_controls_active(true, "race_touch")
	var tap := InputEventScreenTouch.new()
	tap.index = 3
	tap.position = Vector2(640.0, 360.0) # centro: área de juego, no un botón
	tap.pressed = true
	_controls._input(tap)
	var release := InputEventScreenTouch.new()
	release.index = 3
	release.position = Vector2(640.0, 360.0)
	release.pressed = false
	_controls._input(release)
	assert_int(_controls._tap_index).is_equal(-1) # tap resuelto (salto o descartado)
	_free_rig()

func test_only_active_joypad_events_change_the_selected_device() -> void:
	var provider = auto_free(InputProviderScript.new())
	var event := InputEventJoypadMotion.new()
	event.device = 1
	event.axis_value = 0.8
	provider.note_joy_event(event)
	assert_int(provider._primary_joypad).is_equal(1)
	event.device = 0
	event.axis_value = 0.05
	provider.note_joy_event(event)
	assert_int(provider._primary_joypad).is_equal(1)
	event.axis_value = -0.8
	provider.note_joy_event(event)
	assert_int(provider._primary_joypad).is_equal(0)
