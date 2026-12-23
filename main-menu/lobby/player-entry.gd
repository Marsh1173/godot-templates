extends Control
class_name PlayerEntry

var steam_id: int = 0
var is_peer_connected: bool = false:
	set(val):
		is_peer_connected = val
		_update_status()

@onready var name_text: Label = $MarginContainer/HBoxContainer/Name
@onready var status_text: Label = $MarginContainer/HBoxContainer/Status

func _ready() -> void:
	_update_status()

func update_from_member(member: LobbyMember) -> void:
	steam_id = member.steam_id
	if name_text != null:
		name_text.text = member.persona_name
	is_peer_connected = (member.connection_state == LobbyTypes.MemberConnectionState.CONNECTED)

func _update_status() -> void:
	if status_text != null:
		status_text.text = "" if is_peer_connected else "Connecting..."
