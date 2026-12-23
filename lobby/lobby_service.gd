class_name LobbyService
extends Node

const LobbySchema = preload("res://lobby/internal/lobby_schema.gd")

const STEAM_APP_ID: int = 5245800
const PROTOCOL_VERSION: String = "1"
const OPERATION_TIMEOUT_SEC: float = 10.0
const MIGRATION_TIMEOUT_SEC: float = 10.0
const SEARCH_TIMEOUT_SEC: float = 8.0
const JIP_HANDSHAKE_TIMEOUT_SEC: float = 8.0
const JIP_REJECT_DISCONNECT_DELAY_SEC: float = 0.3
const DEFAULT_SEARCH_RESULT_LIMIT: int = 50
const MAX_CUSTOM_DATA_KEYS: int = LobbySchema.MAX_CUSTOM_DATA_KEYS
const MAX_METADATA_VALUE_BYTES: int = LobbySchema.MAX_METADATA_VALUE_BYTES
const MAX_KEY_LENGTH_BYTES: int = LobbySchema.MAX_KEY_LENGTH_BYTES

#region Signals
signal steam_initialized()
signal steam_init_failed(reason: String)
signal avatar_ready(steam_id: int, size: LobbyTypes.AvatarSize, texture: Texture2D)
signal state_changed(previous: LobbyTypes.LobbyState, current: LobbyTypes.LobbyState)
signal lobby_entered(lobby_info: LobbyInfo)
signal lobby_left(lobby_id: int, reason: LobbyTypes.LeaveReason)
signal operation_failed(operation: LobbyTypes.OperationType, error: LobbyError)
signal search_completed(results: Array[LobbyInfo])
signal member_joined(member: LobbyMember)
signal member_updated(member: LobbyMember)
signal member_left(steam_id: int, reason: LobbyTypes.LeaveReason)
signal lobby_info_updated(lobby_info: LobbyInfo)
signal host_migration_started(previous_owner_steam_id: int, new_owner_steam_id: int)
signal host_migration_completed(new_owner_steam_id: int)
signal match_started(payload: MatchSessionPayload)
signal match_ended()
#endregion

#region Public Read-Only Properties & Callbacks
var state: LobbyTypes.LobbyState:
	get:
		return _state

var current_lobby: LobbyInfo:
	get:
		return _current_lobby.duplicate_snapshot() if _current_lobby != null else null

var members: Array[LobbyMember]:
	get:
		var list: Array[LobbyMember] = []
		var ids: Array = _members.keys()
		ids.sort()
		for steam_id: int in ids:
			list.append(_members[steam_id].duplicate_snapshot())
		return list

var local_member: LobbyMember:
	get:
		var self_id: int = _steam_runtime.local_steam_id
		if _members.has(self_id):
			return _members[self_id].duplicate_snapshot()
		return null

var is_host: bool:
	get:
		return (
			_current_lobby != null
			and _steam_runtime.local_steam_id > 0
			and _current_lobby.owner_steam_id == _steam_runtime.local_steam_id
		)

var is_steam_active: bool:
	get:
		return _steam_runtime != null and _steam_runtime.is_steam_active

var local_steam_id: int:
	get:
		return _steam_runtime.local_steam_id if _steam_runtime != null else 0

var local_persona_name: String:
	get:
		return _steam_runtime.local_persona_name if _steam_runtime != null else ""

## Optional host callback: func(requester_steam_id: int, assigned_role: LobbyTypes.MemberRole) -> Dictionary
var jip_metadata_provider: Callable = Callable()
#endregion

@onready var _steam_runtime: Node = $SteamRuntime
@onready var _network_session: Node = $NetworkSession

var _state: LobbyTypes.LobbyState = LobbyTypes.LobbyState.IDLE
var _current_lobby_id: int = 0
var _current_lobby: LobbyInfo = null
var _members: Dictionary[int, LobbyMember] = {}

var _steam_lobby_signals_connected: bool = false
var _create_active: bool = false
var _pending_create_config: LobbyCreateConfig = null
var _pending_join_lobby_id: int = 0
var _pending_role: LobbyTypes.MemberRole = LobbyTypes.MemberRole.PLAYER
var _awaiting_jip: bool = false

var _operation_timer: float = 0.0
var _operation_timeout_active: bool = false
var _migration_timer: float = 0.0
var _migration_timeout_active: bool = false
var _search_timer: float = 0.0
var _search_timeout_active: bool = false
var _search_request_id: int = 0
var _active_search_filter: LobbySearchFilter = null

var _migration_target_owner: int = 0
var _last_seen_epoch: int = 1
var _last_dialed_host_gen: String = ""
var _current_match_epoch: int = 1

var _written_lobby_data: Dictionary[String, String] = {}
var _written_member_data: Dictionary[String, String] = {}
var _local_custom_data: Dictionary[String, String] = {}

var _elapsed_sec: float = 0.0
var _unadmitted_jip_peers: Dictionary[int, float] = {}
var _pending_reject_disconnects: Dictionary[int, float] = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS

	_steam_runtime.initialized.connect(_on_steam_runtime_initialized)
	_steam_runtime.init_failed.connect(_on_steam_runtime_init_failed)
	_steam_runtime.persona_updated.connect(_on_persona_updated)
	_steam_runtime.avatar_ready.connect(_on_avatar_ready)

	_network_session.connected_to_host.connect(_on_net_connected_to_host)
	_network_session.connection_failed.connect(_on_net_connection_failed)
	_network_session.host_disconnected.connect(_on_net_host_disconnected)
	_network_session.peer_connected.connect(_on_net_peer_connected)
	_network_session.peer_disconnected.connect(_on_net_peer_disconnected)


func _process(delta: float) -> void:
	_elapsed_sec += delta

	if _operation_timeout_active:
		_operation_timer -= delta
		if _operation_timer <= 0.0:
			_operation_timeout_active = false
			_handle_operation_timeout()

	if _migration_timeout_active:
		_migration_timer -= delta
		if _migration_timer <= 0.0:
			_migration_timeout_active = false
			_handle_migration_timeout()

	if _search_timeout_active:
		_search_timer -= delta
		if _search_timer <= 0.0:
			_search_timeout_active = false
			_search_request_id += 1
			_active_search_filter = null
			operation_failed.emit(
				LobbyTypes.OperationType.SEARCH,
				LobbyError.make(LobbyError.Code.TIMEOUT, "Lobby search timed out.")
			)

	if _state == LobbyTypes.LobbyState.IN_GAME and is_host:
		_process_jip_timers()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_CLOSE_REQUEST or what == NOTIFICATION_CRASH:
		if _state != LobbyTypes.LobbyState.IDLE and _state != LobbyTypes.LobbyState.LEAVING:
			leave_lobby(LobbyTypes.LeaveReason.SHUTDOWN)


#region Public Interface
func initialize(app_id: int = STEAM_APP_ID) -> bool:
	return _steam_runtime.initialize(app_id)


func request_avatar(steam_id: int, size: LobbyTypes.AvatarSize = LobbyTypes.AvatarSize.SMALL) -> Texture2D:
	return _steam_runtime.request_avatar(steam_id, size)


func get_ping_ms() -> float:
	if _network_session == null or not _network_session.is_active() or is_host:
		return 0.0
	return _network_session.current_ping_ms


func create_lobby(config: LobbyCreateConfig) -> bool:
	if not _require_steam(LobbyTypes.OperationType.CREATE):
		return false
	if _state != LobbyTypes.LobbyState.IDLE:
		_fail_sync(LobbyTypes.OperationType.CREATE, LobbyError.Code.INVALID_STATE, "Already creating or inside a lobby.")
		return false
	if config == null:
		_fail_sync(LobbyTypes.OperationType.CREATE, LobbyError.Code.INVALID_ARGUMENT, "Lobby configuration is required.")
		return false
	if config.max_players < 1 or config.max_players > 250:
		_fail_sync(LobbyTypes.OperationType.CREATE, LobbyError.Code.INVALID_ARGUMENT, "max_players must be between 1 and 250.")
		return false
	if config.max_spectators < 0 or (config.max_players + config.max_spectators) > 250:
		_fail_sync(LobbyTypes.OperationType.CREATE, LobbyError.Code.INVALID_ARGUMENT, "Total lobby size (players + spectators) must be between 1 and 250.")
		return false
	if not _validate_custom_data_dict(config.custom_data, LobbyTypes.OperationType.CREATE):
		return false

	_pending_create_config = LobbyCreateConfig.new()
	var default_name: String = "%s's Game" % _steam_runtime.local_persona_name
	var chosen_name: String = config.name.strip_edges()
	_pending_create_config.name = LobbySchema.truncate_to_utf8_bytes(chosen_name if not chosen_name.is_empty() else default_name, MAX_METADATA_VALUE_BYTES)
	_pending_create_config.visibility = config.visibility
	_pending_create_config.max_players = config.max_players
	_pending_create_config.max_spectators = config.max_spectators
	_pending_create_config.jip_policy = config.jip_policy
	_pending_create_config.custom_data = config.custom_data.duplicate()

	_create_active = true
	_start_operation_timer(OPERATION_TIMEOUT_SEC)
	_set_state(LobbyTypes.LobbyState.CREATING)

	var total_limit: int = _pending_create_config.max_players + _pending_create_config.max_spectators
	Steam.createLobby(LobbySchema.visibility_to_steam_type(_pending_create_config.visibility), total_limit)
	return true


func join_lobby(lobby_id: int, requested_role: LobbyTypes.MemberRole = LobbyTypes.MemberRole.PLAYER) -> bool:
	if not _require_steam(LobbyTypes.OperationType.JOIN):
		return false
	if _state != LobbyTypes.LobbyState.IDLE:
		_fail_sync(LobbyTypes.OperationType.JOIN, LobbyError.Code.INVALID_STATE, "Already joining or inside a lobby.")
		return false
	if lobby_id <= 0:
		_fail_sync(LobbyTypes.OperationType.JOIN, LobbyError.Code.INVALID_ARGUMENT, "Invalid lobby ID.")
		return false
	if requested_role != LobbyTypes.MemberRole.PLAYER and requested_role != LobbyTypes.MemberRole.SPECTATOR:
		_fail_sync(LobbyTypes.OperationType.JOIN, LobbyError.Code.INVALID_ARGUMENT, "Invalid requested role.")
		return false

	_pending_join_lobby_id = lobby_id
	_pending_role = requested_role
	_awaiting_jip = false
	_start_operation_timer(OPERATION_TIMEOUT_SEC)
	_set_state(LobbyTypes.LobbyState.JOINING)

	Steam.joinLobby(lobby_id)
	return true


func leave_lobby(reason: LobbyTypes.LeaveReason = LobbyTypes.LeaveReason.LOCAL_REQUEST) -> void:
	if _state == LobbyTypes.LobbyState.IDLE or _state == LobbyTypes.LobbyState.LEAVING:
		return
	var had_entered_lobby: bool = _current_lobby != null
	var leaving_id: int = _current_lobby_id if _current_lobby_id > 0 else _pending_join_lobby_id
	_perform_teardown(leaving_id)
	if had_entered_lobby:
		lobby_left.emit(leaving_id, reason)


func search_lobbies(filter: LobbySearchFilter = null) -> bool:
	if not _require_steam(LobbyTypes.OperationType.SEARCH):
		return false

	var active_filter: LobbySearchFilter = filter if filter != null else LobbySearchFilter.new()
	for key: String in active_filter.custom_string_filters.keys():
		if not LobbySchema.validate_custom_key(key):
			_fail_sync(LobbyTypes.OperationType.SEARCH, LobbyError.Code.INVALID_ARGUMENT, "Invalid custom search filter key: '%s'." % key)
			return false
		if not LobbySchema.validate_metadata_value(active_filter.custom_string_filters[key]):
			_fail_sync(LobbyTypes.OperationType.SEARCH, LobbyError.Code.INVALID_ARGUMENT, "Search filter value for '%s' exceeds 255 UTF-8 bytes." % key)
			return false

	_search_request_id += 1
	_active_search_filter = active_filter
	_search_timer = SEARCH_TIMEOUT_SEC
	_search_timeout_active = true

	Steam.addRequestLobbyListDistanceFilter(LobbySchema.distance_to_steam_filter(active_filter.distance))
	Steam.addRequestLobbyListStringFilter(LobbySchema.KEY_PROTO_VER, PROTOCOL_VERSION, Steam.LOBBY_COMPARISON_EQUAL)
	if not active_filter.include_in_progress:
		Steam.addRequestLobbyListStringFilter(LobbySchema.KEY_PHASE, LobbySchema.phase_to_string(LobbyTypes.LobbyPhase.STAGING), Steam.LOBBY_COMPARISON_EQUAL)
	if active_filter.require_open_slot:
		Steam.addRequestLobbyListFilterSlotsAvailable(1)
	Steam.addRequestLobbyListResultCountFilter(clampi(active_filter.result_limit, 1, 200))
	for key: String in active_filter.custom_string_filters.keys():
		Steam.addRequestLobbyListStringFilter(LobbySchema.EXT_PREFIX + key, active_filter.custom_string_filters[key], Steam.LOBBY_COMPARISON_EQUAL)

	Steam.requestLobbyList()
	return true


func cancel_search() -> void:
	_search_request_id += 1
	_search_timeout_active = false
	_active_search_filter = null


func set_local_ready(ready: bool) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Ready state can only be changed in the lobby.")
		return false
	var ready_token: String = str(_current_match_epoch) if ready else "0"
	_write_member_data(LobbySchema.KEY_READY, ready_token)
	var self_id: int = _steam_runtime.local_steam_id
	if _members.has(self_id):
		var updated: LobbyMember = _members[self_id].duplicate_snapshot()
		updated.is_ready = ready
		if not updated.equals(_members[self_id]):
			_members[self_id] = updated
			member_updated.emit(updated.duplicate_snapshot())
	return true


func set_local_role(role: LobbyTypes.MemberRole) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Role can only be changed in the lobby.")
		return false
	if role != LobbyTypes.MemberRole.PLAYER and role != LobbyTypes.MemberRole.SPECTATOR:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Invalid role.")
		return false

	var self_id: int = _steam_runtime.local_steam_id
	if role == LobbyTypes.MemberRole.PLAYER and _current_lobby != null:
		var self_already_player: bool = _members.has(self_id) and _members[self_id].role == LobbyTypes.MemberRole.PLAYER
		if not self_already_player and _count_players() >= _current_lobby.max_players:
			_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.LOBBY_FULL, "All player slots are currently full (%d/%d)." % [_count_players(), _current_lobby.max_players])
			return false

	_write_member_data(LobbySchema.KEY_ROLE, LobbySchema.role_to_string(role))
	if _members.has(self_id):
		var updated: LobbyMember = _members[self_id].duplicate_snapshot()
		updated.role = role
		if not updated.equals(_members[self_id]):
			_members[self_id] = updated
			member_updated.emit(updated.duplicate_snapshot())
	return true


func set_local_custom_data(key: String, value: String) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY and _state != LobbyTypes.LobbyState.IN_GAME:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Custom member data can only be updated while in a lobby or match.")
		return false
	if not LobbySchema.validate_custom_key(key):
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Invalid custom data key: '%s'." % key)
		return false

	var candidate: Dictionary[String, String] = _local_custom_data.duplicate()
	candidate[key] = value
	var serialized: Variant = LobbySchema.serialize_member_custom_data(candidate)
	if serialized == null:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Combined member custom data exceeds 255 UTF-8 bytes.")
		return false

	_local_custom_data = candidate
	_write_member_data(LobbySchema.KEY_EXT_JSON, serialized as String)

	var self_id: int = _steam_runtime.local_steam_id
	if _members.has(self_id):
		var updated: LobbyMember = _members[self_id].duplicate_snapshot()
		updated.custom_data = _local_custom_data.duplicate()
		if not updated.equals(_members[self_id]):
			_members[self_id] = updated
			member_updated.emit(updated.duplicate_snapshot())
	return true


func set_lobby_custom_data(key: String, value: String) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY and _state != LobbyTypes.LobbyState.IN_GAME:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Lobby metadata can only be updated while in a lobby or match.")
		return false
	if not is_host:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.PERMISSION_DENIED, "Only the lobby host can update lobby metadata.")
		return false
	if not LobbySchema.validate_custom_key(key):
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Invalid lobby metadata key: '%s'." % key)
		return false
	if not LobbySchema.validate_metadata_value(value):
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Lobby metadata value exceeds 255 UTF-8 bytes.")
		return false
	if _current_lobby != null and not _current_lobby.custom_data.has(key) and _current_lobby.custom_data.size() >= MAX_CUSTOM_DATA_KEYS:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_ARGUMENT, "Maximum number of custom lobby data keys (%d) reached." % MAX_CUSTOM_DATA_KEYS)
		return false

	if not _write_lobby_data(_current_lobby_id, LobbySchema.EXT_PREFIX + key, value):
		return false
	_refresh_lobby_info_and_emit()
	return true


func set_lobby_jip_policy(policy: LobbyTypes.JipPolicy) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY and _state != LobbyTypes.LobbyState.IN_GAME:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Join-in-progress policy can only be updated while in a lobby or match.")
		return false
	if not is_host:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.PERMISSION_DENIED, "Only the lobby host can change join-in-progress policy.")
		return false
	if not _write_lobby_data(_current_lobby_id, LobbySchema.KEY_JIP_POLICY, LobbySchema.jip_policy_to_string(policy)):
		return false
	if _state == LobbyTypes.LobbyState.IN_GAME:
		var allow_joins: bool = policy != LobbyTypes.JipPolicy.LOCKED
		Steam.setLobbyJoinable(_current_lobby_id, allow_joins)
		_network_session.set_refuse_new_connections(not allow_joins)
	_refresh_lobby_info_and_emit()
	return true


func set_lobby_visibility(visibility: LobbyTypes.LobbyVisibility) -> bool:
	if not _require_steam(LobbyTypes.OperationType.METADATA):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY and _state != LobbyTypes.LobbyState.IN_GAME:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.INVALID_STATE, "Lobby visibility can only be updated while in a lobby or match.")
		return false
	if not is_host:
		_fail_sync(LobbyTypes.OperationType.METADATA, LobbyError.Code.PERMISSION_DENIED, "Only the lobby host can change lobby visibility.")
		return false
	Steam.setLobbyType(_current_lobby_id, LobbySchema.visibility_to_steam_type(visibility))
	_write_lobby_data(_current_lobby_id, LobbySchema.KEY_VISIBILITY, LobbySchema.visibility_to_string(visibility))
	_refresh_lobby_info_and_emit()
	return true


func are_all_members_connected() -> bool:
	if _current_lobby == null or _current_lobby_id <= 0:
		return false
	var num_members: int = Steam.getNumLobbyMembers(_current_lobby_id)
	if num_members <= 0:
		return false
	for i in range(num_members):
		var member_id: int = Steam.getLobbyMemberByIndex(_current_lobby_id, i)
		if not _network_session.is_steam_id_connected(member_id, _steam_runtime.local_steam_id, _current_lobby.owner_steam_id):
			return false
	return true


func are_all_players_ready(include_host: bool = false) -> bool:
	var eligible_count: int = 0
	for member: LobbyMember in _members.values():
		if member.role != LobbyTypes.MemberRole.PLAYER:
			continue
		if not include_host and member.is_owner:
			continue
		eligible_count += 1
		if not member.is_ready:
			return false
	return eligible_count > 0


func get_member_by_steam_id(steam_id: int) -> LobbyMember:
	if _members.has(steam_id):
		return _members[steam_id].duplicate_snapshot()
	return null


func get_member_by_peer_id(peer_id: int) -> LobbyMember:
	for member: LobbyMember in _members.values():
		if member.peer_id == peer_id:
			return member.duplicate_snapshot()
	return null


func start_match(session_metadata: Dictionary = {}) -> bool:
	if not _require_steam(LobbyTypes.OperationType.START_MATCH):
		return false
	if _state != LobbyTypes.LobbyState.IN_LOBBY:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.INVALID_STATE, "Match can only be started from the lobby.")
		return false
	if not is_host:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.PERMISSION_DENIED, "Only the lobby host can start the match.")
		return false
	if not are_all_members_connected():
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.INVALID_STATE, "Waiting for all lobby members to connect.")
		return false
	var player_count: int = _count_players()
	if player_count < 1:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.INVALID_STATE, "At least one player is required to start.")
		return false
	if player_count > _current_lobby.max_players:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.LOBBY_FULL, "Too many players (%d/%d)." % [player_count, _current_lobby.max_players])
		return false

	# Ensure every member snapshot has a live peer_id before broadcasting.
	_refresh_all_member_connection_states(false)

	var allow_jip: bool = _current_lobby.jip_policy != LobbyTypes.JipPolicy.LOCKED
	Steam.setLobbyJoinable(_current_lobby_id, allow_jip)
	_network_session.set_refuse_new_connections(not allow_jip)
	_write_lobby_data(_current_lobby_id, LobbySchema.KEY_PHASE, LobbySchema.phase_to_string(LobbyTypes.LobbyPhase.IN_GAME))

	_current_lobby.phase = LobbyTypes.LobbyPhase.IN_GAME
	_update_rich_presence()

	_rpc_start_match.rpc(session_metadata)

	var payload: MatchSessionPayload = _build_match_payload(false, session_metadata)
	_set_state(LobbyTypes.LobbyState.IN_GAME)
	match_started.emit(payload)
	return true


func notify_match_ended() -> bool:
	if not _require_steam(LobbyTypes.OperationType.START_MATCH):
		return false
	if _state != LobbyTypes.LobbyState.IN_GAME:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.INVALID_STATE, "No active match to end.")
		return false
	if not is_host:
		_fail_sync(LobbyTypes.OperationType.START_MATCH, LobbyError.Code.PERMISSION_DENIED, "Only the lobby host can end the match.")
		return false

	# Disconnect any still-unadmitted JIP peers so roster matches Steam cleanly.
	var unadmitted_ids: Array = _unadmitted_jip_peers.keys()
	for peer_id: int in unadmitted_ids:
		_network_session.disconnect_peer(peer_id)
	_unadmitted_jip_peers.clear()
	_pending_reject_disconnects.clear()

	_current_match_epoch += 1
	_write_lobby_data(_current_lobby_id, LobbySchema.KEY_MATCH_EPOCH, str(_current_match_epoch))
	_write_lobby_data(_current_lobby_id, LobbySchema.KEY_PHASE, LobbySchema.phase_to_string(LobbyTypes.LobbyPhase.STAGING))
	Steam.setLobbyJoinable(_current_lobby_id, true)
	_network_session.set_refuse_new_connections(false)
	_write_member_data(LobbySchema.KEY_READY, "0")

	_current_lobby.phase = LobbyTypes.LobbyPhase.STAGING
	for member: LobbyMember in _members.values():
		member.is_ready = false
	_update_rich_presence()

	_rpc_match_ended.rpc()

	_set_state(LobbyTypes.LobbyState.IN_LOBBY)
	match_ended.emit()
	return true
#endregion


#region Steam Runtime & Lobby Callbacks
func _on_steam_runtime_initialized() -> void:
	if not _steam_lobby_signals_connected:
		Steam.lobby_joined.connect(_on_steam_lobby_joined)
		Steam.lobby_created.connect(_on_steam_lobby_created)
		Steam.lobby_match_list.connect(_on_steam_lobby_match_list)
		Steam.lobby_data_update.connect(_on_steam_lobby_data_update)
		Steam.lobby_chat_update.connect(_on_steam_lobby_chat_update)
		if Steam.has_signal("lobby_kicked"):
			Steam.lobby_kicked.connect(_on_steam_lobby_kicked)
		_steam_lobby_signals_connected = true
	steam_initialized.emit()


func _on_steam_runtime_init_failed(reason: String) -> void:
	steam_init_failed.emit(reason)


func _on_persona_updated(steam_id: int, display_name: String) -> void:
	if _members.has(steam_id) and _members[steam_id].persona_name != display_name:
		var updated: LobbyMember = _members[steam_id].duplicate_snapshot()
		updated.persona_name = display_name
		_members[steam_id] = updated
		member_updated.emit(updated.duplicate_snapshot())


func _on_avatar_ready(steam_id: int, size: LobbyTypes.AvatarSize, texture: Texture2D) -> void:
	avatar_ready.emit(steam_id, size, texture)


func _on_steam_lobby_created(connect_status: int, lobby_id: int) -> void:
	if _state != LobbyTypes.LobbyState.CREATING or not _create_active:
		if connect_status == Steam.Result.RESULT_OK and lobby_id > 0:
			Steam.leaveLobby(lobby_id)
		return

	_create_active = false
	_stop_operation_timer()

	if connect_status != Steam.Result.RESULT_OK:
		_pending_create_config = null
		_set_state(LobbyTypes.LobbyState.IDLE)
		operation_failed.emit(LobbyTypes.OperationType.CREATE, LobbyError.from_steam_result(connect_status))
		return

	var cfg: LobbyCreateConfig = _pending_create_config
	_pending_create_config = null
	_current_lobby_id = lobby_id
	_last_seen_epoch = 1
	_current_match_epoch = 1
	_last_dialed_host_gen = ""
	_local_custom_data.clear()

	# Write initial lobby schema & local member data BEFORE hosting the peer.
	_write_lobby_data(lobby_id, LobbySchema.KEY_PROTO_VER, PROTOCOL_VERSION)
	_write_lobby_data(lobby_id, LobbySchema.KEY_NAME, cfg.name)
	_write_lobby_data(lobby_id, LobbySchema.KEY_VISIBILITY, LobbySchema.visibility_to_string(cfg.visibility))
	_write_lobby_data(lobby_id, LobbySchema.KEY_PHASE, LobbySchema.phase_to_string(LobbyTypes.LobbyPhase.STAGING))
	_write_lobby_data(lobby_id, LobbySchema.KEY_JIP_POLICY, LobbySchema.jip_policy_to_string(cfg.jip_policy))
	_write_lobby_data(lobby_id, LobbySchema.KEY_MAX_PLAYERS, str(cfg.max_players))
	_write_lobby_data(lobby_id, LobbySchema.KEY_HOST_GEN, LobbySchema.format_host_gen(1, _steam_runtime.local_steam_id))
	_write_lobby_data(lobby_id, LobbySchema.KEY_MATCH_EPOCH, "1")
	for key: String in cfg.custom_data.keys():
		_write_lobby_data(lobby_id, LobbySchema.EXT_PREFIX + key, cfg.custom_data[key])

	_write_member_data(LobbySchema.KEY_ROLE, LobbySchema.role_to_string(LobbyTypes.MemberRole.PLAYER))
	_write_member_data(LobbySchema.KEY_READY, "0")
	_write_member_data(LobbySchema.KEY_EXT_JSON, "{}")

	var net_err: Error = _network_session.host_lobby(lobby_id, _steam_runtime.local_steam_id)
	if net_err != OK:
		_perform_teardown(lobby_id)
		operation_failed.emit(
			LobbyTypes.OperationType.CREATE,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to start Steam host peer (error %d)." % net_err)
		)
		return

	Steam.setLobbyJoinable(lobby_id, true)
	_current_lobby = LobbySchema.parse_lobby_info_from_steam(lobby_id)
	_rebuild_initial_members()
	_update_rich_presence()

	_set_state(LobbyTypes.LobbyState.IN_LOBBY)
	lobby_entered.emit(_current_lobby.duplicate_snapshot())


func _on_steam_lobby_joined(lobby_id: int, _permissions: int, _locked: bool, response: int) -> void:
	# Ignore host's own creation echo once in lobby.
	if _state == LobbyTypes.LobbyState.IN_LOBBY and lobby_id == _current_lobby_id:
		return

	if _state != LobbyTypes.LobbyState.JOINING:
		if response == Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_SUCCESS and lobby_id > 0 and lobby_id != _current_lobby_id:
			Steam.leaveLobby(lobby_id)
		return

	if lobby_id != _pending_join_lobby_id:
		if response == Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_SUCCESS and lobby_id > 0:
			Steam.leaveLobby(lobby_id)
		return

	if response != Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_SUCCESS:
		_stop_operation_timer()
		_pending_join_lobby_id = 0
		_awaiting_jip = false
		_set_state(LobbyTypes.LobbyState.IDLE)
		operation_failed.emit(LobbyTypes.OperationType.JOIN, LobbyError.from_chat_room_enter_response(response))
		return

	var info: LobbyInfo = LobbySchema.parse_lobby_info_from_steam(lobby_id)
	if info.protocol_version != PROTOCOL_VERSION:
		_perform_teardown(lobby_id)
		operation_failed.emit(
			LobbyTypes.OperationType.JOIN,
			LobbyError.make(LobbyError.Code.PROTOCOL_MISMATCH, "Lobby is running an incompatible game version.")
		)
		return

	_current_lobby_id = lobby_id
	_current_lobby = info
	_current_match_epoch = LobbySchema.parse_match_epoch_from_steam(lobby_id)
	var host_gen_parsed: Dictionary = LobbySchema.parse_host_gen(Steam.getLobbyData(lobby_id, LobbySchema.KEY_HOST_GEN))
	if host_gen_parsed["valid"]:
		_last_seen_epoch = host_gen_parsed["epoch"]
	else:
		_last_seen_epoch = 1
	_last_dialed_host_gen = ""
	_local_custom_data.clear()

	if info.phase == LobbyTypes.LobbyPhase.IN_GAME:
		if info.jip_policy == LobbyTypes.JipPolicy.LOCKED:
			_perform_teardown(lobby_id)
			operation_failed.emit(
				LobbyTypes.OperationType.JOIN,
				LobbyError.make(LobbyError.Code.JIP_LOCKED, "This match does not allow joining in progress.")
			)
			return
		_awaiting_jip = true
	else:
		_awaiting_jip = false
		_write_member_data(LobbySchema.KEY_ROLE, LobbySchema.role_to_string(_pending_role))
		_write_member_data(LobbySchema.KEY_READY, "0")
		_write_member_data(LobbySchema.KEY_EXT_JSON, "{}")

	var net_err: Error = _network_session.connect_lobby(lobby_id, _steam_runtime.local_steam_id, info.owner_steam_id)
	if net_err != OK:
		_perform_teardown(lobby_id)
		operation_failed.emit(
			LobbyTypes.OperationType.JOIN,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to connect to lobby host (error %d)." % net_err)
		)


func _on_steam_lobby_match_list(lobby_ids: Array) -> void:
	if not _search_timeout_active or _active_search_filter == null:
		return

	_search_timeout_active = false
	var filter: LobbySearchFilter = _active_search_filter
	_active_search_filter = null

	var results: Array[LobbyInfo] = []
	for raw_id: Variant in lobby_ids:
		var lobby_id: int = int(raw_id)
		if lobby_id <= 0:
			continue
		var info: LobbyInfo = LobbySchema.parse_lobby_info_from_steam(lobby_id)
		if info.protocol_version != PROTOCOL_VERSION:
			continue
		if info.visibility == LobbyTypes.LobbyVisibility.PRIVATE:
			continue
		if not filter.include_in_progress and info.phase != LobbyTypes.LobbyPhase.STAGING:
			continue
		if filter.include_in_progress and info.phase == LobbyTypes.LobbyPhase.IN_GAME and info.jip_policy == LobbyTypes.JipPolicy.LOCKED:
			continue
		if filter.require_open_slot and info.member_count >= info.max_members:
			continue
		results.append(info)

	results.sort_custom(_sort_search_results)
	search_completed.emit(results)


func _on_steam_lobby_data_update(success: int, lobby_id: int, member_id: int) -> void:
	if not bool(success):
		return
	if _current_lobby_id <= 0 or lobby_id != _current_lobby_id:
		return

	if member_id == lobby_id:
		_handle_active_lobby_data_update()
	else:
		_handle_active_member_data_update(member_id)


func _on_steam_lobby_chat_update(lobby_id: int, changed_id: int, _making_change_id: int, chat_state: int) -> void:
	if _current_lobby_id <= 0 or lobby_id != _current_lobby_id:
		return

	var local_id: int = _steam_runtime.local_steam_id
	if changed_id == local_id and (chat_state & (Steam.CHAT_MEMBER_STATE_CHANGE_KICKED | Steam.CHAT_MEMBER_STATE_CHANGE_BANNED)):
		var kick_reason: LobbyTypes.LeaveReason = (
			LobbyTypes.LeaveReason.BANNED
			if (chat_state & Steam.CHAT_MEMBER_STATE_CHANGE_BANNED) != 0
			else LobbyTypes.LeaveReason.KICKED
		)
		leave_lobby(kick_reason)
		return

	var is_leave: bool = (
		chat_state & (
			Steam.CHAT_MEMBER_STATE_CHANGE_LEFT
			| Steam.CHAT_MEMBER_STATE_CHANGE_DISCONNECTED
			| Steam.CHAT_MEMBER_STATE_CHANGE_KICKED
			| Steam.CHAT_MEMBER_STATE_CHANGE_BANNED
		)
	) != 0
	var is_enter: bool = (chat_state & Steam.CHAT_MEMBER_STATE_CHANGE_ENTERED) != 0

	var new_owner_id: int = Steam.getLobbyOwner(_current_lobby_id)
	var prev_owner_id: int = _current_lobby.owner_steam_id if _current_lobby != null else 0
	var owner_changed: bool = prev_owner_id > 0 and new_owner_id > 0 and new_owner_id != prev_owner_id

	if _state == LobbyTypes.LobbyState.JOINING and owner_changed:
		_perform_teardown(_current_lobby_id)
		operation_failed.emit(
			LobbyTypes.OperationType.JOIN,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "The lobby host disconnected while joining.")
		)
		return

	if _state == LobbyTypes.LobbyState.IN_GAME and owner_changed:
		leave_lobby(LobbyTypes.LeaveReason.HOST_DISCONNECTED)
		return

	if _state == LobbyTypes.LobbyState.IN_LOBBY and owner_changed:
		if is_leave and changed_id > 0 and _members.has(changed_id):
			_members.erase(changed_id)
			member_left.emit(changed_id, _chat_state_to_leave_reason(chat_state))
		_begin_host_migration(prev_owner_id, new_owner_id)
		return

	if _state == LobbyTypes.LobbyState.MIGRATING_HOST:
		if is_leave and changed_id > 0 and _members.has(changed_id):
			_members.erase(changed_id)
			member_left.emit(changed_id, _chat_state_to_leave_reason(chat_state))
		if new_owner_id > 0 and new_owner_id != _migration_target_owner:
			_begin_host_migration(_migration_target_owner, new_owner_id)
		return

	if is_enter and changed_id > 0:
		if _state == LobbyTypes.LobbyState.IN_GAME:
			# Unadmitted JIP peers remain hidden until host admission RPC.
			return
		_add_or_refresh_member(changed_id)
		_refresh_lobby_info_and_emit()
		return

	if is_leave and changed_id > 0:
		if _members.has(changed_id):
			_members.erase(changed_id)
			var leave_reason: LobbyTypes.LeaveReason = _chat_state_to_leave_reason(chat_state)
			member_left.emit(changed_id, leave_reason)
		_refresh_lobby_info_and_emit()


func _on_steam_lobby_kicked(lobby_id: int, _admin_id: int, _due_to_disconnect: int) -> void:
	if lobby_id == _current_lobby_id and _current_lobby_id > 0:
		leave_lobby(LobbyTypes.LeaveReason.KICKED)
#endregion


#region NetworkSession Callbacks
func _on_net_connected_to_host() -> void:
	if _state == LobbyTypes.LobbyState.JOINING:
		if not _awaiting_jip:
			# Re-read live phase in case host started the match while we were connecting.
			var live_phase: LobbyTypes.LobbyPhase = LobbySchema.string_to_phase(Steam.getLobbyData(_current_lobby_id, LobbySchema.KEY_PHASE))
			if live_phase == LobbyTypes.LobbyPhase.IN_GAME:
				var live_policy: LobbyTypes.JipPolicy = LobbySchema.string_to_jip_policy(Steam.getLobbyData(_current_lobby_id, LobbySchema.KEY_JIP_POLICY))
				if live_policy == LobbyTypes.JipPolicy.LOCKED:
					_perform_teardown(_current_lobby_id)
					operation_failed.emit(
						LobbyTypes.OperationType.JOIN,
						LobbyError.make(LobbyError.Code.JIP_LOCKED, "The match started before you finished joining.")
					)
					return
				_awaiting_jip = true

		if _awaiting_jip:
			_start_operation_timer(JIP_HANDSHAKE_TIMEOUT_SEC)
			_rpc_request_jip_handshake.rpc_id(1, int(_pending_role))
			return

		_stop_operation_timer()
		_pending_join_lobby_id = 0
		_current_lobby = LobbySchema.parse_lobby_info_from_steam(_current_lobby_id)
		_rebuild_initial_members()
		_update_rich_presence()

		_set_state(LobbyTypes.LobbyState.IN_LOBBY)
		lobby_entered.emit(_current_lobby.duplicate_snapshot())
		return

	if _state == LobbyTypes.LobbyState.MIGRATING_HOST:
		_stop_migration_timer()
		_current_lobby = LobbySchema.parse_lobby_info_from_steam(_current_lobby_id)
		_refresh_all_member_connection_states(true)
		_update_rich_presence()
		var new_owner: int = _current_lobby.owner_steam_id
		_set_state(LobbyTypes.LobbyState.IN_LOBBY)
		host_migration_completed.emit(new_owner)


func _on_net_connection_failed() -> void:
	if _state == LobbyTypes.LobbyState.JOINING:
		var id: int = _current_lobby_id
		_perform_teardown(id)
		operation_failed.emit(
			LobbyTypes.OperationType.JOIN,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Could not establish a connection to the lobby host.")
		)
	elif _state == LobbyTypes.LobbyState.MIGRATING_HOST:
		var id: int = _current_lobby_id
		_perform_teardown(id)
		operation_failed.emit(
			LobbyTypes.OperationType.MIGRATE_HOST,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to reconnect to the new lobby host.")
		)
		lobby_left.emit(id, LobbyTypes.LeaveReason.MIGRATION_FAILED)


func _on_net_host_disconnected() -> void:
	if _state == LobbyTypes.LobbyState.IN_LOBBY:
		var prev_owner: int = _current_lobby.owner_steam_id if _current_lobby != null else 0
		var new_owner: int = Steam.getLobbyOwner(_current_lobby_id)
		_begin_host_migration(prev_owner, new_owner)
	elif _state == LobbyTypes.LobbyState.IN_GAME:
		leave_lobby(LobbyTypes.LeaveReason.HOST_DISCONNECTED)
	elif _state == LobbyTypes.LobbyState.JOINING:
		var id: int = _current_lobby_id
		_perform_teardown(id)
		operation_failed.emit(
			LobbyTypes.OperationType.JOIN,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Disconnected from host while joining.")
		)


func _on_net_peer_connected(peer_id: int, steam_id: int) -> void:
	if _state == LobbyTypes.LobbyState.IN_GAME and is_host:
		if not _members.has(steam_id):
			_unadmitted_jip_peers[peer_id] = _elapsed_sec + JIP_HANDSHAKE_TIMEOUT_SEC
		return

	if steam_id > 0 and _members.has(steam_id):
		var updated: LobbyMember = _members[steam_id].duplicate_snapshot()
		updated.peer_id = peer_id
		updated.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
		if not updated.equals(_members[steam_id]):
			_members[steam_id] = updated
			member_updated.emit(updated.duplicate_snapshot())
	elif steam_id > 0 and _state == LobbyTypes.LobbyState.IN_LOBBY:
		_add_or_refresh_member(steam_id)


func _on_net_peer_disconnected(peer_id: int, steam_id: int) -> void:
	if _unadmitted_jip_peers.has(peer_id):
		_unadmitted_jip_peers.erase(peer_id)
		_pending_reject_disconnects.erase(peer_id)
		return
	if _pending_reject_disconnects.has(peer_id):
		_pending_reject_disconnects.erase(peer_id)
		return

	if _state == LobbyTypes.LobbyState.IN_GAME:
		if steam_id > 0 and _members.has(steam_id):
			_members.erase(steam_id)
			member_left.emit(steam_id, LobbyTypes.LeaveReason.CONNECTION_LOST)
		return

	if steam_id > 0 and _members.has(steam_id):
		var updated: LobbyMember = _members[steam_id].duplicate_snapshot()
		updated.peer_id = 0
		updated.connection_state = LobbyTypes.MemberConnectionState.DISCONNECTED
		if not updated.equals(_members[steam_id]):
			_members[steam_id] = updated
			member_updated.emit(updated.duplicate_snapshot())
#endregion


#region Session RPCs
@rpc("authority", "call_remote", "reliable")
func _rpc_start_match(session_metadata: Dictionary) -> void:
	if _state != LobbyTypes.LobbyState.IN_LOBBY:
		return
	if multiplayer.get_remote_sender_id() != 1:
		return
	if _current_lobby == null:
		return
	_refresh_all_member_connection_states(false)
	_current_lobby.phase = LobbyTypes.LobbyPhase.IN_GAME
	_update_rich_presence()
	var payload: MatchSessionPayload = _build_match_payload(false, session_metadata)
	_set_state(LobbyTypes.LobbyState.IN_GAME)
	match_started.emit(payload)


@rpc("authority", "call_remote", "reliable")
func _rpc_match_ended() -> void:
	if _state != LobbyTypes.LobbyState.IN_GAME:
		return
	if multiplayer.get_remote_sender_id() != 1:
		return
	_current_match_epoch = LobbySchema.parse_match_epoch_from_steam(_current_lobby_id)
	_write_member_data(LobbySchema.KEY_READY, "0")
	if _current_lobby != null:
		_current_lobby.phase = LobbyTypes.LobbyPhase.STAGING
	for member: LobbyMember in _members.values():
		member.is_ready = false
	_update_rich_presence()
	_set_state(LobbyTypes.LobbyState.IN_LOBBY)
	match_ended.emit()


@rpc("any_peer", "call_remote", "reliable")
func _rpc_request_jip_handshake(requested_role: int) -> void:
	if not multiplayer.is_server():
		return
	var sender_peer_id: int = multiplayer.get_remote_sender_id()
	if sender_peer_id <= 1:
		return

	var steam_id: int = _network_session.get_steam_id_for_peer_id(sender_peer_id)
	if steam_id <= 0:
		_reject_jip_peer(sender_peer_id, LobbyError.Code.ACCESS_DENIED, "Could not verify Steam identity.")
		return
	if _state != LobbyTypes.LobbyState.IN_GAME or _current_lobby == null:
		_reject_jip_peer(sender_peer_id, LobbyError.Code.INVALID_STATE, "Match is not currently active.")
		return
	if requested_role != LobbyTypes.MemberRole.PLAYER and requested_role != LobbyTypes.MemberRole.SPECTATOR:
		_reject_jip_peer(sender_peer_id, LobbyError.Code.INVALID_ARGUMENT, "Invalid requested role.")
		return

	var role: LobbyTypes.MemberRole = requested_role as LobbyTypes.MemberRole
	match _current_lobby.jip_policy:
		LobbyTypes.JipPolicy.LOCKED:
			_reject_jip_peer(sender_peer_id, LobbyError.Code.JIP_LOCKED, "This match does not allow joining in progress.")
			return
		LobbyTypes.JipPolicy.SPECTATE_ONLY:
			if role != LobbyTypes.MemberRole.SPECTATOR:
				_reject_jip_peer(sender_peer_id, LobbyError.Code.JIP_ROLE_NOT_ALLOWED, "Only spectating is allowed while this match is in progress.")
				return
		LobbyTypes.JipPolicy.PLAY_OR_SPECTATE:
			if role == LobbyTypes.MemberRole.PLAYER and _count_players() >= _current_lobby.max_players:
				_reject_jip_peer(sender_peer_id, LobbyError.Code.LOBBY_FULL, "All player slots are full.")
				return

	_unadmitted_jip_peers.erase(sender_peer_id)

	var jip_meta: Dictionary = {}
	if jip_metadata_provider.is_valid():
		var provided: Variant = jip_metadata_provider.call(steam_id, role)
		if provided is Dictionary:
			jip_meta = provided

	var admitted_member: LobbyMember = _build_member_snapshot(steam_id)
	admitted_member.peer_id = sender_peer_id
	admitted_member.role = role
	admitted_member.is_ready = false
	admitted_member.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
	_members[steam_id] = admitted_member

	_rpc_accept_jip.rpc_id(sender_peer_id, int(role), jip_meta)
	for existing_member: LobbyMember in _members.values():
		if existing_member.peer_id > 1 and existing_member.peer_id != sender_peer_id:
			_rpc_peer_jip_admitted.rpc_id(existing_member.peer_id, steam_id, sender_peer_id, int(role))

	member_joined.emit(admitted_member.duplicate_snapshot())


@rpc("authority", "call_remote", "reliable")
func _rpc_accept_jip(assigned_role: int, session_metadata: Dictionary) -> void:
	if _state != LobbyTypes.LobbyState.JOINING or not _awaiting_jip:
		return
	if multiplayer.get_remote_sender_id() != 1:
		return

	_stop_operation_timer()
	_pending_join_lobby_id = 0
	_awaiting_jip = false

	var role: LobbyTypes.MemberRole = assigned_role as LobbyTypes.MemberRole
	_write_member_data(LobbySchema.KEY_ROLE, LobbySchema.role_to_string(role))
	_write_member_data(LobbySchema.KEY_READY, "0")
	_write_member_data(LobbySchema.KEY_EXT_JSON, "{}")

	_current_lobby = LobbySchema.parse_lobby_info_from_steam(_current_lobby_id)
	_current_lobby.phase = LobbyTypes.LobbyPhase.IN_GAME
	_rebuild_initial_members()
	var self_id: int = _steam_runtime.local_steam_id
	if _members.has(self_id):
		_members[self_id].role = role
		_members[self_id].peer_id = multiplayer.get_unique_id()
		_members[self_id].connection_state = LobbyTypes.MemberConnectionState.CONNECTED

	_update_rich_presence()
	var payload: MatchSessionPayload = _build_match_payload(true, session_metadata)
	_set_state(LobbyTypes.LobbyState.IN_GAME)
	match_started.emit(payload)


@rpc("authority", "call_remote", "reliable")
func _rpc_reject_jip(error_code: int, message: String) -> void:
	if _state != LobbyTypes.LobbyState.JOINING or not _awaiting_jip:
		return
	if multiplayer.get_remote_sender_id() != 1:
		return

	var id: int = _current_lobby_id
	_perform_teardown(id)
	operation_failed.emit(
		LobbyTypes.OperationType.JIP_HANDSHAKE,
		LobbyError.make(error_code as LobbyError.Code, message)
	)
	lobby_left.emit(id, LobbyTypes.LeaveReason.JIP_REJECTED)


@rpc("authority", "call_remote", "reliable")
func _rpc_peer_jip_admitted(steam_id: int, peer_id: int, assigned_role: int) -> void:
	if _state != LobbyTypes.LobbyState.IN_GAME:
		return
	if multiplayer.get_remote_sender_id() != 1:
		return

	var is_new: bool = not _members.has(steam_id)
	var admitted: LobbyMember = _build_member_snapshot(steam_id)
	admitted.peer_id = peer_id
	admitted.role = assigned_role as LobbyTypes.MemberRole
	admitted.is_ready = false
	admitted.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
	_members[steam_id] = admitted
	if is_new:
		member_joined.emit(admitted.duplicate_snapshot())
	else:
		member_updated.emit(admitted.duplicate_snapshot())
#endregion


#region Host Migration & Data Reducers
func _handle_active_lobby_data_update() -> void:
	var raw_host_gen: String = Steam.getLobbyData(_current_lobby_id, LobbySchema.KEY_HOST_GEN)
	var parsed_gen: Dictionary = LobbySchema.parse_host_gen(raw_host_gen)
	if parsed_gen["valid"]:
		_last_seen_epoch = maxi(_last_seen_epoch, parsed_gen["epoch"])

	var live_owner: int = Steam.getLobbyOwner(_current_lobby_id)
	var prev_owner: int = _current_lobby.owner_steam_id if _current_lobby != null else 0

	if _state == LobbyTypes.LobbyState.IN_LOBBY and parsed_gen["valid"] and parsed_gen["owner_steam_id"] == live_owner and live_owner != prev_owner:
		_begin_host_migration(prev_owner, live_owner)
		return

	if _state == LobbyTypes.LobbyState.MIGRATING_HOST:
		if live_owner > 0 and live_owner != _migration_target_owner:
			_begin_host_migration(_migration_target_owner, live_owner)
			return
		_evaluate_migration_step()
		return

	var new_epoch: int = LobbySchema.parse_match_epoch_from_steam(_current_lobby_id)
	if new_epoch > _current_match_epoch:
		_current_match_epoch = new_epoch
		_refresh_all_member_ready_states()

	_refresh_lobby_info_and_emit()


func _handle_active_member_data_update(member_steam_id: int) -> void:
	if member_steam_id <= 0 or not _members.has(member_steam_id):
		return
	var previous: LobbyMember = _members[member_steam_id]
	var updated: LobbyMember = _build_member_snapshot(member_steam_id)
	if _state == LobbyTypes.LobbyState.IN_GAME:
		# Roles and ready state are locked/host-authoritative during active matches.
		updated.role = previous.role
		updated.is_ready = previous.is_ready
	if not updated.equals(previous):
		_members[member_steam_id] = updated
		member_updated.emit(updated.duplicate_snapshot())


func _begin_host_migration(previous_owner_id: int, new_owner_id: int) -> void:
	_migration_target_owner = new_owner_id
	_network_session.shutdown()
	_migration_timer = MIGRATION_TIMEOUT_SEC
	_migration_timeout_active = true

	if _current_lobby != null:
		_current_lobby.owner_steam_id = new_owner_id
	for member: LobbyMember in _members.values():
		member.is_owner = (member.steam_id == new_owner_id)
		member.peer_id = 0
		member.connection_state = LobbyTypes.MemberConnectionState.CONNECTING

	if _state != LobbyTypes.LobbyState.MIGRATING_HOST:
		_set_state(LobbyTypes.LobbyState.MIGRATING_HOST)
	host_migration_started.emit(previous_owner_id, new_owner_id)
	_evaluate_migration_step()


func _evaluate_migration_step() -> void:
	if _state != LobbyTypes.LobbyState.MIGRATING_HOST:
		return
	if _migration_target_owner <= 0:
		return

	var local_id: int = _steam_runtime.local_steam_id
	if _migration_target_owner == local_id:
		if _network_session.is_host():
			return
		var host_err: Error = _network_session.host_lobby(_current_lobby_id, local_id)
		if host_err != OK:
			var id: int = _current_lobby_id
			_perform_teardown(id)
			operation_failed.emit(
				LobbyTypes.OperationType.MIGRATE_HOST,
				LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to become new lobby host (error %d)." % host_err)
			)
			lobby_left.emit(id, LobbyTypes.LeaveReason.MIGRATION_FAILED)
			return

		var raw_gen: String = Steam.getLobbyData(_current_lobby_id, LobbySchema.KEY_HOST_GEN)
		var parsed: Dictionary = LobbySchema.parse_host_gen(raw_gen)
		var next_epoch: int = maxi(_last_seen_epoch, int(parsed.get("epoch", 1))) + 1
		var new_gen: String = LobbySchema.format_host_gen(next_epoch, local_id)
		if not _write_lobby_data(_current_lobby_id, LobbySchema.KEY_HOST_GEN, new_gen):
			var id: int = _current_lobby_id
			_perform_teardown(id)
			operation_failed.emit(
				LobbyTypes.OperationType.MIGRATE_HOST,
				LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to publish host migration token.")
			)
			lobby_left.emit(id, LobbyTypes.LeaveReason.MIGRATION_FAILED)
			return

		_last_seen_epoch = next_epoch
		_write_lobby_data(_current_lobby_id, LobbySchema.KEY_PHASE, LobbySchema.phase_to_string(LobbyTypes.LobbyPhase.STAGING))
		if _current_lobby != null:
			_write_lobby_data(_current_lobby_id, LobbySchema.KEY_JIP_POLICY, LobbySchema.jip_policy_to_string(_current_lobby.jip_policy))
		Steam.setLobbyJoinable(_current_lobby_id, true)
		_network_session.set_refuse_new_connections(false)

		_stop_migration_timer()
		_current_lobby = LobbySchema.parse_lobby_info_from_steam(_current_lobby_id)
		_refresh_all_member_connection_states(true)
		_update_rich_presence()
		_set_state(LobbyTypes.LobbyState.IN_LOBBY)
		host_migration_completed.emit(local_id)
		return

	# Remote owner: wait until host_gen reflects the new owner and hasn't been dialed yet.
	var raw_host_gen: String = Steam.getLobbyData(_current_lobby_id, LobbySchema.KEY_HOST_GEN)
	var parsed_gen: Dictionary = LobbySchema.parse_host_gen(raw_host_gen)
	if not parsed_gen["valid"]:
		return
	if parsed_gen["owner_steam_id"] != _migration_target_owner:
		return
	if raw_host_gen == _last_dialed_host_gen:
		return

	_last_dialed_host_gen = raw_host_gen
	_last_seen_epoch = maxi(_last_seen_epoch, parsed_gen["epoch"])
	var connect_err: Error = _network_session.connect_lobby(_current_lobby_id, local_id, _migration_target_owner)
	if connect_err != OK:
		var id: int = _current_lobby_id
		_perform_teardown(id)
		operation_failed.emit(
			LobbyTypes.OperationType.MIGRATE_HOST,
			LobbyError.make(LobbyError.Code.NETWORK_FAILED, "Failed to connect to new lobby host (error %d)." % connect_err)
		)
		lobby_left.emit(id, LobbyTypes.LeaveReason.MIGRATION_FAILED)
#endregion


#region Helpers & Timers
func _perform_teardown(lobby_id: int) -> void:
	_set_state(LobbyTypes.LobbyState.LEAVING)
	_stop_operation_timer()
	_stop_migration_timer()
	_create_active = false
	_pending_create_config = null
	_pending_join_lobby_id = 0
	_awaiting_jip = false
	_unadmitted_jip_peers.clear()
	_pending_reject_disconnects.clear()

	_network_session.shutdown()
	if lobby_id > 0 and _steam_runtime.is_steam_active:
		Steam.leaveLobby(lobby_id)
	_steam_runtime.clear_rich_presence()

	_current_lobby_id = 0
	_current_lobby = null
	_members.clear()
	_written_lobby_data.clear()
	_written_member_data.clear()
	_local_custom_data.clear()
	_migration_target_owner = 0
	_last_dialed_host_gen = ""
	_last_seen_epoch = 1
	_current_match_epoch = 1

	_set_state(LobbyTypes.LobbyState.IDLE)


func _set_state(next_state: LobbyTypes.LobbyState) -> void:
	if _state == next_state:
		return
	var previous: LobbyTypes.LobbyState = _state
	_state = next_state
	state_changed.emit(previous, next_state)


func _start_operation_timer(duration_sec: float) -> void:
	_operation_timer = duration_sec
	_operation_timeout_active = true


func _stop_operation_timer() -> void:
	_operation_timeout_active = false
	_operation_timer = 0.0


func _stop_migration_timer() -> void:
	_migration_timeout_active = false
	_migration_timer = 0.0


func _handle_operation_timeout() -> void:
	if _state == LobbyTypes.LobbyState.CREATING:
		_create_active = false
		_pending_create_config = null
		_set_state(LobbyTypes.LobbyState.IDLE)
		operation_failed.emit(
			LobbyTypes.OperationType.CREATE,
			LobbyError.make(LobbyError.Code.TIMEOUT, "Creating lobby timed out.")
		)
	elif _state == LobbyTypes.LobbyState.JOINING:
		var id: int = _current_lobby_id
		var was_jip: bool = _awaiting_jip
		_perform_teardown(id)
		var op: LobbyTypes.OperationType = (
			LobbyTypes.OperationType.JIP_HANDSHAKE if was_jip else LobbyTypes.OperationType.JOIN
		)
		operation_failed.emit(op, LobbyError.make(LobbyError.Code.TIMEOUT, "Joining lobby timed out."))
		if was_jip:
			lobby_left.emit(id, LobbyTypes.LeaveReason.JIP_REJECTED)


func _handle_migration_timeout() -> void:
	if _state != LobbyTypes.LobbyState.MIGRATING_HOST:
		return
	var id: int = _current_lobby_id
	_perform_teardown(id)
	operation_failed.emit(
		LobbyTypes.OperationType.MIGRATE_HOST,
		LobbyError.make(LobbyError.Code.TIMEOUT, "Host migration timed out.")
	)
	lobby_left.emit(id, LobbyTypes.LeaveReason.MIGRATION_FAILED)


func _process_jip_timers() -> void:
	var timed_out: Array[int] = []
	for peer_id: int in _unadmitted_jip_peers.keys():
		if _elapsed_sec >= _unadmitted_jip_peers[peer_id]:
			timed_out.append(peer_id)
	for peer_id: int in timed_out:
		_unadmitted_jip_peers.erase(peer_id)
		_network_session.disconnect_peer(peer_id)

	var ready_to_disconnect: Array[int] = []
	for peer_id: int in _pending_reject_disconnects.keys():
		if _elapsed_sec >= _pending_reject_disconnects[peer_id]:
			ready_to_disconnect.append(peer_id)
	for peer_id: int in ready_to_disconnect:
		_pending_reject_disconnects.erase(peer_id)
		_network_session.disconnect_peer(peer_id)


func _reject_jip_peer(peer_id: int, code: LobbyError.Code, message: String) -> void:
	_unadmitted_jip_peers.erase(peer_id)
	_rpc_reject_jip.rpc_id(peer_id, int(code), message)
	_pending_reject_disconnects[peer_id] = _elapsed_sec + JIP_REJECT_DISCONNECT_DELAY_SEC


func _require_steam(operation: LobbyTypes.OperationType) -> bool:
	if not is_steam_active:
		_fail_sync(operation, LobbyError.Code.STEAM_UNAVAILABLE, "Steam is not initialized or unavailable.")
		return false
	return true


func _fail_sync(operation: LobbyTypes.OperationType, code: LobbyError.Code, message: String) -> void:
	operation_failed.emit(operation, LobbyError.make(code, message))


func _validate_custom_data_dict(data: Dictionary[String, String], operation: LobbyTypes.OperationType) -> bool:
	if data.size() > MAX_CUSTOM_DATA_KEYS:
		_fail_sync(operation, LobbyError.Code.INVALID_ARGUMENT, "Too many custom lobby data keys (max %d)." % MAX_CUSTOM_DATA_KEYS)
		return false
	for key: String in data.keys():
		if not LobbySchema.validate_custom_key(key):
			_fail_sync(operation, LobbyError.Code.INVALID_ARGUMENT, "Invalid custom data key: '%s'." % key)
			return false
		if not LobbySchema.validate_metadata_value(data[key]):
			_fail_sync(operation, LobbyError.Code.INVALID_ARGUMENT, "Custom data value for '%s' exceeds 255 UTF-8 bytes." % key)
			return false
	return true


func _write_lobby_data(lobby_id: int, key: String, value: String) -> bool:
	if _written_lobby_data.get(key, null) == value:
		return true
	var ok: bool = Steam.setLobbyData(lobby_id, key, value)
	if ok:
		_written_lobby_data[key] = value
	else:
		push_warning("LobbyService: Steam.setLobbyData failed (%s=%s)" % [key, value])
	return ok


func _write_member_data(key: String, value: String) -> void:
	if _current_lobby_id <= 0:
		return
	if _written_member_data.get(key, null) == value:
		return
	Steam.setLobbyMemberData(_current_lobby_id, key, value)
	_written_member_data[key] = value


func _rebuild_initial_members() -> void:
	_members.clear()
	var count: int = Steam.getNumLobbyMembers(_current_lobby_id)
	for i in range(count):
		var member_id: int = Steam.getLobbyMemberByIndex(_current_lobby_id, i)
		if member_id > 0:
			_members[member_id] = _build_member_snapshot(member_id)


func _build_member_snapshot(steam_id: int) -> LobbyMember:
	var m := LobbyMember.new()
	m.steam_id = steam_id
	m.persona_name = _steam_runtime.get_persona_name(steam_id)
	var owner_id: int = _current_lobby.owner_steam_id if _current_lobby != null else Steam.getLobbyOwner(_current_lobby_id)
	m.is_owner = (steam_id == owner_id)
	m.is_local = (steam_id == _steam_runtime.local_steam_id)
	m.role = LobbySchema.string_to_role(Steam.getLobbyMemberData(_current_lobby_id, steam_id, LobbySchema.KEY_ROLE))
	var raw_ready: String = Steam.getLobbyMemberData(_current_lobby_id, steam_id, LobbySchema.KEY_READY)
	m.is_ready = (raw_ready == str(_current_match_epoch))
	var raw_ext: String = Steam.getLobbyMemberData(_current_lobby_id, steam_id, LobbySchema.KEY_EXT_JSON)
	m.custom_data = LobbySchema.parse_member_custom_data(raw_ext)

	var connected: bool = _network_session.is_steam_id_connected(steam_id, _steam_runtime.local_steam_id, owner_id)
	if m.is_owner:
		m.peer_id = 1 if connected else 0
	else:
		m.peer_id = _network_session.get_peer_id_for_steam_id(steam_id)
	if connected:
		m.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
	elif _network_session.is_active():
		m.connection_state = LobbyTypes.MemberConnectionState.CONNECTING
	else:
		m.connection_state = LobbyTypes.MemberConnectionState.LOBBY_ONLY
	return m


func _add_or_refresh_member(steam_id: int) -> void:
	var is_new: bool = not _members.has(steam_id)
	var snap: LobbyMember = _build_member_snapshot(steam_id)
	if is_new:
		_members[steam_id] = snap
		member_joined.emit(snap.duplicate_snapshot())
	elif not snap.equals(_members[steam_id]):
		_members[steam_id] = snap
		member_updated.emit(snap.duplicate_snapshot())


func _refresh_all_member_connection_states(emit_updates: bool) -> void:
	var owner_id: int = _current_lobby.owner_steam_id if _current_lobby != null else 0
	for steam_id: int in _members.keys():
		var prev: LobbyMember = _members[steam_id]
		var updated: LobbyMember = prev.duplicate_snapshot()
		updated.is_owner = (steam_id == owner_id)
		var connected: bool = _network_session.is_steam_id_connected(steam_id, _steam_runtime.local_steam_id, owner_id)
		if updated.is_owner:
			updated.peer_id = 1 if connected else 0
		else:
			updated.peer_id = _network_session.get_peer_id_for_steam_id(steam_id)
		if connected:
			updated.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
		elif _network_session.is_active():
			updated.connection_state = LobbyTypes.MemberConnectionState.CONNECTING
		else:
			updated.connection_state = LobbyTypes.MemberConnectionState.LOBBY_ONLY
		if not updated.equals(prev):
			_members[steam_id] = updated
			if emit_updates:
				member_updated.emit(updated.duplicate_snapshot())


func _refresh_all_member_ready_states() -> void:
	for steam_id: int in _members.keys():
		var prev: LobbyMember = _members[steam_id]
		var updated: LobbyMember = prev.duplicate_snapshot()
		var raw_ready: String = Steam.getLobbyMemberData(_current_lobby_id, steam_id, LobbySchema.KEY_READY)
		updated.is_ready = (raw_ready == str(_current_match_epoch))
		if not updated.equals(prev):
			_members[steam_id] = updated
			member_updated.emit(updated.duplicate_snapshot())


func _refresh_lobby_info_and_emit() -> void:
	if _current_lobby_id <= 0:
		return
	var fresh: LobbyInfo = LobbySchema.parse_lobby_info_from_steam(_current_lobby_id)
	if _current_lobby == null or not fresh.equals(_current_lobby):
		_current_lobby = fresh
		_update_rich_presence()
		lobby_info_updated.emit(fresh.duplicate_snapshot())


func _build_match_payload(is_jip: bool, session_metadata: Dictionary) -> MatchSessionPayload:
	var payload := MatchSessionPayload.new()
	payload.lobby_info = _current_lobby.duplicate_snapshot() if _current_lobby != null else null
	payload.members = members
	payload.is_host = is_host
	var self_id: int = _steam_runtime.local_steam_id
	payload.local_role = _members[self_id].role if _members.has(self_id) else _pending_role
	payload.is_jip = is_jip
	payload.session_metadata = session_metadata.duplicate(true)
	return payload


func _count_players() -> int:
	var count: int = 0
	for member: LobbyMember in _members.values():
		if member.role == LobbyTypes.MemberRole.PLAYER:
			count += 1
	return count


func _update_rich_presence() -> void:
	if _current_lobby == null:
		_steam_runtime.clear_rich_presence()
		return
	var token: String = (
		"#Status_InGame"
		if _current_lobby.phase == LobbyTypes.LobbyPhase.IN_GAME
		else "#Status_InLobby"
	)
	_steam_runtime.set_rich_presence(token, str(_current_lobby.lobby_id), _current_lobby.member_count)


static func _sort_search_results(a: LobbyInfo, b: LobbyInfo) -> bool:
	if a.phase != b.phase:
		return a.phase == LobbyTypes.LobbyPhase.STAGING
	return a.member_count > b.member_count


static func _chat_state_to_leave_reason(chat_state: int) -> LobbyTypes.LeaveReason:
	if (chat_state & Steam.CHAT_MEMBER_STATE_CHANGE_BANNED) != 0:
		return LobbyTypes.LeaveReason.BANNED
	if (chat_state & Steam.CHAT_MEMBER_STATE_CHANGE_KICKED) != 0:
		return LobbyTypes.LeaveReason.KICKED
	if (chat_state & Steam.CHAT_MEMBER_STATE_CHANGE_DISCONNECTED) != 0:
		return LobbyTypes.LeaveReason.CONNECTION_LOST
	return LobbyTypes.LeaveReason.LOCAL_REQUEST
#endregion
