extends Control
class_name Lobby

const PLAYER_ENTRY = preload("uid://birt6wunr6sbl")

@onready var leave_button: Button = $CenterContainer/VBoxContainer/ActionButtons/LeaveButton
@onready var start_button: Button = $CenterContainer/VBoxContainer/ActionButtons/StartButton
@onready var player_entry_container: Control = $CenterContainer/VBoxContainer/PlayerEntryContainer

var lobby_service: LobbyService
var _migrating: bool = false
var _entries_by_steam_id: Dictionary[int, PlayerEntry] = {}

func _ready() -> void:
	lobby_service = AppOrchestrator.get_or_error(self).lobby_service

	leave_button.pressed.connect(_on_leave_pressed)
	start_button.pressed.connect(_on_start_pressed)

	lobby_service.member_joined.connect(_on_member_joined)
	lobby_service.member_updated.connect(_on_member_updated)
	lobby_service.member_left.connect(_on_member_left)
	lobby_service.host_migration_started.connect(_on_host_migration_started)
	lobby_service.host_migration_completed.connect(_on_host_migration_completed)
	lobby_service.operation_failed.connect(_on_operation_failed)

func load_lobby_to_ui(_info: LobbyInfo) -> void:
	_migrating = false
	_rebuild_player_list()

func _rebuild_player_list() -> void:
	_entries_by_steam_id.clear()
	for child in player_entry_container.get_children():
		child.queue_free()

	# Initial roster is already populated when lobby_entered fires.
	for member: LobbyMember in lobby_service.members:
		_add_member_entry(member)
	_update_start_button()

func _add_member_entry(member: LobbyMember) -> void:
	if _entries_by_steam_id.has(member.steam_id):
		_entries_by_steam_id[member.steam_id].update_from_member(member)
		return
	var player_entry: PlayerEntry = PLAYER_ENTRY.instantiate()
	player_entry_container.add_child(player_entry)
	player_entry.update_from_member(member)
	_entries_by_steam_id[member.steam_id] = player_entry

func _on_member_joined(member: LobbyMember) -> void:
	_add_member_entry(member)
	_update_start_button()

func _on_member_updated(member: LobbyMember) -> void:
	if _entries_by_steam_id.has(member.steam_id):
		_entries_by_steam_id[member.steam_id].update_from_member(member)
	_update_start_button()

func _on_member_left(steam_id: int, _reason: LobbyTypes.LeaveReason) -> void:
	if _entries_by_steam_id.has(steam_id):
		var entry: PlayerEntry = _entries_by_steam_id[steam_id]
		_entries_by_steam_id.erase(steam_id)
		entry.queue_free()
	_update_start_button()

func _on_host_migration_started(_prev_owner_id: int, _new_owner_id: int) -> void:
	_migrating = true
	_update_start_button()

func _on_host_migration_completed(_new_owner_id: int) -> void:
	_migrating = false
	_update_start_button()

func _on_operation_failed(operation: LobbyTypes.OperationType, error: LobbyError) -> void:
	if operation == LobbyTypes.OperationType.START_MATCH:
		printerr("Lobby: %s" % error.message)
		_update_start_button()

func _update_start_button() -> void:
	if _migrating:
		start_button.disabled = true
		start_button.text = "Migrating host..."
		return

	if not lobby_service.is_host:
		start_button.disabled = true
		start_button.text = "Start Game"
		return

	var all_connected: bool = lobby_service.are_all_members_connected()
	start_button.disabled = not all_connected
	start_button.text = "Start Game" if all_connected else "Waiting for players..."

func _on_leave_pressed() -> void:
	lobby_service.leave_lobby()

func _on_start_pressed() -> void:
	lobby_service.start_match()
