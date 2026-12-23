class_name LobbyTypes
extends RefCounted

enum LobbyState {
	IDLE,
	CREATING,
	JOINING,
	IN_LOBBY,
	MIGRATING_HOST,
	IN_GAME,
	LEAVING,
}

enum LobbyVisibility {
	PUBLIC = 0,
	PRIVATE = 1,
}

enum LobbyPhase {
	STAGING,
	IN_GAME,
}

enum JipPolicy {
	LOCKED,
	SPECTATE_ONLY,
	PLAY_OR_SPECTATE,
}

enum MemberRole {
	PLAYER,
	SPECTATOR,
}

enum MemberConnectionState {
	LOBBY_ONLY,
	CONNECTING,
	CONNECTED,
	DISCONNECTED,
}

enum LeaveReason {
	LOCAL_REQUEST,
	HOST_DISCONNECTED,
	KICKED,
	BANNED,
	CONNECTION_LOST,
	MIGRATION_FAILED,
	JIP_REJECTED,
	SHUTDOWN,
}

enum OperationType {
	CREATE,
	JOIN,
	SEARCH,
	START_MATCH,
	MIGRATE_HOST,
	JIP_HANDSHAKE,
	METADATA,
}

enum SearchDistance {
	CLOSE,
	DEFAULT,
	FAR,
	WORLDWIDE,
}

enum AvatarSize {
	SMALL,
	MEDIUM,
	LARGE,
}
