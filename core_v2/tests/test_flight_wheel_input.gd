extends GdUnitTestSuite

const Wheel = preload("res://core_v2/levels/flight_lab/FlightWheel.tscn")
const InputData = preload("res://core_v2/input/InputDataV2.gd")
const DT := 1.0 / 60.0

class AxisProvider extends "res://core_v2/input/InputProviderV2.gd":
	var physical_axis := Vector2.ZERO

	func _joy_axis(axis: int) -> float:
		if axis == JOY_AXIS_0:
			return physical_axis.x
		if axis == JOY_AXIS_1:
			return physical_axis.y
		return 0.0

var _saved_invert_y: bool

func before_test() -> void:
	_saved_invert_y = SettingsManager.invert_y
	SettingsManager.invert_y = true

func after_test() -> void:
	Input.action_release("move_forward")
	Input.action_release("move_backward")
	SettingsManager.invert_y = _saved_invert_y

func _displacement(pilot, frame, origin: Vector3) -> Vector3:
	pilot.global_transform.origin = origin
	pilot.velocity = Vector3.ZERO
	for _tick in range(20):
		pilot.step(DT, frame)
	return pilot.global_transform.origin - origin

func test_move_stick_matches_w_s_at_spawn_and_after_turning() -> void:
	var wheel = auto_free(Wheel.instance())
	add_child(wheel)
	wheel.set_physics_process(false)
	var pilot = wheel.pilot
	pilot.set_physics_process(false)
	yield(get_tree(), "idle_frame")

	var provider := AxisProvider.new()
	provider.canonical_move_y = pilot.input_provider.canonical_move_y
	provider._ensure_axis_profile_resolved()
	assert_bool(provider._invert_joy_move_y).is_false()
	assert_bool(provider._invert_joy_look_y).is_true()
	var camera: Camera = pilot.find_node("Camera", true, false)
	var spawn: Vector3 = pilot.global_transform.origin
	var initial_forward: Vector3 = -camera.global_transform.basis.z
	assert_float(initial_forward.dot(Vector3.FORWARD)).is_greater(0.9)
	for heading in range(2):
		if heading == 1:
			var look := InputData.new()
			look.mouse_delta.x = PI * 0.5 / pilot.mouse_sensitivity
			pilot.step(DT, look)
		var forward: Vector3 = -camera.global_transform.basis.z
		if heading == 1:
			assert_float(forward.angle_to(initial_forward)).is_greater(1.0)
		for axis in [-1.0, 1.0]:
			var action: String = "move_forward" if axis < 0.0 else "move_backward"
			provider.physical_axis = Vector2.ZERO
			Input.action_press(action)
			var key_move: Vector3 = _displacement(pilot, provider.get_input(), spawn)
			Input.action_release(action)
			provider.physical_axis.y = axis
			var stick_move: Vector3 = _displacement(pilot, provider.get_input(), spawn)
			var expected: Vector3 = forward * -axis
			assert_float(key_move.dot(expected)).is_greater(0.1)
			assert_float(stick_move.dot(expected)).is_greater(0.1)
			assert_vector3(stick_move).is_equal_approx(key_move, Vector3.ONE * 0.001)
