# Steam Lobby & Session Layer — Consumer Integration Guide

This folder contains a **black-box, headless Steam lobby and session layer** for **Godot 4.6 + GodotSteam 4.20 GDExtension**. Your UI screens and gameplay code talk to **one scene node (`LobbyService`)** using typed snapshots and semantic signals—never raw `Steam.*` calls, never session `@rpc` methods, and **strictly no autoloads**.

* For *why* it is built this way and Steamworks pitfalls: [design.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/design.md)
* For exact types, FSM transitions, RPC protocols, and test cases: [spec.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/spec.md)

---

## 1. What You Touch vs. What You Ignore

| Status | Symbol / File | Notes |
| :--- | :--- | :--- |
| **Public (Use)** | `lobby/lobby_service.tscn` (`LobbyService`) | Single entry point mounted under `AppOrchestrator`. |
| **Public (Use)** | `LobbyTypes` | Enums (`LobbyState`, `LobbyVisibility`, `JipPolicy`, `MemberRole`, `MemberConnectionState`, `LeaveReason`, `OperationType`, `SearchDistance`, `AvatarSize`). |
| **Public (Use)** | `LobbyInfo`, `LobbyMember`, `LobbyCreateConfig`, `LobbySearchFilter`, `LobbyError`, `MatchSessionPayload` | Typed `RefCounted` configs, snapshots, errors, and match handoff payloads. |
| **Internal (Ignore)** | `SteamRuntime`, `NetworkSession`, `LobbySchema` | Private children/helpers owned inside `lobby_service.tscn`. Never reference or call directly. |

---

## 2. Scene-Tree Setup (NO Autoloads)

Mount `lobby/lobby_service.tscn` **once** as a persistent child of `AppOrchestrator` (never add it to Project Autoloads, and never instantiate it more than once):

```text
AppOrchestrator
├── LobbyService (lobby/lobby_service.tscn)   # persistent, PROCESS_MODE_ALWAYS
│   ├── SteamRuntime                          # PRIVATE internal child
│   └── NetworkSession                        # PRIVATE internal child
└── <CurrentScreen>                           # LandingPage / MainMenu / World (swapped)
```

> [!IMPORTANT]
> `LobbyService` does **not** auto-initialize Steam in `_ready()` because Godot runs child `_ready()` before parent `_ready()`. `AppOrchestrator._ready()` must connect `steam_initialized` / `steam_init_failed` first, then call `lobby_service.initialize()`.

---

## 3. Who Listens to What (Signal & Method Cheat Sheet)

| Consumer | Methods Called | Signals Connected |
| :--- | :--- | :--- |
| **`AppOrchestrator`** | `initialize()`, `leave_lobby()` | `steam_initialized`, `steam_init_failed`, `lobby_entered`, `lobby_left`, `match_started`, `match_ended` |
| **`CreateGame`** | `create_lobby(cfg)` | `lobby_entered`, `operation_failed` |
| **`SearchLobbies`** | `search_lobbies(filter)`, `cancel_search()`, `join_lobby(id, role)` | `search_completed`, `lobby_entered`, `operation_failed` |
| **`Lobby` Screen** | `set_local_ready(bool)`, `set_local_role(role)`, `set_local_custom_data(k, v)`, `set_lobby_jip_policy(p)`, `set_lobby_visibility(v)`, `set_lobby_custom_data(k, v)`, `are_all_members_connected()`, `are_all_players_ready()`, `start_match(meta)`, `leave_lobby()` | `member_joined`, `member_updated`, `member_left`, `lobby_info_updated`, `host_migration_started`, `host_migration_completed`, `operation_failed` |
| **`PlayerEntry`** | `request_avatar(steam_id, size)`, `get_ping_ms()` | `avatar_ready` |
| **`World` (In-Game)** | `jip_metadata_provider` (host), `notify_match_ended()` (host), `get_ping_ms()`, `leave_lobby()` | `member_joined` (late JIP admitted), `member_left` (disconnect), `member_updated` |

---

## 4. Minimal Integration Recipes

### `AppOrchestrator` (Bootstrap & Screen Transitions)
```gdscript
@onready var lobby: LobbyService = $LobbyService

func _ready() -> void:
	lobby.steam_initialized.connect(_on_steam_ready)
	lobby.steam_init_failed.connect(_on_steam_failed)
	lobby.lobby_entered.connect(_on_lobby_entered)
	lobby.lobby_left.connect(_on_lobby_left)
	lobby.match_started.connect(_on_match_started)
	lobby.match_ended.connect(_on_match_ended)
	lobby.initialize()

func _on_match_started(payload: MatchSessionPayload) -> void:
	# Unified path for normal match start AND JIP / Spectate (check payload.is_jip).
	# Every member in payload.members is connected with a valid peer_id > 0.
	show_world(payload)

func _on_match_ended() -> void:
	# Both host and clients return to IN_LOBBY together.
	show_lobby(lobby.current_lobby)

func _on_lobby_left(_lobby_id: int, reason: LobbyTypes.LeaveReason) -> void:
	# Covers voluntary leave, kick/ban, migration failure, and in-game host disconnect.
	show_main_menu(reason)
```

### `CreateGame`
```gdscript
func _on_create_pressed() -> void:
	var cfg := LobbyCreateConfig.new()
	cfg.name = "%s's Game" % lobby.local_persona_name
	cfg.visibility = LobbyTypes.LobbyVisibility.PUBLIC
	cfg.max_players = 4
	cfg.max_spectators = 2
	cfg.jip_policy = LobbyTypes.JipPolicy.SPECTATE_ONLY

	# Returns true iff the request is now in-flight; sync failures already emitted operation_failed.
	if lobby.create_lobby(cfg):
		_set_loading(true)

func _on_operation_failed(op: LobbyTypes.OperationType, error: LobbyError) -> void:
	if op == LobbyTypes.OperationType.CREATE:
		_set_loading(false)
		_show_error(error.message)
```

### `SearchLobbies`
```gdscript
func _refresh() -> void:
	var filter := LobbySearchFilter.new()
	filter.include_in_progress = true
	filter.require_open_slot = true
	lobby.search_lobbies(filter)

func _on_search_completed(results: Array[LobbyInfo]) -> void:
	_render_rows(results)

func _on_row_clicked(info: LobbyInfo) -> void:
	var role := (
		LobbyTypes.MemberRole.SPECTATOR
		if info.phase == LobbyTypes.LobbyPhase.IN_GAME
		else LobbyTypes.MemberRole.PLAYER
	)
	if lobby.join_lobby(info.lobby_id, role):
		_set_joining(true)

func _on_operation_failed(op: LobbyTypes.OperationType, error: LobbyError) -> void:
	if op == LobbyTypes.OperationType.SEARCH or op == LobbyTypes.OperationType.JOIN:
		_set_joining(false)
		_show_error(error.message)
```

### `Lobby` Screen
```gdscript
func _ready() -> void:
	lobby.member_joined.connect(_add_member_row)
	lobby.member_updated.connect(_update_member_row)
	lobby.member_left.connect(_remove_member_row)
	lobby.lobby_info_updated.connect(_refresh_header)
	lobby.host_migration_started.connect(_on_migration_started)
	lobby.host_migration_completed.connect(_on_migration_completed)

	# Initial roster is ALREADY populated when lobby_entered fires.
	# member_joined will NEVER replay these existing members.
	for member in lobby.members:
		_add_member_row(member)
	_refresh_start_button()

func _on_migration_started(_prev_owner_id: int, _new_owner_id: int) -> void:
	start_button.disabled = true
	status_label.text = "Migrating host..."

func _on_migration_completed(_new_owner_id: int) -> void:
	status_label.text = ""
	_refresh_start_button()

func _on_start_pressed() -> void:
	lobby.start_match({ "seed": randi() })
```

### `World` (Host JIP & Match End)
```gdscript
func setup_from_payload(lobby_service: LobbyService, payload: MatchSessionPayload) -> void:
	lobby = lobby_service
	if payload.is_host:
		lobby.jip_metadata_provider = _build_jip_snapshot
	lobby.member_joined.connect(_on_jip_member_joined)
	lobby.member_left.connect(_on_member_left)

func _build_jip_snapshot(_steam_id: int, _role: LobbyTypes.MemberRole) -> Dictionary:
	return { "map_seed": current_seed, "elapsed_sec": elapsed_sec }

func _on_jip_member_joined(member: LobbyMember) -> void:
	# Only fires AFTER host admission succeeded; rejected peers never appear here.
	if member.role == LobbyTypes.MemberRole.SPECTATOR:
		attach_spectator(member)
	else:
		spawn_player(member)
```

---

## 5. Ironclad Guarantees & Gotchas

1. **One Error Funnel:** Async commands (`create_lobby`, `join_lobby`, `search_lobbies`, `start_match`, etc.) return `bool`. On synchronous rejection, `operation_failed(op, error)` fires **synchronously before returning `false`**. Pattern: `if lobby.create_lobby(cfg): _set_loading(true)` — never disable UI *before* checking the return value.
2. **State Before Signals:** `state`, `current_lobby`, and `members` are always updated **before** any signal fires. `state_changed(prev, curr)` **always** fires before the semantic signal (`lobby_entered`, `lobby_left`, `match_started`, `match_ended`).
3. **No Duplicate Roster Rows:** When `lobby_entered` fires, `lobby.members` already contains every current member. `member_joined` only fires for subsequent joins (and in `IN_GAME`, only after JIP admission succeeds).
4. **No Anonymous Lambdas on UI Nodes:** `LobbyService` outlives swapped UI screens (`queue_free()`). Always connect named methods (auto-disconnected on free) or disconnect explicitly in `_exit_tree()`.
5. **`match_started` != All Clients Loaded `World`:** `match_started` guarantees transport connectivity (`peer_id > 0` for all members), **not** that clients have finished instantiating `World`. Gameplay scene-readiness sync belongs inside `World`.
6. **Ready-Up Is Advisory:** `set_local_ready()` and `are_all_players_ready(include_host)` exist for UI convenience; `start_match()` does **not** force players to be ready—only checks `are_all_members_connected()` and `1 <= player_count <= max_players`.
7. **Member Custom Data Shares a 255-Byte Budget:** All keys written via `set_local_custom_data()` are packed into a single `"ext_json"` Steam member data key (combined UTF-8 JSON size `<= 255` bytes).
8. **Snapshots Are Safe Copies:** Reading `current_lobby` or `members` returns deep-copied snapshots (including `custom_data`); mutating them will never corrupt internal state.
9. **Client-Side Peer Connectivity:** In Steam's star topology, `are_all_members_connected()` is host-authoritative. On clients, `LobbyMember.connection_state` reliably tracks self and host.

---

## 6. Deferred to v2

Intentionally excluded from v1 to keep the core contract small and testable:
* Steam Overlay invites (`Steam.join_requested`, cold-boot `+connect_lobby <id>`, `open_invite_dialog`, `leave_and_join`).
* `FRIENDS_ONLY` visibility and friend-lobby discovery hydration (`getFriendGamePlayed()` + `requestLobbyData()`).
