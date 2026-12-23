extends SceneTree

const LobbySchema = preload("res://lobby/internal/lobby_schema.gd")

var _passed: int = 0
var _failed: int = 0


func _init() -> void:
	_run_all()
	print("LobbyTests finished: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _run_all() -> void:
	_test_schema_key_validation()
	_test_schema_value_validation()
	_test_member_ext_json_roundtrip_and_limit()
	_test_host_gen_format_parse_and_cascade()
	_test_lobby_info_snapshot_isolation_and_equals()
	_test_lobby_member_snapshot_isolation_and_equals()
	_test_lobby_error_mappings()
	_test_enum_converters_fail_closed()
	_test_extract_all_lobby_data()


func _assert_true(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: %s" % label)


func _assert_false(cond: bool, label: String) -> void:
	_assert_true(not cond, label)


func _assert_eq(actual: Variant, expected: Variant, label: String) -> void:
	if actual == expected:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: %s (expected=%s, actual=%s)" % [label, str(expected), str(actual)])


func _test_schema_key_validation() -> void:
	_assert_true(LobbySchema.validate_custom_key("map"), "valid simple key")
	_assert_true(LobbySchema.validate_custom_key("game_mode_2"), "valid underscore+digit key")
	_assert_false(LobbySchema.validate_custom_key(""), "empty key rejected")
	_assert_false(LobbySchema.validate_custom_key("Upper"), "uppercase key rejected")
	_assert_false(LobbySchema.validate_custom_key("bad-key"), "hyphen key rejected")
	_assert_false(LobbySchema.validate_custom_key("ext_map"), "ext_ prefix rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_PROTO_VER), "reserved lobby key rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_HOST_GEN), "reserved host_gen rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_MATCH_EPOCH), "reserved match_epoch rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_ROLE), "reserved member role rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_READY), "reserved member ready rejected")
	_assert_false(LobbySchema.validate_custom_key(LobbySchema.KEY_EXT_JSON), "reserved ext_json rejected")
	_assert_true(LobbySchema.validate_custom_key("a".repeat(64)), "64-char key allowed")
	_assert_false(LobbySchema.validate_custom_key("a".repeat(65)), "65-char key rejected")


func _test_schema_value_validation() -> void:
	_assert_true(LobbySchema.validate_metadata_value(""), "empty value allowed")
	_assert_true(LobbySchema.validate_metadata_value("a".repeat(255)), "255 ASCII bytes allowed")
	_assert_false(LobbySchema.validate_metadata_value("a".repeat(256)), "256 ASCII bytes rejected")
	# UTF-8 multi-byte boundary: 128 * 2-byte char = 256 bytes
	_assert_false(LobbySchema.validate_metadata_value("é".repeat(128)), "256 UTF-8 bytes rejected")
	_assert_true(LobbySchema.validate_metadata_value("é".repeat(127)), "254 UTF-8 bytes allowed")
	_assert_true(LobbySchema.truncate_to_utf8_bytes("é".repeat(200), 255).to_utf8_buffer().size() <= 255, "truncate respects UTF-8 byte cap")


func _test_member_ext_json_roundtrip_and_limit() -> void:
	var data: Dictionary[String, String] = { "team": "red", "class": "goblin" }
	var encoded: Variant = LobbySchema.serialize_member_custom_data(data)
	_assert_true(encoded is String, "ext_json serializes to String")
	var decoded: Dictionary[String, String] = LobbySchema.parse_member_custom_data(encoded as String)
	_assert_eq(decoded.get("team", ""), "red", "ext_json roundtrip team")
	_assert_eq(decoded.get("class", ""), "goblin", "ext_json roundtrip class")

	var huge: Dictionary[String, String] = { "blob": "x".repeat(250) }
	_assert_eq(LobbySchema.serialize_member_custom_data(huge), null, "ext_json rejects >255 bytes")

	var bad_json: Dictionary[String, String] = LobbySchema.parse_member_custom_data("{not json")
	_assert_eq(bad_json.size(), 0, "malformed ext_json fails closed to empty dict")
	var array_json: Dictionary[String, String] = LobbySchema.parse_member_custom_data("[1,2,3]")
	_assert_eq(array_json.size(), 0, "non-object ext_json fails closed to empty dict")


func _test_host_gen_format_parse_and_cascade() -> void:
	var token_b: String = LobbySchema.format_host_gen(2, 76561198000000002)
	var token_d: String = LobbySchema.format_host_gen(2, 76561198000000004)
	_assert_true(token_b != token_d, "cascading owner drops at same epoch produce distinct host_gen tokens")

	var parsed: Dictionary = LobbySchema.parse_host_gen(token_b)
	_assert_true(parsed["valid"], "valid host_gen parses")
	_assert_eq(parsed["epoch"], 2, "parsed epoch matches")
	_assert_eq(parsed["owner_steam_id"], 76561198000000002, "parsed owner steam id matches")

	_assert_false(LobbySchema.parse_host_gen("")["valid"], "empty host_gen invalid")
	_assert_false(LobbySchema.parse_host_gen("0:123")["valid"], "zero epoch invalid")
	_assert_false(LobbySchema.parse_host_gen("2:0")["valid"], "zero owner invalid")
	_assert_false(LobbySchema.parse_host_gen("2:abc")["valid"], "non-numeric owner invalid")
	_assert_false(LobbySchema.parse_host_gen("2")["valid"], "single part host_gen invalid")


func _test_lobby_info_snapshot_isolation_and_equals() -> void:
	var info := LobbyInfo.new()
	info.lobby_id = 12345
	info.owner_steam_id = 999
	info.name = "Test"
	info.max_players = 4
	info.max_spectators = 2
	info.custom_data["map"] = "swamp"

	_assert_eq(info.max_members, 6, "max_members computed as players + spectators")

	var copy: LobbyInfo = info.duplicate_snapshot()
	_assert_true(info.equals(copy), "snapshot equals original")
	copy.custom_data["map"] = "forest"
	_assert_eq(info.custom_data["map"], "swamp", "mutating copy custom_data does not mutate original")
	_assert_false(info.equals(copy), "equals detects custom_data divergence")


func _test_lobby_member_snapshot_isolation_and_equals() -> void:
	var m := LobbyMember.new()
	m.steam_id = 1001
	m.peer_id = 2
	m.persona_name = "Alice"
	m.role = LobbyTypes.MemberRole.PLAYER
	m.is_ready = true
	m.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
	m.custom_data["hat"] = "crown"

	var copy: LobbyMember = m.duplicate_snapshot()
	_assert_true(m.equals(copy), "member snapshot equals original")
	copy.custom_data["hat"] = "helmet"
	_assert_eq(m.custom_data["hat"], "crown", "mutating member copy custom_data does not mutate original")
	_assert_false(m.equals(copy), "member equals detects custom_data divergence")


func _test_lobby_error_mappings() -> void:
	for code_value: int in LobbyError.Code.values():
		var err: LobbyError = LobbyError.make(code_value as LobbyError.Code, "")
		_assert_false(err.message.is_empty(), "default error message non-empty for code %d" % code_value)

	var ok_res: LobbyError = LobbyError.from_steam_result(Steam.Result.RESULT_OK)
	_assert_eq(ok_res.code, LobbyError.Code.NONE, "RESULT_OK maps to NONE")

	var full: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_FULL)
	_assert_eq(full.code, LobbyError.Code.LOBBY_FULL, "FULL maps to LOBBY_FULL")

	var missing: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST)
	_assert_eq(missing.code, LobbyError.Code.LOBBY_NOT_FOUND, "DOESNT_EXIST maps to LOBBY_NOT_FOUND")

	var banned: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_BANNED)
	_assert_eq(banned.code, LobbyError.Code.ACCESS_DENIED, "BANNED maps to ACCESS_DENIED")
	_assert_eq(banned.steam_code, Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_BANNED, "steam_code preserved")


func _test_enum_converters_fail_closed() -> void:
	_assert_eq(LobbySchema.string_to_visibility("unknown"), LobbyTypes.LobbyVisibility.PRIVATE, "unknown visibility fails closed to PRIVATE")
	_assert_eq(LobbySchema.string_to_phase("unknown"), LobbyTypes.LobbyPhase.IN_GAME, "unknown phase fails closed to IN_GAME")
	_assert_eq(LobbySchema.string_to_jip_policy("unknown"), LobbyTypes.JipPolicy.LOCKED, "unknown jip_policy fails closed to LOCKED")
	_assert_eq(LobbySchema.string_to_visibility("public"), LobbyTypes.LobbyVisibility.PUBLIC, "public parses")
	_assert_eq(LobbySchema.string_to_jip_policy("spectate_only"), LobbyTypes.JipPolicy.SPECTATE_ONLY, "spectate_only parses")
	_assert_eq(LobbySchema.string_to_role("spectator"), LobbyTypes.MemberRole.SPECTATOR, "spectator parses")


func _test_extract_all_lobby_data() -> void:
	var indexed: Dictionary = {
		0: { "key": "proto_ver", "value": "1" },
		1: { "key": "ext_map", "value": "swamp" },
	}
	var parsed_indexed: Dictionary[String, String] = LobbySchema.extract_all_lobby_data(indexed)
	_assert_eq(parsed_indexed.get("proto_ver", ""), "1", "indexed format parses proto_ver")
	_assert_eq(parsed_indexed.get("ext_map", ""), "swamp", "indexed format parses ext_map")

	var flat: Dictionary = {
		"proto_ver": "1",
		"ext_map": "forest",
	}
	var parsed_flat: Dictionary[String, String] = LobbySchema.extract_all_lobby_data(flat)
	_assert_eq(parsed_flat.get("proto_ver", ""), "1", "flat format parses proto_ver")
	_assert_eq(parsed_flat.get("ext_map", ""), "forest", "flat format parses ext_map")
