class_name LobbyMember
extends RefCounted

var steam_id: int = 0
var peer_id: int = 0
var persona_name: String = ""
var is_owner: bool = false
var is_local: bool = false
var role: LobbyTypes.MemberRole = LobbyTypes.MemberRole.PLAYER
var is_ready: bool = false
var connection_state: LobbyTypes.MemberConnectionState = LobbyTypes.MemberConnectionState.LOBBY_ONLY
var custom_data: Dictionary[String, String] = {}


func duplicate_snapshot() -> LobbyMember:
	var copy := LobbyMember.new()
	copy.steam_id = steam_id
	copy.peer_id = peer_id
	copy.persona_name = persona_name
	copy.is_owner = is_owner
	copy.is_local = is_local
	copy.role = role
	copy.is_ready = is_ready
	copy.connection_state = connection_state
	var data_copy: Dictionary[String, String] = {}
	for key: String in custom_data.keys():
		data_copy[key] = custom_data[key]
	copy.custom_data = data_copy
	return copy


func equals(other: LobbyMember) -> bool:
	if other == null:
		return false
	if (
		steam_id != other.steam_id
		or peer_id != other.peer_id
		or persona_name != other.persona_name
		or is_owner != other.is_owner
		or is_local != other.is_local
		or role != other.role
		or is_ready != other.is_ready
		or connection_state != other.connection_state
	):
		return false
	if custom_data.size() != other.custom_data.size():
		return false
	for key: String in custom_data.keys():
		if not other.custom_data.has(key) or other.custom_data[key] != custom_data[key]:
			return false
	return true
