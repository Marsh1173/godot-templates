extends Button
class_name LobbyListItem

@onready var name_label: Label = $MarginContainer/HBoxContainer/Name
@onready var player_count_label: Label = $MarginContainer/HBoxContainer/PlayerCount

var lobby_service: LobbyService
var lobby_info: LobbyInfo

signal joining_lobby()

func _ready() -> void:
	lobby_service = AppOrchestrator.get_or_error(self).lobby_service

func ready_with_data(info: LobbyInfo) -> void:
	lobby_info = info
	_set_text()
	pressed.connect(attempt_join)

func attempt_join() -> void:
	if lobby_info == null:
		return
	var role: LobbyTypes.MemberRole = (
		LobbyTypes.MemberRole.SPECTATOR
		if lobby_info.phase == LobbyTypes.LobbyPhase.IN_GAME
		else LobbyTypes.MemberRole.PLAYER
	)
	if lobby_service.join_lobby(lobby_info.lobby_id, role):
		joining_lobby.emit()

func _set_text() -> void:
	if lobby_info == null:
		return
	name_label.text = lobby_info.name
	if lobby_info.phase == LobbyTypes.LobbyPhase.IN_GAME:
		player_count_label.text = "Spectate"
	else:
		player_count_label.text = "%d/%d" % [lobby_info.member_count, lobby_info.max_members]
