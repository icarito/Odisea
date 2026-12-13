#!/usr/bin/env python3
"""Kit modular del Astillero orbital (FD-326 F3) — fuente reproducible en Blender 4.5.6.

`tools/shipyard_art/build.sh` corre este script POR PIEZA con render.py (headless) y deja
un GLB por pieza en `core_v2/levels/shipyard/art/`. El GLB es la fuente versionada; Godot
lo hornea a ArrayMesh + UV2 en `tools/bake_shipyard_kit.gd` y la escena viste el greybox
por código (`core_v2/levels/shipyard/ShipyardArt.gd`), SIN tocar la colisión ni los pernos.

Marco de modelado = marco del proyecto Odisea: x = derecha, y = arriba, z = atrás
(el forward de la pista es -z, igual que en `ShipyardGreybox.gd`). `g2b()` pasa a Blender.

Contrato de cada pieza (lo que el level placer espera; no cambiar sin tocar ShipyardArt.gd):

  bracing_deck  Pasarela transitable 6×6 m en el plano XZ, cara superior en y=0 (el suelo
                está 0.3 m más abajo; y 0..−0.35 es la losa). Original en el centro.
  scaffold_tower  Torre de andamio 8 m de alto: base en y=0, pie todo el rango XZ.
                Vertical = +y. La columna maciza va en x=z=0 (se planta bajo la ruta).
  hull_knee     Cuña de casco a medio construir: eje de la nave en Z (de −16 a +16),
                radial en +y (y=0 es la quilla, el casco crece hacia arriba 15 m),
                ancho X de ±16. Original en el centro del segmento.
  hull_frame    Cuaderna (costilla) de casco: arco en el plano XY, ancho de sección en Z
                (±0.8). Original en el centro del arco.
  gantry_crane  Pórtico de grúa: dos piernas en x=±14, viga superior en y=12, gancho
                colgando hacia −y desde el centro hasta y≈2. Original en el centro.
  robot_arm     Brazo robótico de soldadura: base en y=0, alcanza hacia −z y +y.
  work_lamp     Foco de obra: soporte en la base (y=0), cabeza alzada 3 m, luz mirando
                hacia −z y −y. Original en la base.
  bolt_rig      Perno de amarre "de kit" (solo arte; el anclaje de gameplay sigue siendo el
                Spatial `Bolt_NN` del greybox): franja amarilla-negra y anillo de agarre,
                eje del perno en +y, original en la base.
"""
import math
import os
import sys

import bpy
from mathutils import Vector

_SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
if _SCRIPT_DIR not in sys.path:
    sys.path.insert(0, _SCRIPT_DIR)

from odisea_mat import PALETTE  # noqa: E402

NAME = "shipyard"
PIECES = [
    "bracing_deck", "scaffold_tower", "hull_knee", "hull_frame",
    "gantry_crane", "robot_arm", "work_lamp", "bolt_rig",
]
SELF_CAMERA = True
SELF_LIGHT = True

M = {}


def g2b(p):
    """Marco del proyecto (x=derecha, y=arriba, z=atrás) → Blender Z-up.

    glTF exporta Z-up → Y-up con godot (x, z, -y) para blender (x, y, z). Para que resulte
    (x, y, z)_proyecto, se modela como (x, -z, y): el espejo en Y de Blender se compensa en
    el hornear de Godot (`bake_shipyard_kit.gd` invierte el winding al committear), así
    las normales y la luz salen bien al final.
    """
    return Vector((p[0], -p[2], p[1]))


def _mat(name):
    if name not in M:
        base, metallic, roughness, emission, strength = PALETTE[name]
        mat = bpy.data.materials.new("M_" + name)
        mat.use_nodes = True
        bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
        bsdf.inputs["Base Color"].default_value = (*base, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = roughness
        if emission is not None:
            bsdf.inputs["Emission Color"].default_value = (*emission, 1.0)
            bsdf.inputs["Emission Strength"].default_value = strength
        M[name] = mat
    return M[name]


def _apply(obj, mat, smooth=False):
    if obj.data.materials:
        obj.data.materials[0] = _mat(mat)
    else:
        obj.data.materials.append(_mat(mat))
    if smooth:
        for poly in obj.data.polygons:
            poly.use_smooth = True
    return obj


def box(name, center, size, mat, rot=(0.0, 0.0, 0.0), smooth=False):
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=g2b(center))
    o = bpy.context.active_object
    o.name = name
    o.scale = (size[0], size[2], size[1])
    o.rotation_euler = (rot[0], -rot[2], rot[1])
    return _apply(o, mat, smooth)


def tube(name, p0, p1, radius, mat, sides=8, smooth=True):
    a, b = g2b(p0), g2b(p1)
    d = b - a
    bpy.ops.mesh.primitive_cylinder_add(vertices=sides, radius=radius, depth=max(d.length, 1e-4),
                                        location=(a + b) / 2.0)
    o = bpy.context.active_object
    o.name = name
    o.rotation_euler = d.to_track_quat("Z", "Y").to_euler()
    return _apply(o, mat, smooth)


def cylinder(name, center, radius, depth, mat, axis="y", sides=12, smooth=True):
    bpy.ops.mesh.primitive_cylinder_add(vertices=sides, radius=radius, depth=depth,
                                        location=g2b(center))
    o = bpy.context.active_object
    o.name = name
    if axis == "z":
        o.rotation_euler = (math.pi / 2.0, 0.0, 0.0)
    elif axis == "x":
        o.rotation_euler = (0.0, math.pi / 2.0, 0.0)
    return _apply(o, mat, smooth)


def torus(name, center, major, minor, mat, axis="y"):
    bpy.ops.mesh.primitive_torus_add(location=g2b(center), major_radius=major,
                                     minor_radius=minor, major_segments=24, minor_segments=8)
    o = bpy.context.active_object
    o.name = name
    if axis == "z":
        o.rotation_euler = (math.pi / 2.0, 0.0, 0.0)
    return _apply(o, mat, True)


def arc_points(center, radius, start_deg, end_deg, steps):
    pts = []
    for i in range(steps + 1):
        a = math.radians(start_deg + (end_deg - start_deg) * i / float(steps))
        pts.append((center[0] + radius * math.cos(a), center[1] + radius * math.sin(a),
                    center[2]))
    return pts


# --- Piezas ---------------------------------------------------------------------------


def bracing_deck():
    # Losa 6×6 (cara superior y=0), vigas principales, retícula de largueros, barandas de
    # dos lados y franja de seguridad. Un solo material por malla.
    box("Deck", (0.0, -0.18, 0.0), (6.0, 0.30, 6.0), "deck")
    for s in (-1, 1):
        box("DeckMain_%d" % s, (0.0, -0.40, s * 2.75), (6.0, 0.42, 0.25), "beam")
    for i in range(-2, 3):
        box("DeckJoist_%d" % i, (i * 1.35, -0.38, 0.0), (0.12, 0.22, 6.0), "beam")
        box("DeckCross_%d" % i, (0.0, -0.40, i * 1.35), (6.0, 0.14, 0.10), "frame")
    # Franja de seguridad pintada en el borde trasero (lectura industrial).
    box("DeckStripe", (0.0, 0.005, 2.65), (5.6, 0.02, 0.22), "safety")
    # Barandas laterales: postes + pasamanos + rodapié.
    for s in (-1, 1):
        for i in range(4):
            box("RailPost_%d_%d" % (s, i), (s * 2.85, 0.55, -2.6 + i * 1.73), (0.09, 1.1, 0.09), "frame")
        box("RailTop_%d" % s, (s * 2.85, 1.05, 0.0), (0.10, 0.10, 6.0), "frame")
        box("RailMid_%d" % s, (s * 2.85, 0.55, 0.0), (0.07, 0.07, 6.0), "frame")
        box("Kick_%d" % s, (s * 2.85, 0.10, 0.0), (0.06, 0.20, 6.0), "trim")
    # Escalerilla de acceso colgando del lado izquierdo.
    for i in range(6):
        box("Ladder_%d" % i, (-3.24, -0.10 - i * 0.34, 0.0), (0.80, 0.05, 0.42), "safety")


def scaffold_tower():
    # Torre de andamio: columnas, anillos, X de arriostramiento, plataforma de trabajo (con
    # franja de seguridad) y baliza ámbar en el remate.
    h = 8.0
    c = 1.55
    for sx in (-1, 1):
        for sz in (-1, 1):
            box("Column_%d_%d" % (sx, sz), (sx * c, h * 0.5, sz * c), (0.16, h, 0.16), "frame")
    for y in (0.35, h * 0.5, h - 0.25):
        for sz in (-1, 1):
            box("BeamX_%d_%0.1f" % (sz, y), (0.0, y, sz * c), (2.0 * c + 0.16, 0.14, 0.12), "frame")
        for sx in (-1, 1):
            box("BeamZ_%d_%0.1f" % (sx, y), (sx * c, y, 0.0), (0.12, 0.14, 2.0 * c + 0.16), "frame")
    for level in (0.35, h * 0.5):
        for sz in (-1, 1):
            for side in (-1, 1):
                tube("BraceX_%d_%d_%0.1f" % (sz, side, level),
                     (side * c, level, sz * c), (-side * c, level + h * 0.5 - 0.35, sz * c),
                     0.04, "beam", 6)
        for sx in (-1, 1):
            tube("BraceZ_%d_%0.1f" % (sx, level),
                 (sx * c, level, -c), (sx * c, level + h * 0.5 - 0.35, c), 0.04, "beam", 6)
    # Plataforma de trabajo en el remate.
    box("Platform", (0.0, h - 0.10, 0.0), (2.0 * c + 0.6, 0.12, 2.0 * c + 0.6), "deck")
    box("PlatformStripe", (0.0, h - 0.03, c + 0.05), (2.0, 0.02, 0.16), "safety")
    for sx in (-1, 1):
        box("Guard_%d" % sx, (sx * (c + 0.26), h + 0.45, 0.0), (0.06, 0.90, 2.0 * c + 0.5), "frame")
    # Baliza de aviso en el remate (ámbar, legibilidad de peligro).
    cylinder("BeaconBase", (0.0, h + 0.95, 0.0), 0.22, 0.30, "trim", "y", 8)
    cylinder("Beacon", (0.0, h + 1.20, 0.0), 0.16, 0.22, "beacon", "y", 8)


def hull_knee():
    # Recubrimiento del cajón de colisión del greybox (26×10×32), leído como casco a medio
    # construir. Low-poly agresivo (≤200k verts visibles): flancos en 4 tramos largos, techo
    # escalonado, pocas ventanas y franja de seguridad.
    n = 4
    seg = 8.0
    half_w = 13.0
    for i in range(n):
        z = -16.0 + seg * (i + 0.5)
        box("Roof_%d" % i, (0.0, 9.2, z), (half_w * 0.9, 0.6, seg * 0.96), "hull")
        for sx in (-1, 1):
            box("Flank_%d_%d" % (i, sx), (sx * (half_w - 1.0), 4.6, z), (1.6, 9.2, seg * 0.96), "hull")
    # Dos juntas verticales y dos ventanas por lado (espaciadas).
    for sx in (-1, 1):
        for k in (-8.0, 8.0):
            box("Seam_%d_%d" % (int(k), sx), (sx * (half_w + 0.02), 4.6, k), (0.3, 9.0, 0.25), "beam")
        for k in (-10.0, 0.0, 10.0):
            box("Win_%d_%d" % (int(k), sx), (sx * (half_w + 0.05), 6.4, k), (0.04, 1.0, 2.2), "screen")
        # Franja de seguridad ámbar en el borde superior.
        box("Stripe_%d" % sx, (sx * (half_w + 0.1), 9.3, 0.0), (0.2, 0.2, 32.0), "safety")
    # Quilla vista (lectura de "a medio construir").
    box("Keel", (0.0, 0.15, 0.0), (half_w * 1.4, 0.4, 32.0), "beam")


def hull_frame():
    # Cuaderna: arco semicircular aplanado (radio 13, centro en y=0), sección 0.6.
    pts = arc_points((0.0, 0.0, 0.0), 12.5, 15.0, 165.0, 7)
    for i in range(len(pts) - 1):
        tube("Rib_%02d" % i, pts[i], pts[i + 1], 0.24, "frame", 6)
    for s in (-1, 1):
        box("RibWeb_%d" % s, (0.0, 0.6, s * 0.8), (24.0, 0.45, 0.25), "frame")
    for i in range(-4, 5):
        box("Gusset_%d" % i, (i * 3.0, 0.6, 0.0), (0.4, 0.9, 1.8), "beam")
    box("KeelStub", (0.0, 0.4, 0.0), (25.0, 0.3, 0.5), "beam")


def gantry_crane():
    # Pórtico: piernas, viga superior de cajón, carro, cables, gancho y bajo-luz.
    for sx in (-1, 1):
        for sz in (-1, 1):
            box("Leg_%d_%d" % (sx, sz), (sx * 13.5, 6.0, sz * 1.6), (0.4, 12.0, 0.4), "beam")
        box("LegCap_%d" % sx, (sx * 13.5, 12.2, 0.0), (1.0, 0.7, 3.6), "frame")
    box("MainGirder", (0.0, 12.8, 0.0), (29.0, 0.9, 1.0), "frame")
    box("GirderStripe", (0.0, 13.28, 0.62), (28.0, 0.12, 0.10), "safety")
    for s in (-1, 1):
        box("TrolleyRail_%d" % s, (0.0, 12.28, s * 0.62), (28.0, 0.18, 0.18), "beam")
    # Carro y gancho en el centro.
    box("Trolley", (0.0, 12.2, 0.0), (2.4, 0.8, 2.0), "beam")
    for s in (-1, 1):
        tube("HoistCable_%d" % s, (s * 0.35, 11.8, 0.0), (s * 0.35, 3.2, 0.0), 0.05, "cable", 5)
    box("HookBlock", (0.0, 3.0, 0.0), (1.4, 1.0, 1.0), "chrome")
    box("HookBody", (0.0, 2.0, 0.0), (0.45, 1.4, 0.45), "trim")
    torus("Hook", (0.0, 1.3, 0.0), 0.45, 0.13, "chrome", "z")
    # Foco de trabajo colgando del pórtico.
    box("LampHang", (10.0, 12.0, 0.0), (0.08, 1.2, 0.08), "frame")
    box("LampBody", (10.0, 11.0, 0.0), (1.2, 0.7, 0.9), "beam")
    box("LampLens", (10.0, 10.62, 0.0), (1.0, 0.06, 0.7), "lamp")


def robot_arm():
    # Brazo robótico: pedestal, base giratoria, segmento 1 (vertical), codo, segmento 2
    # (hacia -z y arriba) y cabezal de soldadura con antorcha.
    cylinder("Pedestal", (0.0, 0.25, 0.0), 1.0, 0.5, "beam", "y", 10)
    cylinder("Base", (0.0, 0.9, 0.0), 0.75, 0.9, "safety", "y", 10)
    box("Shoulder", (0.0, 1.5, 0.0), (1.2, 0.8, 1.2), "chrome")
    tube("Seg1", (0.0, 1.8, 0.0), (0.0, 4.2, -1.4), 0.34, "beam", 8)
    tube("Piston1", (0.6, 2.0, 0.2), (0.3, 3.9, -1.2), 0.12, "chrome", 6)
    cylinder("Elbow", (0.0, 4.2, -1.4), 0.45, 1.6, "chrome", "x", 10)
    tube("Seg2", (0.0, 4.2, -1.4), (0.0, 5.2, -4.4), 0.28, "beam", 8)
    cylinder("Wrist", (0.0, 5.2, -4.4), 0.30, 1.3, "chrome", "x", 10)
    tube("Torch", (0.0, 5.2, -4.5), (0.0, 5.0, -6.0), 0.10, "trim", 6)
    cylinder("TorchLight", (0.0, 5.0, -6.0), 0.07, 0.18, "lamp", "z", 6)


def work_lamp():
    # Foco de obra: base de ballesta, mástil en X, cabeza rectangular con lente cálida que
    # mira hacia -z/-y, y rejilla de protección.
    for sx in (-1, 1):
        for sz in (-1, 1):
            box("Foot_%d_%d" % (sx, sz), (sx * 0.5, 0.12, sz * 0.5), (0.12, 0.24, 0.12), "trim")
    box("FootCross", (0.0, 0.10, 0.0), (1.2, 0.10, 0.10), "trim")
    tube("Mast", (0.0, 0.2, 0.0), (0.0, 2.9, 0.0), 0.09, "chrome", 8)
    box("HeadBody", (0.0, 3.0, -0.22), (1.1, 0.75, 0.55), "beam", rot=(-0.35, 0.0, 0.0))
    box("HeadLens", (0.0, 2.86, -0.52), (0.92, 0.62, 0.06), "lamp", rot=(-0.35, 0.0, 0.0))
    for i in range(-1, 2):
        box("Guard_%d" % i, (i * 0.30, 2.86, -0.55), (0.04, 0.64, 0.04), "frame", rot=(-0.35, 0.0, 0.0))


def bolt_rig():
    # Perno de kit: base con franja amarillo/negra, mástil de anclaje, anillo de agarre y
    # porta-franjas. Eje del perno en +y (el upright pinta las bandas a mano por encima).
    cylinder("BoltBase", (0.0, 0.12, 0.0), 0.55, 0.24, "trim", "y", 12)
    for i in range(6):
        a = i * (math.pi / 3.0)
        box("BoltStripe_%d" % i, (math.cos(a) * 0.42, 0.26, math.sin(a) * 0.42),
            (0.26, 0.05, 0.26), "safety", rot=(0.0, a, 0.0))
    cylinder("BoltMast", (0.0, 1.10, 0.0), 0.13, 1.80, "trim", "y", 10)
    for i in range(4):
        cylinder("BoltBand_%d" % i, (0.0, 0.45 + i * 0.45, 0.0), 0.17, 0.22, "safety", "y", 10)
    torus("BoltRing", (0.0, 2.05, 0.0), 0.34, 0.07, "safety", "y")
    cylinder("BoltCap", (0.0, 2.05, 0.0), 0.09, 0.70, "chrome", "y", 8)


_BUILDERS = {
    "bracing_deck": bracing_deck,
    "scaffold_tower": scaffold_tower,
    "hull_knee": hull_knee,
    "hull_frame": hull_frame,
    "gantry_crane": gantry_crane,
    "robot_arm": robot_arm,
    "work_lamp": work_lamp,
    "bolt_rig": bolt_rig,
}


def camera(extent, look):
    eye = g2b((look[0] + extent * 0.95, look[1] + extent * 0.55, look[2] + extent * 1.05))
    target = g2b(look)
    bpy.ops.object.camera_add(location=eye)
    cam = bpy.context.active_object
    cam.rotation_euler = (target - eye).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 42
    bpy.context.scene.camera = cam


def build(piece):
    M.clear()
    if piece not in _BUILDERS:
        raise SystemExit("pieza desconocida: %s" % piece)
    _BUILDERS[piece]()
    # Cámara y luces de preview (no entran al GLB: render.py exporta sin cámaras/luces).
    bpy.ops.object.light_add(type="SUN", location=g2b((-20, 30, 20)))
    sun = bpy.context.active_object
    sun.data.energy = 3.5
    sun.rotation_euler = (math.radians(50.0), 0.0, math.radians(-35.0))
    bpy.ops.object.light_add(type="AREA", location=g2b((25, 18, 25)))
    fill = bpy.context.active_object
    fill.data.energy = 2500.0
    fill.data.size = 30.0
    fill.rotation_euler = (g2b((0, 4, 0)) - fill.location).to_track_quat("-Z", "Y").to_euler()
    extents = {
        "bracing_deck": (12.0, (0.0, 0.5, 0.0)),
        "scaffold_tower": (9.0, (0.0, 4.0, 0.0)),
        "hull_knee": (26.0, (0.0, 5.0, 0.0)),
        "hull_frame": (16.0, (0.0, 6.0, 0.0)),
        "gantry_crane": (20.0, (0.0, 7.0, 0.0)),
        "robot_arm": (6.0, (0.0, 3.0, -2.5)),
        "work_lamp": (3.0, (0.0, 1.6, 0.0)),
        "bolt_rig": (2.2, (0.0, 1.1, 0.0)),
    }
    camera(*extents[piece])
