extends SceneTree
## Passes direct connections on to a host while adding fake lag, for testing.
##
## Run it with:
##   godot --headless --path . --script res://tools/lag_proxy.gd -- \
##     --listen=24561 --forward=24560 --delay=50 --jitter=10 --loss=2
##
## Delay and jitter are in milliseconds each way, and loss is a percentage.

var _listen_port := 24561
var _forward_port := 24560
var _delay := 50.0
var _jitter := 10.0
var _loss := 0.0

var _server := PacketPeerUDP.new()
## Maps "ip:port" of each player to the socket that talks to the host for them.
var _links: Dictionary[String, PacketPeerUDP] = {}
var _queue: Array[Dictionary] = []


func _initialize() -> void:
	for argument in OS.get_cmdline_user_args():
		var parts := argument.trim_prefix("--").split("=")
		if parts.size() != 2:
			continue
		match parts[0]:
			"listen": _listen_port = int(parts[1])
			"forward": _forward_port = int(parts[1])
			"delay": _delay = float(parts[1])
			"jitter": _jitter = float(parts[1])
			"loss": _loss = float(parts[1])
	Engine.max_fps = 1000
	var error := _server.bind(_listen_port, "127.0.0.1")
	if error != OK:
		printerr("Could not listen on port %d: %s" % [_listen_port, error_string(error)])
		quit(1)
		return
	print("Passing port %d to %d with %d ms delay, %d ms jitter and %d%% loss." % [
		_listen_port, _forward_port, _delay, _jitter, _loss])


func _process(_delta: float) -> bool:
	while _server.get_available_packet_count() > 0:
		var packet := _server.get_packet()
		var address := "%s:%d" % [_server.get_packet_ip(), _server.get_packet_port()]
		if not _links.has(address):
			var link := PacketPeerUDP.new()
			link.connect_to_host("127.0.0.1", _forward_port)
			_links[address] = link
		_add(packet, address, true)
	for address: String in _links:
		var link := _links[address]
		while link.get_available_packet_count() > 0:
			_add(link.get_packet(), address, false)
	_send_due()
	return false


func _add(packet: PackedByteArray, address: String, to_host: bool) -> void:
	if randf() * 100.0 < _loss:
		return
	var due := Time.get_ticks_msec() + _delay + randf_range(-_jitter, _jitter)
	_queue.append({"packet": packet, "address": address, "to_host": to_host, "due": due})


func _send_due() -> void:
	var now := Time.get_ticks_msec()
	var waiting: Array[Dictionary] = []
	for item in _queue:
		if item["due"] > now:
			waiting.append(item)
		elif item["to_host"]:
			_links[item["address"]].put_packet(item["packet"])
		else:
			var address: PackedStringArray = item["address"].rsplit(":", true, 1)
			_server.set_dest_address(address[0], int(address[1]))
			_server.put_packet(item["packet"])
	_queue = waiting
