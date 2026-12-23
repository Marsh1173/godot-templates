extends Node
class_name AppOrchestrator

@onready var lobby_service: LobbyService = $LobbyService

#region boilerplate
var current: Node = null
var _in_game: bool = false

static func get_or_error(node: Node) -> AppOrchestrator:
	var parent = node.get_parent()
	if parent == null:
		assert(false, "Could not find AppOrchestrator")
	if parent is AppOrchestrator:
		return parent
	return get_or_error(parent) # Recursive call

static func get_or_null(node: Node) -> AppOrchestrator:
	var parent = node.get_parent()
	if parent == null:
		return null
	if parent is AppOrchestrator:
		return parent
	return get_or_null(parent) # Recursive call

func _ready() -> void:
	lobby_service.match_started.connect(_on_match_started)
	lobby_service.match_ended.connect(_on_match_ended)
	lobby_service.lobby_left.connect(_on_lobby_left)
	lobby_service.initialize()
	show_landing_page()

func _set_as_current(node: Node) -> void:
	if current != null:
		current.queue_free()
	current = node
	add_child(node, true)
#endregion

const LANDING_PAGE = preload("uid://kf23x7chvg3e")
func show_landing_page() -> void:
	_in_game = false
	var landing_page = LANDING_PAGE.instantiate()
	_set_as_current(landing_page)

const MAIN_MENU = preload("uid://8lj2xemdavw")
func show_main_menu() -> void:
	_in_game = false
	var main_menu = MAIN_MENU.instantiate()
	_set_as_current(main_menu)

# TEMP
const GYM = preload("uid://bn0uskicgq7l0")

const WORLD = preload("uid://dr0mjka3ukg4q")
func show_game() -> void:
	_in_game = true
	var gym = GYM.instantiate()
	_set_as_current(gym)

func show_game_as_host(agent_id_to_peer_id: Dictionary[int, int], agent_id_to_steam_id: Dictionary[int, int], agent_datas: Array[Array]) -> void:
	_in_game = true
	var gym = GYM.instantiate()
	_set_as_current(gym)
	gym.world.ready_with_host_data(agent_id_to_peer_id, agent_id_to_steam_id, agent_datas)

func _on_match_started(payload: MatchSessionPayload) -> void:
	if payload.is_host:
		var agent_id_to_peer_id: Dictionary[int, int] = {}
		var agent_id_to_steam_id: Dictionary[int, int] = {}
		var agent_datas: Array[Array] = []
		var current_agent_id: int = 1
		for member: LobbyMember in payload.members:
			if member.role != LobbyTypes.MemberRole.PLAYER:
				continue
			agent_id_to_steam_id[current_agent_id] = member.steam_id
			agent_id_to_peer_id[current_agent_id] = member.peer_id
			agent_datas.append([current_agent_id, member.persona_name])
			current_agent_id += 1
		show_game_as_host(agent_id_to_peer_id, agent_id_to_steam_id, agent_datas)
	else:
		show_game()

func _on_match_ended() -> void:
	if _in_game:
		show_main_menu()

func _on_lobby_left(_lobby_id: int, _reason: LobbyTypes.LeaveReason) -> void:
	if _in_game:
		show_main_menu()
