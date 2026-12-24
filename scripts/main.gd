class_name Main
extends Node
## Shows the menu and lobby, and loads or restarts the level for everyone.
##
## Options for testing go after "--" on the command line:
##   --alone             Start the level with one player.
##   --host              Host directly instead of through Steam.
##   --host=local        The same, but only this PC can join.
##   --join=ADDRESS      Join a direct host.
##   --port=NUMBER       Port for a direct connection.
##   --name=TEXT         Player name.
##   --hero=NUMBER       Ask for the wizard (0), knight (1) or thief (2).
##   --bot               Let a test bot play this hero.
##   --busy              Make the bot use its main ability constantly.
##   --run-seconds=N     Start on its own, print a report after N seconds, then quit.
##   --players=N         Wait for N players before starting on its own.
##   --die-at=N          Kill this hero N seconds into the first level.
##   --screenshot=FILE   Save a picture. Use --screenshot-at=N to choose when.

const LEVEL_SCENE := preload("res://scenes/level.tscn")
## Bots stand still for this long before the report so that the boxes settle.
const SETTLE_TIME := 5.0

var level: Level = null

var _options: Dictionary[String, String] = {}
var _wipes := 0
var _hits := 0

@onready var _menu: CanvasLayer = $Menu
@onready var _start_menu: Control = %StartMenu
@onready var _lobby_menu: Control = %LobbyMenu
@onready var _status: Label = %Status
@onready var _address: LineEdit = %Address
@onready var _player_list: Label = %PlayerList
@onready var _host_steam: Button = %HostSteam
@onready var _test_alone: Button = %TestAlone
@onready var _resume: Button = %Resume
@onready var _invite: Button = %Invite
@onready var _change_hero: Button = %ChangeHero
@onready var _start: Button = %Start


func _ready() -> void:
	Net.status_changed.connect(func(text: String) -> void: _status.text = text)
	Net.players_changed.connect(_on_players_changed)
	Net.session_ended.connect(_on_session_ended)
	_host_steam.pressed.connect(Net.host_steam)
	_test_alone.pressed.connect(_start_alone)
	# A finished release does not offer this, because the game needs three players.
	_test_alone.visible = OS.is_debug_build()
	_resume.pressed.connect(_close_menu)
	%HostDirect.pressed.connect(func() -> void: Net.host_direct())
	%JoinDirect.pressed.connect(func() -> void: Net.join_direct(_address.text.strip_edges()))
	%Quit.pressed.connect(get_tree().quit)
	_invite.pressed.connect(Net.invite_friends)
	_change_hero.pressed.connect(Net.pick_next_hero)
	_start.pressed.connect(start_level)
	%Leave.pressed.connect(func() -> void: Net.leave("You left the game."))

	_read_options()
	_show_menu()
	if _options.has("alone"):
		_start_alone()
	elif _options.has("host"):
		Net.host_direct(int(_options.get("port", str(Net.DEFAULT_PORT))), _options["host"] == "local")
	elif _options.has("join"):
		Net.join_direct(_options["join"], int(_options.get("port", str(Net.DEFAULT_PORT))))
	else:
		Net.start_steam()
		_host_steam.disabled = not Net.steam_ready
		_join_from_invite()


func _unhandled_input(event: InputEvent) -> void:
	if level == null:
		return
	if level.menu_open:
		if event.is_action_pressed(&"pause") or event.is_action_pressed(&"ui_cancel"):
			_close_menu()
	elif event.is_action_pressed(&"pause"):
		level.menu_open = true
		_show_menu()


func _close_menu() -> void:
	level.menu_open = false
	_menu.hide()


func _start_alone() -> void:
	Net.start_test_alone()
	start_level()


## Only the host calls this.
func start_level() -> void:
	if Net.can_start():
		Net.set_joinable(false)
		_load_level.rpc()


func _read_options() -> void:
	for argument in OS.get_cmdline_user_args():
		var parts := argument.trim_prefix("--").split("=", true, 1)
		_options[parts[0]] = parts[1] if parts.size() > 1 else ""
	Net.local_name = _options.get("name", Net.local_name)
	Net.preferred_hero = int(_options.get("hero", "-1"))
	if _options.has("screenshot"):
		_save_screenshot(_options["screenshot"], float(_options.get("screenshot-at", "5")))


## Steam starts the game with "+connect_lobby ID" when a player accepts an invite.
func _join_from_invite() -> void:
	var arguments := OS.get_cmdline_args()
	var index := arguments.find("+connect_lobby")
	if Net.steam_ready and index != -1 and index + 1 < arguments.size():
		Net.join_steam(int(arguments[index + 1]))


func _show_menu() -> void:
	var in_session := Net.in_session()
	_menu.show()
	_start_menu.visible = not in_session
	_lobby_menu.visible = in_session
	if in_session:
		var in_level := level != null
		_resume.visible = in_level
		_change_hero.visible = not in_level
		_invite.visible = Net.lobby_id != 0 and not in_level
		_start.visible = multiplayer.is_server() and not in_level
		_start.disabled = not Net.can_start()
		if in_level:
			_resume.grab_focus()
		elif get_viewport().gui_get_focus_owner() == null:
			_change_hero.grab_focus()
	elif _host_steam.disabled:
		%HostDirect.grab_focus()
	else:
		_host_steam.grab_focus()


func _on_players_changed() -> void:
	var lines: Array[String] = []
	for player: Dictionary in Net.players.values():
		lines.append("%s - %s" % [player["name"], Hero.KIND_NAMES[player["hero"]]])
	if not Net.can_start():
		lines.append("\nThe game needs %d players and one of each hero." % Net.MIN_PLAYERS)
	_player_list.text = "\n".join(lines)

	if level != null:
		for peer_id: int in level.heroes.keys():
			if not Net.players.has(peer_id):
				level.remove_player(peer_id)
		if not Net.has_enough_players():
			_close_level()
	if level == null:
		_show_menu()
		if _options.has("run-seconds") and multiplayer.is_server() and Net.players.size() >= int(_options.get("players", "0")):
			start_level()


func _on_session_ended() -> void:
	_close_level()
	_show_menu()


func _close_level() -> void:
	if level != null:
		level.queue_free()
		level = null
		if Net.in_session() and multiplayer.is_server():
			Net.set_joinable(true)


@rpc("authority", "call_local", "reliable")
func _load_level() -> void:
	var first_load := level == null
	if level != null:
		_hits += _count_hits()
		level.free()
	level = LEVEL_SCENE.instantiate()
	level.name = "Level"
	level.wiped.connect(_on_level_wiped, CONNECT_ONE_SHOT)
	add_child(level)
	_menu.hide()
	if _options.has("bot"):
		level.local_hero().bot = Bot.new()
		level.local_hero().bot.busy = _options.has("busy")
	if first_load and _options.has("run-seconds"):
		_run_test(float(_options["run-seconds"]))
	if first_load and _options.has("die-at"):
		_die_at(float(_options["die-at"]))


func _on_level_wiped() -> void:
	_wipes += 1
	var wiped_level := level
	await get_tree().create_timer(Level.RESTART_DELAY).timeout
	if level != null and level == wiped_level:
		_load_level.rpc()


func _count_hits() -> int:
	var hero := level.local_hero()
	return hero.hits_taken if hero != null else 0


func _run_test(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	var settle_until := Time.get_ticks_msec() + int(SETTLE_TIME * 1000.0)
	while Time.get_ticks_msec() < settle_until:
		if level != null and level.local_hero() != null and level.local_hero().bot != null:
			level.local_hero().bot.stopped = true
		await get_tree().physics_frame
	_print_report()
	# The level closes when too few players are left, so everyone waits for the
	# others to report. The host waits longest because leaving ends the game.
	await get_tree().create_timer(3.0 if multiplayer.is_server() else 1.5).timeout
	get_tree().quit()


func _die_at(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	if level != null and level.local_hero() != null:
		level.local_hero().hurt(Hero.MAX_HEALTH)


func _save_screenshot(path: String, seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(path)


func _print_report() -> void:
	if level == null:
		print("REPORT %s no level" % Net.local_name)
		return
	var total := 0.0
	var count := 0
	var worst := 0.0
	for prop: Prop in level.props.values():
		var at := prop.flat_position()
		print("REPORT %s prop %d %.3f %.3f %.3f" % [Net.local_name, prop.id, at.x, at.y, prop.global_rotation.z])
		total += prop.correction_total
		count += prop.correction_count
		worst = maxf(worst, prop.correction_max)
	for hero: Hero in level.heroes.values():
		print("REPORT %s hero %d %.3f %.3f dead=%s" % [Net.local_name, hero.peer_id, hero.global_position.x, hero.global_position.y, hero.dead])
	print("REPORT %s summary corrections=%d average=%.3f worst=%.3f hits=%d wipes=%d" % [
		Net.local_name, count, total / maxi(count, 1), worst, _hits + _count_hits(), _wipes])
