extends Control

# FD-325 T2: controles tactiles de Ark Run (SPIN_REAL), montados en MobileUI por MobileUIManager
# via set_spin_controls_active(). Arranca oculto: solo aparece en escenas que lo piden (ArkRun /
# SpinLab), sin ensuciar Dome_Intro ni RingHub.
#
# Cada boton espeja un input de gamepad: IMPULSO = B (thruster_boost), CUERDA = RT
# (rope_grapple), AUTONAV = nav_assist. En touch enganchar/soltar la cuerda vive en el MISMO
# boton (toque para enganchar, toque o salto para soltar): nunca hay dos dedos peleando.
#
# Zonas sagradas: los miembros van relativos al FONDO de pantalla y el anillo de Dv rodea el boton
# por su margen: nada invade la franja superior (0..140px) ni la barra central. Sin class_name.
const TouchActionButtonScript = preload("res://core_v2/ui/TouchActionButton.gd")
const UIScaleCompensator = preload("res://core_v2/ui/UIScaleCompensator.gd")

# T1 define thruster_boost/rope_grapple en el InputMap; si faltan, TouchActionButton no se rompe.
const ACTION_THRUSTER := "thruster_boost"
const ACTION_ROPE := "rope_grapple"
const ACTION_NAV := "nav_assist"

const SAFE_TOP := 140.0 # TopBar + franja superior del HUD: sagrada
const SAFE_MARGIN := 20.0
const BTN_SIZE := 64.0
# F1 race_touch: botones grandes al borde derecho y tap-para-saltar en el area de juego.
const RACE_BTN_SIZE := 84.0
const RACE_TAP_MAX_MSEC := 220
const RACE_TAP_MAX_DISTANCE := 28.0
const ACTION_JUMP := "jump"
const NAV_SIZE := Vector2(96.0, 40.0)
const BLOCK_BOTTOM := 100.0 # px desde el fondo hasta el centro del bloque de fila inferior
const RING_TRACK_ALPHA := 0.28
const RING_GAP := 7.0
const CIAN := Color(0.35, 0.85, 1.0) # normal / vuelo libre
const GOLD := Color(1.0, 0.75, 0.25) # anclaje / enganche
const DIM := Color(0.55, 0.6, 0.65, 0.55) # sin anclaje

var _active := false
var _rope_attached := false
var _dedicated_reel := false
var _anchor_in_range := false
var _anchor_range_m := -1.0
var _dv_ratio := 0.0
var _thruster_btn: TouchActionButton = null
var _rope_btn: TouchActionButton = null
var _nav_btn: TouchActionButton = null
# F1 race_touch: SALTO (derecha, sobre el bloque de acción, que en carrera está oculto) y
# REINICIO (centro-abajo, pide un flanco por tap a la escena; el proveedor lo publica).
var _jump_btn: TouchActionButton = null
var _restart_btn: TouchActionButton = null
var _race_layout := false
var _last_viewport_size := Vector2.ZERO
# Tap de carrera: SOLO dispara el tap que empieza sobre el área de juego y que no pertenece a
# ningún control. El arrastre derecho (TouchCameraArea, pantalla completa) sigue siendo cámara:
# un arrastre no cuenta como tap.
var _tap_index := -1
var _tap_start := Vector2.ZERO
var _tap_msec := 0

func _ready() -> void:
	name = "ArkRunTouchControls"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_process(false)
	visible = false

# set_spin_controls_active() puede llamarse antes del _ready(): aca se arma y se re-aplica.
func _notification(what: int) -> void:
	if what == NOTIFICATION_READY:
		_build()
		set_spin_controls_active(_active)

# `layout` ∈ {"", "default", "race_touch"}; "" conserva el layout actual (lo fija set_race_touch_layout).
func set_spin_controls_active(active: bool, layout: String = "") -> void:
	if layout != "":
		_race_layout = layout == "race_touch"
	_active = active
	if not active:
		if _dedicated_reel and _thruster_btn != null:
			_thruster_btn.cancel_touch()
		_dedicated_reel = false
	visible = active
	# TouchActionButton._input mira SU propio `visible` (no el de los ancestros): un boton oculto
	# por el padre igual se quedaria toques ajenos, asi que cada uno se oculta/muestra explicito.
	for btn in _all_buttons():
		if btn != null:
			btn.visible = active and (not _is_race_only(btn) or _race_layout)
	if active:
		_layout_buttons()
		_sync_labels()

# F1: layout "race_touch". No toca acciones ni zonas sagradas: cambia qué botones existen y dónde.
func set_race_touch_layout(active: bool) -> void:
	_race_layout = active
	set_spin_controls_active(_active)
	update()

func is_race_touch_layout() -> bool:
	return _race_layout

func get_jump_button() -> Control:
	return _jump_btn

func get_restart_button() -> Control:
	return _restart_btn

func _is_race_only(btn: Control) -> bool:
	return btn == _jump_btn or btn == _restart_btn

func _all_buttons() -> Array:
	return [_thruster_btn, _rope_btn, _nav_btn, _jump_btn, _restart_btn]

# data: rope_attached, anchor_in_range, anchor_range_m, dv_ratio. Acepta claves parciales.
func update_spin_touch_state(data: Dictionary) -> void:
	if data.has("dedicated_reel"):
		_dedicated_reel = bool(data["dedicated_reel"])
	if data.has("rope_attached"):
		_rope_attached = bool(data["rope_attached"])
	if data.has("anchor_in_range"):
		_anchor_in_range = bool(data["anchor_in_range"])
	if data.has("anchor_range_m"):
		_anchor_range_m = float(data["anchor_range_m"])
	if data.has("dv_ratio"):
		_dv_ratio = clamp(float(data["dv_ratio"]), 0.0, 1.0)
	if _thruster_btn != null:
		_sync_labels()
		update()

func is_spin_controls_active() -> bool:
	return _active

func get_thruster_button() -> Control:
	return _thruster_btn

func get_rope_button() -> Control:
	return _rope_btn

func get_nav_button() -> Control:
	return _nav_btn

func get_dv_ratio() -> float:
	return _dv_ratio

func _build() -> void:
	if _thruster_btn != null:
		return
	_thruster_btn = _make_button(ACTION_THRUSTER, "IMPULSO")
	_rope_btn = _make_button(ACTION_ROPE, "CUERDA")
	_nav_btn = _make_button(ACTION_NAV, "AUTONAV")
	_nav_btn.rect_min_size = NAV_SIZE
	# Botones de carrera: nacen apagados y solo existen con set_race_touch_layout(true).
	_jump_btn = _make_button(ACTION_JUMP, "SALTO")
	_restart_btn = _make_button("restart_last_ring", "RESTART")
	_jump_btn.visible = false
	_restart_btn.visible = false
	# El salto por tap usa su propio _touch_index; el botón JUMP compartiría dedo si comparte
	# acción, por eso pulsar el botón no debe además contar como tap (ver _input).
	_restart_btn.touch_once = true
	var tree := get_tree()
	if tree != null and tree.root != null:
		tree.root.connect("size_changed", self, "_on_root_size_changed")
	_layout_buttons()
	set_process(true) # re-layout defensivo si cambia el viewport

func _make_button(action: String, label: String) -> TouchActionButton:
	var btn := TouchActionButtonScript.new()
	btn.name = action
	btn.action_name = action
	btn.text = label
	btn.add_to_group("touch_control")
	btn.focus_mode = Control.FOCUS_NONE
	for state in ["normal", "pressed", "hover", "disabled"]:
		btn.add_stylebox_override(state, _make_style(CIAN))
	for color in ["font_color", "font_color_hover", "font_color_pressed", "font_color_disabled"]:
		btn.add_color_override(color, Color.white)
	add_child(btn)
	return btn

func _make_style(color: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.09, 0.13, 0.82)
	sb.set_corner_radius_all(32)
	sb.set_border_width_all(2)
	sb.border_color = color
	return sb

# Raíz redimensionada (rotación, Anbernic con render_scale): recolocar. Antes se conectaba una
# llamada a este método que no existía (error en cada resize, los botones quedaban donde estaban).
func _on_root_size_changed() -> void:
	_layout_buttons()

func _process(_delta: float) -> void:
	if _thruster_btn != null and get_viewport_rect().size != _last_viewport_size: # solo si cambio
		_layout_buttons()

func _layout_buttons(vsize: Vector2 = Vector2.ZERO) -> void: # vsize: seam de tests
	if _thruster_btn == null:
		return
	_last_viewport_size = get_viewport_rect().size
	if vsize.x <= 0.0 or vsize.y <= 0.0:
		vsize = _viewport_size()
	var size := BTN_SIZE * (0.8 if vsize.y < 520.0 else 1.0) # perfiles bajos (800x480)
	var block_y := vsize.y - BLOCK_BOTTOM
	for btn in [_thruster_btn, _rope_btn]:
		btn.rect_min_size = Vector2(size, size)
		btn.rect_size = Vector2(size, size)
	if _race_layout:
		_layout_race(vsize)
	else:
		# Izq: arco superior sobre MoveJoystick (90..290px del borde izq). Der: sobre ActionButtons.
		_thruster_btn.rect_position = Vector2(SAFE_MARGIN + 110.0 - size * 0.5, block_y - size * 0.5)
		_rope_btn.rect_position = Vector2(vsize.x - SAFE_MARGIN - 150.0 - size * 0.5, block_y - size * 0.5)
	_nav_btn.rect_min_size = NAV_SIZE
	_nav_btn.rect_size = NAV_SIZE
	_nav_btn.rect_position = Vector2(vsize.x - SAFE_MARGIN - NAV_SIZE.x, SAFE_TOP + 10.0)
	update()

# Carrera: CUERDA y PROPULSOR grandes en columna al borde derecho (pulgar derecho), SALTO grande a
# la izquierda de esa columna (más bajo), REINICIO chico al centro-abajo. Todo desde el fondo, para
# no invadir la franja superior ni la barra del HUD.
func _layout_race(vsize: Vector2) -> void:
	var size := RACE_BTN_SIZE * (0.8 if vsize.y < 520.0 else 1.0)
	for btn in [_rope_btn, _thruster_btn, _jump_btn]:
		btn.rect_min_size = Vector2(size, size)
		btn.rect_size = Vector2(size, size)
	var right_x := vsize.x - SAFE_MARGIN - size
	_rope_btn.rect_position = Vector2(right_x, vsize.y - SAFE_MARGIN - size * 2.0 - 16.0)
	_thruster_btn.rect_position = Vector2(right_x, vsize.y - SAFE_MARGIN - size)
	_jump_btn.rect_position = Vector2(right_x - size - 14.0, vsize.y - SAFE_MARGIN - size)
	_restart_btn.rect_min_size = Vector2(64.0, 40.0)
	_restart_btn.rect_size = Vector2(64.0, 40.0)
	_restart_btn.rect_position = Vector2(vsize.x * 0.5 - 32.0, vsize.y - SAFE_MARGIN - 40.0)

# Tap de carrera = salto. Este control es TOP-LEVEL (MobileUI.tscn) y recibe el touch antes que
# el orden de árbol del HUD, así que puede distinguir "tap sobre el área de juego" de "hacia abajo
# le toca al control". Mientras decida (tiene un tap en curso) CONSUME el evento: si no,
# MobileUIManager vería un tap en zona vacía y apagaría los controles (clear-tap) en carrera. Un
# arrastre (TouchCameraArea, pantalla completa) NO se consume: la cámara sigue funcionando.
func _input(event: InputEvent) -> void:
	if not _race_layout or not _active or not visible or not _is_touch_layer_visible():
		return
	if event is InputEventScreenTouch:
		if event.pressed:
			if _tap_index != -1 or _is_over_control(event.position) \
					or not UIScaleCompensator.point_in_control(self, event.position):
				return
			_tap_index = event.index
			_tap_start = event.position
			_tap_msec = OS.get_ticks_msec()
			get_tree().set_input_as_handled()
		elif event.index == _tap_index:
			var is_tap: bool = OS.get_ticks_msec() - _tap_msec <= RACE_TAP_MAX_MSEC \
				and event.position.distance_to(_tap_start) <= RACE_TAP_MAX_DISTANCE
			_tap_index = -1
			get_tree().set_input_as_handled()
			if is_tap:
				_tap_jump()
	elif event is InputEventScreenDrag and event.index == _tap_index:
		# Se movió: es cámara, no tap. Se suelta el toque y el arrastre sigue de largo.
		_tap_index = -1

# Tap = salto. Un press+release en el mismo frame se anula en Godot 3; el pulso lo sostiene
# MobileUIManager.pulse_touch_action() hasta el próximo tick de física, donde el provider y el
# PlayerController lo leen como flanco de `jump`.
func _tap_jump() -> void:
	if not InputMap.has_action(ACTION_JUMP):
		return
	var mobile = get_node_or_null("/root/MobileUIManager")
	if mobile != null and mobile.has_method("pulse_touch_action"):
		mobile.pulse_touch_action(ACTION_JUMP)

# Si la capa MobileUI (o un ancestro) está oculta (pausa, cinemática, replay), el tap no aplica:
# el control no debe quedarse toques que no son de su capa.
func _is_touch_layer_visible() -> bool:
	var node := get_parent()
	while node != null:
		if node is CanvasLayer:
			return node.visible
		node = node.get_parent()
	return true

# El toque cae sobre algún botón del esquema (propio o de otro control visible de la capa). Lo
# resuelven los botones en su _input; acá sólo se evita armar un tap sobre ellos.
func _is_over_control(point: Vector2) -> bool:
	for btn in _all_buttons():
		if btn != null and btn.visible and UIScaleCompensator.point_in_control(btn, point):
			return true
	return false

func _viewport_size() -> Vector2:
	var rv := get_viewport_rect().size
	return rv if rv.x > 0.0 and rv.y > 0.0 else Vector2(1280.0, 720.0)

func _sync_labels() -> void:
	if _thruster_btn == null:
		return
	# Cada toque conserva la acción que inició. Para recoger después de enganchar
	# con IMPULSO ya sostenido, hay que soltar y tocar RETRAER.
	if not _thruster_btn.is_touch_held():
		_thruster_btn.action_name = InputProviderV2.ROPE_REEL_TOUCH \
			if _dedicated_reel and _rope_attached else ACTION_THRUSTER
	var reels: bool = _rope_attached and (not _dedicated_reel \
		or _thruster_btn.action_name == InputProviderV2.ROPE_REEL_TOUCH)
	_thruster_btn.text = "RETRAER" if reels else ("PROPULSO" if _race_layout else "IMPULSO")
	_tint(_thruster_btn, GOLD if _rope_attached else CIAN)
	if _rope_attached:
		_rope_btn.text = "SOLTAR"
		_tint(_rope_btn, GOLD)
	elif _anchor_in_range:
		_rope_btn.text = "CUERDA\n%d m" % int(round(_anchor_range_m))
		_tint(_rope_btn, CIAN)
	else:
		_rope_btn.text = "CUERDA"
		_tint(_rope_btn, DIM)
	_nav_btn.text = "AUTONAV"
	_tint(_nav_btn, CIAN)
	if _jump_btn != null:
		_jump_btn.text = "SALTO"
		_tint(_jump_btn, CIAN)
	if _restart_btn != null:
		_tint(_restart_btn, DIM)

func _tint(btn: TouchActionButton, color: Color) -> void:
	for state in ["normal", "pressed", "hover", "disabled"]:
		btn.add_stylebox_override(state, _make_style(color))
	btn.modulate = Color(1, 1, 1, 0.55) if color == DIM else Color(1, 1, 1, 1)

# Anillo de Dv: lo dibuja este Control en su _draw() (los botones hijos se pintan encima), asi que
# el arco va en el MARGEN del boton (radio > semi-lado) y no queda tapado por el relleno opaco.
func _draw() -> void:
	if _thruster_btn == null or not _active:
		return
	_draw_ring(_thruster_btn, GOLD if _rope_attached else CIAN)
	_draw_ring(_rope_btn, GOLD if _rope_attached else CIAN)

func _draw_ring(btn: Control, color: Color) -> void:
	var side := min(btn.rect_size.x, btn.rect_size.y)
	if side <= 4.0:
		return
	var center := btn.rect_position + btn.rect_size * 0.5
	var radius := side * 0.5 + RING_GAP
	var top_limit := SAFE_TOP + 4.0 # defensivo: nunca trepa a la franja sagrada
	if center.y - radius < top_limit:
		radius = max(side * 0.5, center.y - top_limit)
	draw_arc(center, radius, 0.0, TAU, 56, Color(color.r, color.g, color.b, RING_TRACK_ALPHA), 2.0, true)
	if _dv_ratio > 0.0:
		draw_arc(center, radius, -PI * 0.5, -PI * 0.5 + TAU * _dv_ratio, 56, color, 5.0, true)
