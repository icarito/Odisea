extends Reference

# FD-326 F0 — recorrido determinista del greybox del Astillero. Los tests GdUnit lo
# corren dos veces sobre instancias frescas de ShipyardRace.tscn y comparan el hash
# contra `core_v2/tests/shipyard_track_01.hash` (mismo patrón que
# `ark_run_vertical_slice.hash`). Sin randf()/randomize() ni reloj de pared: el
# piloto teleporta a cada aro y el cronómetro/peligros avanzan a dt fijo.

const DT := 1.0 / 60.0
const SETTLE_TICKS := 2

static func run(race_scene, tick_count: int = 240) -> Dictionary:
	var state := {}
	# F2: sin récords persistidos el escenario no depende de `user://` (el golden hash es
	# reproducible aunque el jugador tenga fantasmas guardados).
	if "persist_records" in race_scene:
		race_scene.persist_records = false
		if race_scene.race != null:
			race_scene.race.ghost_trace = []
	var rings: Array = race_scene.track["rings"]
	# 1) Cronómetro: teleportar por cada aro en orden a dt fijo cierra la carrera.
	race_scene.reset_to_start()
	for ring in rings:
		race_scene._place_pilot(ring["position"], ring["forward"])
		for _i in range(SETTLE_TICKS):
			race_scene.tick(DT)
	state["rings_passed"] = int(race_scene.race.last_ring_index)
	state["finished"] = bool(race_scene.race.finished)
	state["time_sec"] = float(race_scene.race.last_time_sec)
	state["ghost_samples"] = int(race_scene.race.ghost_sample_count())

	# 2) Respawn: tocar el plasma quemando vuelve al último aro con velocidad cero.
	# Se marca el aro 3 como último alcanzado (fijado a mano para que el escenario no
	# dependa de que el cronómetro auto-cierre en el último aro de paso 1).
	race_scene.reset_to_start()
	var plasma: Dictionary = race_scene.track["hazards"][0]
	race_scene._place_pilot(rings[2]["position"] + Vector3(0, 0, -20), rings[2]["forward"])
	race_scene.race.last_ring_index = 2
	race_scene.ring_index = 2
	race_scene.tick(DT)
	while race_scene.hazard_state(String(plasma["id"])) != "fire":
		race_scene.tick(DT)
	# Tocar el plasma mientras quema: respawn instantáneo en el último aro, velocidad cero.
	race_scene._place_pilot(plasma["center"], Vector3(0, 0, -1))
	race_scene.tick(DT)
	state["respawn_ring"] = int(race_scene.race.last_ring_index)
	state["respawn_count"] = int(race_scene.respawns)
	state["respawn_position"] = race_scene.pilot.global_transform.origin
	state["respawn_speed"] = race_scene.pilot.velocity.length()

	# 3) Peligro ciclico determinista: estado a t fijo y cuantos cambios en tick_count pasos.
	race_scene.reset_to_start()
	var transitions := 0
	var previous: String = race_scene.hazard_state(String(plasma["id"]))
	race_scene._place_pilot(Vector3(0, 8, 6), Vector3(0, 0, -1))
	for _i in range(tick_count):
		race_scene.tick(DT)
		var current: String = race_scene.hazard_state(String(plasma["id"]))
		if current != previous:
			transitions += 1
			previous = current
	state["hazard_state_at_t"] = race_scene.hazard_state(String(plasma["id"]))
	state["hazard_transitions"] = transitions
	state["t_sim"] = race_scene.t_sim
	return state
