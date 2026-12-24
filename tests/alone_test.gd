extends "res://tests/input_test.gd"
## Checks testing alone and the pause menu. Run it with "-- --alone".


func _ready() -> void:
	var main: Main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	var menu: CanvasLayer = main.get_node("Menu")
	await _wait(30)
	_check("the level starts with one player", main.level != null and main.level.running and main.level.heroes.size() == 1)

	var hero := main.level.local_hero()
	await _tap(JOY_BUTTON_RIGHT_SHOULDER)
	_check("the right bumper changes hero", hero.kind == Hero.Kind.KNIGHT)

	await _tap(JOY_BUTTON_START)
	_check("Start opens the menu", menu.visible and main.level.menu_open)
	var height := hero.global_position.y
	await _tap(JOY_BUTTON_A)
	_check("A picks Resume", not menu.visible and not main.level.menu_open)
	_check("the hero does not jump while the menu is open", absf(hero.global_position.y - height) < 0.05)

	await _tap(JOY_BUTTON_START)
	await _tap(JOY_BUTTON_B)
	_check("B closes the menu", not menu.visible and not main.level.menu_open)

	hero.hurt(Hero.MAX_HEALTH)
	_check("the hero can die", hero.dead)
	await get_tree().create_timer(Level.RESTART_DELAY + 0.5).timeout
	hero = main.level.local_hero()
	_check("the level restarts after a death", main.level.running and not hero.dead)
	_check("the chosen hero is kept", hero.kind == Hero.Kind.KNIGHT)

	await _tap(JOY_BUTTON_START)
	await _tap(JOY_BUTTON_DPAD_DOWN)
	await _tap(JOY_BUTTON_A)
	_check("Leave returns to the first menu", main.level == null and (main.get_node("%StartMenu") as Control).visible)
	_check("the first menu is ready for a controller", get_viewport().gui_get_focus_owner() is Button)
	_check("leaving ends the test", not Net.testing_alone and not Net.can_start())
	_finish()
