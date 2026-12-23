extends Control
class_name SearchLobbies

const LOBBY_LIST_ITEM := preload("uid://dcb1fy2et50ua")
@onready var lobby_list: Control = $CenterContainer/VBoxContainer/VScrollBar/LobbyList

@onready var back_button: Button = $CenterContainer/VBoxContainer/HBoxContainer/BackButton
@onready var refresh_button: Button = $CenterContainer/VBoxContainer/HBoxContainer/RefreshButton
@onready var loading_label: Label = $CenterContainer/VBoxContainer/VScrollBar/LobbyList/Loading
@onready var no_results_label: Label = $CenterContainer/VBoxContainer/VScrollBar/LobbyList/NoResults

var lobby_service: LobbyService

var _loading: bool = false

func _ready() -> void:
	lobby_service = AppOrchestrator.get_or_error(self).lobby_service

	refresh_button.pressed.connect(_get_lobby_list)
	lobby_service.search_completed.connect(_on_search_completed)
	lobby_service.lobby_entered.connect(_on_lobby_entered)
	lobby_service.operation_failed.connect(_on_operation_failed)

	_get_lobby_list()

func refresh() -> void:
	_get_lobby_list()

func _get_lobby_list() -> void:
	if _loading:
		return

	var filter := LobbySearchFilter.new()
	if not lobby_service.search_lobbies(filter):
		return

	_loading = true
	refresh_button.disabled = true
	loading_label.visible = true
	no_results_label.visible = false
	for child in lobby_list.get_children():
		if not child is Label:
			child.free()

func _on_search_completed(results: Array[LobbyInfo]) -> void:
	_loading = false
	refresh_button.disabled = false
	loading_label.visible = false
	no_results_label.visible = results.is_empty()

	for info: LobbyInfo in results:
		var lobby_list_item: LobbyListItem = LOBBY_LIST_ITEM.instantiate()
		lobby_list.add_child(lobby_list_item)
		lobby_list_item.ready_with_data(info)
		lobby_list_item.joining_lobby.connect(_on_joining_lobby)

func _on_joining_lobby() -> void:
	_set_controls_disabled(true)

func _on_lobby_entered(_info: LobbyInfo) -> void:
	_set_controls_disabled(false)

func _on_operation_failed(operation: LobbyTypes.OperationType, error: LobbyError) -> void:
	if operation == LobbyTypes.OperationType.SEARCH:
		_loading = false
		refresh_button.disabled = false
		loading_label.visible = false
		no_results_label.visible = true
		printerr("SearchLobbies: %s" % error.message)
	elif operation == LobbyTypes.OperationType.JOIN or operation == LobbyTypes.OperationType.JIP_HANDSHAKE:
		_set_controls_disabled(false)
		printerr("SearchLobbies join failed: %s" % error.message)

func _set_controls_disabled(is_disabled: bool) -> void:
	for child in lobby_list.get_children():
		if child is LobbyListItem:
			child.disabled = is_disabled
	back_button.disabled = is_disabled
	refresh_button.disabled = is_disabled
