extends Node

signal connected_to_host()
signal connection_failed()
signal host_disconnected()
signal peer_connected(peer_id: int, steam_id: int)
signal peer_disconnected(peer_id: int, steam_id: int)

const PING_INTERVAL_SEC: float = 1.0

var current_ping_ms: float = 0.0

var _ping_timer: float = 0.0
var _is_shutting_down: bool = false
var _peer_to_steam: Dictionary[int, int] = {}
var _steam_to_peer: Dictionary[int, int] = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	multiplayer.connected_to_server.connect(_on_connected_to_server)
	multiplayer.connection_failed.connect(_on_connection_failed)
	multiplayer.server_disconnected.connect(_on_server_disconnected)
	multiplayer.peer_connected.connect(_on_peer_connected)
	multiplayer.peer_disconnected.connect(_on_peer_disconnected)


func _process(delta: float) -> void:
	if not is_active() or is_host():
		return
	if multiplayer.multiplayer_peer.get_connection_status() != MultiplayerPeer.CONNECTION_CONNECTED:
		return
	_ping_timer -= delta
	if _ping_timer <= 0.0:
		_ping_timer = PING_INTERVAL_SEC
		_ping_server.rpc_id(1, Time.get_ticks_msec())


func host_lobby(lobby_id: int, local_steam_id: int) -> Error:
	shutdown()
	var peer := SteamMultiplayerPeer.new()
	var err: Error = peer.host_with_lobby(lobby_id)
	if err != OK:
		peer.close()
		push_error("NetworkSession: host_with_lobby(%d) failed with error %d" % [lobby_id, err])
		return err

	peer.set_debug_level(SteamMultiplayerPeer.DEBUG_LEVEL_PEER)
	peer.no_nagle = true
	multiplayer.set_multiplayer_peer(peer)
	_cache_mapping(1, local_steam_id)
	current_ping_ms = 0.0
	_ping_timer = PING_INTERVAL_SEC
	return OK


func connect_lobby(lobby_id: int, local_steam_id: int, host_steam_id: int) -> Error:
	shutdown()
	var peer := SteamMultiplayerPeer.new()
	var err: Error = peer.connect_to_lobby(lobby_id)
	if err != OK:
		peer.close()
		push_error("NetworkSession: connect_to_lobby(%d) failed with error %d" % [lobby_id, err])
		return err

	peer.set_debug_level(SteamMultiplayerPeer.DEBUG_LEVEL_PEER)
	peer.no_nagle = true
	multiplayer.set_multiplayer_peer(peer)
	_cache_mapping(1, host_steam_id)
	var self_peer_id: int = multiplayer.get_unique_id()
	if self_peer_id > 0:
		_cache_mapping(self_peer_id, local_steam_id)
	current_ping_ms = 0.0
	_ping_timer = PING_INTERVAL_SEC
	return OK


func shutdown() -> void:
	_is_shutting_down = true
	if multiplayer.has_multiplayer_peer():
		var active_peer: MultiplayerPeer = multiplayer.multiplayer_peer
		if active_peer != null:
			active_peer.close()
		multiplayer.set_multiplayer_peer(null)
	_peer_to_steam.clear()
	_steam_to_peer.clear()
	current_ping_ms = 0.0
	_ping_timer = PING_INTERVAL_SEC
	_is_shutting_down = false


func set_refuse_new_connections(refuse: bool) -> void:
	if multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer != null:
		multiplayer.multiplayer_peer.refuse_new_connections = refuse


func disconnect_peer(peer_id: int) -> void:
	if not is_active() or not is_host() or peer_id <= 1:
		return
	var peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if peer is SteamMultiplayerPeer:
		peer.disconnect_peer(peer_id, true)


func is_active() -> bool:
	return multiplayer.has_multiplayer_peer() and multiplayer.multiplayer_peer != null


func is_host() -> bool:
	return is_active() and multiplayer.is_server()


func is_connected_to_host() -> bool:
	return is_active() and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func get_peer_id_for_steam_id(steam_id: int) -> int:
	if steam_id <= 0 or not is_active():
		return 0
	if _steam_to_peer.has(steam_id):
		return _steam_to_peer[steam_id]
	var peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if peer is SteamMultiplayerPeer:
		var resolved: int = peer.get_peer_id_for_steam_id(steam_id)
		if resolved > 0:
			_cache_mapping(resolved, steam_id)
		return resolved
	return 0


func get_steam_id_for_peer_id(peer_id: int) -> int:
	if peer_id <= 0 or not is_active():
		return 0
	if _peer_to_steam.has(peer_id):
		return _peer_to_steam[peer_id]
	var peer: MultiplayerPeer = multiplayer.multiplayer_peer
	if peer is SteamMultiplayerPeer:
		var resolved: int = peer.get_steam_id_for_peer_id(peer_id)
		if resolved > 0:
			_cache_mapping(peer_id, resolved)
		return resolved
	return 0


func is_steam_id_connected(steam_id: int, local_steam_id: int, host_steam_id: int) -> bool:
	if steam_id <= 0 or not is_active():
		return false
	if steam_id == host_steam_id and local_steam_id == host_steam_id:
		return true
	if local_steam_id == host_steam_id:
		return get_peer_id_for_steam_id(steam_id) > 0
	if steam_id == local_steam_id or steam_id == host_steam_id:
		return is_connected_to_host()
	return get_peer_id_for_steam_id(steam_id) > 0


func _cache_mapping(peer_id: int, steam_id: int) -> void:
	if peer_id <= 0 or steam_id <= 0:
		return
	_peer_to_steam[peer_id] = steam_id
	_steam_to_peer[steam_id] = peer_id


func _erase_mapping_for_peer(peer_id: int) -> int:
	var steam_id: int = _peer_to_steam.get(peer_id, 0)
	_peer_to_steam.erase(peer_id)
	if steam_id > 0 and _steam_to_peer.get(steam_id, 0) == peer_id:
		_steam_to_peer.erase(steam_id)
	return steam_id


func _on_connected_to_server() -> void:
	if _is_shutting_down:
		return
	_ping_timer = 0.0
	connected_to_host.emit()


func _on_connection_failed() -> void:
	if _is_shutting_down:
		return
	connection_failed.emit()


func _on_server_disconnected() -> void:
	if _is_shutting_down:
		return
	host_disconnected.emit()


func _on_peer_connected(peer_id: int) -> void:
	if _is_shutting_down:
		return
	var steam_id: int = get_steam_id_for_peer_id(peer_id)
	if steam_id > 0:
		_cache_mapping(peer_id, steam_id)
	peer_connected.emit(peer_id, steam_id)


func _on_peer_disconnected(peer_id: int) -> void:
	if _is_shutting_down:
		return
	var steam_id: int = _erase_mapping_for_peer(peer_id)
	if steam_id <= 0 and is_active():
		var peer: MultiplayerPeer = multiplayer.multiplayer_peer
		if peer is SteamMultiplayerPeer:
			steam_id = peer.get_steam_id_for_peer_id(peer_id)
	peer_disconnected.emit(peer_id, steam_id)


@rpc("any_peer", "call_remote", "unreliable")
func _ping_server(client_time: int) -> void:
	if not multiplayer.is_server():
		return
	var sender_id: int = multiplayer.get_remote_sender_id()
	if sender_id <= 1:
		return
	_pong_client.rpc_id(sender_id, client_time)


@rpc("authority", "call_remote", "unreliable")
func _pong_client(sent_time: int) -> void:
	current_ping_ms = float(maxi(0, Time.get_ticks_msec() - sent_time))
