# Spec compartida — Carreras del Astillero orbital (`shipyard-race`)

Contrato congelado en **F0** (FD-326) para que F1–F6, el arte y el diseño de pistas
trabajen contra lo mismo. Fuente única del parser/validador:
`core_v2/levels/shipyard/ShipyardTrack.gd`. Presentación de referencia:
`ShipyardRingCourse.gd`, `ShipyardGreybox.gd`.

## 1. Formato de pista (JSON, `schema_version: 1`)

```json
{
  "schema_version": 1,
  "id": "andamio-01",
  "title": "Andamio · Pernos de amarre",
  "zone": "andamiaje",
  "length_m": 410.0,
  "gravity_mode": "SPIN_REAL",
  "player_up": [0, 1, 0],
  "spawn": {"position": [6, 0, 28], "forward": [0, 0, -1]},
  "rings": [
    {"index": 1, "position": [12, 0, 0], "radius": 7.0,
     "forward": [0, 0, -1], "route": "main"}
  ],
  "routes": [
    {"id": "main", "kind": "main",
     "waypoints": [[6, 0, 28], [12, 0, 0]]},
    {"id": "shortcut_plasma", "kind": "shortcut",
     "waypoints": [[12, 0, 0], [0, 12, -112]]}
  ],
  "hazards": [
    {"id": "plasma_andamio", "type": "cyclic", "center": [0, 12, -112],
     "radius": 3.2, "period": 4.0, "fire_fraction": 0.45, "offset": 0.0}
  ],
  "medals": {"bronze": 95.0, "silver": 78.0, "gold": 62.0}
}
```

### Campos

| Campo | Regla |
|-------|-------|
| `id`, `title` | Identificadores legibles. `id` obligatorio. |
| `spawn.position` | Punto de salida. `spawn.forward` = rumbo inicial (cámara). |
| `player_up` | Up de la pista (default `[0,1,0]`). El gameplay lo usa como up del pilot. |
| `rings[]` | **Ordenados**: `index` de 1..N consecutivo (se valida). `position` = centro; `radius` = radio de paso; `forward` = eje/normal del aro; `route` = `main` o `shortcut`. Mínimo 2 aros. |
| `routes[]` | `main` (segura) + a la sumo una `shortcut`. Cada una empieza junto al aro 1. Como mucho un atajo por pista. |
| `hazards[]` | `type: "cyclic"`: `center`, `radius`, `period` (s), `fire_fraction` ∈ [0,1], `offset` (s). |
| `medals` | Tiempos objetivo por categoría (provisionales en F0; se calibran en F4). |

### Invariantes que valida `parse()` / `from_dictionary()`

1. `schema_version == 1`, `id` no vacío, ≥2 aros.
2. `rings[i].index == i+1` (el orden importa: el atajo no puede declarar aros salteados).
3. Toda ruta arranca más cerca del aro 1 que de cualquier otro (el spawn puede estar unos
   metros antes).
4. **El atajo atraviesa cada aro**: algún segmento cruza el plano del aro dentro del disco
   (`ShipyardTrack.passes_ring`). Cruzar el plano no basta si pasa fuera del aro.
5. Como máximo una ruta `shortcut`.

`load_file()` devuelve `{ok, errors[], track}`; `track` trae siempre las claves para que el
greybox cargue aunque haya errores (los errores se loguean y los tests fallan).

## 2. Reglas de legibilidad

- **Solo el siguiente aro brilla** (cian); los alcanzados se atenúan a verde; los pendientes
  quedan fríos. Aros **numerados** (Label3D) en el borde superior.
- **Línea tenue** desde la posición del pilot hasta el siguiente aro; se oculta al terminar.
- **Anclajes** de cuerda = solo los **pernos de amarre** (`shipyard_bolt`): franjas
  amarillo-negras diegéticas, uno por aro, delante del aro. El andamio/vigas NO enganchan.
- **Pista, no parkour**: los obstáculos (torres, casco) enmarcan la ruta por debajo/lateral,
  nunca tapan el centro de un aro (a 3 m del centro el aro queda libre).
- Cámara en 3ra persona natural (sin ángulo 2.5D forzado).

## 3. Lenguaje de peligro: ámbar → rojo

Determinista y función pura de `t` (sin reloj de pared ni `randf()`):

```
R = cyclic_hazard_state(hazard, t)
phase = posmod(t + offset, period) / period
R = "fire" si phase >= 1 - fire_fraction  (si no, "vent")
```

- **`vent` + aviso**: la zona letal NO existe; el shell del peligro pulsa **ámbar**
  (luz/emisión de aviso, `warning` ≈ 0.35 s antes del fuego) para que el jugador vea que va
  a encenderse.
- **`fire`**: el núcleo del peligro es **rojo blanco caliente** y la **zona letal está activa**.
- Reusa el protocolo fuego/gas de `MachineLevel` (ciclo por `period`/`fire_fraction`, estado
  por `t`), adaptado al vuelo: el peligro es un volumen esférico en el aire.
- Legibilidad temporal: el ciclo del plasma debe dejar al menos una ventana
  (`period * (1 - fire_fraction)`) de paso franco, y el aviso ámbar debe verse al menos un
  ciclo antes del fuego.

## 4. Respawn

- **Lo que mata**: (a) tocar plasma en `fire` (dentro de `radius`); (b) salir del volumen de
  la pista (`dist(pilot, último_aro) > VOID_RADIUS`). Tocar andamio no mata: frena/rebota.
- **Dónde**: en el **último aro alcanzado**, en el borde del aro mirando hacia el siguiente
  (`radius + 1 m` por delante). Antes del aro 1, en `spawn`.
- **Cómo**: posición al aro, **velocidad cero**, Δv del propulsor recompuesto,
  cooldown corto vivo (~0.6 s). Los aros ya pasados no se cuentan de nuevo.
- **Costo**: el cronómetro **no** se rearma; el castigo es el tiempo perdido. Repetir
  (Backspace/F5) sí rearranca desde la salida y conserva el mejor tiempo y el fantasma.

## 5. Determinismo (contrato)

- Física en `_physics_process` a paso fijo (`FIXED_DT = 1/60`); los tests llaman
  `ShipyardRace.tick(dt)` directo.
- Peligros, presentación y HUD dependen de `t_sim` acumulado, nunca de `OS.get_ticks` ni
  `Engine.get_frames_drawn`.
- Golden hash: `ShipyardDeterminismScenario.run()` (aros → respawn → peligro) hasheado en
  `core_v2/tests/shipyard_track_01.hash`; dos instancias frescas deben coincidir y coincidir
  con el archivo.

## 6. Vuelo Zero-G y cuerda (feel original, FD-326)

La pista del Astillero corre en **modo ZERO_G** y reutiliza `ZeroGravityController.step_zero_g`
(el camino de input del ZeroG original), **no** la lógica de suelo de `SPIN_REAL` (donde A/D
giraba el yaw por *tank-yaw* + auto-align).

### Tabla tecla→efecto (original y pista = iguales)
| Entrada | ZeroG original (`step_zero_g`) | Pista del Astillero |
|---|---|---|
| `W` / `S` (`move_vec.y`) | Avanzar / retroceder (rel. a cámara) | **igual** |
| `A` / `D` (`move_vec.x`) | **Strafe** lateral rel. a cámara (NO gira) | **igual** |
| Mouse | Yaw/pitch (mirar/orientar) | **igual** |
| `J` / `K` (`roll_left/right`) | Roll (y J+K = freno) | **igual** |
| `Espacio` (`jump`) | **Subir** (+up) | **igual** (no suelta cuerda) |
| `Ctrl` (`crouch`) | **Bajar** (−up) | **igual** |
| `sprint` | ×2 velocidad (`sprint_multiplier`) | **igual** |

### Dinámica
- `inertia_factor = 1.0` (Newtoniano): la velocidad se conserva; la cuerda y el propulsor
  escriben velocidad y `step_zero_g` la integra con `move_and_slide`.
- La pista sincroniza el `ControllerManager` tras cada teleport (`_sync_controller_mode`)
  para que el primer input ya vaya por ZERO_G (no SPIN_REAL).

### Cuerda
- **Gancho**: hold `E` / clic derecho / RT (anclaje por crosshair); soltar suelta.
- **Reel**: rueda arriba `rope_reel_in` (recoge, acorta + tira al anclaje, respeta
  `rope_reel_speed`); rueda abajo `rope_reel_out` (alarga hasta `max_len`). En mando, el reel
  va en el pase táctil (LB/RB son restart en #440).
  - **Requisito de F5 (replay/ranking)**: hoy el reel se acumula en la escena
    (`_input` → contador → `tick`) y **no** entra al input grabado. Cuando exista replay
    `.oys` / fantasma agregado / ranking (F5), el reel **debe** viajar en `InputDataV2`
    (campo `reel_dir`, serializado en `to_dict`/`from_dict`, alimentado por
    `InputProviderV2.get_input`), porque cambia la longitud de cuerda y, sin grabarlo, el
    replay diverge. Mientras la pista no grabe replay, el contador local es aceptable.
- **Clic derecho = sólo gancho**: `interact` se anula en vuelo.
- **Resaltado** del perno objetivo (anillo tenue) antes de enganchar.
- **Pista de controles**: glifos mínimos al entrar (WASD · Mouse · J/K · Space/Ctrl · E); se ocultan al primer movimiento o ~6 s.
