shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never;

// FD-326 F3 — cielo del Astillero orbital: campo de estrellas procedural + gradiente
// profundo + un planeta gigante. Una sola esfera invertida (ShipyardArt.ArtSky), sin
// environment dinámico ni luces: legible en GLES2/GLES3 y barato (1 draw call).
//
// Las estrellas salen de una grilla de celdas hash sobre la dirección de vista; el planeta
// es un disco suavemente sombreado, con un limbo iluminado y una atmósfera fina.

uniform vec4 deep_color : hint_color = vec4(0.006, 0.010, 0.024, 1.0);
uniform vec4 horizon_color : hint_color = vec4(0.025, 0.040, 0.075, 1.0);
uniform vec4 star_color : hint_color = vec4(0.85, 0.90, 1.0, 1.0);
uniform vec4 planet_color : hint_color = vec4(0.16, 0.30, 0.42, 1.0);
uniform vec4 planet_rim : hint_color = vec4(0.55, 0.75, 0.95, 1.0);
uniform vec3 planet_dir = vec3(0.55, 0.28, 0.78);
uniform float planet_radius = 0.42;
uniform float star_density = 0.9992;
// Dirección desde la que "ilumina" el sol sobre el planeta (para el terminador).
uniform vec3 sun_dir = vec3(0.55, 0.28, 0.78);
uniform vec4 night_color : hint_color = vec4(0.01, 0.015, 0.03, 1.0);

varying vec3 sky_dir;

float hash(vec3 p) {
	p = fract(p * 0.3183099 + vec3(0.1, 0.2, 0.3));
	p *= 17.0;
	return fract(p.x * p.y * p.z * (p.x + p.y + p.z));
}

void vertex() {
	// La esfera está centrada en la cámara: la normal por vértice apunta al "cielo".
	sky_dir = normalize((WORLD_MATRIX * vec4(VERTEX, 1.0)).xyz
		- CAMERA_MATRIX[3].xyz);
}

// Estrella como punto REDONDO dentro de su celda: distancia al centro de la celda (derivado
// de la posición fract) da un disco suave, en vez de un cuadrado por celda entera.
float star_layer(vec3 dir, float cell, float threshold, float radius) {
	vec3 p = dir * cell;
	vec3 f = fract(p) - 0.5;
	float d = length(f);
	float h = hash(floor(p));
	float present = step(threshold, h);
	return present * smoothstep(radius, 0.0, d) * (0.5 + 0.5 * h);
}

void fragment() {
	vec3 dir = normalize(sky_dir);
	float stars = 0.0;
	stars += star_layer(dir, 220.0, star_density, 0.12) * 0.9;
	stars += star_layer(dir + 0.37, 130.0, 0.99955, 0.10) * 0.7;
	stars += star_layer(dir - 0.61, 70.0, 0.9998, 0.08) * 0.5;
	float g = clamp(-dir.y * 0.5 + 0.5, 0.0, 1.0);
	vec3 base = mix(deep_color.rgb, horizon_color.rgb, g * g);
	vec3 pdir = normalize(planet_dir);
	float pd = distance(dir, pdir);
	float disk = 1.0 - smoothstep(planet_radius - 0.004, planet_radius, pd);
	// Terminador: esfera iluminada desde sun_dir; el centro de la esfera está en `pdir`.
	// La componente de la normal de la superficie del disco respecto de la luz da luz/sombra.
	vec3 surf = normalize(dir - pdir * (1.0 - cos(asin(clamp(pd / planet_radius, 0.0, 1.0)))));
	float ndl = dot(surf, normalize(sun_dir));
	float term = smoothstep(-0.12, 0.35, ndl);
	// Bandas sutiles de gas (latitudes) para que se lea como gigante gaseoso.
	float bands = 0.5 + 0.5 * sin(dir.y * 42.0 + sin(dir.x * 9.0) * 1.5);
	vec3 lit = planet_color.rgb * (0.7 + 0.5 * bands);
	vec3 night = night_color.rgb;
	vec3 planet = mix(night, lit, term);
	float rim = smoothstep(planet_radius - 0.03, planet_radius, pd) * disk * smoothstep(-0.1, 0.4, ndl);
	planet = mix(planet, planet_rim.rgb, rim * 0.8);
	float atmo = smoothstep(planet_radius, planet_radius + 0.02, pd)
		* (1.0 - smoothstep(planet_radius + 0.02, planet_radius + 0.04, pd));
	vec3 color = mix(base, planet, disk);
	color += planet_rim.rgb * atmo * 0.5;
	color += star_color.rgb * stars;
	ALBEDO = color;
	EMISSION = color * 0.15;
}
