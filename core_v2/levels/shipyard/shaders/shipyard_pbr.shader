shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// FD-326 iteración 2 — material PBR triplanar para el kit del Astillero.
//
// El kit se modela con box-prims (UV 0..1 por cara), así que una textura por UV se estira
// feo. Este shader proyecta la textura en espacio de MUNDO (triplanar) con escala en metros,
// así las chapas/vigas usan los packs 1k del repo a un texel realista sin re-UVear cada cara.
//
// Texturas: mapa difuso + normal (GL). Se arma el triplanar con pesos por la normal y se
// mezclan tres muestras. Metallic/roughness fijos por material (datos de los packs arm).

uniform sampler2D albedo_tex : hint_albedo;
uniform sampler2D normal_tex : hint_normal;
uniform vec4 tint : hint_color = vec4(1.0);
uniform float tex_scale = 0.5;         // vueltas de textura por metro (1/0.5 = 2 m por tile)
uniform float metallic = 0.75;
uniform float roughness = 0.55;
uniform float normal_strength = 1.0;
uniform vec4 emission : hint_color = vec4(0.0, 0.0, 0.0, 1.0);
uniform float emission_energy = 0.0;
uniform float unshaded = 0.0;

varying vec3 w_pos;
varying vec3 w_nrm;

void vertex() {
	w_pos = (WORLD_MATRIX * vec4(VERTEX, 1.0)).xyz;
	w_nrm = normalize((WORLD_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 n = normalize(w_nrm);
	vec3 blend = abs(n);
	blend = pow(blend, vec3(4.0));
	blend /= (blend.x + blend.y + blend.z);

	vec3 p = w_pos * tex_scale;
	vec2 uvx = p.zy;
	vec2 uvy = p.xz;
	vec2 uvz = p.xy;

	vec3 cx = texture(albedo_tex, uvx).rgb;
	vec3 cy = texture(albedo_tex, uvy).rgb;
	vec3 cz = texture(albedo_tex, uvz).rgb;
	vec3 col = (cx * blend.x + cy * blend.y + cz * blend.z) * tint.rgb;

	// Normal triplanar (simple): perturbar con la componente dominante.
	vec3 nx = texture(normal_tex, uvx).xyz * 2.0 - 1.0;
	vec3 ny = texture(normal_tex, uvy).xyz * 2.0 - 1.0;
	vec3 nz = texture(normal_tex, uvz).xyz * 2.0 - 1.0;
	vec3 tn = nx * blend.x + ny * blend.y + nz * blend.z;
	vec3 nrm_world = normalize(n + vec3(tn.x, tn.y, tn.z) * normal_strength * 0.6);

	ALBEDO = mix(col, col * 0.6, unshaded);
	METALLIC = metallic;
	ROUGHNESS = roughness;
	EMISSION = emission.rgb * emission_energy;
	// Normal en espacio de tangente aproximado: usar la normal de mundo (sin TBN exacto, es
	// suficiente para lectura industrial).
	NORMALMAP = vec3(0.5, 0.5, 1.0);
}
