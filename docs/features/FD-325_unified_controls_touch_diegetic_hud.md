# FD-325: Controles unificados, ergonomía táctil y HUD diegético

**Status:** Plan aprobado; T1 en implementación.
**Priority:** Alta (el Ark-Run se juega con mando, teclado y touch; hoy los mismos
botones hacen cosas distintas según el dispositivo).
**Effort:** Medio (5 tareas T1–T5 en paralelo, sin solape de archivos).
**Created:** 2026-11-23
**Depends on:** FD-324 (Ark-Run vertical slice, Suit OS del slice, apps
`player:thrusters` / `player:rope` / `player:autonav`), FD-304 (hombros = slots
del HUD en gameplay), FD-296 (`hud_mode` / radial).
**Contrato técnico compartido:** `.operator-shared/specs/fd-325-controls-hud.md`
(fuente única para los workers T1–T5).

## 1. Problema

El Ark-Run mezcló dos sistemas de control que hoy se pisan:

1. **Los gatillos `LT`/`RT`** son el control de gameplay "de verdad" (Δv del
   propulsor y cuerda), pero además quedaron mapeados a los slots 2 y 4 del HUD
   (`player:thrusters` en `L2`, `player:rope` en `R2`, ver `ARK_RUN_DEFAULT_PINS`).
   Sostener `LT` para volar también *abre/acciona* el slot del HUD, y el
   `InputProviderV2` publica `hud_slot = 2|4` en gameplay: dos intentos para un
   solo dedo.
2. **Touch** no tiene control equivalente a `LT`/`RT`: los botones de acción son un
   bloque único abajo-derecha y no hay `IMPULSO`/`CUERDA` con la semántica de
   gatillo (mantener vs. toggle), ni feedback de Δv.
3. **HUD superior** no existe como vista unificada: el progreso vive disperso en
   `ArkRunHudOverlay` y en la app `ship:ark_nav`, y el jugador no tiene una lectura
   única de *dónde está* entre Puente y Motor, ni del perfil radial ni de la
   gravedad local con el giro.
4. **Feedback diegético** insuficiente: el impulso del propulsor y el tirón de la
   cuerda no se ven/sienten en el personaje; el anclaje asistido no tiene retícula
   ni badge que diga con qué dispositivo se enganchó.

## 2. Decisiones de diseño (4 bloques aprobados)

### Bloque 1 — Gatillos 100% gameplay; L1/R1 para slots rápidos

- `LT` (`thruster_boost`) y `RT` (`rope_grapple`) son **solo gameplay**: nunca
  disparan `hud_slot_*` en gameplay. El proveedor suprime los slots de los gatillos
  mientras `SuitOS.triggers_reserved_for_gameplay` está activo.
- `L1` → slot rápido **Linterna** (`slot_1`); `R1` → slot rápido **Autonavegador**
  (`slot_3`, `player:autonav`). Son los dos únicos hombros que accionan slots en
  gameplay.
- `X` (btn 2) + `TAB` abren el **Modo HUD** con los 4 slots completos (radial);
  `Y` (btn 3) es `interact` (usar/interactuar, con `F`). En `hud_mode`
  los cuatro slots (`slot_1..slot_4`) siguen funcionando completos: es una UI, no
  gameplay.
- Teclado: `E` y click derecho = `rope_grapple`; `Shift` en aire o cuerda, o `Q` =
  `thruster_boost`; `TAB` = `nav_assist`; `Backspace`/`F5` = reinicio.

### Bloque 2 — Touch ergonómico con zonas seguras

- En `MobileUI.tscn`: zonas seguras **abajo-izquierda** (`MoveJoystick`) y
  **abajo-derecha** (`ActionButtons`); la **franja superior es solo HUD** (ningún
  control de gameplay ahí).
- **Izquierda**: `IMPULSO` / `RETRAER` con anillo de Δv que *espeja* `LT`
  (mantener = empuje; el anillo consume `spin_thruster_dv_remaining`).
- **Derecha**: `CUERDA` / `SOLTAR` que *espeja* `RT`. Toque = enganchar (toggle);
  toque de nuevo **o salto** = soltar conservando el momento.
- **`AUTONAV`** arriba-derecha (fuera de la zona de acción, dentro de la franja
  HUD).
- Todo esto solo visible en `SPIN_REAL` (`GravityModes.Mode.SPIN_REAL == 4`).

### Bloque 3 — HUD superior unificado

- Una vista `ArkRunTopBarView` en la franja `y < 140 px`, reutilizada en pantalla
  completa y en la app `ship:ark_nav`.
- Barra longitudinal `[PUENTE] ══●══|══ [MOTOR]` con un **fantasma** (mejor corrida)
  además del marcador vivo.
- Perfil radial `HUB──TERRAZA──CASCO` y lectura de **gravedad con flecha a 45°**
  cuando hay `a_axial` de ignición.
- Dos chips de hombros `L1` / `R1` mostrando las apps rápidas.
- Sin el círculo plano anterior (`minimap` deja de ser un disco; el perfil radial
  reemplaza al punto polar).

### Bloque 4 — Diegética

- **Doble jet** en la mochila (partículas) + **arco segmentado Δv** junto a Elías,
  oculto al 100% de presupuesto en suelo.
- **Retícula magnética 2D** en el anclaje asistido, con **badge del último
  dispositivo** que enganchó (`RT` / `E` / toque).
- **Tether** con degradado cian → dorado mientras retrae.
- **FOV `+5°`** mientras el propulsor está activo y **audio sutil** de empuje/cuerda.

## 3. Contratos duros

1. **Determinismo.** Nada de estado de input nuevo en `_process`; el gameplay lee
   en `_physics_process`. Las acciones nuevas (`rope_grapple`, `thruster_boost`)
   se leen por polling con `InputMap.has_action` + `Input.is_action_pressed`, igual
   que el resto del proveedor. El badge del último dispositivo es **presentación**:
   no entra al replay.
2. **Un solo rig de cámara.** El `FOV +5°` se aplica como término del `CameraRig`
   existente (spring length/fov), nunca creando un rig nuevo. No hay salto de FOV:
   sube y baja con rampa durante el empuje.
3. **Touch es un espejo, no un modo paralelo.** Los botones táctiles sintetizan las
   **mismas** acciones (`thruster_boost`, `rope_grapple`, `nav_assist`) con
   `Input.action_press` vía `TouchActionButton.note_touch_action`, así el proveedor
   no distingue touch de mando.
4. **El modo HUD sigue completo.** Toda liberación de gatillos ocurre estrictamente
   en gameplay (`not SuitOS.is_hud_mode_active()`); dentro del radio de `hud_mode`
   los 4 slots funcionan.
5. **CI = Backend de tests.** Tests headless con el binario `platform=server` del
   release pinneado (`./runtest.sh`). No validar con X11 oculto.
6. **Escenas del slice, edición quirúrgica.** `MobileUI.tscn` y los `.tscn` del
   Ark-Run se editan por nodo; nunca se reserializa el archivo completo con `pack()`.
7. **Lo dudoso va detrás de un flag.** `triggers_reserved_for_gameplay` (default
   `true`) y `touch_toggle_mode` (default `false` en la clase, activado por la
   escena) permiten volver al comportamiento anterior sin revertir el FD.

## 4. Grafo de tareas T1–T5

| Tarea | Alcance | Módulo / archivos principales | Estado |
|-------|---------|-------------------------------|--------|
| **T1 — Input unificado** | Registrar `rope_grapple` / `thruster_boost`; liberar `LT`/`RT` de slots en gameplay; `SpinRopeInputV2` toggle touch + `jump` release; `ArkRunThrusterInput`/`SpinRopeInputV2` leen las acciones; `last_input_device`. | `project.godot`, `core_v2/input/InputProviderV2.gd`, `core_v2/autoloads/SuitOS.gd`, `core_v2/ui/hud/HudSlotGamepadV2.gd`, `core_v2/player/traversal/SpinRopeInputV2.gd`, `core_v2/levels/ark_run/ArkRunThrusterInput.gd`, `core_v2/tests/test_fd325_unified_input.gd` | **Esta tarea** |
| **T2 — Touch ergonómico** | Zonas seguras, `IMPULSO`/`RETRAER` + anillo Δv, `CUERDA`/`SOLTAR`, `AUTONAV`; visibilidad solo en `SPIN_REAL`. | `MobileUI.tscn`, `MobileUIManager.gd` | Pendiente |
| **T3 — HUD superior** | `ArkRunTopBarView` (barra con fantasma, perfil radial, gravedad 45°, chips L1/R1) en `y < 140 px`, reusable en `ship:ark_nav`. | `ArkRunHudOverlay.gd`, `ArkNavWidget.*`, nuevo `ArkRunTopBarView.*` | Pendiente |
| **T4 — Diegética** | Doble jet + arco Δv, retícula + badge, tether cian→dorado, FOV +5°, audio. | `ArkRunAnchorVisuals.gd`, `ArkRunSlice.*`, `ArkRunLiveLoop.gd` | Pendiente |
| **T5 — Integración y pulido** | Cierre, telemetría `last_input_device`, ajustes de balance, deploy al Anbernic. | Integración; toca todas las anteriores | Pendiente |

### Dependencias

- **T1 es prerequisito de T2 y T4**: T2 publica acciones que T1 ya registró; T4 lee
  `rope_grapple` / `thruster_boost` y el `last_input_device` para el badge.
- **T3 es independiente de T1** (solo presentación del HUD superior).
- **T5** depende de T1–T4.
- Los archivos de T2/T3/T4 están **prohibidos** para T1 y viceversa (ver §6).

## 5. Criterios de aceptación

- **T1**: `rope_grapple` y `thruster_boost` existen en `InputMap` con sus eventos;
  `L2`/`R2` no emiten `hud_slot` en gameplay con `triggers_reserved_for_gameplay`;
  `L1`/`R1` sí; `hud_mode` mantiene los 4 slots; touch toggle de cuerda engancha,
  mantiene con el dedo suelto y suelta con tap 2 o `jump` conservando velocidad;
  `get_active_input_device()` devuelve `"keyboard"` / `"gamepad"` / `"touch"`.
- **T2**–**T4**: definidos en el contrato compartido y sus propias tareas.

## 6. Archivos prohibidos al editar en paralelo

`MobileUI.tscn`, `MobileUIManager.gd`, `ArkRunHudOverlay.gd`, `ArkNavWidget.*`,
`ArkRunSlice.*`, `ArkRunLiveLoop.gd`, `WorldRotator.gd`, `CylinderRotator.gd`,
formato `.oys`. Cada tarea edita solo sus archivos permitidos; un cambio que
necesite otro archivo se coordina en el contrato compartido primero.

## 7. Referencias

- `.operator-shared/specs/fd-325-controls-hud.md` — contrato técnico compartido.
- `docs/features/FD-324_del_hub_al_motor.md` — vertical slice del Ark-Run.
- `docs/features/FD-323_spinframe_rotating_cylinder_physics.md` — `SPIN_REAL`.
- `AGENTS.md` §2.3 (cámara única), §5.3 (replay determinista), §6 (tests/CI).

## 8. Integración T5 — cableado y validación (solo local)

Rama `ao/fd-325/integration`; T1–T4 integradas con `--no-ff`:

| Merge | Commit |
|-------|--------|
| T1 unified input + LT/RT libres | `3ce11379` |
| T2 MobileUI touch controls | `58be1e97` |
| T3 unified top HUD | `93ac8751` |
| T4 diegetic propulsion/rope | `90dae1f9` |

### Cableado

- **Bloque 1 (input):** `ArkRunSlice._ready()` activa
  `SuitOS.triggers_reserved_for_gameplay = true` y deja
  `SuitOS.shoulder_slots_suppressed = false` (L1 Linterna / R1 Autonavegador como
  slots rápidos; L2/R2 100% Propulsor/Cuerda). Estado previo restaurado en
  `_exit_tree()`. `ArkRunLiveLoop` lee
  `pilot.input_provider.get_active_input_device()` cada tick, activa
  `rope_input.set_touch_toggle_mode(device == "touch")`, suelta la cuerda al saltar
  en touch (dentro de `SpinRopeInputV2.step`, que ya recibe `jump_pressed`) y aplica
  el aim de cuerda por mirada (sin override en la escena de determinismo).
  `ArkRunThrusterInput`/`SpinRopeInputV2` consumen `thruster_boost`/`rope_grapple`
  (idéntico en mando, teclado y touch vía `Input.action_press`).
- **Bloque 2 (touch):** `ArkRunSlice` y `SpinLab` llaman
  `MobileUIManager.set_spin_controls_active(true)` al entrar y restauran el estado
  previo al salir; `ArkRunLiveLoop` publica `update_spin_touch_state({dv_ratio,
  rope_attached, anchor_ready, anchor_distance})` al ritmo del HUD (10 Hz).
- **Bloque 3 (HUD superior):** `_hud_data()` ahora emite además `ghost_z`
  (solo si hay traza), `a_axial`, `flashlight_on` (screen `player:flashlight`) y
  `autonav_active` (`player:autonav` → `is_nav_assist_held`).
- **Bloque 4 (diegética):** nuevo `ArkRunDiegeticPresenter` (módulo <200) monta un
  único `ArkRunDiegeticJetV2` y un único `ArkRunDiegeticRopeV2` y reutiliza dos
  `Line2D` del HUD (arco Δv + retículo) sin draw calls extra. `ArkRunControlsFeedback`
  dejó de dibujar su pluma/marcador/tether viejos (sin doble visual). El FOV +5° se
  aplica como término aditivo sobre `pilot.base_fov` (que el propio `CameraRig`
  ya suaviza a 4·dt; nunca se crea otro rig) y se restaura en reinicio/salida.

### Validación (solo local, sin push ni PR)

- `pytest -k "test_fd325 or test_ark_run or test_touch or test_hud_slot_gamepad or
  test_flashlight_screen or test_spin_frame or test_spin_real_camera or
  test_pilot_spin_real or test_experiments_menu"` → **24/24 passed**.
  Nuevo `core_v2/tests/test_fd325_ark_run_wiring.gd` (5 casos) cubre dispositivo →
  toggle touch, `_hud_data` con/sin fantasma + chips, presentador (un jet/tether,
  FOV aditivo) y contrato L1/R1. `test_ark_run_base.gd` verifica el nuevo contrato
  (`triggers_reserved_for_gameplay == true`, hombros activos, spin controls
  activados y restaurados).
- `python3 scripts/check_export_presets.py` → OK (8 presets, 362 raíces).
- `python3 scripts/check_tracked_imports.py` → OK (952 manifests).
- `ark_run_vertical_slice.hash` **no cambió** (determinismo intacto: el aim de
  cuerda se anula en la escena de replay y el FOV se escribe sólo en el presentador).

### Medición rápida PC (1280×720)

`python3 scripts/bench_scene.py --scene ArkRunSlice --seconds 10 --windowed --size 1280x720`
(Godot GLES3 pinneado, mesa Intel Iris Xe, ventana real 1280×720; corrida inicial
headless 144 fps la descarta por carecer de renderer):

| Escena | Avg FPS | Min FPS | Frames < 30 | Draw calls | Physics ms | Nodos |
|--------|--------:|--------:|------------:|-----------:|-----------:|------:|
| ArkRunSlice | 59.8 | 58.0 | 0 | ~62.7 | 0.01 | 1478 |

60 fps sostenidos, sin frames bajo 30 y física despreciable.

## 9. F1 "Astillero orbital" — limpieza del input y esquema táctil de carrera

Rama `ao/f1-input/touch-scheme`, base `origin/main` @ `8dc53538`. Extiende FD-325
(no lo reemplaza): las acciones oficiales siguen siendo las de §1; esta fase corrige
conflictos y agrega el esquema táctil de carrera standalone.

### 9.1 Auditoría: acciones duplicadas / conflictivas (antes de F1)

| Acción | Eventos antes | Problema | Fix F1 |
|--------|---------------|----------|--------|
| `run` (sprint) | `Shift` (phys 16777237) | **Lo mismo que el propulsor**: mantener Shift aceleraba *y* empujaba. El sprint del slice ya vive en la deflexión del stick. | `Shift` fuera de `run`; `run` queda solo con `L3` (dirección, botón 8) |
| `thruster_boost` | `Shift`, `Q`, `L2`(btn), `JOY_ANALOG_L2` | Bien, pero compartía `Shift` con `run`; `JOY_ANALOG_L2==6` en el enum no es el eje del gatillo (eje real = 4) | Se conserva `Shift`/`Q`/`L2`/eje 4; documentado que el eje del gatillo es 4/7, no `JOY_ANALOG_L*` |
| `zero_g_roll_left` / `_right` | `Q` / `E` | **Pisaban propulsor (`Q`) y cuerda (`E`)** en zero-G: inclinarse también enganchaba cuerda | `zero_g_roll_left` = `J`, `zero_g_roll_right` = `K` (J/K, **no** L/K: `L` es `toggle_flashlight`) |
| `jump` | `Space`, `JOY_B` (btn 1) | `B` también es "volver" en UI; en carrera `B` suelta cuerda vía vault | `A` (btn 0). `B` queda libre (ver §9.4 Android back) |
| `hud_mode` | `X` (btn 2), **click derecho** | El click derecho abre el radial *y* es cuerda (`rope_grapple`) | Igual que FD-325: en carrera `hud_mode` no se usa; `triggers_reserved_for_gameplay` y el esquema de carrera suprimen los slots. Click derecho queda para cuerda. `Y` (btn 3) = `interact` (restaurado) |
| Reinicio | Teclas crudas en `ArkRunLiveLoop` (`Backspace`/`F5`) | No era una acción: no había reinicio por mando ni touch desde último aro | Acciones `restart_last_ring` (Backspace / **L1**) y `restart_total` (F5 / **R1**), leídas como flanco en el proveedor |

**Hints obsoletos**:
- §1 decía "Reinicio: Backspace/F5 (vive en `ArkRunLiveLoop`; no se duplica como acción)". F1 lo
  promueve a acciones oficiales (reinicio desde el último aro y reinicio total) sin romper el
  respaldo crudo.
- Comments de `ArkRunThrusterInput` ("tecla configurable `Q`") y `SpinRopeInputV2` ("`RT` + `E`")
  siguen válidos: ahora ambos leen `thruster_boost`/`rope_grapple` primero.
- `TouchActionButton` copiaba `normal` a `disabled` pero **no** a `hover_pressed` (el estado real
  del dedo): el botón se veía cuadrado al tocar. Se corrige copiando `pressed`→`hover_pressed`.

### 9.2 Registro de reinicios fuera del replay (determinismo)

`restart_last_ring` / `restart_total` se leen como **poleo de flanco** en
`InputProviderV2._poll_restart_island()` y se exponen con `consume_restart_last_ring()` /
`consume_restart_total()` / `take_restart_intent()`. **Nunca** entran a `InputDataV2` ni al
stream: son una acción de velocidad cero (teletransporte al aro), no estado que la simulación
vuelva a leer. `ark_run_vertical_slice.hash` preferido no cambia por diseño. `ArkRunLiveLoop`
consume ese intento y sigue respetando las teclas crudas como respaldo.

### 9.3 Dispositivo activo y touch (lección X11 / Android back)

- `_classify_active_device()` es puro y testeable: gamepad → teclado/mouse → touch. Un dedo
  apoyado en un `TouchActionButton` sintetiza `Input.action_press`, indistinguible de teclado por
  la acción sola; la marca de control táctil (`MobileUIManager.any_touch_control_held()`) decide
  `"touch"`, salvo mouse real.
- **Grab de puntero X11**: al apagar la captura (`MOUSE_MODE_CAPTURED`) la secuencia táctil se
  pierde y quedan releases colgados. `MobileUIManager` ahora llama
  `InputProviderV2.release_stale_hardware_actions()` al apoyarse el primer dedo (en `_input` **y**
  en la transición de dedo de `_process`) y **solo en `ScreenTouch` press**, nunca en cada
  `ScreenDrag`. El sweep salta las acciones que un botón táctil mantiene explícitos
  (`touch_action_is_explicit`): sostener PROPULSOR con el dedo no se suelta al arrastrar.
- **Touch consumido antes de `MobileUIManager`**: el tap-para-saltar del esquema de carrera vive
  en `ArkRunTouchControls._input` (top-level, antes que el orden de árbol del HUD), consume el
  evento mientras decide un tap (así no cae como "zona vacía" y no apaga la UI), y **no** consume
  el arrastre (la cámara sigue por `TouchCameraArea`).
- **Android back = pausa**: `ui_cancel` (Esc / back Android / botón derecho) sigue siendo pausa/volver.
  No se realimenta; el esquema de carrera no lo toca.

### 9.4 Esquema táctil de carrera (`race_touch`)

Activación por escena (lo usará `levels/shipyard` y `ark_run`, cuyos archivos son de otro worker):

```gdscript
MobileUIManager.set_spin_controls_active(true, "race_touch")   # al entrar
# al salir, reponer el estado que se leyó: is_spin_controls_active() / is_race_touch_layout()
MobileUIManager.set_spin_controls_active(saved_active, saved_race ? "race_touch" : "default")
MobileUIManager.update_spin_touch_state({dv_ratio, rope_attached, anchor_in_range, anchor_range_m})
```

- Zona izquierda: `MoveJoystick` (movimiento). Fondo: arrastre = cámara.
- **Borde derecho, columna**: `CUERDA` (toggle; `SOLTAR`/`CUERDA n m`) arriba, `PROPULSO`
  abajo (mantener, anillo Δv). A la izquierda del propulsor: `SALTO`.
- **Tap** sobre el área de juego = salto (pulso de un frame, gesto, no estado).
- `RESTART` abajo-centro: pide `restart_last_ring` (touch-once).
- `AUTONAV` arriba-derecha (franja HUD).
- El bloque J/Crouch/HUD/Fuego de siempre se oculta en carrera (`ActionButtons.visible = false`).
- **Pulso de tap (P1)**: en Godot 3 un `Input.action_press` + `action_release` en el mismo frame
  deja la acción en `false` (`is_action_pressed` nunca ve el flanco). Por eso el tap de salto y el
  botón `touch_once` (RESTART) enrutan por `MobileUIManager.pulse_touch_action(action)`, que deja
  la acción apretada y la suelta tras `PULSE_PHYSICS_TICKS = 2` ticks de física (`_physics_process`).
  Así el provider y `PlayerControllerV2` la leen como flanco en su `_physics_process`, sin depender
  del orden idle/física ni del orden de autoloads.
- Geometría (1280×720): CUERDA (1176,516) 84², PROPULSO (1176,616) 84², SALTO (1078,616) 84²,
  RESTART (608,660) 64×40, AUTONAV (1164,150) 96×40. En 800×480: 0.8× (67–68 px).

### 9.5 Validación

- `core_v2/tests/test_fd326_input_map_and_race_touch.gd` (**16/16**): por dispositivo (pad/teclado/
  touch → misma acción), conflictos Shift/`run` y `E`/roll fijados, reinicios fuera del replay,
  clasificación touch vs teclado, sweep de releases, botón touch-once, layout race_touch en 2
  viewports, tap-para-saltar.
- Regresión en verde: `test_fd325_unified_input`, `test_fd325_touch_controls`,
  `test_fd325_ark_run_wiring`, `test_fd325_diegetic_navigation`, `test_mobile_ui_clear_tap`,
  `test_touch_universal`, `test_touch_mouse_emulation`, `test_touch_hitbox_scale`,
  `test_touch_multitool_controls`, `test_remote_control_touch_multitool`, `test_mobile_web_safety`,
  `test_mobile_ui_manager_cinematic_visibility`, `test_autopilot_input`, `test_hud_mode` (119/119).

### 9.6 A probar en device (Sebastián)

- **Redmi (Android)**: joystick mueve; arrastre derecho gira cámara sin saltar; tap en el centro
  salta; CUERDA engancha con un toque y suelta con el segundo o al saltar; PROPULSO mantiene empuje
  y consume el anillo Δv; botón back de Android abre pausa (no dispara nada); RESTART vuelve al
  punto de inicio de la corrida (hasta F0 no hay últimos aros).
- **Anbernic (gamepad)**: `A` salta; `L1` reinicia desde último aro / `R1` reinicio total; `RT`
  cuerda (mantener), `LT` propulsor (mantener); `J`/`K` inclinan en zero-G sin enganchar cuerda;
  `Shift` ya **no** empuja (solo acelera desbloqueado; el sprint real es el stick); ninguna tecla
  queda "pegada" al alternar entre touch y pad.
