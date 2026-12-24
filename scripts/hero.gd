class_name Hero
extends CharacterBody3D
## One player's hero. The player's own PC moves it and decides when it gets hurt,
## and the other PCs follow its updates.

enum Kind { WIZARD, KNIGHT, THIEF }

const KIND_NAMES: Array[String] = ["Wizard", "Knight", "Thief"]
const COLORS: Array[Color] = [Color(0.45, 0.35, 0.85), Color(0.85, 0.5, 0.2), Color(0.25, 0.65, 0.4)]

const MAX_HEALTH := 100.0
const RUN_SPEED := 6.5
const GROUND_ACCEL := 60.0
const AIR_ACCEL := 32.0
const GRAVITY := 24.0
const JUMP_SPEED := 10.0
## Releasing jump early multiplies the upward speed by this.
const JUMP_CUT := 0.45
## A jump still counts this long after leaving a ledge or before landing.
const JUMP_GRACE := 0.1
const CENTER := Vector2(0.0, 0.85)

const AIM_RANGE := 8.0
const AIM_STICK_SPEED := 16.0
const GRAB_RADIUS := 1.6
const HOLD_PULL := 8.0
const HOLD_SPEED := 14.0

const PUSH_FORCE := 260.0
const PUSH_SPEED := 2.5

## A box slower than this does no damage. At 10 m/s it kills from full health.
const HURT_SPEED := 5.0
const HURT_BASE := 20.0
const HURT_PER_SPEED := 16.0
const HURT_COOLDOWN := 0.4

const SEND_EVERY := 2
## Numbers in an update. See _get_state.
const STATE_SIZE := 9
const FOLLOW_SPEED := 20.0
const MAX_PREDICTION := 0.15
const SNAP_DISTANCE := 4.0
const PROP_LAYER := 4

var peer_id := 1
var kind := Kind.WIZARD
var level: Level = null
var health := MAX_HEALTH
var dead := false
var hits_taken := 0

## Inputs for this tick. The player or a test bot fills these in.
var wish_x := 0.0
var jump_pressed := false
var jump_held := false
var primary_pressed := false
var primary_held := false
var secondary_pressed := false
var secondary_held := false
var aim_point := Vector2.ZERO

var bot: Bot = null

var _aim_offset := Vector2(2.0, 1.0)
var _facing := 1.0
var _floor_timer := 0.0
var _jump_timer := 0.0
var _hurt_timer := 0.0
var _tick := 0
var _target_position := Vector2.ZERO
var _target_velocity := Vector2.ZERO
var _target_age := 0.0

@onready var _collision: CollisionShape3D = $Collision
@onready var _model: MeshInstance3D = $Model
@onready var _shield: MeshInstance3D = $Shield
@onready var _label: Label3D = $Label
@onready var _aim_marker: MeshInstance3D = $AimMarker


func setup(new_peer_id: int, new_kind: Kind, new_level: Level) -> void:
	peer_id = new_peer_id
	kind = new_kind
	level = new_level
	name = str(peer_id)
	set_multiplayer_authority(peer_id)


func _ready() -> void:
	set_kind(kind)
	_label.text = Net.players[peer_id]["name"]
	_aim_marker.visible = is_multiplayer_authority()
	_target_position = flat_position()
	aim_point = center() + _aim_offset


func set_kind(new_kind: Kind) -> void:
	kind = new_kind
	var material := StandardMaterial3D.new()
	material.albedo_color = COLORS[kind]
	_model.material_override = material


func _physics_process(delta: float) -> void:
	if not level.running:
		return
	if is_multiplayer_authority():
		if dead:
			_fall(delta)
		else:
			if bot != null:
				bot.think(self, delta)
			else:
				_read_input(delta)
			_move(delta)
			_use_abilities()
			_check_prop_hits(delta)
		_tick += 1
		if _tick % SEND_EVERY == 0:
			Net.send_hero_state.rpc(_get_state())
	else:
		_follow(delta)
	if multiplayer.is_server() and not dead:
		_push_props()
	_update_visuals()


func flat_position() -> Vector2:
	return Vector2(global_position.x, global_position.y)


func center() -> Vector2:
	return flat_position() + CENTER


func aim_direction() -> Vector2:
	var offset := aim_point - center()
	return offset.normalized() if offset.length() > 0.1 else Vector2(_facing, 0.0)


func hurt(amount: float) -> void:
	if dead:
		return
	hits_taken += 1
	health = maxf(health - amount, 0.0)
	Controls.rumble(1.0, 0.25)
	if health <= 0.0:
		Net.send_death.rpc()


func _read_input(delta: float) -> void:
	if level.menu_open:
		wish_x = 0.0
		jump_pressed = false
		jump_held = false
		primary_pressed = false
		primary_held = false
		secondary_pressed = false
		secondary_held = false
		return

	wish_x = Input.get_axis(&"move_left", &"move_right")
	jump_pressed = Input.is_action_just_pressed(&"jump")
	jump_held = Input.is_action_pressed(&"jump")
	primary_pressed = Input.is_action_just_pressed(&"primary")
	primary_held = Input.is_action_pressed(&"primary")
	secondary_pressed = Input.is_action_just_pressed(&"secondary")
	secondary_held = Input.is_action_pressed(&"secondary")

	if Controls.using_controller:
		var stick := Input.get_vector(&"aim_left", &"aim_right", &"aim_down", &"aim_up")
		if kind == Kind.WIZARD:
			_aim_offset += stick * AIM_STICK_SPEED * delta
		elif stick != Vector2.ZERO:
			_aim_offset = stick.normalized() * 2.0
		elif absf(wish_x) > 0.1:
			_aim_offset = Vector2(signf(wish_x) * 2.0, 0.0)
	else:
		_aim_offset = level.mouse_position() - center()
	_aim_offset = _aim_offset.limit_length(AIM_RANGE)
	aim_point = center() + _aim_offset


func _move(delta: float) -> void:
	if absf(wish_x) > 0.1:
		_facing = signf(wish_x)
	_floor_timer = JUMP_GRACE if is_on_floor() else _floor_timer - delta
	_jump_timer = JUMP_GRACE if jump_pressed else _jump_timer - delta

	var accel := GROUND_ACCEL if is_on_floor() else AIR_ACCEL
	velocity.x = move_toward(velocity.x, wish_x * RUN_SPEED, accel * delta)
	velocity.y -= GRAVITY * delta
	if _jump_timer > 0.0 and _floor_timer > 0.0:
		velocity.y = JUMP_SPEED
		_jump_timer = 0.0
		_floor_timer = 0.0
	elif velocity.y > 0.0 and not jump_held:
		velocity.y -= velocity.y * (1.0 - JUMP_CUT) * minf(delta * 20.0, 1.0)
	velocity.z = 0.0
	move_and_slide()
	global_position.z = 0.0

	if global_position.y < Level.KILL_HEIGHT:
		hurt(MAX_HEALTH)


## Lets a dead hero drop to the ground instead of hanging in the air.
func _fall(delta: float) -> void:
	if global_position.y < Level.KILL_HEIGHT:
		velocity = Vector3.ZERO
		return
	velocity.x = move_toward(velocity.x, 0.0, GROUND_ACCEL * delta)
	velocity.y -= GRAVITY * delta
	move_and_slide()


func _use_abilities() -> void:
	if kind != Kind.WIZARD:
		if primary_pressed:
			level.ask_to_shove(aim_direction())
		return

	if secondary_pressed:
		level.ask_to_conjure(aim_point)
	var held := level.prop_held_by(peer_id)
	if held == null:
		if primary_pressed:
			var prop := level.nearest_prop(aim_point, GRAB_RADIUS)
			if prop != null:
				level.ask_to_grab(prop)
	elif not primary_held or _is_standing_on(held):
		level.release(held)
	else:
		_steer(held)


func _steer(prop: Prop) -> void:
	var wanted := ((aim_point - prop.flat_position()) * HOLD_PULL).limit_length(HOLD_SPEED)
	prop.sleeping = false
	prop.linear_velocity = prop.linear_velocity.lerp(Vector3(wanted.x, wanted.y, 0.0), 0.3)
	prop.angular_velocity *= 0.9


func _is_standing_on(prop: Prop) -> bool:
	for i in get_slide_collision_count():
		var collision := get_slide_collision(i)
		if collision.get_collider() == prop and collision.get_normal().y > 0.7:
			return true
	return false


## Hurts this hero when a fast box touches it. Any box counts, whoever threw it.
func _check_prop_hits(delta: float) -> void:
	_hurt_timer -= delta
	if _hurt_timer > 0.0:
		return
	for prop in _touching_props(0.15, Vector2.ZERO):
		var toward_hero := (center() - prop.flat_position()).normalized()
		if toward_hero.y > 0.7:
			continue # The hero is standing on the box.
		var speed := prop.impact_velocity.dot(toward_hero)
		if speed < HURT_SPEED or _is_blocked(-toward_hero):
			continue
		_hurt_timer = HURT_COOLDOWN
		hurt(HURT_BASE + (speed - HURT_SPEED) * HURT_PER_SPEED)
		return


func _is_blocked(toward_prop: Vector2) -> bool:
	return kind == Kind.KNIGHT and secondary_held and toward_prop.dot(aim_direction()) > 0.5


## Runs on the host for every hero, because the host simulates the loose boxes.
func _push_props() -> void:
	if absf(wish_x) < 0.1:
		return
	for prop in _touching_props(0.0, Vector2(signf(wish_x) * 0.15, 0.0)):
		if prop.holder != 0 or prop.global_position.y < global_position.y:
			continue
		if prop.linear_velocity.x * signf(wish_x) < PUSH_SPEED:
			prop.sleeping = false
			prop.apply_central_force(Vector3(wish_x * PUSH_FORCE, 0.0, 0.0))


func _touching_props(margin: float, offset: Vector2) -> Array[Prop]:
	var query := PhysicsShapeQueryParameters3D.new()
	var shape := (_collision.shape as CapsuleShape3D).duplicate() as CapsuleShape3D
	shape.height += margin * 2.0
	shape.radius += margin
	query.shape = shape
	var at := center() + offset
	query.transform = Transform3D(Basis.IDENTITY, Vector3(at.x, at.y, 0.0))
	query.collision_mask = PROP_LAYER
	var found: Array[Prop] = []
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 16):
		if hit["collider"] is Prop:
			found.append(hit["collider"])
	return found


func _follow(delta: float) -> void:
	if _target_age < MAX_PREDICTION:
		_target_age += delta
		_target_position += _target_velocity * delta
	var at := flat_position()
	if at.distance_to(_target_position) > SNAP_DISTANCE:
		at = _target_position
	else:
		at = at.lerp(_target_position, 1.0 - exp(-FOLLOW_SPEED * delta))
	global_position = Vector3(at.x, at.y, 0.0)


func _update_visuals() -> void:
	_aim_marker.global_position = Vector3(aim_point.x, aim_point.y, 0.0)
	_shield.visible = kind == Kind.KNIGHT and secondary_held and not dead
	if _shield.visible:
		var direction := aim_direction()
		var at := center() + direction * 0.7
		_shield.global_transform = Transform3D(Basis(Vector3.BACK, direction.angle()), Vector3(at.x, at.y, 0.0))


func _get_state() -> PackedFloat32Array:
	var at := flat_position()
	return PackedFloat32Array([at.x, at.y, velocity.x, velocity.y, wish_x, aim_point.x, aim_point.y, float(secondary_held), health])


func apply_state(state: PackedFloat32Array) -> void:
	if state.size() != STATE_SIZE:
		return
	_target_position = Vector2(state[0], state[1])
	_target_velocity = Vector2(state[2], state[3])
	_target_age = 0.0
	velocity = Vector3(state[2], state[3], 0.0)
	wish_x = state[4]
	aim_point = Vector2(state[5], state[6])
	secondary_held = state[7] > 0.5
	health = state[8]


## Called on every PC when this hero dies.
func die() -> void:
	dead = true
	health = 0.0
	velocity = Vector3.ZERO
	_target_velocity = Vector2.ZERO
	collision_layer = 0
	_model.rotation.z = PI / 2.0
	_model.position.y = 0.4
	_aim_marker.hide()
