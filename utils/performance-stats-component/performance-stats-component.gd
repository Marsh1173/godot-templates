extends Control
class_name PerformanceStatsComponent

@onready var fps_label: Label = $FpsLabel
@onready var ping_label: Label = $PingLabel

const update_interval: float = 1.0
var update_countdown: float = 0.0
var lobby_service: LobbyService = null

func _ready() -> void:
	var orch: AppOrchestrator = AppOrchestrator.get_or_null(self)
	if orch != null:
		lobby_service = orch.lobby_service

func _process(delta: float) -> void:
	update_countdown -= delta

	if update_countdown <= 0.0:
		update_countdown += update_interval

		var fps: float = Engine.get_frames_per_second()
		fps_label.text = "FPS: " + str(int(fps)) # Trim leading .0

		if lobby_service != null and lobby_service.state == LobbyTypes.LobbyState.IN_GAME and not lobby_service.is_host:
			ping_label.text = "Ping: " + str(int(lobby_service.get_ping_ms())) + "ms"
		else:
			ping_label.text = ""
