class_name LobbyError
extends RefCounted

enum Code {
	NONE,
	STEAM_UNAVAILABLE,
	INVALID_STATE,
	INVALID_ARGUMENT,
	PERMISSION_DENIED,
	TIMEOUT,
	NETWORK_FAILED,
	LOBBY_NOT_FOUND,
	LOBBY_FULL,
	ACCESS_DENIED,
	PROTOCOL_MISMATCH,
	JIP_LOCKED,
	JIP_ROLE_NOT_ALLOWED,
	JIP_REJECTED,
	UNKNOWN,
}

var code: Code = Code.NONE
var message: String = ""
var steam_code: int = 0


static func make(error_code: Code, error_message: String, raw_steam_code: int = 0) -> LobbyError:
	var err := LobbyError.new()
	err.code = error_code
	err.message = error_message if not error_message.is_empty() else _default_message_for_code(error_code)
	err.steam_code = raw_steam_code
	return err


static func from_steam_result(result: int) -> LobbyError:
	if result == Steam.Result.RESULT_OK:
		return make(Code.NONE, "OK", result)
	match result:
		Steam.Result.RESULT_TIMEOUT:
			return make(Code.TIMEOUT, "Steam request timed out.", result)
		Steam.Result.RESULT_ACCESS_DENIED:
			return make(Code.ACCESS_DENIED, "Steam denied access to this request.", result)
		Steam.Result.RESULT_LIMIT_EXCEEDED:
			return make(Code.TIMEOUT, "Steam rate limit exceeded. Please try again shortly.", result)
		Steam.Result.RESULT_NO_CONNECTION:
			return make(Code.STEAM_UNAVAILABLE, "No connection to Steam.", result)
		Steam.Result.RESULT_INVALID_PARAM:
			return make(Code.INVALID_ARGUMENT, "Invalid Steam request parameter.", result)
		_:
			return make(Code.UNKNOWN, "Steam request failed (code %d)." % result, result)


static func from_chat_room_enter_response(response: int) -> LobbyError:
	match response:
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_SUCCESS:
			return make(Code.NONE, "OK", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST:
			return make(Code.LOBBY_NOT_FOUND, "That lobby no longer exists.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_FULL:
			return make(Code.LOBBY_FULL, "That lobby is full.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_NOT_ALLOWED:
			return make(Code.ACCESS_DENIED, "You are not allowed to join that lobby.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_BANNED:
			return make(Code.ACCESS_DENIED, "You are banned from that lobby.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_COMMUNITY_BAN:
			return make(Code.ACCESS_DENIED, "Your Steam account is restricted from joining lobbies.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_LIMITED:
			return make(Code.ACCESS_DENIED, "Limited Steam accounts cannot join this lobby.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_MEMBER_BLOCKED_YOU:
			return make(Code.ACCESS_DENIED, "A player in that lobby has blocked you.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_YOU_BLOCKED_MEMBER:
			return make(Code.ACCESS_DENIED, "You have blocked a player in that lobby.", response)
		Steam.ChatRoomEnterResponse.CHAT_ROOM_ENTER_RESPONSE_RATE_LIMIT_EXCEEDED:
			return make(Code.TIMEOUT, "Joined lobbies too quickly. Please wait a moment and try again.", response)
		_:
			return make(Code.UNKNOWN, "Failed to join lobby (code %d)." % response, response)


static func _default_message_for_code(error_code: Code) -> String:
	match error_code:
		Code.NONE:
			return "OK"
		Code.STEAM_UNAVAILABLE:
			return "Steam is not available."
		Code.INVALID_STATE:
			return "Action is not allowed in the current lobby state."
		Code.INVALID_ARGUMENT:
			return "Invalid argument provided."
		Code.PERMISSION_DENIED:
			return "Only the lobby host can perform this action."
		Code.TIMEOUT:
			return "The request timed out."
		Code.NETWORK_FAILED:
			return "Failed to establish a peer connection."
		Code.LOBBY_NOT_FOUND:
			return "Lobby not found."
		Code.LOBBY_FULL:
			return "Lobby is full."
		Code.ACCESS_DENIED:
			return "Access denied."
		Code.PROTOCOL_MISMATCH:
			return "Lobby is running an incompatible game version."
		Code.JIP_LOCKED:
			return "This match does not allow joining in progress."
		Code.JIP_ROLE_NOT_ALLOWED:
			return "Joining as that role is not allowed for this match."
		Code.JIP_REJECTED:
			return "The host rejected your request to join the match."
		_:
			return "An unknown lobby error occurred."
