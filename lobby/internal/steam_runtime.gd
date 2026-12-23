extends Node

signal initialized()
signal init_failed(reason: String)
signal persona_updated(steam_id: int, display_name: String)
signal avatar_ready(steam_id: int, size: LobbyTypes.AvatarSize, texture: Texture2D)

var is_steam_active: bool = false
var app_id: int = 0
var local_steam_id: int = 0
var local_persona_name: String = ""

var _signals_connected: bool = false
var _persona_cache: Dictionary[int, String] = {}
var _avatar_cache: Dictionary[String, Texture2D] = {}
var _pending_avatar_requests: Dictionary[String, bool] = {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(_delta: float) -> void:
	if is_steam_active:
		Steam.run_callbacks()


func initialize(target_app_id: int) -> bool:
	if is_steam_active:
		return true

	app_id = target_app_id
	OS.set_environment("SteamAppId", str(target_app_id))
	OS.set_environment("SteamGameId", str(target_app_id))

	var init_result: Dictionary = Steam.steamInitEx(false, target_app_id)
	var status: int = int(init_result.get("status", -1))
	if status != Steam.STEAM_API_INIT_RESULT_OK:
		var reason: String = str(init_result.get("verbal", "Unknown Steam init error (code %d)" % status))
		push_warning("SteamRuntime: Steam failed to initialize - %s" % reason)
		init_failed.emit(reason)
		return false

	is_steam_active = true
	local_steam_id = Steam.getSteamID()
	local_persona_name = Steam.getFriendPersonaName(local_steam_id)
	_persona_cache[local_steam_id] = local_persona_name

	if not _signals_connected:
		Steam.persona_state_change.connect(_on_persona_state_change)
		Steam.avatar_loaded.connect(_on_avatar_loaded)
		_signals_connected = true

	initialized.emit()
	return true


func get_persona_name(steam_id: int) -> String:
	if steam_id <= 0 or not is_steam_active:
		return ""
	if _persona_cache.has(steam_id):
		var cached: String = _persona_cache[steam_id]
		if not cached.is_empty():
			return cached
	var fetched: String = Steam.getFriendPersonaName(steam_id)
	_persona_cache[steam_id] = fetched
	return fetched


func request_avatar(steam_id: int, size: LobbyTypes.AvatarSize = LobbyTypes.AvatarSize.SMALL) -> Texture2D:
	if steam_id <= 0 or not is_steam_active:
		return null
	var cache_key: String = _avatar_key(steam_id, size)
	if _avatar_cache.has(cache_key):
		return _avatar_cache[cache_key]
	if _pending_avatar_requests.has(cache_key):
		return null
	_pending_avatar_requests[cache_key] = true
	Steam.getPlayerAvatar(_map_avatar_size(size), steam_id)
	return null


func set_rich_presence(display_token: String, group_id: String = "", group_size: int = 0) -> void:
	if not is_steam_active:
		return
	Steam.setRichPresence("steam_display", display_token)
	if not group_id.is_empty():
		Steam.setRichPresence("steam_player_group", group_id)
		Steam.setRichPresence("steam_player_group_size", str(group_size))
	else:
		Steam.setRichPresence("steam_player_group", "")
		Steam.setRichPresence("steam_player_group_size", "")


func clear_rich_presence() -> void:
	if not is_steam_active:
		return
	Steam.clearRichPresence()


func _on_persona_state_change(steam_id: int, _flags: int) -> void:
	if steam_id <= 0 or not is_steam_active:
		return
	var updated_name: String = Steam.getFriendPersonaName(steam_id)
	if steam_id == local_steam_id:
		local_persona_name = updated_name
	var previous: String = _persona_cache.get(steam_id, "")
	_persona_cache[steam_id] = updated_name
	if updated_name != previous:
		persona_updated.emit(steam_id, updated_name)


func _on_avatar_loaded(user_id: int, image_size: int, buffer: PackedByteArray) -> void:
	if user_id <= 0 or image_size <= 0 or buffer.is_empty():
		return
	if buffer.size() < image_size * image_size * 4:
		return
	var size_enum: LobbyTypes.AvatarSize = _pixel_size_to_avatar_size(image_size)
	var cache_key: String = _avatar_key(user_id, size_enum)
	_pending_avatar_requests.erase(cache_key)

	var image: Image = Image.create_from_data(image_size, image_size, false, Image.FORMAT_RGBA8, buffer)
	if image == null:
		return
	var texture: ImageTexture = ImageTexture.create_from_image(image)
	_avatar_cache[cache_key] = texture
	avatar_ready.emit(user_id, size_enum, texture)


func _avatar_key(steam_id: int, size: LobbyTypes.AvatarSize) -> String:
	return "%d:%d" % [steam_id, size]


func _map_avatar_size(size: LobbyTypes.AvatarSize) -> int:
	match size:
		LobbyTypes.AvatarSize.SMALL:
			return Steam.AVATAR_SMALL
		LobbyTypes.AvatarSize.MEDIUM:
			return Steam.AVATAR_MEDIUM
		LobbyTypes.AvatarSize.LARGE:
			return Steam.AVATAR_LARGE
		_:
			return Steam.AVATAR_SMALL


func _pixel_size_to_avatar_size(pixel_size: int) -> LobbyTypes.AvatarSize:
	if pixel_size <= 32:
		return LobbyTypes.AvatarSize.SMALL
	if pixel_size <= 64:
		return LobbyTypes.AvatarSize.MEDIUM
	return LobbyTypes.AvatarSize.LARGE
