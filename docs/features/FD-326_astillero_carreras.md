# FD-326: Astillero orbital — carreras de shipyard (juego de carreras standalone)

**Status:** Plan aprobado; **F0 implementado** (greybox jugable, pista 1, respawn, docs/spec).
**Priority:** Alta (segundo eje de juego tras FD-324; es el formato donde Sebastián va a
jugar la diversión).
**Effort:** Alto (F1–F6 por delante; F0 ya aterrizó).
**Created:** 2026-12-12
**Depends on:** FD-323 (SpinFrame / `SPIN_REAL`), FD-324 (Ark Run: `ArkRunRaceController`,
`SpinRealCameraController`, `SpinRopeSwingV2`/`SpinRopeInputV2`, `ArkRunThrusterInput`,
`ArkRunRopeLos`), FD-325 (controles unificados y HUD de carrera: gatillos = cuerda/propulsor).
**Plan de origen:** "Astillero orbital" (mapa abundante), secciones *Diseño* y *fase F0*.

## 1. Problema

Ark Run (FD-324) validó `SPIN_REAL` como vertical slice narrativo (hub → motor). El
formato de juego que queremos sostener es otro: **carreras**. El jugador se lanza en
zero-G con cuerda y propulsor por un andamiaje del Astillero orbital alrededor de un casco
en construcción, pasa aros numerados, arriesga atajos con peligros cíclicos y repite para
bajar el tiempo. Hoy no existe ni el nivel ni las reglas: `ArkRunRaceController` solo
cronometra una carrera hasta el Motor y no conoce aros ni respawn.

FD-326 construye el andamiaje técnico de ese juego de carreras sobre lo que ya existe
(no lo duplica) y entrega una **pista jugable** (zona 1: andamiaje) como gate de diversión
antes de invertir en arte.

## 2. Decisiones de diseño (del plan aprobado)

1. **Juego de carreras standalone**, no dentro del hub narrativo. Se abre directo para
   iterar diversión; el enganche al menú principal llega después (`FIRST_GAME_SCENE` no
   se toca en F0). En F0: entrada de debug en **Experimentos** ("Astillero · Andamio").
2. **Reuso, no reimplementación.** Física `SPIN_REAL` del pilot, cámara
   `SpinRealCameraController` (3ra persona natural, sin ángulo 2.5D impuesto), cuerda
   `SpinRopeInputV2` + `SpinRopeSwingV2`, propulsor `ArkRunThrusterInput`,
   `ArkRunRopeLos` para la línea de visión al anclaje. El nivel *compone* módulos; no
   agrega un controlador nuevo.
3. **Cuerda solo en pernos de amarre.** Los andamios/vigas del Astillero son geometría
   industrial que la cuerda NO engancha: los únicos anclajes son los pernos
   (`shipyard_bolt`, franjas amarillo-negras). Es regla de legibilidad y de riesgo.
4. **Aros ordenados y numerados.** El siguiente aro brilla y una línea tenue une el aro
   actual con el siguiente; el atajo **nunca saltea** un aro obligatorio (el JSON lo
   audita: el atajo tiene que atravesar el plano del aro dentro del aro).
5. **Peligro determinista.** El plasma del atajo es cíclico y función pura del tiempo de
   simulación (`period`, `fire_fraction`, `offset`). Aviso **ámbar** antes del fuego;
   **rojo** mientras quema. Reusa el protocolo fuego/gas de `MachineLevel`.
6. **Respawn instantáneo, castigo en tiempo.** Tocar plasma quemando o salir del volumen
   de la pista coloca al pilot en el último aro alcanzado, velocidad cero, y **sigue
   corriendo el cronómetro**. Sin recargar la escena. Antes del aro 1, respawn en la salida.
7. **Determinismo ante todo** (AGENTS §5). Física en `_physics_process` a paso fijo;
   peligros y presentación solo función de `t_sim` acumulado; nada de `randf()` ni reloj
   de pared en estado de juego. Se blinda con un **golden hash** de la pista.

## 3. Contratos (hand-off para F1–F6)

### 3.1 Formato de pista (`shipyard-race.md`)

Pista = JSON con `schema_version: 1`, `id`, `spawn`, `rings[]` (ordenados y numerados),
`routes[]` (`main` segura + `shortcut` opcional), `hazards[]` (`cyclic`) y `medals`.
La spec completa vive en `.operator-shared/specs/shipyard-race.md`. Carga y validación en
`core_v2/levels/shipyard/ShipyardTrack.gd` (`parse`, `load_file`, `passes_ring`).

### 3.2 `ArkRunRaceController` extendido (no duplicado)

Lo base (cronómetro, `finish_run`, fantasma, `restart_run`) queda intacto. Se agrega:

- `set_rings(list)` / `has_finish_condition()` / `next_ring()` / `next_ring_index()`.
- `observe_rings(pos, basis)`: recorre en **orden** y cierra al pasar el último aro
  (`signal rings_completed`, además de `race_finished`).
- `respawn_position(spawn)` / `request_respawn(spawn)`: respawn en el último aro con
  `signal respawn_requested(ring_index, position)`; el cronómetro **no** se rearma.
- `cyclic_hazard_state(hazard, t)` (estático) y `poll_hazards(hazards, t)` con
  `signal hazard_state_changed`.
- `reset_for_track()`: rearma aros/timer para una pista nueva; conserva mejor tiempo y
  fantasma.

Sin aros (`set_rings([])`) el controlador se comporta como en FD-324: nada de esto rompe
Ark Run (su golden hash sigue igual).

### 3.3 Escena jugable — `core_v2/levels/shipyard/ShipyardRace.tscn`

- `ShipyardRace.gd`: orquesta pista → greybox → presentación → carrera → HUD. Fija
  `gravity_mode = SPIN_REAL` con `spin_omega = 0` (vuelo libre recto, up de la pista),
  aplica `SuitOS.triggers_reserved_for_gameplay` / `shoulder_slots_suppressed` como Ark Run
  y restaura al salir. `_place_pilot`/`_face_camera` son solo presentación (cámara/O T S).
- `ShipyardGreybox.gd`: casco a medio construir + andamios de vigas + **pernos**
  (`shipyard_bolt`). La colisión vive en los StaticBody (mesh y forma en origen local).
- `ShipyardRingCourse.gd`: aros (`TorusMesh` escalado al radio, número `Label3D`),
  línea al siguiente, plasma (shell ámbar de aviso / núcleo rojo en fuego, zona letal).
- `ShipyardHud.gd`: timer, récord, `ARO N/10`, estado del plasma, Δv. Independiente del
  HUD de Ark Run (F1).
- `ShipyardDeterminismScenario.gd` + `tests/shipyard_track_01.hash`: recorrido
  determinista (aros, respawn, peligro) con hash dorado versionado.

### 3.4 Determinismo

Todo lo que afecta estado corre en `ShipyardRace.tick(dt)` (llamado desde
`_physics_process` a dt fijo; los tests lo llaman directo). Los peligros usan `t_sim`
acumulado. Dos instancias frescas producen el mismo hash; si cambia, el test falla y hay
que **explicar** el cambio y reempezar la pista (mismo protocolo que
`ark_run_vertical_slice.hash`).

## 4. Fases

| Fase | Alcance | Estado |
|------|---------|--------|
| **F0** | Docs + spec compartida; greybox zona 1 (~400 m) con pernos; pista 1 JSON (10 aros, ruta segura + atajo con plasma); `ArkRunRaceController` con aros + respawn; escena jugable en Experimentos; tests + golden hash + capturas. | **Hecho** |
| **F1** | Controles táctiles/HUD de carrera (otro worker): touch toggle de cuerda, layout de carrera. No toca el greybox F0. | Cola |
| **F2** | Flipe mental y loop de juego: marcas/resultados, fantasma de mejor vuelta visible, ranking local, HUD de carrera (reemplaza el HUD mínimo de F0). | Cola |
| **F3** | Arte: kit de andamio, bake de luz y focos, hull con detalle; se retira el greybox y la luz de greybox (el contrato `shipyard_bolt` se conserva). | **Hecho (PR)** |
| **F4** | Calibración y medallas por pista (bronce/plata/oro), balance de atajos y peligros con telemetría de tiempos. | Cola |
| **F5** | Pistas 2–N (zonas del Astillero) sobre el mismo formato; distintos peligros (láser, compuertas, viento). | Cola |
| **F6** | Integración al menú principal / `FIRST_GAME_SCENE`, tutorial corto, persistencia de mejores tiempos por pista/tier. | Cola |

## 5. Cómo jugar la pista (F0)

1. Menú → **Experimentos** → **Astillero · Andamio**, o abrir
   `res://core_v2/levels/shipyard/ShipyardRace.tscn` (F6 en el editor / `tools/launch_game.sh`).
2. Controles de vuelo heredados de Ark Run (FD-325): WASD/stick para el propulsor y
   frenar, shift/LT empuje (Δv finito), gatillo/crosshair para enganchar la cuerda a un
   perno (solo los marcados), ratón/segundo stick para la cámara.
3. Pasá los aros 1→10 en orden (el siguiente brilla); el 5 está en el atajo del plasma
   (cruzá mientras es ámbar, no cuando está rojo). Tocar rojo o salirte de la pista te
   devuelve al último aro sin rearmar el timer.
4. Backspace/F5 para repetir desde la salida. El mejor tiempo del día en proceso queda
   en pantalla.

### 4.1 F3 — kit industrial y medición (esta tanda)

Arte industrial realista generado por script (Blender 4.5.6, reproducible):
`tools/shipyard_art/` (8 piezas: pasarela, torre de andamio, cuna de casco, cuaderna,
pórtico de grúa, brazo robótico, foco y perno) → GLB en
`core_v2/levels/shipyard/art/` (carpeta `.gdignore`; Godot consume los `.mesh`/`.material`
horneados por `tools/bake_shipyard_kit.gd`, sin `.import` que trackear). `ShipyardArt.gd`
funde todo el kit colocado en un `ArrayMesh` (1 superficie por material), vigas en
`MultiMesh`, chispas `CPUParticles` (GLES2 no dibuja GPU particles) y un cielo con
planeta/estrellas en un shader. La **colisión y los 10 anclajes `shipyard_bolt` del
greybox no cambian**; sólo se oculta su malla visual, que el kit reemplaza.

Luz: el sol direccional existente (reorientado) + emisión horneada de ventanas/focos; sin
luces dinámicas extra. El bake de `BakedLightmap` nativo (focos horneados con UV2) queda
como paso opcional desde el editor X11: el unwrap UV2 se hornea en los `.mesh`, pero el
`BakedLightmap` del motor no se puede hornear en el runner headless de CI.

Presupuesto (harness FD-324 §7, `tools/measure_shipyard.gd`, 1280×720, A/B/A con warm-up
de shaders, medido en el **viewport principal** = camino real del juego):

| Medición | Draws | Vértices | FPS (PC, GLES3) |
|----------|-------|----------|------------------|
| F3 con arte (A) | 52 | 125k | ~58 |
| F3 sin arte (B) | 36 | 57k | ~58 |

Objetivo ≤150 draws / ≤200k verts / 60 fps PC: **cumplido** con margen. El arte aporta
~16 draws y ~68k verts visibles. Cuidado al medir: un `Viewport` hijo con
`own_world=false` renderiza ADEMÁS de la ventana y duplica los contadores de `VisualServer`;
el harness mide en el viewport principal por eso.

Export: los `.mesh`/`.material` horneados viven en `art/` (carpeta normal) y las fuentes
`.glb` en `art/src/` (`.gdignore`). Verificado con `--export-pack`: el pck incluye los 20
recursos de arte y ningún `.glb` (Android/web/Anbernic ven el arte). La Anbernic no estaba
reachable en la red al medir (`angel.local`/IP sin ruta): el 30 fps de device queda
pendiente de una pasada con el equipo conectado.

## 6. Pendiente / riesgos

- **Calibración real** (F4): los tiempos de medallas del JSON son provisionales; se fijan
  jugando y con telemetría.
- **Cámara**: F0 fija el yaw del rig al teleportar (presentación); el control natural de
  cámara del jugador sigue siendo el de `SpinRealCameraController`.
- **Arte (F3)**: el kit y el bake están; falta (a) hornear el `BakedLightmap` nativo de
  focos desde el editor para más contraste, (b) validar 30 fps en la Anbernic con el
  equipo conectado, (c) variar el casco por zona en F5.
