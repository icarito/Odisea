extends GdUnitTestSuite

const WheelScene = preload("res://core_v2/levels/flight_lab/FlightWheel.tscn")
const Wheel = preload("res://core_v2/levels/flight_lab/FlightWheel.gd")
const Frame = preload("res://core_v2/systems/SpinFrame.gd")
const Geom = preload("res://core_v2/levels/flight_lab/FlightWheelGeometry.gd")
const CZ := Geom.CENTER.z
const F := Geom.FLOOR_RADIUS
const FLOAT_POS := Vector3(18.0, -45.79, Geom.CENTER.z + 0.5)  # r=49.2: 0.8 m sobre el suelo
const HALF_RAMP := int(Wheel.RAMP_SECONDS * 30.0)  # ticks hasta la mitad de MAX_OMEGA
const InputData = preload("res://core_v2/input/InputDataV2.gd")
const DT := 1.0 / 60.0
const TOL := Vector3(0.0005, 0.0005, 0.0005)

func _wheel():
	var wheel = auto_free(WheelScene.instance())
	add_child(wheel)
	wheel.pilot.set_physics_process(false)
	return wheel

func _fly(pilot, ticks: int, data: Dictionary = {}) -> void:
	var input := InputData.new()
	input.from_dict(data)
	for _i in range(ticks):
		pilot.step(DT, input)

func test_lever_starts_and_stops_ramp_with_replay_and_conserved_inertial_velocity() -> void:
	var mode_before: int = GravityWorld.get_current_gravity_mode()
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	assert_int(GravityWorld.get_current_gravity_mode()).is_equal(mode_before)
	var pilot = wheel.pilot
	var lever = wheel.rotation_lever
	var physics = pilot.get_spin_physics()
	pilot.global_transform.origin = Vector3(4.0, 0.0, CZ + 10.0)
	var inertial_velocity := Vector3(0.2, 0.1, -0.1)
	pilot.velocity = inertial_velocity
	_fly(pilot, 10)
	assert_float(wheel.angular_velocity).is_equal(0.0)
	assert_float(physics.centrifugal_strength(pilot.global_transform.origin)).is_equal(0.0)
	assert_vector3(pilot.velocity).is_equal_approx(inertial_velocity, TOL)

	lever.interact()
	_fly(pilot, HALF_RAMP)
	assert_float(wheel.angular_velocity).is_equal_approx(Wheel.MAX_OMEGA * 0.5, 0.00001)
	assert_float(wheel.spin_angle).is_greater(0.1)
	var before_pilot: Dictionary = parse_json(JSON.print(pilot.get_full_snapshot()))
	var before_wheel: Dictionary = parse_json(JSON.print(wheel.get_snapshot()))
	var before_lever: Dictionary = parse_json(JSON.print(lever.get_snapshot()))
	_fly(pilot, HALF_RAMP)
	assert_float(wheel.angular_velocity).is_equal_approx(Wheel.MAX_OMEGA, 0.00001)
	assert_float(physics.centrifugal_strength(Vector3(F, 0, CZ))).is_equal_approx(8.422, 0.001)
	var position: Vector3 = pilot.global_transform.origin
	var velocity: Vector3 = pilot.velocity
	var inertial: Vector3 = Frame.to_inertial_position(
		velocity + Vector3.BACK.cross(position) * wheel.angular_velocity, 1.0, wheel.spin_angle)
	assert_vector3(inertial).is_equal_approx(inertial_velocity, TOL)
	pilot.restore_snapshot(before_pilot)
	wheel.restore_snapshot(before_wheel)
	lever.restore_snapshot(before_lever)
	_fly(pilot, HALF_RAMP, InputData.new().to_dict())
	assert_vector3(pilot.global_transform.origin).is_equal_approx(position, TOL)
	assert_vector3(pilot.velocity).is_equal_approx(velocity, TOL)

	lever.interact()
	_fly(pilot, HALF_RAMP)
	assert_float(wheel.angular_velocity).is_equal_approx(Wheel.MAX_OMEGA * 0.5, 0.00001)
	_fly(pilot, HALF_RAMP + 1)
	assert_float(wheel.angular_velocity).is_equal(0.0)
	assert_float(physics.centrifugal_strength(Vector3(F, 0, CZ))).is_equal(0.0)

func test_gallery_access_interaction_walk_and_jump() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	# Approach the lever from the open +Z side while gravity is zero.
	pilot.global_transform.origin = Vector3(0, -(F - 1.2), CZ + 4.85)
	yield(get_tree(), "physics_frame")
	_fly(pilot, 2)
	yield(get_tree(), "physics_frame")
	_fly(pilot, 1, {"interact": true})
	assert_bool(wheel.rotation_lever.is_active).override_failure_message("la palanca responde desde el frente en reposo").is_true()

	# Follow the passage beside the lever mount from the front into the gallery.
	wheel.rotation_lever.interact()
	pilot.global_transform.origin = Vector3(1.5, -(F - 1.1), CZ + 5.25)
	pilot.velocity = Vector3.ZERO
	var rig: Spatial = pilot.camera_rig
	var camera_offset: Basis = rig.global_transform.basis.inverse() * wheel._camera.global_transform.basis
	rig.global_transform.basis = camera_offset.inverse()
	yield(get_tree(), "physics_frame")
	_fly(pilot, 75, {"move_vec": [0, -1]})
	assert_float(wheel.angular_velocity).is_equal(0.0)
	assert_float(pilot.global_transform.origin.z).is_less(CZ + 2.75)

	# At speed, settle on the outer shell inside the gallery and walk along Z.
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.interact()
	var start := Vector3(0, -(F - 0.02), CZ + 1.5)
	pilot.global_transform.origin = start
	pilot.velocity = Vector3.ZERO
	yield(get_tree(), "physics_frame")
	_fly(pilot, 16, {"move_vec": [0, -1]})
	assert_bool(physics._was_grounded).override_failure_message("el aro exterior sostiene al Pilot en régimen").is_true()
	assert_float(pilot.global_transform.origin.z).is_less(start.z - 0.3)
	var view: Basis = wheel._camera.global_transform.basis
	_fly(pilot, 1, {"jump": true})
	assert_bool(physics._was_grounded).is_false()
	assert_float(pilot.velocity.dot(Vector3.UP)).is_greater(1.0)
	assert_float(wheel._camera.global_transform.basis.z.dot(view.z)).is_greater(0.999)

func test_anchor_and_rope_length_stay_with_the_wheel_through_spin_and_restore() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	_fly(wheel.pilot, 1, {"rope_grapple": true})
	var rope = wheel._rope.get_rope()
	assert_bool(rope.is_attached()).is_true()
	var anchor: Vector3 = rope.get_anchor()
	var length: float = rope.get_rope_length()
	wheel.rotation_lever.interact()
	_fly(wheel.pilot, 120, {"rope_grapple": true})
	assert_float(wheel.spin_angle).is_greater(0.02)
	assert_vector3(rope.get_anchor()).is_equal(anchor)
	assert_float(rope.get_rope_length()).is_equal(length)
	var snapshot: Dictionary = parse_json(JSON.print(wheel.get_snapshot()))
	_fly(wheel.pilot, 1)
	assert_bool(rope.is_attached()).is_false()
	wheel.restore_snapshot(snapshot)
	assert_bool(rope.is_attached()).is_true()
	assert_vector3(rope.get_anchor()).is_equal_approx(anchor, TOL)
	assert_float(rope.get_rope_length()).is_equal_approx(length, 0.00001)

func test_art_preserves_visible_gallery_surfaces_and_lever() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var art: Spatial = wheel.get_node("WheelArt")
	assert_object(art.get_node_or_null("StaticWheelArt")).is_not_null()
	assert_bool(wheel.rotation_lever.visible).is_true()
	var surfaces := {"floor": 0, "ceiling": 0, "wall": 0, "mount": 0}
	for node in wheel.get_node("Wheel").get_children():
		if node is MeshInstance and node.has_meta("wheel_surface"):
			assert_bool(node.visible).is_true()
			surfaces[node.get_meta("wheel_surface")] += 1
	assert_int(surfaces["floor"]).is_equal(Geom.SEGMENTS)
	assert_int(surfaces["ceiling"]).is_equal(Geom.SEGMENTS + 3 * Geom.HATCH_ANGLES.size())
	assert_int(surfaces["wall"]).is_equal(2 * Geom.SEGMENTS - 3)
	assert_int(surfaces["mount"]).is_equal(1)
	assert_int(wheel._anchors.size()).is_equal(4)

func test_sky_spins_about_station_z_and_free_view_holds_inertial_direction() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	wheel.spin_angle = 0.7
	wheel._update_sky_angle()
	var euler: Vector3 = wheel.get_node("WorldEnvironment").environment.background_sky_rotation_degrees * (PI / 180.0)
	var sky := Basis(euler)
	var expected := Basis(Vector3.BACK, -0.7) * Basis(Vector3(0.0, deg2rad(136.0), 0.0))
	assert_vector3(sky.x).is_equal_approx(expected.x, TOL)
	assert_vector3(sky.z).is_equal_approx(expected.z, TOL)

	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	pilot.global_transform.origin = Vector3(4.0, 0.0, CZ + 10.0)
	wheel.rotation_lever.interact()
	_fly(pilot, 360)
	var omega: float = wheel.angular_velocity
	assert_float(omega).is_greater(0.0)
	var forward_before: Vector3 = -pilot.camera_rig.global_transform.basis.z
	var angle_before: float = wheel.spin_angle
	_fly(pilot, 60)
	var turned: float = wrapf(wheel.spin_angle - angle_before, -PI, PI)
	# El rig contra-gira lo mismo que gira la estacion: direccion inercial constante.
	var forward_after: Vector3 = -pilot.camera_rig.global_transform.basis.z
	var inertial_before: Vector3 = Frame.to_inertial_position(forward_before, 1.0, angle_before)
	var inertial_after: Vector3 = Frame.to_inertial_position(forward_after, 1.0, wheel.spin_angle)
	assert_float(turned).is_greater(0.0)
	assert_vector3(inertial_after).is_equal_approx(inertial_before, Vector3(0.01, 0.01, 0.01))

func test_free_pilot_at_inertial_rest_circles_the_station_axis_at_minus_omega() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var start := Vector3(4.0, 0.0, CZ + 10.0)
	pilot.global_transform.origin = start
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.is_active = true
	pilot.get_spin_physics().spin_omega = Wheel.MAX_OMEGA
	# Reposo inercial: v_rot = -omega x p.
	pilot.velocity = -Vector3(0.0, 0.0, Wheel.MAX_OMEGA).cross(start)
	var cam: Camera = pilot.find_node("Camera", true, false)
	_fly(pilot, 30)
	var cam_inertial_0: Vector3 = Frame.to_inertial_position(cam.global_transform.origin, 1.0, wheel.spin_angle)
	var pos_0: Vector3 = pilot.global_transform.origin
	var angle_0: float = wheel.spin_angle
	_fly(pilot, 120)
	var pos: Vector3 = pilot.global_transform.origin
	var elapsed: float = wrapf(wheel.spin_angle - angle_0, -PI, PI)
	assert_float(Vector2(pos.x, pos.y).length()).is_equal_approx(4.0, 0.01)
	# En el marco rotante el angulo avanza -omega*t.
	var turned: float = wrapf(atan2(pos.y, pos.x) - atan2(pos_0.y, pos_0.x), -PI, PI)
	assert_float(turned).is_equal_approx(-elapsed, 0.01)
	# La camara entera (posicion y no solo orientacion) queda fija en el marco inercial.
	var cam_inertial: Vector3 = Frame.to_inertial_position(cam.global_transform.origin, 1.0, wheel.spin_angle)
	assert_vector3(cam_inertial).is_equal_approx(cam_inertial_0, Vector3(0.05, 0.05, 0.05))

func test_floating_pilot_keeps_inertial_state_and_body_through_the_ramp() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	# Pies a ~0.8 m del suelo, lejos de la palanca; el techo queda por encima de la cabeza.
	var start := FLOAT_POS
	pilot.global_transform.origin = start
	pilot.velocity = Vector3.ZERO
	wheel.rotation_lever.interact()
	_fly(pilot, 5)
	var body_0: Basis = Basis(Vector3.BACK, wheel.spin_angle) * pilot.global_transform.basis
	for second in range(25):
		_fly(pilot, 60)
		var o: Vector3 = pilot.global_transform.origin
		var w: float = wheel.angular_velocity
		var v_inertial: Vector3 = pilot.velocity + Vector3(0.0, 0.0, w).cross(o)
		assert_float(v_inertial.length()).is_less(0.02)
		assert_vector3(Frame.to_inertial_position(o, 1.0, wheel.spin_angle)).is_equal_approx(start, Vector3(0.05, 0.05, 0.05))
		var body: Basis = Basis(Vector3.BACK, wheel.spin_angle) * pilot.global_transform.basis
		assert_vector3(body.y).is_equal_approx(body_0.y, Vector3(0.01, 0.01, 0.01))
		assert_vector3(body.z).is_equal_approx(body_0.z, Vector3(0.01, 0.01, 0.01))

func test_free_body_follows_the_camera_with_thrust_and_never_the_radial() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var start := FLOAT_POS
	pilot.global_transform.origin = start
	pilot.velocity = -Vector3(0.0, 0.0, Wheel.MAX_OMEGA).cross(start)
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.is_active = true
	pilot.get_spin_physics().spin_omega = Wheel.MAX_OMEGA
	var cam: Camera = pilot.find_node("Camera", true, false)
	_fly(pilot, 120)
	var radial_up: Vector3 = -Vector3(pilot.global_transform.origin.x, pilot.global_transform.origin.y, 0.0).normalized()
	# Sin input el cuerpo no se endereza hacia el radial.
	assert_float(pilot.global_transform.basis.y.dot(radial_up)).is_less(0.99)
	# Con input de movimiento tiende a la base de la camara.
	_fly(pilot, 180, {"move_vec": [0.0, -1.0]})
	var body: Basis = pilot.global_transform.basis
	var view: Basis = cam.global_transform.basis
	assert_float(body.z.dot(view.z)).is_greater(0.9)
	assert_float(body.y.dot(view.y)).is_greater(0.9)

func test_reeling_in_never_lets_the_rope_stretch_in_the_rotating_frame() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var start := FLOAT_POS
	var anchor: Vector3 = wheel._anchors[3]
	pilot.global_transform.origin = start
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.is_active = true
	pilot.get_spin_physics().spin_omega = Wheel.MAX_OMEGA
	pilot.velocity = -Vector3(0.0, 0.0, Wheel.MAX_OMEGA).cross(start)
	var rope = wheel._rope.get_rope()
	rope.attach(anchor, start)
	wheel._previous_grapple = true
	var input := InputData.new()
	input.from_dict({"rope_grapple": true, "reel_dir": -1.0})
	var last_length: float = rope.get_rope_length()
	var first_distance: float = pilot.global_transform.origin.distance_to(anchor)
	var last_distance: float = first_distance
	for _i in range(240):
		pilot.step(DT, input)
		var length: float = rope.get_rope_length()
		var distance: float = pilot.global_transform.origin.distance_to(anchor)
		assert_float(length).is_less_equal(last_length)
		# Aire: la distancia sigue a la cuerda con retraso (puede exceder la longitud tras el tiron) pero no crece.
		# En el suelo el piso fija al Pilot mas alla de la cuerda; eso no es estiramiento.
		if not pilot.get_spin_physics()._was_grounded:
			assert_float(distance).is_less_equal(max(length + 0.25, last_distance + 0.05))
		last_length = length
		last_distance = distance
	assert_float(pilot.global_transform.origin.distance_to(anchor)).is_less(first_distance)

func test_jump_camera_clears_the_ceiling_by_half_a_meter_and_anchors_sit_inside() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	var Geometry = load("res://core_v2/levels/flight_lab/FlightWheelGeometry.gd")
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.is_active = true
	physics.spin_omega = Wheel.MAX_OMEGA
	pilot.global_transform.origin = Vector3(0.0, -(F - 0.05), CZ)
	_fly(pilot, 120)
	assert_bool(physics._was_grounded).is_true()
	var cam: Camera = pilot.find_node("Camera", true, false)
	var min_cam_r := 99.0
	var min_feet_r := 99.0
	_fly(pilot, 2, {"jump": true})
	for _i in range(150):
		_fly(pilot, 1)
		min_feet_r = min(min_feet_r, Vector2(pilot.global_transform.origin.x, pilot.global_transform.origin.y).length())
		var c: Vector3 = cam.global_transform.origin
		min_cam_r = min(min_cam_r, Vector2(c.x, c.y).length())
	# Salto realista a 0.86 g: apex ~1.45 m (no los ~4 m del impulso de zero-G).
	assert_float(F - min_feet_r).is_between(0.8, 2.0)
	# Cara inferior del techo = CEILING_RADIUS; la camara (radio ~0.3) se queda >= 0.5 m por debajo (mas cerca del suelo).
	assert_float(min_cam_r).is_greater(Geometry.CEILING_RADIUS + 0.8)
	for anchor in wheel._anchors:
		var r: float = Vector2(anchor.x, anchor.y).length()
		assert_float(r).is_equal_approx(Geometry.ANCHOR_RADIUS, 0.001)
		assert_float(r).is_between(Geometry.CEILING_RADIUS, Geometry.FLOOR_RADIUS)

func _spin_up_instantly(wheel) -> void:
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.is_active = true
	wheel.pilot.get_spin_physics().spin_omega = Wheel.MAX_OMEGA

func test_walk_on_the_ceiling_from_the_axis_side_feet_outward() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	_spin_up_instantly(wheel)
	var top: float = Geom.CEILING_RADIUS - Geom.SHELL_THICKNESS  # cara del techo que mira al eje
	pilot.global_transform.origin = Vector3(top - 0.05, 0.0, CZ + 0.5)
	pilot.velocity = Vector3.ZERO  # corrota con la estacion: la centrifuga lo posa en el techo
	_fly(pilot, 180)
	var origin: Vector3 = pilot.global_transform.origin
	var radial := Vector3(origin.x, origin.y, 0.0).normalized()
	assert_bool(physics._was_grounded).is_true()
	assert_bool(pilot.is_on_floor()).is_true()
	assert_float(Vector2(origin.x, origin.y).length()).is_equal_approx(top, 0.15)
	# Pies hacia afuera (contra el techo): el "arriba" del cuerpo apunta al eje.
	assert_float(pilot.global_transform.basis.y.dot(-radial)).is_greater(0.99)
	# Camina hacia el borde axial trasero (~3 m): la barandilla lo detiene, sigue en el techo.
	var z_start: float = origin.z
	_fly(pilot, 240, {"move_vec": [0.0, -1.0]})
	origin = pilot.global_transform.origin
	assert_float(z_start - origin.z).is_greater(2.0)
	assert_float(origin.z).is_greater(CZ - Geom.HALF_DEPTH - Geom.SHELL_THICKNESS * 0.5)
	assert_bool(physics._was_grounded).is_true()
	assert_float(Vector2(origin.x, origin.y).length()).is_equal_approx(top, 0.15)

func test_drop_through_a_ceiling_hatch_lands_safely_on_the_gallery_floor() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	_spin_up_instantly(wheel)
	var top: float = Geom.CEILING_RADIUS - Geom.SHELL_THICKNESS
	for angle in Geom.HATCH_ANGLES:
		var radial := Vector3(cos(deg2rad(angle)), sin(deg2rad(angle)), 0.0)
		pilot.global_transform.origin = radial * (top - 0.05) + Vector3(0.0, 0.0, CZ)
		pilot.velocity = Vector3.ZERO  # corrota con la estacion: la centrifuga lo posa en el techo
		var tumbled := false
		for _i in range(600):
			_fly(pilot, 1)
			tumbled = tumbled or pilot.is_ragdoll
		var o: Vector3 = pilot.global_transform.origin
		assert_bool(tumbled).override_failure_message("la caida de la escotilla no debe dar tumble").is_false()
		assert_bool(physics._was_grounded).is_true()
		assert_float(Vector2(o.x, o.y).length()).is_equal_approx(Geom.FLOOR_RADIUS, 0.2)
		assert_float(o.z).is_between(CZ - Geom.HALF_DEPTH, CZ + Geom.HALF_DEPTH)

func test_air_brake_damps_inertial_velocity_not_the_rotating_frame() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	_spin_up_instantly(wheel)
	var start := Vector3(4.0, 0.0, CZ + 10.0)
	pilot.global_transform.origin = start
	var w := Vector3(0.0, 0.0, Wheel.MAX_OMEGA)
	pilot.velocity = Vector3(3.0, 0.0, 0.0) - w.cross(start)  # 3 m/s inerciales
	_fly(pilot, 90, {"roll_left": true, "roll_right": true})
	var o: Vector3 = pilot.global_transform.origin
	var v_inertial: Vector3 = pilot.velocity + w.cross(o)
	# Frenar contra el espacio: v_inercial -> 0 (antes se llevaba v_rot a 0 y arrastraba a co-rotar).
	assert_float(v_inertial.length()).is_less(0.3)

func test_air_contacts_are_real_and_inertial_velocity_survives_the_lever() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	_spin_up_instantly(wheel)
	var w := Vector3(0.0, 0.0, Wheel.MAX_OMEGA)
	# De pie junto a la palanca, la usa y salta lejos del suelo.
	pilot.global_transform.origin = Vector3(-0.9, -(F - 0.02), CZ + 2.0)
	pilot.velocity = Vector3.ZERO
	_fly(pilot, 60)
	wheel.rotation_lever.interact()
	pilot.global_transform.origin = Vector3(2.0, -(F - 1.6), CZ)
	pilot.velocity = -w.cross(pilot.global_transform.origin)
	physics._was_grounded = false  # el teletransporte del test equivale a despegar
	_fly(pilot, 300)
	var o: Vector3 = pilot.global_transform.origin
	var v_inertial: Vector3 = pilot.velocity + Vector3(0.0, 0.0, wheel.angular_velocity).cross(o)  # la palanca la frena
	assert_float(v_inertial.length()).is_less(0.05)
	assert_array(physics.contact_names(pilot, false)).is_empty()

func test_standing_next_to_the_lever_never_sinks_through_the_floor() -> void:
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	_spin_up_instantly(wheel)
	# Junto a la palanca (z ~ CZ+3.5, mas alla del borde del casco): el suelo debe llegar hasta ahi.
	pilot.global_transform.origin = Vector3(-0.9, -(F - 0.02), CZ + 3.5)
	pilot.velocity = Vector3.ZERO
	_fly(pilot, 300)
	var o: Vector3 = pilot.global_transform.origin
	assert_bool(physics._was_grounded).is_true()
	assert_float(Vector2(o.x, o.y).length()).is_less(F + 0.05)
	assert_float(Vector2(o.x, o.y).length()).is_greater(F - 0.1)

func _standing_wheel():
	var wheel = _wheel()
	yield(get_tree(), "idle_frame")
	var pilot = wheel.pilot
	wheel.angular_velocity = Wheel.MAX_OMEGA
	wheel.rotation_lever.interact()
	pilot.global_transform.origin = Vector3(0, -(F - 0.02), CZ + 1.5)
	pilot.velocity = Vector3.ZERO
	yield(get_tree(), "physics_frame")
	_fly(pilot, 20, {"move_vec": [1, 0]})
	return wheel

func test_jump_is_not_eaten_by_floor_probe_after_takeoff() -> void:
	var wheel = yield(_standing_wheel(), "completed")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	assert_bool(physics._was_grounded).is_true()
	var floor_pos: Vector3 = pilot.global_transform.origin
	_fly(pilot, 1, {"move_vec": [1, 0], "jump": true})
	assert_bool(physics._was_grounded).is_false()
	# Un reborde detiene la subida del primer tick: el pilot vuelve a la altura del suelo.
	pilot.global_transform.origin = floor_pos
	_fly(pilot, 1, {"move_vec": [1, 0]})
	assert_bool(physics._was_grounded).override_failure_message("el sondeo de suelo no puede cancelar un despegue").is_false()
	assert_float(pilot.velocity.dot(physics._up)).is_greater(1.0)

func test_floating_is_never_grounded_never_walks_and_cannot_double_jump() -> void:
	var wheel = yield(_standing_wheel(), "completed")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	assert_bool(pilot.is_on_floor()).is_true()  # estado rancio que antes engañaba al animador
	var o: Vector3 = pilot.global_transform.origin
	var r: float = Vector2(o.x, o.y).length()
	pilot.global_transform.origin = Vector3(o.x * (r - 2.0) / r, o.y * (r - 2.0) / r, o.z)
	pilot.velocity = Vector3.ZERO
	for _i in range(20):
		_fly(pilot, 1, {"move_vec": [1, 0]})
		assert_bool(physics.in_contact()).is_false()
		assert_bool(pilot.is_effectively_grounded()).override_failure_message("flotando no puede contar como apoyado").is_false()
	var before: float = pilot.velocity.dot(physics._up)
	_fly(pilot, 1, {"jump": true})
	assert_float(pilot.velocity.dot(physics._up)).override_failure_message("sin doble salto en el aire").is_less(before + 0.5)

func test_repeated_jumps_always_take_off_at_full_spin() -> void:
	var wheel = yield(_standing_wheel(), "completed")
	var pilot = wheel.pilot
	var physics = pilot.get_spin_physics()
	for k in range(12):
		_fly(pilot, 15 + k, {"move_vec": [1, 0]})
		assert_bool(physics._was_grounded).is_true()
		_fly(pilot, 1, {"move_vec": [1, 0], "jump": true})
		_fly(pilot, 3, {"move_vec": [1, 0]})
		assert_bool(physics._was_grounded).override_failure_message("salto %d" % k).is_false()
		_fly(pilot, 90, {"move_vec": [1, 0]})
