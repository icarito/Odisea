shader_type spatial;
render_mode blend_add, cull_disabled, unshaded, depth_draw_never, shadows_disabled;

// FD-326 iteración 2 — cono de luz volumétrico FALSO para los focos de obra.
//
// Cono aditivo con degradado en el eje (cerca opaco, lejos transparente) y borde suave por
// la normal de vista. Es `unshaded`: en Godot 3 ese camino escribe vec4(ALBEDO, ALPHA) e
// IGNORA EMISSION, así que el color del haz va en ALBEDO (lo puso en review). Aditivo +
// depth_draw_never = barato y sin ordenar; GLES2-friendly.

uniform vec4 light_color : hint_color = vec4(1.0, 0.86, 0.6, 1.0);
uniform float intensity = 0.16;
uniform float falloff = 1.6;
uniform float cone_height = 16.0;   // alto del CylinderMesh; normaliza VERTEX.y a 0..1

varying float v_along;   // 0 en el ápice (+Y = foco), 1 en la base

void vertex() {
	// VERTEX.y local del cilindro va de -h/2 (base) a +h/2 (ápice). 0 en el ápice, 1 en base.
	v_along = clamp(0.5 - VERTEX.y / cone_height, 0.0, 1.0);
}

void fragment() {
	float edge = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	edge = smoothstep(0.0, 0.85, edge);
	float fade = pow(1.0 - v_along, falloff);      // se apaga hacia la base
	float a = intensity * fade * (0.15 + 0.85 * edge);
	// unshaded: el color va en ALBEDO; ALPHA modula el add.
	ALBEDO = light_color.rgb;
	ALPHA = a;
}
