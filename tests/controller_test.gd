extends Node
## Plays the wizard with fake controller input and checks that each control works.

var _failures := 0


func _ready() -> void:
	Net.players[1] = {"name": "Test", "hero": Hero.Kind.WIZARD}
	var level: Level = load("res://scenes/level.tscn").instantiate()
	add_child(level)
	var hero := level.local_hero()
	await _wait(20)

	var start := hero.flat_position()
	_move_stick(JOY_AXIS_LEFT_X, 1.0)
	await _wait(20)
	_move_stick(JOY_AXIS_LEFT_X, 0.0)
	_check("the left stick moves the hero", hero.flat_position().x > start.x + 1.0)
	_check("the game notices the controller", Controls.using_controller)

	await _wait(20)
	_press(JOY_BUTTON_A, true)
	await _wait(10)
	_check("A jumps", hero.flat_position().y > start.y + 0.8)
	_press(JOY_BUTTON_A, false)
	await _wait(60)

	hero._aim_offset = Vector2(2.0, 1.0)
	await _wait(2)
	var aim := hero.aim_point
	_move_stick(JOY_AXIS_RIGHT_Y, -1.0)
	await _wait(12)
	_move_stick(JOY_AXIS_RIGHT_Y, 0.0)
	await _wait(2)
	_check("the right stick moves the aim point up", hero.aim_point.y > aim.y + 1.5)

	var count := level.props.size()
	_move_stick(JOY_AXIS_TRIGGER_LEFT, 1.0)
	await _wait(3)
	_move_stick(JOY_AXIS_TRIGGER_LEFT, 0.0)
	_check("the left trigger conjures one box", level.props.size() == count + 1)

	_move_stick(JOY_AXIS_TRIGGER_RIGHT, 1.0)
	await _wait(30)
	var held := level.prop_held_by(1)
	_check("holding the right trigger lifts the box", held != null and held.flat_position().distance_to(hero.aim_point) < 0.5)
	_move_stick(JOY_AXIS_TRIGGER_RIGHT, 0.0)
	await _wait(5)
	_check("releasing the right trigger drops the box", level.prop_held_by(1) == null)

	print("CONTROLLER %s" % ("PASS" if _failures == 0 else "FAIL"))
	get_tree().quit(_failures)


func _wait(ticks: int) -> void:
	for i in ticks:
		await get_tree().physics_frame


func _move_stick(axis: JoyAxis, value: float) -> void:
	var event := InputEventJoypadMotion.new()
	event.axis = axis
	event.axis_value = value
	Input.parse_input_event(event)


func _press(button: JoyButton, pressed: bool) -> void:
	var event := InputEventJoypadButton.new()
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)


func _check(what: String, passed: bool) -> void:
	print("%s: %s" % ["ok" if passed else "FAILED", what])
	if not passed:
		_failures += 1
