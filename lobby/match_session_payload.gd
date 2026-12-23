class_name MatchSessionPayload
extends RefCounted

var lobby_info: LobbyInfo = null
var members: Array[LobbyMember] = []
var is_host: bool = false
var local_role: LobbyTypes.MemberRole = LobbyTypes.MemberRole.PLAYER
var is_jip: bool = false
var session_metadata: Dictionary = {}
