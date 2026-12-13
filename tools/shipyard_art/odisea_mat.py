#!/usr/bin/env python3
"""Paleta de materiales del kit del Astillero orbital (FD-326 F3).

Materiales Principled con parámetros planos (base color, metallic, roughness, emisión).
El bake en Godot (`tools/bake_shipyard_kit.gd`) los convierte 1:1 a SpatialMaterial por
nombre, así que cualquier perilla que quieras cambiar se cambia acá — nunca en Godot.

Marco de modelado: Blender es Z-up. `g2b()` (en scene_kit.py) lleva del marco del proyecto
(x=derecha, y=arriba, z=atrás) al de Blender; glTF exporta Z-up→Y-up con el conversor Y de
export y Godot importa +Y arriba. Así una pieza modelada con "y=arriba" sale con "y=arriba"
en Godot, que es lo que el nivel espera.
"""
import bpy


# nombre → (base_color, metallic, roughness, emission, emission_strength)
PALETTE = {
    # Casco del Arca a medio construir: acero pintado azul-grisáceo, chapa nueva.
    "hull":       ((0.150, 0.175, 0.215), 0.55, 0.55, None, 1.0),
    # Chapa incompleta (recortes, paneles sueltos): tono más claro y mate, "a medio pintar".
    "hull_raw":   ((0.30, 0.26, 0.22), 0.30, 0.80, None, 1.0),
    # Estructura de andamio: acero galvanizado, claro.
    "frame":      ((0.60, 0.62, 0.65), 0.90, 0.35, None, 1.0),
    # Vigas maestras / celdas: acero más oscuro y mate.
    "beam":       ((0.33, 0.35, 0.38), 0.80, 0.50, None, 1.0),
    # Placas/deck de pasarela (antiderrapante pintado).
    "deck":       ((0.27, 0.29, 0.32), 0.30, 0.85, None, 1.0),
    # Chapa de casco del hangar (fondo de trabajo), azul-verdoso sucio.
    "floor":      ((0.16, 0.17, 0.18), 0.20, 0.90, None, 1.0),
    # Pintura de seguridad ámbar (barandas, líneas de paso).
    "safety":     ((0.85, 0.52, 0.06), 0.10, 0.60, None, 1.0),
    # Línea de amarre / borde de pasarela (acero oscuro).
    "trim":       ((0.10, 0.11, 0.12), 0.70, 0.45, None, 1.0),
    # Ventana / monitores encendidos (emisión fría).
    "screen":     ((0.10, 0.55, 0.70), 0.0, 0.30, (0.10, 0.62, 0.80), 2.0),
    # Lentes de los focos/reflectores de trabajo (emisión cálida, "horneada").
    "lamp":       ((1.0, 0.82, 0.55), 0.0, 0.30, (1.0, 0.80, 0.50), 4.0),
    # Luz ámbar de aviso de peligro (baliza).
    "beacon":     ((1.0, 0.55, 0.05), 0.0, 0.30, (1.0, 0.50, 0.04), 3.0),
    # Haces de la grúa (cables), acero de alto carbono.
    "cable":      ((0.20, 0.20, 0.21), 0.90, 0.40, None, 1.0),
    # Cilindros de grúa / pistones hidráulicos (crómico).
    "chrome":     ((0.10, 0.10, 0.11), 1.0, 0.12, None, 1.0),
    # Neón frío del fondo (halo de motores / fondo de hangar).
    "glow":       ((0.30, 0.55, 0.85), 0.0, 0.20, (0.25, 0.50, 0.90), 2.5),
}
