class_name Level
extends Node3D
## Runs one level: spawns the heroes, shares the boxes between PCs, and reports a wipe.

## Emitted on the host when every hero is dead.
signal wiped

const RESTART_DELAY := 2.5

const HERO_SCENE := preload("res://scenes/hero.tscn")
const PROP_SCENE := preload("res://scenes/prop.tscn")

const KILL_HEIGHT := -12.0
const SEND_EVERY := 2
## Numbers per box in an update. See Prop.append_state.
const STATE_SIZE := 8
## Keeps each update small enough to fit in one network packet.
const PROPS_PER_PACKET := 30
## A resting box is still sent once every this many updates.
const RESTING_REFRESH := 30
const MAX_CONJURED := 3
const SHOVE_RANGE := 1.9
const SHOVE_SPEED: Dictionary[Hero.Kind, float] = {Hero.Kind.KNIGHT: 14.0, Hero.Kind.THIEF: 8.0}
const CAMERA_OFFSET := Vector3(0.0, 2.5, 15.0)
const HINTS: Array[String] = [
	"Wizard: secondary conjures a box, hold primary to move it, release to throw",
	"Knight: primary shoves boxes hard, hold secondary to block with the shield",
	"Thief: primary shoves boxes",
]

## False until every PC has loaded the level.
var running := false
## The game keeps going while the menu is open, but the hero ignores the controls.
var menu_open := false
var heroes: Dictionary[int, Hero] = {}
var props: Dictionary[int, Prop] = {}

var _loaded_peers: Dictionary[int, bool] = {}
var _conjured: Dictionary[int, Array] = {}
var _next_prop_id := 1
var _tick := 0

@onready var _camera: Camera3D = $Camera
@onready var _hud: Label = $HUD/Info


func _ready() -> void:
	# Pressing F6 in the editor runs a level by itself, which starts a test alone.
	if get_tree().current_scene == self:
		if not Net.in_session():
			Net.start_test_alone()
		wiped.connect(_reload_scene, CONNECT_ONE_SHOT)

	Net.hero_state_received.connect(_on_hero_state_received)
	Net.prop_states_received.connect(_on_prop_states_received)
	Net.request_received.connect(_on_request_received)
	Net.death_received.connect(_on_death_received)
	for prop: Prop in $Props.get_children():
		_register_prop(prop, _next_prop_id)
		_next_prop_id += 1

	var spawn: Vector3 = $Spawn.position
	for peer_id: int in Net.players:
		var hero: Hero = HERO_SCENE.instantiate()
		hero.setup(peer_id, Net.players[peer_id]["hero"], self)
		hero.position = spawn + Vector3(heroes.size() * 1.5, 0.0, 0.0)
		$Heroes.add_child(hero)
		heroes[peer_id] = hero

	_camera.position = spawn + CAMERA_OFFSET
	Net.send_request.rpc_id(1, &"loaded")


func _physics_process(_delta: float) -> void:
	if not running:
		return
	if Net.testing_alone and not menu_open and Input.is_action_just_pressed(&"switch_hero"):
		_switch_hero()
	_tick += 1
	if multiplayer.is_server():
		_remove_fallen_props()
	if _tick % SEND_EVERY == 0:
		_send_prop_states()


func _process(delta: float) -> void:
	var hero := local_hero()
	if hero == null:
		return
	var focus := hero.get_global_transform_interpolated().origin + CAMERA_OFFSET
	_camera.global_position = _camera.global_position.lerp(focus, 1.0 - exp(-8.0 * delta))
	_update_hud(hero)


func local_hero() -> Hero:
	return heroes.get(multiplayer.get_unique_id())


## The point under the mouse on the plane that the game is played on.
func mouse_position() -> Vector2:
	var mouse := get_viewport().get_mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var direction := _camera.project_ray_normal(mouse)
	var hit: Variant = Plane(Vector3.BACK, 0.0).intersects_ray(origin, direction)
	return Vector2(hit.x, hit.y) if hit != null else Vector2.ZERO


func nearest_prop(point: Vector2, radius: float) -> Prop:
	var best: Prop = null
	var best_distance := radius
	for prop: Prop in props.values():
		var distance := prop.flat_position().distance_to(point)
		if prop.holder == 0 and distance < best_distance:
			best = prop
			best_distance = distance
	return best


func prop_held_by(peer_id: int) -> Prop:
	for prop: Prop in props.values():
		if prop.holder == peer_id:
			return prop
	return null


func ask_to_conjure(at: Vector2) -> void:
	Net.send_request.rpc_id(1, &"conjure", [at])


func ask_to_grab(prop: Prop) -> void:
	Net.send_request.rpc_id(1, &"grab", [prop.id])


func ask_to_shove(direction: Vector2) -> void:
	Net.send_request.rpc_id(1, &"shove", [direction])


func release(prop: Prop) -> void:
	Net.send_request.rpc_id(1, &"release", [prop.id, prop.flat_position(), prop.global_rotation.z,
		Vector2(prop.linear_velocity.x, prop.linear_velocity.y), prop.angular_velocity.z])


## Called on every PC when a player leaves during a level.
func remove_player(peer_id: int) -> void:
	if not heroes.has(peer_id):
		return
	heroes[peer_id].queue_free()
	heroes.erase(peer_id)
	if multiplayer.is_server():
		_drop_held(peer_id)
		_loaded_peers.erase(peer_id)
		_check_wipe()


func _check_wipe() -> void:
	for hero: Hero in heroes.values():
		if not hero.dead:
			return
	wiped.emit()


func _drop_held(peer_id: int) -> void:
	var prop := prop_held_by(peer_id)
	if prop != null:
		_set_holder.rpc(prop.id, 0, prop.epoch + 1, prop.flat_position(), prop.global_rotation.z, Vector2.ZERO, 0.0)


## Only used while testing alone. The choice is kept when the level restarts.
func _switch_hero() -> void:
	var hero := local_hero()
	if hero.dead:
		return
	_drop_held(hero.peer_id)
	hero.set_kind((hero.kind + 1) % Net.HERO_COUNT as Hero.Kind)
	Net.players[hero.peer_id]["hero"] = hero.kind


func _reload_scene() -> void:
	await get_tree().create_timer(RESTART_DELAY).timeout
	get_tree().reload_current_scene()


func _register_prop(prop: Prop, id: int) -> void:
	prop.id = id
	props[id] = prop


func _update_hud(hero: Hero) -> void:
	var lines: Array[String] = []
	for other: Hero in heroes.values():
		var condition := "dead" if other.dead else "%d health" % ceili(other.health)
		lines.append("%s (%s): %s" % [Net.players.get(other.peer_id, {}).get("name", "?"), Hero.KIND_NAMES[other.kind], condition])
	lines.append("")
	lines.append(HINTS[hero.kind])
	if Net.testing_alone:
		lines.append("Testing alone: press Q or the right bumper to change hero")
	if not running:
		lines.append("Waiting for everyone to load...")
	_hud.text = "\n".join(lines)


func _send_prop_states() -> void:
	var data := PackedFloat32Array()
	for prop: Prop in props.values():
		if not prop.is_mine():
			continue
		if prop.sleeping and (_tick / SEND_EVERY + prop.id) % RESTING_REFRESH != 0:
			continue
		prop.append_state(data)
		if data.size() >= STATE_SIZE * PROPS_PER_PACKET:
			Net.send_prop_states.rpc(data)
			data = PackedFloat32Array()
	if not data.is_empty():
		Net.send_prop_states.rpc(data)


func _remove_fallen_props() -> void:
	for prop: Prop in props.values():
		if prop.holder == 0 and prop.global_position.y < KILL_HEIGHT:
			for mine: Array in _conjured.values():
				mine.erase(prop.id)
			_remove_prop.rpc(prop.id)


func _on_hero_state_received(peer_id: int, state: PackedFloat32Array) -> void:
	if running and heroes.has(peer_id):
		heroes[peer_id].apply_state(state)


func _on_prop_states_received(sender: int, data: PackedFloat32Array) -> void:
	for i in range(0, data.size() - STATE_SIZE + 1, STATE_SIZE):
		var prop: Prop = props.get(int(data[i]))
		if prop == null or prop.controller_id() != sender or prop.epoch != int(data[i + 1]):
			continue
		prop.apply_state(Vector2(data[i + 2], data[i + 3]), data[i + 4], Vector2(data[i + 5], data[i + 6]), data[i + 7])


func _on_death_received(peer_id: int) -> void:
	if not running or not heroes.has(peer_id):
		return
	heroes[peer_id].die()
	if multiplayer.is_server():
		_drop_held(peer_id)
		_check_wipe()


## Only the host acts on requests, because it runs the level.
func _on_request_received(peer_id: int, action: StringName, arguments: Array) -> void:
	if not multiplayer.is_server() or not heroes.has(peer_id):
		return
	if action == &"loaded":
		_mark_loaded(peer_id)
		return
	if not running:
		return
	match action:
		&"conjure": _conjure.callv([peer_id] + arguments)
		&"grab": _grab.callv([peer_id] + arguments)
		&"release": _release.callv([peer_id] + arguments)
		&"shove": _shove.callv([peer_id] + arguments)


func _mark_loaded(peer_id: int) -> void:
	_loaded_peers[peer_id] = true
	if not running and _loaded_peers.size() >= heroes.size():
		_begin.rpc()


@rpc("authority", "call_local", "reliable")
func _begin() -> void:
	running = true


func _conjure(peer_id: int, at: Vector2) -> void:
	if not _can_use_magic(peer_id):
		return
	if heroes[peer_id].center().distance_to(at) > Hero.AIM_RANGE + 1.0 or not _is_free(at):
		return
	var mine: Array = _conjured.get_or_add(peer_id, [])
	if mine.size() >= MAX_CONJURED:
		_remove_prop.rpc(mine.pop_front())
	mine.append(_next_prop_id)
	_spawn_prop.rpc(_next_prop_id, at)
	_next_prop_id += 1


func _grab(peer_id: int, id: int) -> void:
	if not _can_use_magic(peer_id):
		return
	var prop: Prop = props.get(id)
	if prop == null or prop.holder != 0 or prop_held_by(peer_id) != null:
		return
	_set_holder.rpc(id, peer_id, prop.epoch + 1, prop.flat_position(), prop.global_rotation.z,
		Vector2(prop.linear_velocity.x, prop.linear_velocity.y), prop.angular_velocity.z)


func _release(peer_id: int, id: int, at: Vector2, angle: float, flat_velocity: Vector2, spin: float) -> void:
	var prop: Prop = props.get(id)
	if prop != null and prop.holder == peer_id:
		_set_holder.rpc(id, 0, prop.epoch + 1, at, angle, flat_velocity, spin)


func _shove(peer_id: int, direction: Vector2) -> void:
	var hero := heroes[peer_id]
	if hero.dead or not SHOVE_SPEED.has(hero.kind):
		return
	for prop: Prop in props.values():
		var offset := prop.flat_position() - hero.center()
		if prop.holder != 0 or offset.length() > SHOVE_RANGE or offset.normalized().dot(direction) < 0.3:
			continue
		var push := direction.normalized() * SHOVE_SPEED[hero.kind] * prop.mass
		prop.sleeping = false
		prop.apply_central_impulse(Vector3(push.x, push.y, 0.0))


@rpc("authority", "call_local", "reliable")
func _set_holder(id: int, holder: int, epoch: int, at: Vector2, angle: float, flat_velocity: Vector2, spin: float) -> void:
	var prop: Prop = props.get(id)
	if prop != null:
		prop.set_holder(holder, epoch, at, angle, flat_velocity, spin)


@rpc("authority", "call_local", "reliable")
func _spawn_prop(id: int, at: Vector2) -> void:
	var prop: Prop = PROP_SCENE.instantiate()
	_register_prop(prop, id)
	prop.position = Vector3(at.x, at.y, 0.0)
	$Props.add_child(prop)


@rpc("authority", "call_local", "reliable")
func _remove_prop(id: int) -> void:
	var prop: Prop = props.get(id)
	if prop != null:
		props.erase(id)
		prop.queue_free()


func _can_use_magic(peer_id: int) -> bool:
	var hero: Hero = heroes.get(peer_id)
	return hero != null and not hero.dead and hero.kind == Hero.Kind.WIZARD


func _is_free(at: Vector2) -> bool:
	var shape := BoxShape3D.new()
	shape.size = Vector3.ONE * 1.1
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.IDENTITY, Vector3(at.x, at.y, 0.0))
	return get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()
