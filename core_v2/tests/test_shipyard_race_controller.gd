extends GdUnitTestSuite

# FD-326 F0 — extensión de ArkRunRaceController a lista ORDENADA de aros: avance en
# orden (el atajo no saltea), cierre en el último aro, respawn en el último aro con
# velocidad cero y peligros ciclicos deterministas. Sin escena: solo el controlador.

const RaceScript = preload("res://core_v2/levels/ark_run/ArkRunRaceController.gd")

func _race_with_three_rings() -> Node:
	var race = auto_free(RaceScript.new())
	add_child(race)
	race.set_rings([
		{"index": 0, "position": Vector3(0, 0, 0), "radius": 5.0},
		{"index": 1, "position": Vector3(0, 0, -40), "radius": 5.0},
		{"index": 2, "position": Vector3(0, 0, -80), "radius": 5.0},
	])
	race.start_run()
	return race

func test_rings_must_be_passed_in_order() -> void:
	var race = _race_with_three_rings()
	# Saltar al aro 3 no cuenta: el próximo es el 1.
	race.observe_rings(Vector3(0, 0, -80))
	assert_int(race.last_ring_index).is_equal(-1)
	race.observe_rings(Vector3(0, 0, 0))
	assert_int(race.last_ring_index).is_equal(0)
	race.observe_rings(Vector3(2, 2, -40))
	assert_int(race.last_ring_index).is_equal(1)
	assert_bool(race.finished).is_false()

func test_passing_last_ring_finishes_the_race() -> void:
	var race = _race_with_three_rings()
	# Cada tick acumula dt de simulacion (paso fijo de fisica), no el reloj de pared.
	race.observe_rings(Vector3(0, 0, 0), Basis.IDENTITY, 0.5)
	race.observe_rings(Vector3(0, 0, -40), Basis.IDENTITY, 0.5)
	race.observe_rings(Vector3(0, 0, -80), Basis.IDENTITY, 0.5)
	assert_bool(race.finished).is_true()
	assert_float(race.last_time_sec).is_greater(0.0)
	assert_bool(race.has_ghost_trace()).is_true()

func test_timer_advances_between_rings() -> void:
	var race = _race_with_three_rings()
	race.observe_rings(Vector3(0, 0, 0), Basis.IDENTITY, 0.25)
	race.observe_rings(Vector3(0, 0, -40), Basis.IDENTITY, 0.25)
	assert_float(race.t_run).is_equal_approx(0.5, 1e-5)

func test_respawn_returns_to_last_ring_ahead_of_it() -> void:
	var race = _race_with_three_rings()
	race.observe_rings(Vector3(0, 0, 0))   # aro 1
	race.observe_rings(Vector3(0, 0, -40)) # aro 2
	var target: Vector3 = race.respawn_position(Vector3(9, 9, 9))
	# Borde del aro 2, hacia el aro 3 (fuera del volumen de paso del aro 2).
	assert_vector3(target).is_equal_approx(Vector3(0, 0, -46), Vector3(0.01, 0.01, 0.01))
	var summary: Dictionary = race.request_respawn(Vector3(9, 9, 9))
	assert_int(int(summary["ring_index"])).is_equal(1)
	assert_int(race.respawn_count).is_equal(1)

func test_respawn_before_first_ring_uses_spawn() -> void:
	var race = _race_with_three_rings()
	assert_vector3(race.respawn_position(Vector3(9, 9, 9))).is_equal(Vector3(9, 9, 9))

func test_cyclic_hazard_is_a_function_of_time() -> void:
	var plasma := {"id": "p", "period": 4.0, "fire_fraction": 0.5, "offset": 0.0}
	assert_str(RaceScript.cyclic_hazard_state(plasma, 0.0)).is_equal("vent")
	assert_str(RaceScript.cyclic_hazard_state(plasma, 2.0)).is_equal("fire")
	assert_str(RaceScript.cyclic_hazard_state(plasma, 3.9)).is_equal("fire")
	assert_str(RaceScript.cyclic_hazard_state(plasma, 4.1)).is_equal("vent")
	# Mismo t, mismo estado (sin reloj de pared ni aleatoriedad).
	for i in range(50):
		var t: float = float(i) * 0.37
		assert_str(RaceScript.cyclic_hazard_state(plasma, t)) \
			.is_equal(RaceScript.cyclic_hazard_state(plasma, t))

func test_reset_for_track_keeps_best_and_ghost() -> void:
	var race = _race_with_three_rings()
	for ring in range(3):
		race.observe_rings(Vector3(0, 0, -40.0 * float(ring)))
	race.best_time_sec = 12.5
	race.reset_for_track()
	assert_int(race.last_ring_index).is_equal(-1)
	assert_bool(race.running).is_true()
	assert_float(race.best_time_sec).is_equal(12.5)
	# Tras el reset el cronometro vuelve a cero y vuelve a avanzar con dt.
	race.observe_rings(Vector3(0, 0, 0), Basis.IDENTITY, 0.1)
	assert_float(race.t_run).is_equal_approx(0.1, 1e-5)
