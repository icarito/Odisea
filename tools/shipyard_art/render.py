#!/usr/bin/env python3
"""Runner headless del kit del Astillero orbital (FD-326 F3).

Uso (desde la raíz del repo), siempre vía tools/shipyard_art/build.sh:
    blender --background --python tools/shipyard_art/render.py -- \
        --scene tools/shipyard_art/scene_kit.py --out <dir> --res 900

Hace, por pieza del kit (una pieza = un GLB):
  1. escena limpia (read_factory_settings use_empty).
  2. importa el scene script e invoca `build(piece)` (o `build()` si no toma args).
  3. renderiza <piece>.png con EEVEE Next a `--out`/preview (CPU, para revisión).
  4. exporta <piece>.glb con export_apply=True (aplica transforms/scale).
El scene script expone PIECES = [...], NAME y opcionalmente SELF_CAMERA/SELF_LIGHT.

El GLB es la fuente versionada del kit; Godot lo hornea a ArrayMesh con
tools/bake_shipyard_kit.gd (no se lee glTF en runtime).
"""
import argparse
import importlib.util
import os
import sys

import bpy

_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--scene", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--preview", default=None, help="dir de PNGs (default: <out>/../preview)")
    ap.add_argument("--res", type=int, default=900)
    ap.add_argument("--pieces", default=None, help="lista separada por comas (subconjunto)")
    ap.add_argument("--no-glb", action="store_true")
    ap.add_argument("--no-png", action="store_true")
    return ap.parse_args(argv)


def load_scene(path):
    spec = importlib.util.spec_from_file_location("odisea_shipyard_scene", path)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    if not hasattr(mod, "build"):
        raise SystemExit("scene script %s no define build()" % path)
    return mod


def clean_scene():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def renderable_mesh_count():
    return sum(1 for o in bpy.data.objects if o.type == "MESH")


def ensure_camera():
    if bpy.context.scene.camera is None:
        bpy.ops.object.camera_add(location=(0, -5, 3))
        bpy.context.active_object.rotation_euler = (1.0, 0.0, 0.0)
        bpy.context.scene.camera = bpy.context.active_object
    return bpy.context.scene.camera


def ensure_light():
    if not any(o.type == "LIGHT" for o in bpy.data.objects):
        bpy.ops.object.light_add(type="SUN", location=(5, 5, 10))
        bpy.context.active_object.data.energy = 3.0


def render_png(out_dir, name, res):
    os.makedirs(out_dir, exist_ok=True)
    scene = bpy.context.scene
    scene.render.engine = "BLENDER_EEVEE_NEXT"
    scene.render.resolution_x = res
    scene.render.resolution_y = res
    scene.render.film_transparent = True
    path = os.path.join(out_dir, name + ".png")
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    return path


def export_glb(out_dir, name):
    os.makedirs(out_dir, exist_ok=True)
    path = os.path.join(out_dir, name + ".glb")
    # Solo malla: cámaras/luces del preview no entran al asset.
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", export_apply=True,
        export_cameras=False, export_lights=False, export_yup=True,
    )
    return path


def main():
    args = parse_args()
    mod = load_scene(args.scene)
    pieces = list(getattr(mod, "PIECES", []))
    if args.pieces:
        wanted = {p.strip() for p in args.pieces.split(",") if p.strip()}
        pieces = [p for p in pieces if p in wanted]
    preview = args.preview or os.path.join(os.path.dirname(os.path.abspath(args.out)), "preview")
    total_ok = True
    for piece in pieces:
        clean_scene()
        try:
            mod.build(piece)
        except TypeError:
            mod.build()
        # build() es dueño de cámara/luces (SELF_*): si no las crea, el runner las pone.
        if not getattr(mod, "SELF_CAMERA", False):
            ensure_camera()
        elif bpy.context.scene.camera is None:
            raise SystemExit("%s: SELF_CAMERA pero build() no creó cámara" % piece)
        if not getattr(mod, "SELF_LIGHT", False):
            ensure_light()
        elif not any(o.type == "LIGHT" for o in bpy.data.objects):
            raise SystemExit("%s: SELF_LIGHT pero build() no creó luces" % piece)
        tris = sum(len(o.data.polygons) for o in bpy.data.objects if o.type == "MESH")
        verts = sum(len(o.data.vertices) for o in bpy.data.objects if o.type == "MESH")
        label = "%s_%s" % (getattr(mod, "NAME", "kit"), piece)
        if not args.no_png:
            png = render_png(preview, label, args.res)
            print("RENDER_OK", png, os.path.getsize(png))
        if not args.no_glb:
            path = export_glb(args.out, piece)
            print("GLB_OK %s faces=%d verts=%d bytes=%d" % (path, tris, verts, os.path.getsize(path)))
        else:
            print("MESH_OK %s faces=%d verts=%d" % (piece, tris, verts))
    if not total_ok:
        sys.exit(1)


if __name__ == "__main__":
    main()
