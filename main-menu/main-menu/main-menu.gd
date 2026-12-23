extends Control

@onready var steam_name: Label = $ProfileContainer/HBoxContainer/SteamName
@onready var avatar_rect: TextureRect = $ProfileContainer/HBoxContainer/AvatarRect

var lobby_service: LobbyService

func _ready() -> void:
	lobby_service = AppOrchestrator.get_or_error(self).lobby_service

	lobby_service.steam_initialized.connect(_on_steam_initialized)
	lobby_service.avatar_ready.connect(_on_avatar_ready)
	lobby_service.lobby_entered.connect(_on_lobby_entered)
	lobby_service.lobby_left.connect(_on_lobby_left)

	_refresh_profile()

	search_lobbies_container.back_button.pressed.connect(_close_search_lobbies)
	create_game_container.back_button.pressed.connect(_close_create_game)

	if lobby_service.current_lobby != null:
		_on_lobby_entered(lobby_service.current_lobby)

func _on_steam_initialized() -> void:
	_refresh_profile()

func _refresh_profile() -> void:
	if not lobby_service.is_steam_active:
		steam_name.text = ""
		return
	steam_name.text = lobby_service.local_persona_name
	var cached_avatar: Texture2D = lobby_service.request_avatar(lobby_service.local_steam_id, LobbyTypes.AvatarSize.SMALL)
	if cached_avatar != null:
		avatar_rect.texture = cached_avatar

func _on_avatar_ready(steam_id: int, _size: LobbyTypes.AvatarSize, texture: Texture2D) -> void:
	if steam_id == lobby_service.local_steam_id:
		avatar_rect.texture = texture

@onready var main_actions_container: Control = $MainActionsContainer

#region buttons
@onready var settings_container: Control = $SettingsContainer

func _on_settings_button_pressed() -> void:
	_open_settings()

func _on_close_settings_button_pressed() -> void:
	_close_settings()

func _open_settings() -> void:
	main_actions_container.visible = false
	settings_container.visible = true

func _close_settings() -> void:
	main_actions_container.visible = true
	settings_container.visible = false

@onready var search_lobbies_container: SearchLobbies = $SearchLobbies

func _on_search_lobbies_button_pressed() -> void:
	_open_search_lobbies()

func _open_search_lobbies() -> void:
	main_actions_container.visible = false
	search_lobbies_container.visible = true
	search_lobbies_container.refresh()

func _close_search_lobbies() -> void:
	main_actions_container.visible = true
	search_lobbies_container.visible = false

@onready var create_game_container: CreateGame = $CreateGame

func _on_create_game_button_pressed() -> void:
	_open_create_game()

func _open_create_game() -> void:
	main_actions_container.visible = false
	create_game_container.visible = true

func _close_create_game() -> void:
	main_actions_container.visible = true
	create_game_container.visible = false
#endregion

@onready var lobby: Lobby = $Lobby

func _on_lobby_entered(lobby_info: LobbyInfo) -> void:
	main_actions_container.visible = false
	search_lobbies_container.visible = false
	create_game_container.visible = false

	lobby.load_lobby_to_ui(lobby_info)
	lobby.visible = true

func _on_lobby_left(_lobby_id: int, _reason: LobbyTypes.LeaveReason) -> void:
	main_actions_container.visible = true
	lobby.visible = false

func _on_exit_game_pressed() -> void:
	get_tree().quit()
