class_name Bot
extends RefCounted
## Plays a hero with random inputs so that co-op can be tested without three people.

const WANDER_LEFT := -10.0
const WANDER_RIGHT := 8.0
const CYCLE := 3.0

## When true the bot stands still, so that every box can come to rest.
var stopped := false
## When true the bot uses its main ability on every tick.
var busy := false

var _walk := 0.0
var _walk_timer := 0.0
var _cycle_time := 0.0
var _victim: Hero = null


func think(hero: Hero, delta: float) -> void:
	hero.jump_pressed = false
	hero.primary_pressed = false
	hero.secondary_pressed = false
	if stopped:
		hero.wish_x = 0.0
		hero.jump_held = false
		hero.primary_held = false
		hero.secondary_held = false
		return
	_wander(hero, delta)

	var previous := _cycle_time
	_cycle_time = fmod(_cycle_time + delta, CYCLE)
	if _cycle_time < previous or _victim == null or not is_instance_valid(_victim):
		_victim = hero.level.heroes.values().pick_random()
	if hero.kind == Hero.Kind.WIZARD:
		_throw_boxes(hero, previous)
	else:
		_shove_boxes(hero, previous)


func _wander(hero: Hero, delta: float) -> void:
	_walk_timer -= delta
	if _walk_timer <= 0.0:
		_walk_timer = randf_range(0.5, 1.5)
		_walk = [-1.0, 0.0, 1.0].pick_random()
		hero.jump_pressed = randf() < 0.5
	if hero.global_position.x < WANDER_LEFT:
		_walk = 1.0
	elif hero.global_position.x > WANDER_RIGHT:
		_walk = -1.0
	hero.wish_x = _walk
	hero.jump_held = true


## Conjures a box above a hero, lifts it, then swings it at that hero and lets go.
func _throw_boxes(hero: Hero, previous: float) -> void:
	var above := _victim.center() + Vector2(0.0, 3.5)
	hero.aim_point = above if _cycle_time < 1.9 else _victim.center()
	hero.aim_point = hero.center() + (hero.aim_point - hero.center()).limit_length(Hero.AIM_RANGE)
	hero.secondary_pressed = _crossed(previous, 0.2)
	hero.primary_pressed = _crossed(previous, 0.6)
	hero.primary_held = _cycle_time > 0.6 and _cycle_time < 2.1


func _shove_boxes(hero: Hero, previous: float) -> void:
	var prop := hero.level.nearest_prop(hero.center(), 6.0)
	if prop != null:
		hero.aim_point = prop.flat_position()
	hero.primary_pressed = busy or _crossed(previous, 0.5) or _crossed(previous, 1.5)
	hero.primary_held = hero.primary_pressed
	hero.secondary_held = _cycle_time > 2.0


func _crossed(previous: float, moment: float) -> bool:
	return previous < moment and _cycle_time >= moment
