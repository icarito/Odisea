extends GdUnitTestSuite

# FD-326 — Regresión: Elías (el Pilot) nunca debe aparecer EMPOTRADO en la geometría.
# Cubre el spawn inicial, el respawn en cada aro y el restart_total, con cada traje (por si
# cambia la forma del cuerpo). Mide el CapsuleShape real del pilot contra la colisión de
# mundo del nivel con `intersect_shape` y falla si el Pilot solapa un colisionador ajeno.
# No reproduce el bug en los datos actuales (spawn (6,0,28) es libre): queda como guardia.

const ScenePath := "res://core_v2/levels/shipyard/ShipyardRace.tscn"
const SuitScript = preload("res://core_v2/levels/shipyard/ShipyardSuit.gd")

# Escena con récords aislados: correr carreras no debe leer/escribir el user:// real del
# jugador (contaminaba otros tests y el device).
func _isolated_scene():
	var scene = load(ScenePath).instance()
	scene.records_path = "user://test_shipyard_spawn_clear_%d.json" % OS.get_ticks_usec()
	return scene

func _fresh_scene(suit_id: String) -> Node:
	var scene = _isolated_scene()
	add_child(scene)
	scene.set_physics_process(false)
	scene.suit_id = suit_id
	scene.reset_to_start()
	return scene

func _suits() -> Array:
	var ids: Array = []
	for suit in SuitScript.load_all():
		ids.append(String(suit.id))
	return ids

# Nombres de colisionadores (≠ pilot) que solapa el capsule del pilot en `pos`.
func _overlap(scene, pos: Vector3) -> Array:
	var q := PhysicsShapeQueryParameters.new()
	var capsule := CapsuleShape.new()
	capsule.radius = 0.5
	capsule.height = 1.0
	q.set_shape(capsule)
	q.transform = Transform(Basis.IDENTITY, pos + Vector3(0, 1, 0))
	q.collision_mask = 1
	var out: Array = []
	for hit in scene.get_world().direct_space_state.intersect_shape(q, 8):
		if hit.get("collider") != scene.pilot:
			out.append(String(hit.get("collider").name))
	return out

func test_spawn_is_not_embedded_for_every_suit() -> void:
	for suit_id in _suits():
		var scene = _fresh_scene(suit_id)
		scene.fast_forward(2)
		var pos: Vector3 = scene.pilot.global_transform.origin
		assert_array(_overlap(scene, pos)).override_failure_message(
			"Pilot solapado al spawn con traje '%s' en %s" % [suit_id, pos]).is_empty()
		remove_child(scene)
		scene.free()

func test_respawn_at_every_ring_is_not_embedded() -> void:
	var scene = _fresh_scene("standard")
	for i in range(scene.track["rings"].size()):
		scene.race.last_ring_index = i
		var target: Vector3 = scene.race.respawn_position(scene.track["spawn"]["position"])
		scene._place_pilot(target, scene._forward_from(target))
		scene.fast_forward(1)
		var pos: Vector3 = scene.pilot.global_transform.origin
		assert_array(_overlap(scene, pos)).override_failure_message(
			"Pilot solapado al respawn en el aro %d en %s" % [i + 1, pos]).is_empty()
	remove_child(scene)
	scene.free()

# restart_total vuelve a la salida: el Pilot debe quedar libre.
func test_restart_total_spawn_is_not_embedded() -> void:
	var scene = _fresh_scene("standard")
	for i in range(3):
		scene._place_pilot(scene.track["rings"][i]["position"], scene.track["rings"][i]["forward"])
		scene.tick(1.0 / 60.0)
	scene.reset_to_start()
	scene.fast_forward(1)
	var pos: Vector3 = scene.pilot.global_transform.origin
	assert_array(_overlap(scene, pos)).is_empty()
	remove_child(scene)
	scene.free()
