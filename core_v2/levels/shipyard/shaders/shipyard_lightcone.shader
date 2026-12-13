shader_type spatial;
render_mode blend_add, cull_disabled, unshaded, depth_draw_never, shadows_disabled;

// FD-326 iteración 2 — cono de luz volumétrico FALSO para los focos de obra.
//
// No es un volumen real: es un cono aditivo con un degradado en el eje (cerca opaco, lejos
// transparente) y un borde suave por la normal de vista, que finge un haz de luz en el aire.
// Aditivo + depth_draw_never = barato y sin ordenar; GLES2-friendly.

uniform vec4 light_color : hint_color = vec4(1.0, 0.86, 0.6, 1.0);
uniform float intensity = 0.08;
uniform float falloff = 1.6;

varying float v_along;   // 0 en el vértice del foco, 1 en la base del cono

void vertex() {
	// El eje del cono en Y local: UV.y va de 0 (ápice) a 1 (base) si el cone se modeló así.
	v_along = clamp(VERTEX.y + 0.5, 0.0, 1.0);
}

void fragment() {
	// Borde suave por Fresnel: más brillo en el centro del haz, se disuelve hacia el borde.
	float edge = 1.0 - abs(dot(normalize(NORMAL), normalize(VIEW)));
	edge = smoothstep(0.0, 0.85, edge);
	float fade = pow(1.0 - v_along, falloff);      // se apaga hacia la base
	// Aditivo: sólo EMISSION aporta; ALBEDO negro para no ensuciar el color bajo.
	float a = intensity * fade * (0.15 + 0.85 * edge);
	ALBEDO = vec3(0.0);
	EMISSION = light_color.rgb * (1.0 + a * 6.0);
	ALPHA = a;
}
