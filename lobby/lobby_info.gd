class_name LobbyInfo
extends RefCounted

var lobby_id: int = 0
var owner_steam_id: int = 0
var name: String = "Lobby"
var visibility: LobbyTypes.LobbyVisibility = LobbyTypes.LobbyVisibility.PUBLIC
var phase: LobbyTypes.LobbyPhase = LobbyTypes.LobbyPhase.STAGING
var jip_policy: LobbyTypes.JipPolicy = LobbyTypes.JipPolicy.LOCKED
var protocol_version: String = ""
var member_count: int = 0
var max_players: int = 4
var max_spectators: int = 0
var custom_data: Dictionary[String, String] = {}

var max_members: int:
	get:
		return max_players + max_spectators


func duplicate_snapshot() -> LobbyInfo:
	var copy := LobbyInfo.new()
	copy.lobby_id = lobby_id
	copy.owner_steam_id = owner_steam_id
	copy.name = name
	copy.visibility = visibility
	copy.phase = phase
	copy.jip_policy = jip_policy
	copy.protocol_version = protocol_version
	copy.member_count = member_count
	copy.max_players = max_players
	copy.max_spectators = max_spectators
	var data_copy: Dictionary[String, String] = {}
	for key: String in custom_data.keys():
		data_copy[key] = custom_data[key]
	copy.custom_data = data_copy
	return copy


func equals(other: LobbyInfo) -> bool:
	if other == null:
		return false
	if (
		lobby_id != other.lobby_id
		or owner_steam_id != other.owner_steam_id
		or name != other.name
		or visibility != other.visibility
		or phase != other.phase
		or jip_policy != other.jip_policy
		or protocol_version != other.protocol_version
		or member_count != other.member_count
		or max_players != other.max_players
		or max_spectators != other.max_spectators
	):
		return false
	if custom_data.size() != other.custom_data.size():
		return false
	for key: String in custom_data.keys():
		if not other.custom_data.has(key) or other.custom_data[key] != custom_data[key]:
			return false
	return true
