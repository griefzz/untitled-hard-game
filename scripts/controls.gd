extends Node
## Tracks whether the player last used a controller or a keyboard and mouse.

var using_controller := false

var _pad := 0


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		_use_pad(event.device)
	elif event is InputEventJoypadMotion:
		if absf((event as InputEventJoypadMotion).axis_value) > 0.3:
			_use_pad(event.device)
	elif event is InputEventKey or event is InputEventMouse:
		using_controller = false


func rumble(strength: float, seconds: float) -> void:
	if using_controller:
		Input.start_joy_vibration(_pad, strength * 0.5, strength, seconds)


func _use_pad(device: int) -> void:
	using_controller = true
	_pad = device
