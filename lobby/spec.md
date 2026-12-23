# Steam Lobby & Session Layer — Technical Specification

## 1. Conventions, Environment & Configuration Constants

* **Target Engine:** Godot 4.6, pure GDScript with strict static typing.
* **Steamworks Binding:** GodotSteam 4.20 GDExtension (`Steam` singleton + `SteamMultiplayerPeer`).
* **Transport:** Pure Steam (`SteamMultiplayerPeer` over SDR P2P). No non-Steam transport abstraction.
* **Single Facade, No Autoloads:** `lobby/lobby_service.tscn` is mounted **once** as a persistent child of `AppOrchestrator` (`process_mode = Node.PROCESS_MODE_ALWAYS`). It MUST NOT be added as an autoload and MUST NOT be instantiated twice. `SteamRuntime` and `NetworkSession` are private internal child nodes inside `lobby_service.tscn`.
* **UI Isolation Rule:** Scripts outside `lobby/` MUST NOT call `Steam.*` directly, MUST NOT reference `SteamRuntime` / `NetworkSession` / `LobbySchema`, and MUST NOT declare session-lifecycle `@rpc` methods.
* **Companion Docs:** Consumer quick-start in [README.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/README.md); rationale & pitfalls in [design.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/design.md).

### Global Configuration Constants

| Constant | Default Value | Owner | Purpose |
| :--- | :--- | :--- | :--- |
| `STEAM_APP_ID` | `5245800` | `LobbyService` / `SteamRuntime` | Default Steam App ID passed to `steamInitEx` and env vars. |
| `PROTOCOL_VERSION` | `"1"` | `LobbyService` | Build/protocol compatibility tag written to `proto_ver` and enforced on every search/join. |
| `OPERATION_TIMEOUT_SEC` | `10.0` | `LobbyService` | Hard deadline for `CREATING` and `JOINING` (Steam enter + peer connect). |
| `MIGRATION_TIMEOUT_SEC` | `10.0` | `LobbyService` | Hard deadline for `MIGRATING_HOST` (owner re-host + client `host_gen` reconnect). |
| `SEARCH_TIMEOUT_SEC` | `8.0` | `LobbyService` | Hard deadline for `Steam.requestLobbyList()` response. |
| `JIP_HANDSHAKE_TIMEOUT_SEC` | `8.0` | `LobbyService` | Max wait for JIP handshake completion (on both client and host unadmitted-peer timer). |
| `JIP_REJECT_DISCONNECT_DELAY_SEC` | `0.3` | `LobbyService` | Short flush delay before host calls `disconnect_peer()` after sending `_rpc_reject_jip`. |
| `PING_INTERVAL_SEC` | `1.0` | `NetworkSession` | Interval between unreliable client-to-host RTT pings. |
| `DEFAULT_SEARCH_RESULT_LIMIT` | `50` | `LobbyService` | Default limit passed to `Steam.addRequestLobbyListResultCountFilter`. |
| `MAX_CUSTOM_DATA_KEYS` | `16` | `LobbyService` | Max number of lobby `ext_*` keys allowed. |
| `MAX_METADATA_VALUE_BYTES` | `255` | `LobbyService` | UTF-8 byte ceiling per Steam metadata value (including **combined** member `"ext_json"`). |
| `MAX_KEY_LENGTH_BYTES` | `64` | `LobbyService` | ASCII byte ceiling per unprefixed custom key. |

---

## 2. Domain Data Types

All enums live in `LobbyTypes` (`class_name LobbyTypes extends RefCounted`). All config, snapshot, error, and payload structs extend `RefCounted`.

### 2.1 Enumerations

* **`LobbyState`** (7 states):
  * `IDLE` — No active lobby or network peer.
  * `CREATING` — Waiting for `Steam.createLobby` and initial `NetworkSession.host_lobby`.
  * `JOINING` — Waiting for `Steam.joinLobby`, `NetworkSession.connect_lobby`, and (if `IN_GAME`) JIP handshake.
  * `IN_LOBBY` — Connected in staging lobby; in-lobby host migration is active here.
  * `MIGRATING_HOST` — Lobby owner changed or host P2P dropped during `IN_LOBBY`; peers are re-binding around `host_gen`.
  * `IN_GAME` — Active match session; host disconnect tears down deterministically to `IDLE`.
  * `LEAVING` — Transitional cleanup state draining `NetworkSession.shutdown` and `Steam.leaveLobby`.
* **`LobbyVisibility`**: `PUBLIC = 0`, `PRIVATE = 1` (mapped explicitly to `Steam.LOBBY_TYPE_PUBLIC`, `Steam.LOBBY_TYPE_PRIVATE`).
* **`LobbyPhase`**: `STAGING`, `IN_GAME`.
* **`JipPolicy`**: `LOCKED`, `SPECTATE_ONLY`, `PLAY_OR_SPECTATE`.
* **`MemberRole`**: `PLAYER`, `SPECTATOR`.
* **`MemberConnectionState`**: `LOBBY_ONLY`, `CONNECTING`, `CONNECTED`, `DISCONNECTED`.
* **`LeaveReason`**: `LOCAL_REQUEST`, `HOST_DISCONNECTED`, `KICKED`, `BANNED`, `CONNECTION_LOST`, `MIGRATION_FAILED`, `JIP_REJECTED`, `SHUTDOWN`.
* **`OperationType`**: `CREATE`, `JOIN`, `SEARCH`, `START_MATCH`, `MIGRATE_HOST`, `JIP_HANDSHAKE`, `METADATA`.
* **`SearchDistance`**: `CLOSE`, `DEFAULT`, `FAR`, `WORLDWIDE`.
* **`AvatarSize`**: `SMALL`, `MEDIUM`, `LARGE`.

### 2.2 Value Objects (`RefCounted`)

> **Immutability Contract (MUST):** Every `LobbyInfo` and `LobbyMember` returned by a getter or emitted by a signal MUST be produced via `duplicate_snapshot()`, which creates a new instance **and** duplicates `custom_data` (`custom_data.duplicate()`). Mutating a returned snapshot MUST NOT affect `LobbyService`'s internal cache or dirty-checking.

**`LobbyInfo`** (active or discovered lobby snapshot — internal `host_gen` and `match_epoch` are intentionally **not** exposed):
| Field | Type | Notes |
| :--- | :--- | :--- |
| `lobby_id` | `int` | 64-bit Steam Lobby ID (`> 0`). |
| `owner_steam_id` | `int` | Current Steam lobby owner's 64-bit Steam ID. |
| `name` | `String` | Display name (default `"Lobby"` if missing). |
| `visibility` | `LobbyVisibility` | `PUBLIC` or `PRIVATE`. |
| `phase` | `LobbyPhase` | `STAGING` or `IN_GAME`. |
| `jip_policy` | `JipPolicy` | Admission policy during `IN_GAME`. |
| `protocol_version` | `String` | Value of `proto_ver`. |
| `member_count` | `int` | Total members in Steam lobby (players + spectators). |
| `max_players` | `int` | Maximum `PLAYER` slots allowed. |
| `max_spectators` | `int` | Derived as `max(0, Steam.getLobbyMemberLimit(lobby_id) - max_players)`. |
| `max_members` | `int` (getter) | Computed `max_players + max_spectators` (matches Steam lobby limit). |
| `custom_data` | `Dictionary[String, String]` | Unprefixed lobby metadata originally stored under `ext_*`. |

**`LobbyMember`** (snapshot of one admitted member in the active lobby):
| Field | Type | Notes |
| :--- | :--- | :--- |
| `steam_id` | `int` | 64-bit Steam ID. |
| `peer_id` | `int` | Godot multiplayer peer ID (`1` for host, `0` if not yet connected). |
| `persona_name` | `String` | Cached display name from `SteamRuntime`. |
| `is_owner` | `bool` | `steam_id == current_lobby.owner_steam_id`. |
| `is_local` | `bool` | `steam_id == local_steam_id`. |
| `role` | `MemberRole` | Authoritative role (`PLAYER` or `SPECTATOR`). |
| `is_ready` | `bool` | Ready-up state for the current `match_epoch` (advisory UI state during `STAGING`). |
| `connection_state` | `MemberConnectionState` | Derived from `NetworkSession`. On clients, reliably reflects self & host only (star topology). |
| `custom_data` | `Dictionary[String, String]` | Unprefixed member metadata unpacked from `"ext_json"`. |

**`LobbyCreateConfig`**:
| Field | Type | Default | Constraints |
| :--- | :--- | :--- | :--- |
| `name` | `String` | `""` | Empty defaults to `"<PersonaName>'s Game"`. Truncated to `MAX_METADATA_VALUE_BYTES`. |
| `visibility` | `LobbyVisibility` | `PUBLIC` | `PUBLIC` or `PRIVATE`. |
| `max_players` | `int` | `4` | Clamped/validated to `[1, 250]`. |
| `max_spectators` | `int` | `0` | Clamped/validated to `[0, 249]`; `max_players + max_spectators <= 250`. |
| `jip_policy` | `JipPolicy` | `SPECTATE_ONLY` | Must be valid enum value. |
| `custom_data` | `Dictionary[String, String]` | `{}` | Each key/value validated against Section 3.3. |

**`LobbySearchFilter`**:
| Field | Type | Default | Notes |
| :--- | :--- | :--- | :--- |
| `distance` | `SearchDistance` | `WORLDWIDE` | Applied via `Steam.addRequestLobbyListDistanceFilter`. |
| `include_in_progress` | `bool` | `true` | If `false`, filters `phase == "staging"`. |
| `require_open_slot` | `bool` | `true` | Applies `Steam.addRequestLobbyListFilterSlotsAvailable(1)`. |
| `result_limit` | `int` | `50` | Clamped to `[1, 200]`. |
| `custom_string_filters` | `Dictionary[String, String]` | `{}` | Unprefixed keys mapped to `ext_<key>` equality filters. |

**`MatchSessionPayload`** — Unified payload emitted via `match_started` for **both** normal match start and JIP late-join:
| Field | Type | Notes |
| :--- | :--- | :--- |
| `lobby_info` | `LobbyInfo` | Snapshot at match entry (`phase == IN_GAME`). |
| `members` | `Array[LobbyMember]` | Deep-copied roster sorted ascending by `steam_id` (every member has `peer_id > 0`). |
| `is_host` | `bool` | `true` on peer `1`. |
| `local_role` | `MemberRole` | Local member's authoritative role. |
| `is_jip` | `bool` | `false` on normal match start; `true` when entering via JIP/spectate handshake. |
| `session_metadata` | `Dictionary` | From `start_match(meta)` (normal) or host's `jip_metadata_provider` (JIP). |

### 2.3 `LobbyError` & Steam Error Mapping

`LobbyError` extends `RefCounted` with fields: `code: Code`, `message: String` (always user-displayable), `steam_code: int` (default `0`).

```gdscript
enum Code {
    NONE,
    STEAM_UNAVAILABLE,
    INVALID_STATE,
    INVALID_ARGUMENT,
    PERMISSION_DENIED,
    TIMEOUT,
    NETWORK_FAILED,
    LOBBY_NOT_FOUND,
    LOBBY_FULL,
    ACCESS_DENIED,
    PROTOCOL_MISMATCH,
    JIP_LOCKED,
    JIP_ROLE_NOT_ALLOWED,
    JIP_REJECTED,
    UNKNOWN,
}
```

| Steam Enum Value | `LobbyError.Code` |
| :--- | :--- |
| `Steam.RESULT_OK` / `CHAT_ROOM_ENTER_RESPONSE_SUCCESS` | `NONE` |
| `CHAT_ROOM_ENTER_RESPONSE_DOESNT_EXIST` | `LOBBY_NOT_FOUND` |
| `CHAT_ROOM_ENTER_RESPONSE_FULL` | `LOBBY_FULL` |
| `CHAT_ROOM_ENTER_RESPONSE_NOT_ALLOWED`, `BANNED`, `COMMUNITY_BAN`, `LIMITED`, `MEMBER_BLOCKED_YOU`, `YOU_BLOCKED_MEMBER` | `ACCESS_DENIED` *(with specific human-readable `message` and raw `steam_code`)* |
| `CHAT_ROOM_ENTER_RESPONSE_RATE_LIMIT_EXCEEDED` | `TIMEOUT` *(or `UNKNOWN` with `"Rate limited by Steam"` message and raw `steam_code`)* |
| Any other non-OK `Steam.Result` or enter response | `UNKNOWN` *(preserving raw `steam_code`)* |

---

## 3. Steam Metadata Schema (`LobbySchema` — Internal)

All metadata keys are stable lowercase ASCII strings. Integer enum serialization (`str(enum)`) is forbidden.

### 3.1 Reserved Lobby Data Keys (Owner-Writable Only)

Enumerated along with `ext_*` keys via `Steam.getAllLobbyData(lobby_id)`.

| Key | Format | Default on Missing | Internal / Public | Validation Rules |
| :--- | :--- | :--- | :--- | :--- |
| `proto_ver` | String (e.g. `"1"`) | `""` (mismatch) | Public | Must equal `LobbyService.PROTOCOL_VERSION`. |
| `name` | UTF-8 String | `"Lobby"` | Public | `<= 255` UTF-8 bytes. |
| `visibility` | `"public"` \| `"private"` | `"private"` | Public | Fail-closed to `PRIVATE` if unknown. |
| `phase` | `"staging"` \| `"in_game"` | `"staging"` | Public | Fail-closed to `IN_GAME` if unknown. |
| `jip_policy` | `"locked"` \| `"spectate_only"` \| `"play_or_spectate"` | `"locked"` | Public | Fail-closed to `LOCKED` if unknown. |
| `max_players` | Base-10 integer string | `Steam.getLobbyMemberLimit` | Public | Clamped to `[1, Steam.getLobbyMemberLimit]`. |
| `host_gen` | `"<epoch>:<owner_steam_id>"` | `"1:<owner>"` | **Internal only** | Atomic composite migration token; epoch `int >= 1`, Steam ID `int > 0`. |
| `match_epoch` | Base-10 integer string | `"1"` | **Internal only** | Monotonic integer incremented on `notify_match_ended()`. |

### 3.2 Reserved Member Data Keys (Self-Writable Only)

Steamworks has **no** `getLobbyMemberDataCount()` API, so remote peers read strictly these 3 fixed keys per member:

| Key | Format | Default on Missing | Validation Rules |
| :--- | :--- | :--- | :--- |
| `role` | `"player"` \| `"spectator"` | `"player"` | Ignored by host/peers during `IN_GAME` (host-authoritative). |
| `ready` | `"0"` or `str(match_epoch)` | `"0"` | Member `is_ready` is `true` iff value equals current `match_epoch` string. Ignored during `IN_GAME`. |
| `ext_json` | Compact JSON object string | `"{}"` | Entire serialized JSON string MUST be `<= 255` UTF-8 bytes; non-object / malformed JSON parses as `{}`. |

### 3.3 Custom Metadata Rules & Rate-Limit Hygiene
* **Lobby custom keys:** Caller-provided keys MUST be stored under `"ext_<key>"`. Keys matching a reserved key, starting with `"ext_"`, failing `^[a-z0-9_]{1,64}$`, exceeding `MAX_CUSTOM_DATA_KEYS`, or having UTF-8 values `> 255` bytes are rejected synchronously with `LobbyError.INVALID_ARGUMENT`.
* **Member custom keys:** Stored inside the single `"ext_json"` member key as `{ "<key>": "<value>" }`. Keys must match `^[a-z0-9_]{1,64}$`. If the **combined serialized UTF-8 JSON** exceeds `MAX_METADATA_VALUE_BYTES` (255 bytes), `set_local_custom_data()` rejects synchronously with `LobbyError.INVALID_ARGUMENT`.
* **Dirty-Check Rule:** `LobbyService` caches the last successfully written string for every lobby key and local member key. Identical writes are no-ops and do not invoke `Steam.setLobbyData` / `Steam.setLobbyMemberData`. Cache clears on entering `IDLE`.
* **`lobby_data_update` Handler Contract:**
  * Check `if not bool(success): return` (Steam `success` is a boolean, not `Steam.Result`).
  * Ignore any `lobby_id != current_lobby.lobby_id`.
  * Branch explicitly: if `member_id == lobby_id`, refresh lobby-level metadata; else refresh only `member_id`'s member data.

---

## 4. Finite State Machine & Transition Table

### Ironclad Ordering & Error Invariants
1. **State Before Signals:** `state`, `current_lobby`, and `members` are ALWAYS updated before emitting any signal.
2. **`state_changed` First:** Whenever a transition changes `state`, `state_changed(previous, current)` ALWAYS fires *before* the semantic signal (`lobby_entered`, `lobby_left`, `match_started`, `match_ended`, `host_migration_started`, `host_migration_completed`).
3. **No Initial Replay:** When `lobby_entered` fires, `lobby.members` is already populated; `member_joined` NEVER fires for existing members.
4. **Sync Rejection Contract:** Calling a mutating method when disallowed or with invalid arguments MUST NOT mutate state or call Steam. It emits `operation_failed(op, error)` **synchronously** and returns `false`.

### Transition Table

| Current State | Trigger / Event | Next State | Side Effects | Signals Emitted (in order) |
| :--- | :--- | :--- | :--- | :--- |
| `IDLE` | `create_lobby(cfg)` (valid, Steam active) | `CREATING` | Set `_create_active = true`; start `OPERATION_TIMEOUT_SEC`; call `Steam.createLobby(real_vis, max_players + max_spectators)`. | `state_changed(IDLE, CREATING)` |
| `CREATING` | `lobby_created(OK, id)` | `IN_LOBBY` *(or `LEAVING -> IDLE` on `host_lobby` fail)* | Clear `_create_active`; stop timer; write initial `LobbySchema` keys (`proto_ver`, `name`, `visibility`, `phase="staging"`, `jip_policy`, `max_players`, `host_gen="1:<id>"`, `match_epoch="1"`) & local member data **before** calling `NetworkSession.host_lobby(id)`. If `host_lobby` fails: leave lobby, shutdown, emit `operation_failed(CREATE, NETWORK_FAILED)`. On `OK`: populate snapshot, update Rich Presence. | `state_changed`, `lobby_entered(info)` |
| `CREATING` | `lobby_created(err, _)` or timeout | `IDLE` | Clear `_create_active`; stop timer. *(Late `lobby_created(OK, id)` arriving outside `CREATING` immediately calls `Steam.leaveLobby(id)`.)* | `state_changed`, `operation_failed(CREATE, err)` |
| `IN_LOBBY` | Accompanying `lobby_joined(id, _)` where `id == current_lobby.lobby_id` | `IN_LOBBY` | Ignored (host's own lobby creation echo). | *(none)* |
| `IDLE` | `join_lobby(id, role)` (valid, Steam active) | `JOINING` | Set `_pending_join_lobby_id = id`, `_pending_role = role`, `_awaiting_jip = false`; start `OPERATION_TIMEOUT_SEC`; call `Steam.joinLobby(id)`. | `state_changed(IDLE, JOINING)` |
| `JOINING` | `lobby_joined(id, SUCCESS)` with `id != _pending_join_lobby_id` | `JOINING` | Orphan guard: immediately call `Steam.leaveLobby(id)` and ignore. | *(none)* |
| `JOINING` | `lobby_joined(id, SUCCESS)` & `proto_ver` mismatch | `LEAVING -> IDLE` | Leave lobby; shutdown; clear state. | `state_changed`, `operation_failed(JOIN, PROTOCOL_MISMATCH)` |
| `JOINING` | `lobby_joined(id, SUCCESS)` & `phase == STAGING` | `JOINING` | Write local member data (`role`, `ready="0"`, `ext_json="{}"`); call `NetworkSession.connect_lobby(id)`. If sync return `!= OK`: rollback `LEAVING -> IDLE` with `NETWORK_FAILED`. | *(none)* |
| `JOINING` | `lobby_joined(id, SUCCESS)` & `phase == IN_GAME` & `jip_policy == LOCKED` | `LEAVING -> IDLE` | Leave lobby; clear state. | `state_changed`, `operation_failed(JOIN, JIP_LOCKED)` |
| `JOINING` | `lobby_joined(id, SUCCESS)` & `phase == IN_GAME` & `jip_policy != LOCKED` | `JOINING` | Set `_awaiting_jip = true`; do **not** write Steam `"role"` yet; call `NetworkSession.connect_lobby(id)`. If sync return `!= OK`: rollback `LEAVING -> IDLE` with `NETWORK_FAILED`. | *(none)* |
| `JOINING` | `lobby_joined(id, err)` or timeout | `IDLE` | Clear `_pending_join_lobby_id`; stop timer; if entered, leave lobby & shutdown. *(Late `lobby_joined(SUCCESS)` outside `JOINING` leaves lobby immediately.)* | `state_changed`, `operation_failed(JOIN, err)` |
| `JOINING` | Owner changes (`lobby_chat_update`) or `connection_failed` | `LEAVING -> IDLE` | Abort join (no migration for half-joined peer); leave lobby; shutdown. | `state_changed`, `operation_failed(JOIN, NETWORK_FAILED)` |
| `JOINING` | `connected_to_host` (`!_awaiting_jip`) | `IN_LOBBY` *(or JIP pivot)* | Re-read live `Steam.getLobbyData(id, "phase")`. If still `"staging"`: stop timer, populate snapshot & roster, update Rich Presence. If flipped to `"in_game"`: leave if `LOCKED` (`JIP_LOCKED`), else set `_awaiting_jip = true` and proceed to JIP handshake row below. | `state_changed`, `lobby_entered(info)` |
| `JOINING` | `connected_to_host` (`_awaiting_jip`) | `JOINING` | Restart timer to `JIP_HANDSHAKE_TIMEOUT_SEC`; send `_rpc_request_jip_handshake(_pending_role)` to peer `1`. | *(none)* |
| `JOINING` | `_rpc_accept_jip(role, meta)` | `IN_GAME` | Stop timer; write Steam `"role"` for post-match lobby sync; populate snapshot & roster; update Rich Presence. | `state_changed`, `match_started(payload)` *(`is_jip = true`)* |
| `JOINING` | `_rpc_reject_jip(code, msg)` or JIP timeout | `LEAVING -> IDLE` | Stop timer; leave lobby; shutdown. | `state_changed`, `operation_failed(JIP_HANDSHAKE, err)`, `lobby_left(id, JIP_REJECTED)` |
| `IN_LOBBY` | Owner changed (`lobby_chat_update`), `host_gen` updated with new owner, or `NetworkSession.host_disconnected` | `MIGRATING_HOST` | Set `_migration_target_owner = Steam.getLobbyOwner(id)`; shutdown old peer (suppressed); start `MIGRATION_TIMEOUT_SEC`. Immediately evaluate local/remote owner step below. | `state_changed`, `host_migration_started(prev_owner, new_owner)` |
| `MIGRATING_HOST` | Local peer is `_migration_target_owner` | `IN_LOBBY` *(or `LEAVING -> IDLE` on fail)* | Call `host_lobby(id)`. On `OK`: compute `next_epoch = max(_last_seen_epoch, parsed_epoch) + 1`, write `host_gen = "%d:%d" % [next_epoch, local_steam_id]` (if `false`, fail migration!), re-sync `phase`/`jip_policy`/`setLobbyJoinable`; stop timer. | `state_changed`, `host_migration_completed(new_owner)` |
| `MIGRATING_HOST` | Remote peer is `_migration_target_owner` & `parsed_owner == target` & `host_gen != _last_dialed_host_gen` | `MIGRATING_HOST` | Record `_last_dialed_host_gen = host_gen`; call `NetworkSession.connect_lobby(id)` (rollback on sync error). | *(none)* |
| `MIGRATING_HOST` | `lobby_chat_update` where `getLobbyOwner() != _migration_target_owner` | `MIGRATING_HOST` | Restart timer; update `_migration_target_owner`; re-evaluate local vs. remote owner. *(Same owner is a no-op.)* | `host_migration_started(prev, new_owner)` |
| `MIGRATING_HOST` | `NetworkSession.connected_to_host` | `IN_LOBBY` | Stop timer; refresh member connection states. | `state_changed`, `host_migration_completed(new_owner)` |
| `MIGRATING_HOST` | `MIGRATION_TIMEOUT_SEC` or `connection_failed` | `LEAVING -> IDLE` | Leave lobby; shutdown. | `state_changed`, `operation_failed(MIGRATE_HOST, err)`, `lobby_left(id, MIGRATION_FAILED)` |
| `IN_LOBBY` | Host calls `start_match(meta)` (preconditions met) | `IN_GAME` | Atomic: apply `jip_policy` lock (`setLobbyJoinable` / `refuse_new_connections`), write `phase="in_game"`, broadcast `_rpc_start_match(meta)`, update local state & Rich Presence. | `state_changed`, `match_started(payload)` *(`is_jip = false`)* |
| `IN_LOBBY` | Client receives `_rpc_start_match(meta)` from peer `1` | `IN_GAME` | Update phase to `IN_GAME`, update Rich Presence. | `state_changed`, `match_started(payload)` *(`is_jip = false`)* |
| `IN_GAME` | `NetworkSession.host_disconnected` or owner leaves | `LEAVING -> IDLE` | No migration in game. Leave lobby; shutdown; clear presence. | `state_changed`, `lobby_left(id, HOST_DISCONNECTED)` |
| `IN_GAME` | Host calls `notify_match_ended()` | `IN_LOBBY` | Disconnect any still-unadmitted JIP peers; increment `match_epoch` & write to lobby data; set `phase="staging"`, `setLobbyJoinable(true)`, `refuse_new_connections = false`; write local `ready="0"`; reset all cached `is_ready = false`; broadcast `_rpc_match_ended()`. | `state_changed`, `match_ended()` |
| `IN_GAME` | Client receives `_rpc_match_ended()` from peer `1` | `IN_LOBBY` | Update local `match_epoch`; write local `ready="0"`; reset all cached `is_ready = false`; set phase `STAGING`. | `state_changed`, `match_ended()` |
| Any active state | Local kicked / banned (`lobby_chat_update` / `lobby_kicked`) | `LEAVING -> IDLE` | Leave lobby; shutdown; clear presence. | `state_changed`, `lobby_left(id, KICKED/BANNED)` |
| Any active state | `leave_lobby()` or `NOTIFICATION_WM_CLOSE_REQUEST` / `NOTIFICATION_CRASH` | `LEAVING -> IDLE` | No-op if already `IDLE` or `LEAVING`. Order: `_state = LEAVING` -> suppressed `peer.close()` + `multiplayer_peer = null` -> `Steam.leaveLobby(id)` -> clear caches/timers -> `_state = IDLE`. | `state_changed(LEAVING, IDLE)`, `lobby_left(id, reason)` |

---

## 5. Component Contracts

### 5.1 `LobbyService` (Public Black-Box Facade)

**Properties:**
* `state: LobbyState` (read-only getter)
* `current_lobby: LobbyInfo` (read-only getter; deep copy, `null` when not in a lobby)
* `members: Array[LobbyMember]` (read-only getter; deep copies sorted ascending by `steam_id`)
* `local_member: LobbyMember` (read-only getter; deep copy, `null` when not in a lobby)
* `is_host: bool` (read-only getter)
* `is_steam_active: bool` (read-only getter, proxied from `SteamRuntime`)
* `local_steam_id: int` (read-only getter, proxied from `SteamRuntime`)
* `local_persona_name: String` (read-only getter, proxied from `SteamRuntime`)
* `jip_metadata_provider: Callable` — Optional host callback with signature `func(requester_steam_id: int, assigned_role: MemberRole) -> Dictionary`. Defaults to returning `{}`. Persists across `notify_match_ended()` unless cleared by caller.

**Methods:**
* `initialize(app_id: int = STEAM_APP_ID) -> bool` — Idempotent; connects Steam callbacks via `SteamRuntime`. MUST be called by `AppOrchestrator._ready()` after connecting signals.
* `request_avatar(steam_id: int, size: AvatarSize = SMALL) -> Texture2D` — Returns cached texture or `null` (later firing `avatar_ready`).
* `get_ping_ms() -> float` — Returns `0.0` on host or when disconnected.
* `create_lobby(config: LobbyCreateConfig) -> bool`
* `join_lobby(lobby_id: int, requested_role: MemberRole = MemberRole.PLAYER) -> bool`
* `leave_lobby(reason: LeaveReason = LeaveReason.LOCAL_REQUEST) -> void`
* `search_lobbies(filter: LobbySearchFilter = null) -> bool` — Cancels any in-flight search via `_search_request_id`, starts `SEARCH_TIMEOUT_SEC`.
* `cancel_search() -> void`
* `set_local_ready(ready: bool) -> bool` — `IN_LOBBY` only. Writes `str(match_epoch)` or `"0"`.
* `set_local_role(role: MemberRole) -> bool` — `IN_LOBBY` only. Soft-guards `PLAYER` if `player_count >= max_players` (`LOBBY_FULL`).
* `set_local_custom_data(key: String, value: String) -> bool` — `IN_LOBBY` or `IN_GAME`. Packs into `"ext_json"` (combined UTF-8 JSON `<= 255` bytes).
* `set_lobby_custom_data(key: String, value: String) -> bool` — Owner-only. Writes `"ext_<key>"`.
* `set_lobby_jip_policy(policy: JipPolicy) -> bool` — Owner-only. Syncs `Steam.setLobbyJoinable` and `refuse_new_connections` immediately if `IN_GAME`.
* `set_lobby_visibility(visibility: LobbyVisibility) -> bool` — Owner-only. Calls `Steam.setLobbyType` and updates `"visibility"`.
* `are_all_members_connected() -> bool` — Host-authoritative connectivity check.
* `are_all_players_ready(include_host: bool = false) -> bool` — Advisory UI helper; ignores spectators; checks `>= 1` eligible player and all eligible players have `is_ready == true`.
* `get_member_by_steam_id(steam_id: int) -> LobbyMember`
* `get_member_by_peer_id(peer_id: int) -> LobbyMember`
* `start_match(session_metadata: Dictionary = {}) -> bool` — Owner-only, `IN_LOBBY` only. Requires `are_all_members_connected() == true` and `1 <= player_count <= max_players` (otherwise fails synchronously with `LOBBY_FULL` / `INVALID_STATE`). Does **not** require ready-up.
* `notify_match_ended() -> bool` — Owner-only, `IN_GAME` only.

**Signals (16 total: 3 platform/social + 13 session/lobby):**
* `steam_initialized()`
* `steam_init_failed(reason: String)`
* `avatar_ready(steam_id: int, size: AvatarSize, texture: Texture2D)`
* `state_changed(previous: LobbyState, current: LobbyState)`
* `lobby_entered(lobby_info: LobbyInfo)`
* `lobby_left(lobby_id: int, reason: LeaveReason)`
* `operation_failed(operation: OperationType, error: LobbyError)`
* `search_completed(results: Array[LobbyInfo])`
* `member_joined(member: LobbyMember)`
* `member_updated(member: LobbyMember)`
* `member_left(steam_id: int, reason: LeaveReason)`
* `lobby_info_updated(lobby_info: LobbyInfo)`
* `host_migration_started(previous_owner_steam_id: int, new_owner_steam_id: int)`
* `host_migration_completed(new_owner_steam_id: int)`
* `match_started(payload: MatchSessionPayload)`
* `match_ended()`

### 5.2 Private Internal Components (Not Exposed Outside `lobby/`)

* **`SteamRuntime`** (`LobbyService/SteamRuntime`):
  * Sets `SteamAppId` / `SteamGameId`, calls `Steam.steamInitEx(false, app_id)`, pumps `Steam.run_callbacks()` while active.
  * Caches persona names and `ImageTexture` avatars keyed by `(steam_id, AvatarSize)`; solely owns `Steam.persona_state_change` and `Steam.avatar_loaded` connections.
  * Internal Rich Presence updater called by `LobbyService` on state transitions (`steam_display`, `steam_player_group`, `steam_player_group_size`).
* **`NetworkSession`** (`LobbyService/NetworkSession`):
  * Owns `SteamMultiplayerPeer` (`host_lobby`, `connect_lobby`, `shutdown`, `set_refuse_new_connections`, `disconnect_peer`).
  * `shutdown()` sets `_is_shutting_down = true`, calls `peer.close()` **before** `multiplayer.multiplayer_peer = null`, resets ping state, clears caches.
  * Maintains `_peer_to_steam: Dictionary[int, int]` and `_steam_to_peer: Dictionary[int, int]` populated on `peer_connected` / `connected_to_host` and read *before* eviction when emitting `peer_disconnected(peer_id: int, steam_id: int)`.
  * `_ping_server` RPC enforces `if not multiplayer.is_server(): return`.

---

## 6. Wire / RPC Protocols (Owned by `LobbyService`)

All session RPCs live on `LobbyService` (fixed path under `AppOrchestrator`) and use `"reliable"`.

### 6.1 Match Start & Match End
* `@rpc("authority", "call_remote", "reliable") func _rpc_start_match(session_metadata: Dictionary) -> void`
  * Ignored on client if `state != IN_LOBBY` or sender is not peer `1`.
* `@rpc("authority", "call_remote", "reliable") func _rpc_match_ended() -> void`
  * Ignored on client if `state != IN_GAME` or sender is not peer `1`.

### 6.2 JIP / Spectate Admission Handshake
* **Client -> Host:** `@rpc("any_peer", "call_remote", "reliable") func _rpc_request_jip_handshake(requested_role: int) -> void`
  * **Host Validation Rules (strictly on peer `1`):**
    1. `if not multiplayer.is_server(): return`
    2. Derive `steam_id = network_session.get_steam_id_for_peer_id(multiplayer.get_remote_sender_id())`. Reject with `ACCESS_DENIED` if `0`.
    3. Require `state == IN_GAME` (else reject `INVALID_STATE`).
    4. Require `requested_role` is valid `MemberRole` (else reject `INVALID_ARGUMENT`).
    5. Check `jip_policy`: `LOCKED` -> `JIP_LOCKED`; `SPECTATE_ONLY` + `PLAYER` -> `JIP_ROLE_NOT_ALLOWED`; `PLAY_OR_SPECTATE` + `PLAYER` when `player_count >= max_players` -> `LOBBY_FULL`.
    6. **Accept:** Remove from `_unadmitted_jip_peers`, call `jip_metadata_provider` (default `{}`), send `_rpc_accept_jip.rpc_id(peer_id, requested_role, meta)`, broadcast `_rpc_peer_jip_admitted.rpc(steam_id, peer_id, requested_role)`, insert member into `_members` (even if `lobby_chat_update` hasn't arrived yet), emit `member_joined(member)`.
    7. **Reject:** Send `_rpc_reject_jip.rpc_id(peer_id, error_code, message)`, schedule `network_session.disconnect_peer(peer_id)` after `JIP_REJECT_DISCONNECT_DELAY_SEC`.
* **Host -> Joining Client:**
  * `@rpc("authority", "call_remote", "reliable") func _rpc_accept_jip(assigned_role: int, session_metadata: Dictionary) -> void`
  * `@rpc("authority", "call_remote", "reliable") func _rpc_reject_jip(error_code: int, message: String) -> void`
* **Host -> Existing Clients:**
  * `@rpc("authority", "call_remote", "reliable") func _rpc_peer_jip_admitted(steam_id: int, peer_id: int, assigned_role: int) -> void`
  * Inserts the admitted peer into `_members` (or reconciles if Steam already listed it) and emits `member_joined(member)`.
* **Unadmitted-Peer Hygiene:**
  * On `peer_connected` during `IN_GAME`, host records `peer_id` in `_unadmitted_jip_peers` with a `JIP_HANDSHAKE_TIMEOUT_SEC` deadline.
  * If timeout expires before handshake, host calls `disconnect_peer(peer_id)`.
  * If an unadmitted peer disconnects or leaves via `lobby_chat_update`, host purges `_unadmitted_jip_peers` and suppresses `member_left`.

---

## 7. Discovery Algorithm (`search_lobbies`)

1. If `!is_steam_active`, emit `operation_failed(SEARCH, STEAM_UNAVAILABLE)` synchronously and return `false`.
2. Increment `_search_request_id` (`int`), capture `req_id = _search_request_id`, restart `SEARCH_TIMEOUT_SEC`.
3. Re-apply all filters immediately before `Steam.requestLobbyList()` (Steam clears filters after every call):
   * `Steam.addRequestLobbyListDistanceFilter(mapped_distance)`
   * `Steam.addRequestLobbyListStringFilter("proto_ver", PROTOCOL_VERSION, Steam.LOBBY_COMPARISON_EQUAL)`
   * If `!filter.include_in_progress`: `Steam.addRequestLobbyListStringFilter("phase", "staging", Steam.LOBBY_COMPARISON_EQUAL)`
   * If `filter.require_open_slot`: `Steam.addRequestLobbyListFilterSlotsAvailable(1)`
   * `Steam.addRequestLobbyListResultCountFilter(clamp(filter.result_limit, 1, 200))`
   * For each validated `(k, v)` in `filter.custom_string_filters`: `Steam.addRequestLobbyListStringFilter("ext_" + k, v, Steam.LOBBY_COMPARISON_EQUAL)`
4. On `Steam.lobby_match_list(lobby_ids)`:
   * If `req_id != _search_request_id`, discard.
   * Stop `SEARCH_TIMEOUT_SEC`.
   * Parse each lobby ID into a deep-copied `LobbyInfo` (reading `ext_*` via `Steam.getAllLobbyData(lobby_id)`). Drop candidates with mismatched `proto_ver`, `PRIVATE` visibility, or `phase == IN_GAME and jip_policy == LOCKED` (when `include_in_progress == true`).
   * Sort: `STAGING` before `IN_GAME`, then descending `member_count`.
   * Emit `search_completed(results)`.
5. On `SEARCH_TIMEOUT_SEC`: increment `_search_request_id` and emit `operation_failed(SEARCH, TIMEOUT)`.

---

## 8. Edge-Case & Verification Matrix

| # | Scenario | Expected Behavior |
| :--- | :--- | :--- |
| 1 | Parent `_ready()` init order | `AppOrchestrator` connects `steam_initialized` / `steam_init_failed` then calls `lobby.initialize()`; zero missed signals. |
| 2 | Happy path: Create -> Search -> Join -> Ready -> Start | Real `PUBLIC` lobby created; `lobby_entered` sees populated `members`; `member_joined` does not replay initial members; `match_started` (`is_jip = false`) fires on all peers. |
| 3 | Sync rejection / double-click | Second `create_lobby` / `join_lobby` emits `operation_failed(op, INVALID_STATE)` synchronously and returns `false`. |
| 4 | Late `lobby_created` / `lobby_joined` after timeout | Unexpected `OK`/`SUCCESS` immediately calls `Steam.leaveLobby(id)`; client never stays orphaned in a Steam lobby. |
| 5 | `host_lobby` fails after `createLobby` OK | Rollback leaves lobby, shuts down peer, emits `operation_failed(CREATE, NETWORK_FAILED)`, returns to `IDLE`. |
| 6 | In-lobby host disconnect (`lobby_chat_update` or `host_disconnected` first) | Enters `MIGRATING_HOST`, closes old peer safely, new owner hosts & writes atomic `host_gen = "<epoch>:<id>"`, clients dial once per new token. |
| 7 | Cascading owner drop (A -> B -> D) | D writing `"2:D"` after client already saw `"2:B"` still triggers reconnect (no epoch deadlock). |
| 8 | `host_gen` `lobby_data_update` beats `lobby_chat_update` | Client enters `MIGRATING_HOST`, dials immediately, and delayed `lobby_chat_update` for the same owner is a no-op. |
| 9 | In-game host disconnect | No migration; tears down `LEAVING -> IDLE` and emits `lobby_left(id, HOST_DISCONNECTED)`. |
| 10 | `max_players` race in `IN_LOBBY` | Two clients switching to `PLAYER` past cap causes `start_match()` to fail synchronously with `LOBBY_FULL`. |
| 11 | `notify_match_ended()` stale ready flags | Bumping internal `match_epoch` immediately marks all members `is_ready = false` even before remote clients clear Steam data. |
| 12 | JIP Spectator on full `max_players` match | Succeeds when `max_spectators > 0`; Steam limit is `max_players + max_spectators`. |
| 13 | JIP rejected or silent peer | Hidden from `members`/`member_joined`/`member_left`; host calls `disconnect_peer()` after flush (reject) or `JIP_HANDSHAKE_TIMEOUT_SEC` (silent). |
| 14 | Client joins `phase == STAGING` that flips to `IN_GAME` mid-connect | Client re-reads live `"phase"` on `connected_to_host`; pivots to JIP handshake (or leaves with `JIP_LOCKED`). |
| 15 | Spoofed SteamID / role overwrite in `IN_GAME` | Host resolves identity from `_peer_to_steam` cache and ignores Steam `"role"`/`"ready"` updates in `IN_GAME`. |
| 16 | `peer_disconnected` SteamID resolution | Cached `_peer_to_steam` resolves `steam_id` cleanly even after `SteamMultiplayerPeer` evicts the peer. |
| 17 | Member `custom_data` > 255 UTF-8 bytes | Rejected synchronously by `set_local_custom_data()` with `INVALID_ARGUMENT` before calling Steam. |
| 18 | Stalled / cancelled `search_lobbies` | `SEARCH_TIMEOUT_SEC` fires `operation_failed(SEARCH, TIMEOUT)`; late `lobby_match_list` discarded by `_search_request_id`. |
| 19 | Snapshot mutation safety | Mutating `member.custom_data["x"] = "y"` does not alter `LobbyService` internal cache or dirty-checking. |
| 20 | App close / crash (`NOTIFICATION_WM_CLOSE_REQUEST`) | Synchronous `peer.close()`, `multiplayer_peer = null`, and `Steam.leaveLobby()`. |
| 21 | Steam closed / offline at launch | `is_steam_active == false`; `steam_init_failed` fires; all network calls fail synchronously with `STEAM_UNAVAILABLE`. |
