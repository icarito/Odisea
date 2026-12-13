shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// FD-326 iteración 2 — material PBR triplanar para el kit del Astillero.
//
// El kit se modela con box-prims (UV 0..1 por cara), así que una textura por UV se estira
// feo. Este shader proyecta la textura en espacio de MUNDO (triplanar) con escala en metros,
// así las chapas/vigas usan los packs 1k del repo a un texel realista sin re-UVear cada cara.
//
// Textura difusa triplanar (mapa normal descartado: sin TBN exacto no aportaba y costaba
// samples). Metallic/roughness fijos por material (datos de los packs arm).

uniform sampler2D albedo_tex : hint_albedo;
uniform vec4 tint : hint_color = vec4(1.0);
uniform float tex_scale = 0.5;         // vueltas de textura por metro (1/0.5 = 2 m por tile)
uniform float metallic = 0.75;
uniform float roughness = 0.55;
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

	ALBEDO = mix(col, col * 0.6, unshaded);
	METALLIC = metallic;
	ROUGHNESS = roughness;
	EMISSION = emission.rgb * emission_energy;
}
