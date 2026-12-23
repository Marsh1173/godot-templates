extends RefCounted

const KEY_PROTO_VER: String = "proto_ver"
const KEY_NAME: String = "name"
const KEY_VISIBILITY: String = "visibility"
const KEY_PHASE: String = "phase"
const KEY_JIP_POLICY: String = "jip_policy"
const KEY_MAX_PLAYERS: String = "max_players"
const KEY_HOST_GEN: String = "host_gen"
const KEY_MATCH_EPOCH: String = "match_epoch"

const KEY_ROLE: String = "role"
const KEY_READY: String = "ready"
const KEY_EXT_JSON: String = "ext_json"

const EXT_PREFIX: String = "ext_"
const MAX_CUSTOM_DATA_KEYS: int = 16
const MAX_METADATA_VALUE_BYTES: int = 255
const MAX_KEY_LENGTH_BYTES: int = 64

const RESERVED_LOBBY_KEYS: PackedStringArray = [
	KEY_PROTO_VER,
	KEY_NAME,
	KEY_VISIBILITY,
	KEY_PHASE,
	KEY_JIP_POLICY,
	KEY_MAX_PLAYERS,
	KEY_HOST_GEN,
	KEY_MATCH_EPOCH,
]

const RESERVED_MEMBER_KEYS: PackedStringArray = [
	KEY_ROLE,
	KEY_READY,
	KEY_EXT_JSON,
]


static func visibility_to_string(visibility: LobbyTypes.LobbyVisibility) -> String:
	match visibility:
		LobbyTypes.LobbyVisibility.PUBLIC:
			return "public"
		LobbyTypes.LobbyVisibility.PRIVATE:
			return "private"
		_:
			return "private"


static func string_to_visibility(raw: String) -> LobbyTypes.LobbyVisibility:
	match raw:
		"public":
			return LobbyTypes.LobbyVisibility.PUBLIC
		"private":
			return LobbyTypes.LobbyVisibility.PRIVATE
		_:
			return LobbyTypes.LobbyVisibility.PRIVATE


static func visibility_to_steam_type(visibility: LobbyTypes.LobbyVisibility) -> Steam.LobbyType:
	match visibility:
		LobbyTypes.LobbyVisibility.PUBLIC:
			return Steam.LobbyType.LOBBY_TYPE_PUBLIC
		LobbyTypes.LobbyVisibility.PRIVATE:
			return Steam.LobbyType.LOBBY_TYPE_PRIVATE
		_:
			return Steam.LobbyType.LOBBY_TYPE_PRIVATE


static func phase_to_string(phase: LobbyTypes.LobbyPhase) -> String:
	match phase:
		LobbyTypes.LobbyPhase.STAGING:
			return "staging"
		LobbyTypes.LobbyPhase.IN_GAME:
			return "in_game"
		_:
			return "in_game"


static func string_to_phase(raw: String) -> LobbyTypes.LobbyPhase:
	match raw:
		"staging":
			return LobbyTypes.LobbyPhase.STAGING
		"in_game":
			return LobbyTypes.LobbyPhase.IN_GAME
		"":
			return LobbyTypes.LobbyPhase.STAGING
		_:
			return LobbyTypes.LobbyPhase.IN_GAME


static func jip_policy_to_string(policy: LobbyTypes.JipPolicy) -> String:
	match policy:
		LobbyTypes.JipPolicy.LOCKED:
			return "locked"
		LobbyTypes.JipPolicy.SPECTATE_ONLY:
			return "spectate_only"
		LobbyTypes.JipPolicy.PLAY_OR_SPECTATE:
			return "play_or_spectate"
		_:
			return "locked"


static func string_to_jip_policy(raw: String) -> LobbyTypes.JipPolicy:
	match raw:
		"locked":
			return LobbyTypes.JipPolicy.LOCKED
		"spectate_only":
			return LobbyTypes.JipPolicy.SPECTATE_ONLY
		"play_or_spectate":
			return LobbyTypes.JipPolicy.PLAY_OR_SPECTATE
		_:
			return LobbyTypes.JipPolicy.LOCKED


static func role_to_string(role: LobbyTypes.MemberRole) -> String:
	match role:
		LobbyTypes.MemberRole.PLAYER:
			return "player"
		LobbyTypes.MemberRole.SPECTATOR:
			return "spectator"
		_:
			return "player"


static func string_to_role(raw: String) -> LobbyTypes.MemberRole:
	match raw:
		"player":
			return LobbyTypes.MemberRole.PLAYER
		"spectator":
			return LobbyTypes.MemberRole.SPECTATOR
		_:
			return LobbyTypes.MemberRole.PLAYER


static func distance_to_steam_filter(distance: LobbyTypes.SearchDistance) -> int:
	match distance:
		LobbyTypes.SearchDistance.CLOSE:
			return Steam.LOBBY_DISTANCE_FILTER_CLOSE
		LobbyTypes.SearchDistance.DEFAULT:
			return Steam.LOBBY_DISTANCE_FILTER_DEFAULT
		LobbyTypes.SearchDistance.FAR:
			return Steam.LOBBY_DISTANCE_FILTER_FAR
		LobbyTypes.SearchDistance.WORLDWIDE:
			return Steam.LOBBY_DISTANCE_FILTER_WORLDWIDE
		_:
			return Steam.LOBBY_DISTANCE_FILTER_WORLDWIDE


static func format_host_gen(epoch: int, owner_steam_id: int) -> String:
	var safe_epoch: int = maxi(1, epoch)
	return "%d:%d" % [safe_epoch, owner_steam_id]


static func parse_host_gen(raw: String) -> Dictionary:
	var parts: PackedStringArray = raw.split(":")
	if parts.size() != 2:
		return { "valid": false, "epoch": 0, "owner_steam_id": 0 }
	if not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return { "valid": false, "epoch": 0, "owner_steam_id": 0 }
	var epoch: int = parts[0].to_int()
	var owner_id: int = parts[1].to_int()
	if epoch < 1 or owner_id <= 0:
		return { "valid": false, "epoch": 0, "owner_steam_id": 0 }
	return { "valid": true, "epoch": epoch, "owner_steam_id": owner_id }


static func validate_custom_key(key: String) -> bool:
	if key.is_empty() or key.length() > MAX_KEY_LENGTH_BYTES:
		return false
	if key.begins_with(EXT_PREFIX):
		return false
	if key in RESERVED_LOBBY_KEYS or key in RESERVED_MEMBER_KEYS:
		return false
	for i in range(key.length()):
		var c: int = key.unicode_at(i)
		var is_lower: bool = c >= 97 and c <= 122 # 'a'..'z'
		var is_digit: bool = c >= 48 and c <= 57 # '0'..'9'
		var is_underscore: bool = c == 95 # '_'
		if not (is_lower or is_digit or is_underscore):
			return false
	return true


static func validate_metadata_value(value: String) -> bool:
	return value.to_utf8_buffer().size() <= MAX_METADATA_VALUE_BYTES


static func serialize_member_custom_data(data: Dictionary[String, String]) -> Variant:
	var json_str: String = JSON.stringify(data, "", false)
	if json_str.to_utf8_buffer().size() > MAX_METADATA_VALUE_BYTES:
		return null
	return json_str


static func parse_member_custom_data(raw: String) -> Dictionary[String, String]:
	var result: Dictionary[String, String] = {}
	if raw.is_empty():
		return result
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return result
	var dict: Dictionary = parsed
	for key_variant: Variant in dict.keys():
		if not (key_variant is String):
			continue
		var key: String = key_variant
		var val_variant: Variant = dict[key_variant]
		if val_variant is String:
			result[key] = val_variant
		else:
			result[key] = str(val_variant)
	return result


static func truncate_to_utf8_bytes(text: String, max_bytes: int) -> String:
	if text.to_utf8_buffer().size() <= max_bytes:
		return text
	var out: String = text
	while out.length() > 0 and out.to_utf8_buffer().size() > max_bytes:
		out = out.substr(0, out.length() - 1)
	return out


static func extract_all_lobby_data(all_data: Dictionary) -> Dictionary[String, String]:
	var out: Dictionary[String, String] = {}
	for key_variant: Variant in all_data.keys():
		var val: Variant = all_data[key_variant]
		if val is Dictionary and val.has("key") and val.has("value"):
			out[str(val["key"])] = str(val["value"])
		elif key_variant is String:
			out[key_variant] = str(val)
	return out


static func parse_lobby_info_from_steam(lobby_id: int) -> LobbyInfo:
	var info := LobbyInfo.new()
	info.lobby_id = lobby_id
	info.owner_steam_id = Steam.getLobbyOwner(lobby_id)
	info.member_count = Steam.getNumLobbyMembers(lobby_id)
	var member_limit: int = maxi(1, Steam.getLobbyMemberLimit(lobby_id))

	info.protocol_version = Steam.getLobbyData(lobby_id, KEY_PROTO_VER)
	var raw_name: String = Steam.getLobbyData(lobby_id, KEY_NAME).strip_edges()
	info.name = raw_name if not raw_name.is_empty() else "Lobby"
	info.visibility = string_to_visibility(Steam.getLobbyData(lobby_id, KEY_VISIBILITY))
	info.phase = string_to_phase(Steam.getLobbyData(lobby_id, KEY_PHASE))
	info.jip_policy = string_to_jip_policy(Steam.getLobbyData(lobby_id, KEY_JIP_POLICY))

	var raw_max_players: String = Steam.getLobbyData(lobby_id, KEY_MAX_PLAYERS)
	if raw_max_players.is_valid_int():
		info.max_players = clampi(raw_max_players.to_int(), 1, member_limit)
	else:
		info.max_players = member_limit
	info.max_spectators = maxi(0, member_limit - info.max_players)

	var raw_map: Dictionary[String, String] = extract_all_lobby_data(Steam.getAllLobbyData(lobby_id))
	var custom: Dictionary[String, String] = {}
	for key: String in raw_map.keys():
		if key.begins_with(EXT_PREFIX):
			custom[key.substr(EXT_PREFIX.length())] = raw_map[key]
	info.custom_data = custom
	return info


static func parse_match_epoch_from_steam(lobby_id: int) -> int:
	var raw: String = Steam.getLobbyData(lobby_id, KEY_MATCH_EPOCH)
	if raw.is_valid_int():
		return maxi(1, raw.to_int())
	return 1
