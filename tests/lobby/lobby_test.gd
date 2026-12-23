class_name LobbyTest
extends GdUnitTestSuite

const LobbySchema = preload("res://lobby/internal/lobby_schema.gd")


func test_schema_key_validation() -> void:
	assert_bool(LobbySchema.validate_custom_key("map")).override_failure_message("valid simple key").is_true()
	assert_bool(LobbySchema.validate_custom_key("game_mode_2")).override_failure_message("valid underscore+digit key").is_true()
	assert_bool(LobbySchema.validate_custom_key("")).override_failure_message("empty key rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key("Upper")).override_failure_message("uppercase key rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key("bad-key")).override_failure_message("hyphen key rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key("ext_map")).override_failure_message("ext_ prefix rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_PROTO_VER)).override_failure_message("reserved lobby key rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_HOST_GEN)).override_failure_message("reserved host_gen rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_MATCH_EPOCH)).override_failure_message("reserved match_epoch rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_ROLE)).override_failure_message("reserved member role rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_READY)).override_failure_message("reserved member ready rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key(LobbySchema.KEY_EXT_JSON)).override_failure_message("reserved ext_json rejected").is_false()
	assert_bool(LobbySchema.validate_custom_key("a".repeat(64))).override_failure_message("64-char key allowed").is_true()
	assert_bool(LobbySchema.validate_custom_key("a".repeat(65))).override_failure_message("65-char key rejected").is_false()


func test_schema_value_validation() -> void:
	assert_bool(LobbySchema.validate_metadata_value("")).override_failure_message("empty value allowed").is_true()
	assert_bool(LobbySchema.validate_metadata_value("a".repeat(255))).override_failure_message("255 ASCII bytes allowed").is_true()
	assert_bool(LobbySchema.validate_metadata_value("a".repeat(256))).override_failure_message("256 ASCII bytes rejected").is_false()
	# UTF-8 multi-byte boundary: 128 * 2-byte char = 256 bytes
	assert_bool(LobbySchema.validate_metadata_value("é".repeat(128))).override_failure_message("256 UTF-8 bytes rejected").is_false()
	assert_bool(LobbySchema.validate_metadata_value("é".repeat(127))).override_failure_message("254 UTF-8 bytes allowed").is_true()
	assert_int(LobbySchema.truncate_to_utf8_bytes("é".repeat(200), 255).to_utf8_buffer().size()).override_failure_message("truncate respects UTF-8 byte cap").is_less_equal(255)


func test_member_ext_json_roundtrip_and_limit() -> void:
	var data: Dictionary[String, String] = { "team": "red", "class": "goblin" }
	var encoded: Variant = LobbySchema.serialize_member_custom_data(data)
	assert_bool(encoded is String).override_failure_message("ext_json serializes to String").is_true()
	var decoded: Dictionary[String, String] = LobbySchema.parse_member_custom_data(encoded as String)
	assert_str(decoded.get("team", "")).override_failure_message("ext_json roundtrip team").is_equal("red")
	assert_str(decoded.get("class", "")).override_failure_message("ext_json roundtrip class").is_equal("goblin")

	var huge: Dictionary[String, String] = { "blob": "x".repeat(250) }
	assert_that(LobbySchema.serialize_member_custom_data(huge)).override_failure_message("ext_json rejects >255 bytes").is_null()

	var bad_json: Dictionary[String, String] = LobbySchema.parse_member_custom_data("{not json")
	assert_int(bad_json.size()).override_failure_message("malformed ext_json fails closed to empty dict").is_equal(0)
	var array_json: Dictionary[String, String] = LobbySchema.parse_member_custom_data("[1,2,3]")
	assert_int(array_json.size()).override_failure_message("non-object ext_json fails closed to empty dict").is_equal(0)


func test_host_gen_format_parse_and_cascade() -> void:
	var token_b: String = LobbySchema.format_host_gen(2, 76561198000000002)
	var token_d: String = LobbySchema.format_host_gen(2, 76561198000000004)
	assert_str(token_b).override_failure_message("cascading owner drops at same epoch produce distinct host_gen tokens").is_not_equal(token_d)

	var parsed: Dictionary = LobbySchema.parse_host_gen(token_b)
	assert_bool(parsed["valid"]).override_failure_message("valid host_gen parses").is_true()
	assert_int(parsed["epoch"]).override_failure_message("parsed epoch matches").is_equal(2)
	assert_int(parsed["owner_steam_id"]).override_failure_message("parsed owner steam id matches").is_equal(76561198000000002)

	assert_bool(LobbySchema.parse_host_gen("")["valid"]).override_failure_message("empty host_gen invalid").is_false()
	assert_bool(LobbySchema.parse_host_gen("0:123")["valid"]).override_failure_message("zero epoch invalid").is_false()
	assert_bool(LobbySchema.parse_host_gen("2:0")["valid"]).override_failure_message("zero owner invalid").is_false()
	assert_bool(LobbySchema.parse_host_gen("2:abc")["valid"]).override_failure_message("non-numeric owner invalid").is_false()
	assert_bool(LobbySchema.parse_host_gen("2")["valid"]).override_failure_message("single part host_gen invalid").is_false()


func test_lobby_info_snapshot_isolation_and_equals() -> void:
	var info := LobbyInfo.new()
	info.lobby_id = 12345
	info.owner_steam_id = 999
	info.name = "Test"
	info.max_players = 4
	info.max_spectators = 2
	info.custom_data["map"] = "swamp"

	assert_int(info.max_members).override_failure_message("max_members computed as players + spectators").is_equal(6)

	var copy: LobbyInfo = info.duplicate_snapshot()
	assert_bool(info.equals(copy)).override_failure_message("snapshot equals original").is_true()
	copy.custom_data["map"] = "forest"
	assert_str(info.custom_data["map"]).override_failure_message("mutating copy custom_data does not mutate original").is_equal("swamp")
	assert_bool(info.equals(copy)).override_failure_message("equals detects custom_data divergence").is_false()


func test_lobby_member_snapshot_isolation_and_equals() -> void:
	var m := LobbyMember.new()
	m.steam_id = 1001
	m.peer_id = 2
	m.persona_name = "Alice"
	m.role = LobbyTypes.MemberRole.PLAYER
	m.is_ready = true
	m.connection_state = LobbyTypes.MemberConnectionState.CONNECTED
	m.custom_data["hat"] = "crown"

	var copy: LobbyMember = m.duplicate_snapshot()
	assert_bool(m.equals(copy)).override_failure_message("member snapshot equals original").is_true()
	copy.custom_data["hat"] = "helmet"
	assert_str(m.custom_data["hat"]).override_failure_message("mutating member copy custom_data does not mutate original").is_equal("crown")
	assert_bool(m.equals(copy)).override_failure_message("member equals detects custom_data divergence").is_false()


func test_lobby_error_mappings() -> void:
	for code_value: int in LobbyError.Code.values():
		var err: LobbyError = LobbyError.make(code_value as LobbyError.Code, "")
		assert_str(err.message).override_failure_message("default error message non-empty for code %d" % code_value).is_not_empty()

	var ok_res: LobbyError = LobbyError.from_steam_result(Steam.Result.RESULT_OK)
	assert_that(ok_res.code).override_failure_message("RESULT_OK maps to NONE").is_equal(LobbyError.Code.NONE)

	var full: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_FULL)
	assert_that(full.code).override_failure_message("FULL maps to LOBBY_FULL").is_equal(LobbyError.Code.LOBBY_FULL)

	var missing: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST)
	assert_that(missing.code).override_failure_message("DOESNT_EXIST maps to LOBBY_NOT_FOUND").is_equal(LobbyError.Code.LOBBY_NOT_FOUND)

	var banned: LobbyError = LobbyError.from_chat_room_enter_response(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_BANNED)
	assert_that(banned.code).override_failure_message("BANNED maps to ACCESS_DENIED").is_equal(LobbyError.Code.ACCESS_DENIED)
	assert_int(banned.steam_code).override_failure_message("steam_code preserved").is_equal(Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_BANNED)


func test_enum_converters_fail_closed() -> void:
	assert_that(LobbySchema.string_to_visibility("unknown")).override_failure_message("unknown visibility fails closed to PRIVATE").is_equal(LobbyTypes.LobbyVisibility.PRIVATE)
	assert_that(LobbySchema.string_to_phase("unknown")).override_failure_message("unknown phase fails closed to IN_GAME").is_equal(LobbyTypes.LobbyPhase.IN_GAME)
	assert_that(LobbySchema.string_to_jip_policy("unknown")).override_failure_message("unknown jip_policy fails closed to LOCKED").is_equal(LobbyTypes.JipPolicy.LOCKED)
	assert_that(LobbySchema.string_to_visibility("public")).override_failure_message("public parses").is_equal(LobbyTypes.LobbyVisibility.PUBLIC)
	assert_that(LobbySchema.string_to_jip_policy("spectate_only")).override_failure_message("spectate_only parses").is_equal(LobbyTypes.JipPolicy.SPECTATE_ONLY)
	assert_that(LobbySchema.string_to_role("spectator")).override_failure_message("spectator parses").is_equal(LobbyTypes.MemberRole.SPECTATOR)


func test_extract_all_lobby_data() -> void:
	var indexed: Dictionary = {
		0: { "key": "proto_ver", "value": "1" },
		1: { "key": "ext_map", "value": "swamp" },
	}
	var parsed_indexed: Dictionary[String, String] = LobbySchema.extract_all_lobby_data(indexed)
	assert_str(parsed_indexed.get("proto_ver", "")).override_failure_message("indexed format parses proto_ver").is_equal("1")
	assert_str(parsed_indexed.get("ext_map", "")).override_failure_message("indexed format parses ext_map").is_equal("swamp")

	var flat: Dictionary = {
		"proto_ver": "1",
		"ext_map": "forest",
	}
	var parsed_flat: Dictionary[String, String] = LobbySchema.extract_all_lobby_data(flat)
	assert_str(parsed_flat.get("proto_ver", "")).override_failure_message("flat format parses proto_ver").is_equal("1")
	assert_str(parsed_flat.get("ext_map", "")).override_failure_message("flat format parses ext_map").is_equal("forest")
