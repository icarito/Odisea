#!/bin/sh
# Kit modular del Astillero orbital (FD-326 F3) — construye los GLB versionados.
#
# Uso (desde la raíz del repo):
#   tools/shipyard_art/build.sh                 # todas las piezas
#   tools/shipyard_art/build.sh hull_knee ...   # subconjunto
#
# Entorno:
#   BLENDER     binario de Blender 4.5.6 (default: ~/Descargas/blender-4.5.6-linux-x64/blender)
#   ART_OUT     destino de los GLB   (default: core_v2/levels/shipyard/art/src — .gdignore)
#   ART_PREVIEW destino de los PNG   (default: $ART_PREVIEW_DEFAULT, fuera del repo)
#   RES         resolución del PNG   (default: 900)
#
# Después de regenerar GLB, hornear a Godot:
#   "$(sh tools/godot_bin.sh)" --path . --no-window -s tools/bake_shipyard_kit.gd
set -e

BLENDER="${BLENDER:-$HOME/Descargas/blender-4.5.6-linux-x64/blender}"
HERE=tools/shipyard_art
ART_OUT="${ART_OUT:-core_v2/levels/shipyard/art/src}"
ART_PREVIEW="${ART_PREVIEW:-/run/media/icarito/DATA/ao-scratch-src97/kit_preview}"
RES="${RES:-900}"

if [ ! -x "$BLENDER" ]; then
	echo "shipyard_art: falta Blender 4.5.6 en $BLENDER (o exportá BLENDER=...)" >&2
	exit 1
fi

PIECES="$*"
mkdir -p "$ART_OUT"
"$BLENDER" --background --factory-startup --python "$HERE/render.py" -- \
	--scene "$HERE/scene_kit.py" --out "$ART_OUT" --preview "$ART_PREVIEW" --res "$RES" \
	${PIECES:+--pieces "$(echo "$PIECES" | tr ' ' ',')"} 2>&1 \
	| grep -E "GLB_OK|MESH_OK|Error|Traceback|line [0-9]+" || true

ls -la "$ART_OUT"/*.glb 2>/dev/null | awk '{print "[shipyard_art]", $5, $9}'
