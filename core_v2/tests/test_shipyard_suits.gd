extends GdUnitTestSuite

# FD-326 F2 — trajes del Astillero: 4 `.tres` (Estándar, Ágil, Pesado, Ingeniero), ninguno
# estrictamente superior, con desbloqueo por medalla. Valida que cargan, que el desbloqueo
# responde a la mejor medalla y que no hay un traje que gane en todas las perillas.

const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")
const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")

func test_all_four_suits_load() -> void:
	var suits: Array = SuitScript.load_all()
	assert_int(suits.size()).is_equal(4)
	assert_array(SuitScript.SUIT_ORDER).contains(["standard", "agile", "heavy", "engineer"])
	var ids := []
	for suit in suits:
		assert_object(suit).is_not_null()
		ids.append(String(suit.id))
	for expected in ["standard", "agile", "heavy", "engineer"]:
		assert_array(ids).contains([expected])

func test_display_names_are_neutral_spanish() -> void:
	assert_str(String(SuitScript.load_suit("standard").display_name)).is_equal("Estándar")
	assert_str(String(SuitScript.load_suit("agile").display_name)).is_equal("Ágil")
	assert_str(String(SuitScript.load_suit("heavy").display_name)).is_equal("Pesado")
	assert_str(String(SuitScript.load_suit("engineer").display_name)).is_equal("Ingeniero")

func test_standard_is_default_and_unlocked_without_medal() -> void:
	var standard := SuitScript.load_suit(SuitScript.DEFAULT_SUIT)
	assert_str(String(standard.id)).is_equal("standard")
	assert_bool(SuitScript.is_unlocked_with(standard, TrackScript.MEDAL_NONE)).is_true()

func test_unlock_by_best_medal() -> void:
	var standard := SuitScript.load_suit("standard")
	var agile := SuitScript.load_suit("agile")
	var heavy := SuitScript.load_suit("heavy")
	var engineer := SuitScript.load_suit("engineer")
	# Sin medalla: solo el estándar.
	assert_bool(SuitScript.is_unlocked_with(agile, TrackScript.MEDAL_NONE)).is_false()
	# Bronce: aparece el ágil (requisito bronce), no el pesado/ingeniero (plata).
	assert_bool(SuitScript.is_unlocked_with(agile, "bronze")).is_true()
	assert_bool(SuitScript.is_unlocked_with(heavy, "bronze")).is_false()
	assert_bool(SuitScript.is_unlocked_with(engineer, "bronze")).is_false()
	# Plata: todos los trajes menos (ya) disponibles.
	assert_bool(SuitScript.is_unlocked_with(heavy, "silver")).is_true()
	assert_bool(SuitScript.is_unlocked_with(engineer, "silver")).is_true()
	# Oro desbloquea todo igual.
	assert_bool(SuitScript.is_unlocked_with(heavy, "gold")).is_true()

func test_no_suit_is_strictly_superior() -> void:
	# Ninguno gana en TODAS las perillas "positivas" (cuerda larga, reel rápido, más Δv y
	# más control). Si uno lo hiciera, sería estrictamente superior y el balance estaría roto.
	var suits: Array = SuitScript.load_all()
	var positive := ["rope_max_len", "rope_reel_speed", "rope_reel_accel", "thruster_dv_max", "air_control"]
	for candidate in suits:
		var dominates := true
		for key in positive:
			for other in suits:
				if other == candidate:
					continue
				if float(candidate.get(key)) < float(other.get(key)):
					dominates = false
					break
			if not dominates:
				break
		assert_bool(dominates).override_failure_message(
			"el traje '%s' domina todas las perillas positivas" % String(candidate.id)
		).is_false()

func test_agile_has_shorter_rope_than_standard_but_engineer_longer() -> void:
	var standard := SuitScript.load_suit("standard")
	var agile := SuitScript.load_suit("agile")
	var engineer := SuitScript.load_suit("engineer")
	assert_float(float(agile.rope_max_len)).is_less(float(standard.rope_max_len))
	assert_float(float(engineer.rope_max_len)).is_greater(float(standard.rope_max_len))
	assert_float(float(engineer.rope_reel_speed)).is_greater(float(standard.rope_reel_speed))

func test_heavy_resists_push_but_accelerates_slower() -> void:
	var standard := SuitScript.load_suit("standard")
	var heavy := SuitScript.load_suit("heavy")
	assert_float(float(heavy.push_received)).is_less(float(standard.push_received))
	assert_float(float(heavy.air_control)).is_less(float(standard.air_control))
