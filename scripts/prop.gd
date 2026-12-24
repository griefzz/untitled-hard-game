class_name Prop
extends RigidBody3D
## A loose box. One PC simulates it and the other PCs follow its updates.
## The host simulates it unless a wizard is holding it.

const FOLLOW_SPEED := 20.0
## How long a copy keeps moving on its own when updates stop arriving.
const MAX_PREDICTION := 0.15
const HISTORY_TICKS := 3

var id := 0
## The peer id of the wizard holding this box, or 0.
var holder := 0
## Goes up each time control changes, so that late updates can be ignored.
var epoch := 0
## The fastest velocity over the last few ticks. A box has already slowed down
## by the time a hit is noticed, so damage uses this value.
var impact_velocity := Vector2.ZERO

## Measurements for the network test.
var correction_total := 0.0
var correction_max := 0.0
var correction_count := 0

var _history: Array[Vector2] = []
var _target_position := Vector2.ZERO
var _target_angle := 0.0
var _target_velocity := Vector2.ZERO
var _target_spin := 0.0
var _target_age := 0.0


func _ready() -> void:
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	_target_position = flat_position()
	_target_angle = global_rotation.z
	freeze = not is_mine()


func _physics_process(delta: float) -> void:
	if is_mine():
		_record_velocity(Vector2(linear_velocity.x, linear_velocity.y))
	else:
		_follow(delta)


func is_mine() -> bool:
	return controller_id() == multiplayer.get_unique_id()


func controller_id() -> int:
	return holder if holder != 0 else 1


func flat_position() -> Vector2:
	return Vector2(global_position.x, global_position.y)


func set_holder(new_holder: int, new_epoch: int, at: Vector2, angle: float, flat_velocity: Vector2, spin: float) -> void:
	holder = new_holder
	epoch = new_epoch
	_target_position = at
	_target_angle = angle
	_target_velocity = flat_velocity
	_target_spin = spin
	_target_age = 0.0
	freeze = not is_mine()
	gravity_scale = 0.0 if holder != 0 else 1.0
	if is_mine():
		_place(at, angle)
		linear_velocity = Vector3(flat_velocity.x, flat_velocity.y, 0.0)
		angular_velocity = Vector3(0.0, 0.0, spin)
		sleeping = false


func append_state(data: PackedFloat32Array) -> void:
	var at := flat_position()
	data.append_array([id, epoch, at.x, at.y, global_rotation.z, linear_velocity.x, linear_velocity.y, angular_velocity.z])


func apply_state(at: Vector2, angle: float, flat_velocity: Vector2, spin: float) -> void:
	var correction := _target_position.distance_to(at)
	correction_total += correction
	correction_max = maxf(correction_max, correction)
	correction_count += 1
	_target_position = at
	_target_angle = angle
	_target_velocity = flat_velocity
	_target_spin = spin
	_target_age = 0.0


func _follow(delta: float) -> void:
	if _target_age < MAX_PREDICTION:
		_target_age += delta
		_target_position += _target_velocity * delta
		_target_angle += _target_spin * delta
		_record_velocity(_target_velocity)
	else:
		_record_velocity(Vector2.ZERO)
	var weight := 1.0 - exp(-FOLLOW_SPEED * delta)
	_place(flat_position().lerp(_target_position, weight), lerp_angle(global_rotation.z, _target_angle, weight))


func _place(at: Vector2, angle: float) -> void:
	global_transform = Transform3D(Basis(Vector3.BACK, angle), Vector3(at.x, at.y, 0.0))


func _record_velocity(flat_velocity: Vector2) -> void:
	_history.append(flat_velocity)
	if _history.size() > HISTORY_TICKS:
		_history.pop_front()
	impact_velocity = Vector2.ZERO
	for past in _history:
		if past.length_squared() > impact_velocity.length_squared():
			impact_velocity = past
