class_name LobbySearchFilter
extends RefCounted

var distance: LobbyTypes.SearchDistance = LobbyTypes.SearchDistance.WORLDWIDE
var include_in_progress: bool = true
var require_open_slot: bool = true
var result_limit: int = 50
var custom_string_filters: Dictionary[String, String] = {}
