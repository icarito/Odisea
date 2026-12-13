extends GdUnitTestSuite

# FD-326 F2 — pantalla de selección de pistas: se instancia, lista 5 slots (solo la 1
# jugable), arranca con el traje estándar sin récords y arranca la carrera inyectando
# pista + traje por SceneManager. No usa el `user://` real (records temporales).

const ScenePath := "res://core_v2/ui/shipyard/TrackSelect.tscn"
const RecordsScript = preload("res://core_v2/levels/shipyard/ShipyardRecords.gd")
const TrackScript = preload("res://core_v2/levels/shipyard/ShipyardTrack.gd")

func _fresh(tag: String) -> Array:
	var records_path := "user://test_track_select_%s_%d.json" % [tag, OS.get_ticks_usec()]
	# Aísla los récords ANTES de add_child: sin esto el selector lee el user:// real del
	# jugador y "sin récords" ve trajes ya desbloqueados (falla en device/CI con datos).
	var scene = load(ScenePath).instance()
	scene.records_path = records_path
	return [scene, records_path]

func _cleanup(path: String) -> void:
	var dir := Directory.new()
	if dir.file_exists(path):
		dir.remove(path)

func test_track_select_builds_five_slots_only_first_playable() -> void:
	var pair := _fresh("slots")
	var scene = pair[0]
	add_child(scene)
	yield(get_tree(), "idle_frame")
	assert_str(String(scene.track_path)).is_equal(TrackScript.first_playable_path())
	assert_int(scene._slot_buttons.size()).is_equal(5)
	# Solo el slot 1 es habilitado; los demás bloqueados (disabled).
	assert_bool(scene._slot_buttons[0].disabled).is_false()
	for i in range(1, 5):
		assert_bool(scene._slot_buttons[i].disabled).is_true()
	remove_child(scene)
	scene.free()
	_cleanup(String(pair[1]))

func test_track_select_defaults_to_standard_suit_without_records() -> void:
	var pair := _fresh("default")
	var scene = pair[0]
	add_child(scene)
	yield(get_tree(), "idle_frame")
	assert_str(String(scene.suit_id)).is_equal("standard")
	# Sin medallas, solo el traje estándar está habilitado.
	var enabled := 0
	for button in scene._suit_buttons:
		if not button.disabled:
			enabled += 1
	assert_int(enabled).is_equal(1)
	remove_child(scene)
	scene.free()
	_cleanup(String(pair[1]))

func test_track_select_locked_suit_buttons_disabled() -> void:
	var pair := _fresh("locked")
	var scene = pair[0]
	add_child(scene)
	yield(get_tree(), "idle_frame")
	# Ágil requiere bronce: sin récords está deshabilitado.
	assert_bool(scene._suit_button("agile").disabled).is_true()
	remove_child(scene)
	scene.free()
	_cleanup(String(pair[1]))
