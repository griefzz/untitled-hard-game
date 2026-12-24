extends Node
## Connects players through Steam, or directly by IP address for testing.
## The host is always peer 1 and is also a player.

signal players_changed
signal status_changed(text: String)
signal session_ended
signal hero_state_received(peer_id: int, state: PackedFloat32Array)
signal prop_states_received(peer_id: int, states: PackedFloat32Array)
signal request_received(peer_id: int, action: StringName, arguments: Array)
signal death_received(peer_id: int)

const MIN_PLAYERS := 3
const MAX_PLAYERS := 6
const HERO_COUNT := 3
const DEFAULT_PORT := 24560
## Valve's public test app. Replace it once the game has its own Steam page.
const STEAM_APP_ID := 480

## Maps each peer id to {"name": String, "hero": int}. The host sends it to everyone.
var players: Dictionary[int, Dictionary] = {}
var local_name := "Player"
## The hero this player asks for when joining, or -1 for whichever one is missing.
var preferred_hero := -1
## True while one person tries out a level. The real game always needs MIN_PLAYERS.
var testing_alone := false
var steam_ready := false
var lobby_id := 0


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(leave.bind("Could not connect to the host."))
	multiplayer.server_disconnected.connect(leave.bind("The host left the game."))


func _process(_delta: float) -> void:
	if steam_ready:
		Steam.run_callbacks()


func start_steam() -> void:
	var result: Dictionary = Steam.steamInitEx(STEAM_APP_ID, false)
	steam_ready = result["status"] == Steam.STEAM_API_INIT_RESULT_OK
	if not steam_ready:
		status_changed.emit("Steam is not available: %s" % result["verbal"])
		return
	local_name = Steam.getPersonaName()
	Steam.lobby_created.connect(_on_lobby_created)
	Steam.lobby_joined.connect(_on_lobby_joined)
	Steam.join_requested.connect(_on_join_requested)
	status_changed.emit("Signed in to Steam as %s." % local_name)


func host_steam() -> void:
	status_changed.emit("Creating a Steam lobby...")
	Steam.createLobby(Steam.LOBBY_TYPE_FRIENDS_ONLY, MAX_PLAYERS)


func join_steam(lobby: int) -> void:
	if in_session():
		leave("Joining another game...")
	status_changed.emit("Joining the Steam lobby...")
	Steam.joinLobby(lobby)


func invite_friends() -> void:
	if lobby_id != 0:
		Steam.activateGameOverlayInviteDialog(lobby_id)


func host_direct(port: int = DEFAULT_PORT, this_pc_only: bool = false) -> void:
	var peer := ENetMultiplayerPeer.new()
	if this_pc_only:
		peer.set_bind_ip("127.0.0.1")
	var error := peer.create_server(port, MAX_PLAYERS - 1)
	if error != OK:
		status_changed.emit("Could not host on port %d: %s" % [port, error_string(error)])
		return
	_start_hosting(peer)


func join_direct(address: String, port: int = DEFAULT_PORT) -> void:
	var peer := ENetMultiplayerPeer.new()
	var error := peer.create_client(address, port)
	if error != OK:
		status_changed.emit("Could not connect: %s" % error_string(error))
		return
	multiplayer.multiplayer_peer = peer
	status_changed.emit("Connecting to %s..." % address)


func start_test_alone() -> void:
	testing_alone = true
	players.clear()
	players[1] = {"name": local_name, "hero": maxi(preferred_hero, 0)}


func leave(reason: String = "") -> void:
	multiplayer.multiplayer_peer.close()
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
	if lobby_id != 0:
		Steam.leaveLobby(lobby_id)
		lobby_id = 0
	players.clear()
	testing_alone = false
	session_ended.emit()
	status_changed.emit(reason)


func in_session() -> bool:
	return not players.is_empty()


func has_enough_players() -> bool:
	return testing_alone or players.size() >= MIN_PLAYERS


## The game needs enough players, and at least one of each hero.
func can_start() -> bool:
	return testing_alone or (has_enough_players() and _missing_hero() == -1)


## Stops new players from joining while a level is running.
func set_joinable(joinable: bool) -> void:
	multiplayer.multiplayer_peer.refuse_new_connections = not joinable
	if lobby_id != 0:
		Steam.setLobbyJoinable(lobby_id, joinable)


func pick_next_hero() -> void:
	_request_next_hero.rpc_id(1)


func _start_hosting(peer: MultiplayerPeer) -> void:
	multiplayer.multiplayer_peer = peer
	players.clear()
	_add_player(1, local_name, preferred_hero)
	status_changed.emit("Hosting. The game needs %d players." % MIN_PLAYERS)


func _add_player(peer_id: int, player_name: String, hero: int) -> void:
	if hero < 0 or hero >= HERO_COUNT:
		hero = maxi(_missing_hero(), 0)
	players[peer_id] = {"name": player_name.left(24), "hero": hero}
	_receive_players.rpc(players)


func _missing_hero() -> int:
	var taken: Array[int] = []
	for player: Dictionary in players.values():
		taken.append(player["hero"])
	for hero in HERO_COUNT:
		if hero not in taken:
			return hero
	return -1


# Everything a player sends during a level goes through this node because it always
# exists. The host may have closed the level while another PC is still sending.

## Each kind of frequent update has its own channel, so that a late packet of one
## kind does not discard the other.
@rpc("any_peer", "call_remote", "unreliable_ordered", 1)
func send_hero_state(state: PackedFloat32Array) -> void:
	hero_state_received.emit(multiplayer.get_remote_sender_id(), state)


@rpc("any_peer", "call_remote", "unreliable_ordered", 2)
func send_prop_states(states: PackedFloat32Array) -> void:
	prop_states_received.emit(multiplayer.get_remote_sender_id(), states)


## Asks the host to do something. See Level._on_request_received.
@rpc("any_peer", "call_local", "reliable")
func send_request(action: StringName, arguments: Array = []) -> void:
	request_received.emit(multiplayer.get_remote_sender_id(), action, arguments)


@rpc("any_peer", "call_local", "reliable")
func send_death() -> void:
	death_received.emit(multiplayer.get_remote_sender_id())


@rpc("any_peer", "call_remote", "reliable")
func _register(player_name: String, hero: int) -> void:
	if multiplayer.is_server():
		_add_player(multiplayer.get_remote_sender_id(), player_name, hero)


@rpc("any_peer", "call_local", "reliable")
func _request_next_hero() -> void:
	var peer_id := multiplayer.get_remote_sender_id()
	if multiplayer.is_server() and players.has(peer_id):
		players[peer_id]["hero"] = (int(players[peer_id]["hero"]) + 1) % HERO_COUNT
		_receive_players.rpc(players)


@rpc("authority", "call_local", "reliable")
func _receive_players(new_players: Dictionary) -> void:
	if not multiplayer.is_server():
		players.clear()
		for peer_id: int in new_players:
			players[peer_id] = new_players[peer_id]
	players_changed.emit()


func _on_connected_to_server() -> void:
	status_changed.emit("Connected.")
	_register.rpc_id(1, local_name, preferred_hero)


func _on_peer_disconnected(peer_id: int) -> void:
	if multiplayer.is_server() and players.erase(peer_id):
		# Several players can drop at the same moment, so this waits until all of
		# them have been removed before it sends anything.
		_send_players.call_deferred()


func _send_players() -> void:
	if in_session():
		_receive_players.rpc(players)


func _on_lobby_created(result: int, lobby: int) -> void:
	if result != Steam.RESULT_OK:
		status_changed.emit("Steam could not create a lobby (error %d)." % result)
		return
	lobby_id = lobby
	var peer := SteamMultiplayerPeer.new()
	var error: Error = peer.host_with_lobby(lobby)
	if error != OK:
		leave("Could not host through Steam: %s" % error_string(error))
		return
	_start_hosting(peer)


func _on_lobby_joined(lobby: int, _permissions: int, _locked: bool, response: int) -> void:
	if response != Steam.CHAT_ROOM_ENTER_RESPONSE_SUCCESS:
		status_changed.emit("Could not join the Steam lobby (error %d)." % response)
		return
	if Steam.getLobbyOwner(lobby) == Steam.getSteamID():
		return
	lobby_id = lobby
	var peer := SteamMultiplayerPeer.new()
	var error: Error = peer.connect_to_lobby(lobby)
	if error != OK:
		leave("Could not connect through Steam: %s" % error_string(error))
		return
	multiplayer.multiplayer_peer = peer


func _on_join_requested(lobby: int, _friend_id: int) -> void:
	join_steam(lobby)
