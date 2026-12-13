extends Control

# FD-326 F2 — candado dibujado (sin fuentes de emoji) para marcar pistas/trajes bloqueados
# en la selección de pistas. Diegético y sin texto: cuerpo + arco. El tamaño lo decide el
# padre; se centra solo con `rect_min_size`.

export(Color) var color := Color(0.42, 0.46, 0.52, 1.0)
export(float) var size := 22.0

func _ready() -> void:
	rect_min_size = Vector2(size, size)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func _draw() -> void:
	var s: float = min(rect_size.x, rect_size.y)
	if s <= 1.0:
		s = size
	var w: float = s * 0.62
	var h: float = s * 0.5
	var body := Rect2(Vector2((s - w) * 0.5, s * 0.44), Vector2(w, h))
	draw_rect(body, color, true)
	# Arco (shackle) sobre el cuerpo.
	var arc_rect := Rect2(Vector2((s - w * 0.7) * 0.5, s * 0.16), Vector2(w * 0.7, w * 0.7))
	draw_arc(arc_rect.position + arc_rect.size * 0.5, arc_rect.size.x * 0.5, PI, TAU, 16, color, max(s * 0.07, 1.5), true)
