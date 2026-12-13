extends GdUnitTestSuite

# FD-326 F2 — persistencia por pista del Astillero: mejor tiempo, medalla y fantasma, más
# el último traje, en un JSON versionado (`ShipyardRecords.gd`). Los tests usan un archivo
# temporal en `user://` para no tocar los récords reales del jugador.

const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")
const TRACK_PATH := "res://core_v2/levels/shipyard/tracks/track_01_andamio.json"

func _tmp_path(tag: String) -> String:
	return "user://test_shipyard_records_%s_%d.json" % [tag, OS.get_ticks_usec()]

func _track() -> Dictionary:
	return TrackScript.load_file(TRACK_PATH)["track"]

func _ghost(n: int = 3) -> Array:
	var ghost: Array = []
	for i in range(n):
		ghost.append({
			"t": float(i) * 0.1,
			"position": Vector3(float(i), 1.0, -float(i)),
			"basis": Basis(Vector3.UP, float(i) * 0.1).orthonormalized(),
		})
	return ghost

func _cleanup(records) -> void:
	var dir := Directory.new()
	if dir.file_exists(records.path):
		dir.remove(records.path)

func test_empty_records_return_no_time_and_no_medal() -> void:
	var p := _tmp_path("empty")
	var records = auto_free(RecordsScript.new(p))
	assert_bool(records.has_record("andamio-01")).is_false()
	assert_float(records.best_time("andamio-01")).is_equal(INF)
	assert_str(records.best_medal("andamio-01")).is_equal(TrackScript.MEDAL_NONE)
	assert_array(records.best_ghost("andamio-01")).is_empty()
	_cleanup(records)

func test_submit_run_records_time_medal_and_ghost_and_round_trips() -> void:
	var p := _tmp_path("roundtrip")
	var records = auto_free(RecordsScript.new(p))
	var track := _track()
	var result: Dictionary = records.submit_run(track, 70.0, _ghost(4), "agile")
	assert_bool(result["improved"]).is_true()
	assert_str(result["medal"]).is_equal("silver")
	assert_str(records.best_suit("andamio-01")).is_equal("agile")
	assert_bool(records.save_to_disk()).is_true()
	# Otra instancia les el mismo archivo y ve exactamente lo mismo (round-trip).
	var reloaded = auto_free(RecordsScript.new(p))
	assert_float(reloaded.best_time("andamio-01")).is_equal_approx(70.0, 1e-6)
	assert_str(reloaded.best_medal("andamio-01")).is_equal("silver")
	assert_str(reloaded.best_suit("andamio-01")).is_equal("agile")
	assert_str(reloaded.last_suit()).is_equal("agile")
	var stored_ghost: Array = reloaded.best_ghost("andamio-01")
	assert_int(stored_ghost.size()).is_equal(4)
	# La traza se reconstruye a la forma del controlador (t/position/basis).
	var samples: Array = RecordsScript.ghost_to_samples(stored_ghost)
	assert_int(samples.size()).is_equal(4)
	assert_float(float(samples[2]["t"])).is_equal_approx(0.2, 1e-6)
	assert_vector3(samples[2]["position"]).is_equal_approx(Vector3(2, 1, -2), Vector3(1e-5, 1e-5, 1e-5))
	assert_bool(samples[2]["basis"] is Basis).is_true()
	_cleanup(records)

func test_worse_time_does_not_overwrite_better_record() -> void:
	var p := _tmp_path("worse")
	var records = auto_free(RecordsScript.new(p))
	var track := _track()
	records.submit_run(track, 60.0, _ghost(2), "standard")
	var second: Dictionary = records.submit_run(track, 90.0, _ghost(5), "heavy")
	assert_bool(second["improved"]).is_false()
	assert_float(records.best_time("andamio-01")).is_equal_approx(60.0, 1e-6)
	# Sigue siendo oro y conserva el fantasma del mejor (2 muestras), no el del peor.
	assert_str(records.best_medal("andamio-01")).is_equal("gold")
	assert_int(records.best_ghost("andamio-01").size()).is_equal(2)
	_cleanup(records)

func test_lower_version_file_is_discarded() -> void:
	var p := _tmp_path("stale")
	var file := File.new()
	file.open(p, File.WRITE)
	file.store_string('{"schema_version": 0, "tracks": {"andamio-01": {"time_sec": 1.0}}}')
	file.close()
	var records = auto_free(RecordsScript.new(p))
	assert_bool(records.has_record("andamio-01")).is_false()
	assert_float(records.best_time("andamio-01")).is_equal(INF)
	_cleanup(records)

func test_corrupt_file_is_ignored_without_crashing() -> void:
	var p := _tmp_path("corrupt")
	var file := File.new()
	file.open(p, File.WRITE)
	file.store_string("not json {{{")
	file.close()
	var records = auto_free(RecordsScript.new(p))
	assert_float(records.best_time("andamio-01")).is_equal(INF)
	_cleanup(records)

func test_one_corrupt_entry_does_not_wipe_the_others() -> void:
	# Un archivo con una entrada inválida (time_sec INF / null) no debe borrar los demás
	# récords: solo se descarta esa entrada.
	var p := _tmp_path("partial")
	var file := File.new()
	file.open(p, File.WRITE)
	file.store_string('{"schema_version": 1, "last_suit": "agile", "tracks": {' \
		+ '"andamio-01": {"time_sec": 70.0, "medal": "silver", "suit": "agile", "ghost": []},' \
		+ '"rota": {"time_sec": 1e999, "medal": "gold"},' \
		+ '"otra": {"time_sec": -3.0, "medal": "gold"}' \
		+ '}}')
	file.close()
	var records = auto_free(RecordsScript.new(p))
	# La válida sobrevive.
	assert_bool(records.has_record("andamio-01")).is_true()
	assert_float(records.best_time("andamio-01")).is_equal_approx(70.0, 1e-6)
	# Las inválidas se descartan (no quedan registradas como récord).
	assert_bool(records.has_record("rota")).is_false()
	assert_bool(records.has_record("otra")).is_false()
	_cleanup(records)

func test_submit_bad_time_is_ignored() -> void:
	var p := _tmp_path("badtime")
	var records = auto_free(RecordsScript.new(p))
	var track := _track()
	assert_bool(records.submit_run(track, INF, _ghost(1), "standard")["improved"]).is_false()
	assert_bool(records.submit_run(track, 0.0, _ghost(1), "standard")["improved"]).is_false()
	assert_bool(records.has_record("andamio-01")).is_false()
	_cleanup(records)

func test_best_medal_any_for_global_unlock() -> void:
	var p := _tmp_path("any")
	var records = auto_free(RecordsScript.new(p))
	var track := _track()
	records.submit_run(track, 90.0, _ghost(1), "standard") # bronze
	assert_str(records.best_medal_any()).is_equal("bronze")
	records.submit_run(track, 60.0, _ghost(1), "agile") # gold
	assert_str(records.best_medal_any()).is_equal("gold")
	_cleanup(records)

func test_json_serialization_is_deterministic() -> void:
	var p := _tmp_path("det")
	var records = auto_free(RecordsScript.new(p))
	var track := _track()
	records.submit_run(track, 75.0, _ghost(3), "engineer")
	var a: String = records.to_json()
	var b: String = records.to_json()
	assert_str(a).is_equal(b)
	_cleanup(records)
