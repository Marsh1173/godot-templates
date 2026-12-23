extends Control
class_name CreateGame

@onready var create_button: Button = $CenterContainer/VBoxContainer/ActionButtons/CreateButton
@onready var back_button: Button = $CenterContainer/VBoxContainer/ActionButtons/BackButton
@onready var visibility_menu: OptionButton = $CenterContainer/VBoxContainer/HBoxContainer2/VisibilityMenu
@onready var max_players_input: SpinBox = $CenterContainer/VBoxContainer/HBoxContainer/MaxPlayersInput

var lobby_service: LobbyService

func _ready() -> void:
	set_not_loading()

	lobby_service = AppOrchestrator.get_or_error(self).lobby_service
	lobby_service.lobby_entered.connect(_on_lobby_entered)
	lobby_service.operation_failed.connect(_on_operation_failed)

func set_loading() -> void:
	create_button.disabled = true
	back_button.disabled = true
	visibility_menu.disabled = true
	max_players_input.editable = false

	create_button.text = "Creating..."

func set_not_loading() -> void:
	create_button.disabled = false
	back_button.disabled = false
	visibility_menu.disabled = false
	max_players_input.editable = true

	create_button.text = "Create"

func _on_lobby_entered(_info: LobbyInfo) -> void:
	set_not_loading()

func _on_operation_failed(operation: LobbyTypes.OperationType, error: LobbyError) -> void:
	if operation == LobbyTypes.OperationType.CREATE:
		set_not_loading()
		printerr("CreateGame: %s" % error.message)

func _on_create_button_pressed() -> void:
	var config := LobbyCreateConfig.new()
	config.max_players = int(floor(max_players_input.value))
	config.visibility = visibility_menu.get_selected_id() as LobbyTypes.LobbyVisibility

	if lobby_service.create_lobby(config):
		set_loading()
