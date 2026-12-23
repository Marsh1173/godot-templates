class_name LobbyCreateConfig
extends RefCounted

var name: String = ""
var visibility: LobbyTypes.LobbyVisibility = LobbyTypes.LobbyVisibility.PUBLIC
var max_players: int = 4
var max_spectators: int = 0
var jip_policy: LobbyTypes.JipPolicy = LobbyTypes.JipPolicy.SPECTATE_ONLY
var custom_data: Dictionary[String, String] = {}
