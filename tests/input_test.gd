extends Node
## Helper functions for tests that send fake controller input.

var _failures := 0


func _finish() -> void:
	print("TEST %s" % ("PASS" if _failures == 0 else "FAIL"))
	get_tree().quit(_failures)


func _tap(button: JoyButton) -> void:
	_press(button, true)
	await _wait(4)
	_press(button, false)
	await _wait(4)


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
