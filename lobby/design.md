# Steam Lobby & Session Layer — Design Document

## 1. Overview & Goals

This document defines the architecture for a headless, deterministic Steam lobby, matchmaking discovery, and session lifecycle layer built on **Godot 4.6** and **GodotSteam 4.20 GDExtension** (`Steam` singleton + `SteamMultiplayerPeer`). It sits underneath all UI screens (`main-menu/*`) and orchestrates the handoff into active gameplay (`AppOrchestrator` / `World`).

* **Consumer Quick-Start Guide:** [README.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/README.md)
* **Technical Contract & FSM Spec:** [spec.md](file:///home/nate/Documents/Godot%20projects%20fr/game-templates/lobby/spec.md)

### Primary Goals
* **Black-Box Single-Facade Interface:** Consumers mount one scene (`lobby/lobby_service.tscn`) and interact exclusively with `LobbyService` and typed `RefCounted` value objects. Zero `Steam.*` calls, zero session `@rpc` methods, and zero references to internal helper nodes leak into UI or gameplay code.
* **Strictly No Autoloads:** `LobbyService` is a persistent scene-tree node owned by `AppOrchestrator` (`process_mode = PROCESS_MODE_ALWAYS`), matching repository conventions. It must never be registered as an autoload or instantiated twice.
* **Explicit State Machine with Timeouts & Rollback:** Every async operation (`create`, `join`, `search`, `migrate`, `jip_handshake`) runs inside a 7-state FSM with hard deadlines, orphan-lobby cleanup, and atomic rollback on failure.
* **Real Steam Visibility & Clean Discovery (v1):** Lobbies use native `LOBBY_TYPE_PUBLIC` and `LOBBY_TYPE_PRIVATE` (no fake client-side privacy filtering). Discovery is a single filtered `Steam.requestLobbyList()` pipeline with protocol-version gating and request-ID staleness protection.
* **Clean In-Lobby Host Migration:** When the lobby owner disconnects during `IN_LOBBY`, peers coordinate through `MIGRATING_HOST` using an atomic composite `host_gen = "<epoch>:<owner_steam_id>"` key so clients never dial an unready owner and cascading owner drops cannot collide.
* **First-Class Join-in-Progress (JIP) & Spectating:** Late joiners enter the Steam lobby, connect via `SteamMultiplayerPeer`, and complete an authoritative host RPC handshake governed by `JipPolicy` (`LOCKED`, `SPECTATE_ONLY`, `PLAY_OR_SPECTATE`) before becoming visible in `members` or entering `IN_GAME`.

### Explicit Non-Goals (v1)
* **Non-Steam Transports:** Pure Steam + GodotSteam. No `ENetMultiplayerPeer` / WebRTC / transport abstraction layer.
* **In-Game Host Migration:** If the host disconnects during `IN_GAME`, the session deterministically tears down to `IDLE` with `LeaveReason.HOST_DISCONNECTED`.
* **Steam Invites & `FRIENDS_ONLY` Discovery:** Deferred cleanly to v2 (see Section 6).
* **Gameplay State Replication:** Once `match_started` fires, scene readiness, spawning, and world replication belong to `World`.
* **Voice & Text Chat UI:** Lobby chat, moderation UI, and password-protected lobbies are out of scope for v1.

---

## 2. Layered Architecture (Single Scene Facade)

Consumers mount **one scene**: `lobby/lobby_service.tscn`. Internally, `LobbyService` encapsulates `SteamRuntime` and `NetworkSession` as **private child nodes** so nothing outside `lobby/` can touch Steamworks or corrupt the peer state:

```text
┌──────────────────────────────────────────────────────────────────────┐
│                   UI / Presentation & AppOrchestrator                │
│  (main-menu/*, World, HUD)                                           │
│  • Mounts ONE node: lobby/lobby_service.tscn                         │
│  • Consumes deep-copied snapshots, LobbyError, Texture2D avatars     │
│  • Zero direct Steam.* calls, zero @rpc annotations                  │
└──────────────────────────────────┬───────────────────────────────────┘
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│  LobbyService (Public Facade — root of lobby_service.tscn)           │
│  • Explicit 7-state FSM (IDLE, CREATING, JOINING, IN_LOBBY,          │
│    MIGRATING_HOST, IN_GAME, LEAVING)                                 │
│  • Canonical snapshot: LobbyInfo + LobbyMember roster (deep-copied)  │
│  • Public requestLobbyList() discovery + SEARCH_TIMEOUT_SEC          │
│  • LobbySchema dirty-checked metadata wrapper (ext_* & ext_json)     │
│  • In-lobby host migration coordinator (host_gen handshake)          │
│  • Match-start RPCs & authoritative JIP/spectate admission RPCs      │
│  • Automatic Rich Presence updates on state transitions              │
│  • Proxies minimal read-only Steam/ping APIs to consumers            │
├─────────────────────────────────┬────────────────────────────────────┤
│  SteamRuntime (PRIVATE child)   │  NetworkSession (PRIVATE child)    │
│  • Explicit steamInitEx()       │  • SteamMultiplayerPeer lifecycle  │
│  • Steam.run_callbacks() pump   │  • host_lobby / connect_lobby      │
│  • Local identity & App ID      │  • peer.close() before nulling     │
│  • Persona & Avatar cache       │  • Cached peer_id <-> steam_id map │
│  • Rich Presence writer         │  • refuse_new_connections / kick   │
│                                 │  • Unreliable RTT ping/pong        │
└─────────────────────────────────┴────────────────────────────────────┘
                                   │
                                   ▼
┌──────────────────────────────────────────────────────────────────────┐
│          GodotSteam 4.20 GDExtension (Steam / Peer API)              │
│     Steamworks ISteamMatchmaking, ISteamFriends, SDR Relay P2P       │
└──────────────────────────────────────────────────────────────────────┘
```

### Why a Single Facade?
1. **Black-Box Safety:** Exposing `NetworkSession.host_lobby()` or `shutdown()` to callers lets a stray call silently desync `LobbyService`'s FSM. Making `SteamRuntime` and `NetworkSession` private children enforces invariants structurally.
2. **Deterministic `@rpc` Node Paths:** Baking `NetworkSession` and `LobbyService` inside `lobby_service.tscn` under `AppOrchestrator` guarantees identical `NodePath`s and default `multiplayer_authority == 1` on every peer.
3. **Zero Wiring Ceremony:** `AppOrchestrator` instances one scene (`lobby_service.tscn`) instead of wiring three sibling nodes and `@export` dependencies.
4. **No Autoloads:** `AppOrchestrator` explicitly owns `LobbyService`, connects signals first, and calls `lobby_service.initialize()`—avoiding both global autoload coupling and Godot's child-before-parent `_ready()` signal race.

---

## 3. Key Design Decisions & Rationale

### Single Source of Truth + Diffed Semantic Signals
Steamworks' `lobby_data_update` fires for lobby metadata, member metadata, and unrelated lobbies. Forwarding it raw to UI causes full list rebuilds, flicker, and stale-node crashes.

`LobbyService` acts as a stateful reducer:
* `success` is treated as a Steam boolean (`if not bool(success): return`), not a `Steam.Result` enum.
* Updates where `lobby_id != current_lobby.lobby_id` are ignored cleanly.
* Updates branch explicitly on `member_id == lobby_id` (lobby-level data) vs. `member_id != lobby_id` (member-level data), rebuild only the affected snapshot, diff it against the cached copy, and emit targeted signals (`lobby_info_updated` or `member_updated`).
* Every public getter and signal payload returns **deep-copied snapshots** (including `custom_data.duplicate()`) so consumer mutations can never corrupt internal state or break dirty-checking.
* Ironclad ordering: internal state is always mutated before any signal fires, `state_changed(prev, curr)` always fires before the corresponding semantic signal, and `member_joined` never replays existing members on `lobby_entered`.

### Real Steam Visibility & Simple `PUBLIC`-Only Discovery (v1)
Creating every lobby as `LOBBY_TYPE_PUBLIC` and hiding `PRIVATE` lobbies on the client leaks private lobbies into Steam's matchmaking backend and wastes slots in Steam's 50-result cap.

In v1, `LobbyVisibility` maps directly to native Steam enums:
* `PUBLIC` -> `Steam.LOBBY_TYPE_PUBLIC` (indexed in `requestLobbyList()`).
* `PRIVATE` -> `Steam.LOBBY_TYPE_PRIVATE` (never indexed; joinable only by direct lobby ID).

Discovery is a single `Steam.requestLobbyList()` call with freshly applied filters (`proto_ver`, distance, optional `phase`, available slots, result cap, custom `ext_*` filters), guarded by a monotonic `_search_request_id` and `SEARCH_TIMEOUT_SEC` so stalled or superseded searches never hang the UI. `FRIENDS_ONLY` and friend-lobby hydration are deferred to v2 alongside Steam invites.

### Deleting the Phantom `STARTING` State
An earlier draft modeled a separate `STARTING` state/phase, but the host transitioned `IN_LOBBY -> STARTING -> IN_GAME` synchronously inside one function call—clients never entered it, re-entrant listeners could null `current_lobby` mid-transition, and late joiners seeing `phase == "starting"` had no defined handler.

Removing `LobbyState.STARTING` and `LobbyPhase.STARTING` leaves a crisp 7-state FSM where `start_match()` transitions atomically `IN_LOBBY -> IN_GAME`, eliminating the dead state, re-entrancy window, and JIP race.

### In-Lobby Host Migration via Atomic `host_gen`
Steam automatically promotes a new lobby owner when the old owner drops, but Steam does **not** migrate `SteamMultiplayerPeer`, and clients receive `lobby_chat_update` before the new owner finishes calling `host_with_lobby()`.

Using a bare integer `host_epoch` fails during **cascading owner drops**: if A drops, B writes `"2"`, and B drops before D sees `"2"`, D also computes `1 + 1 = 2` and writes `"2"`. Client C (already at `2`) ignores it and deadlocks.

Instead, `LobbyService` uses an **internal atomic composite key**:
```text
host_gen = "<epoch>:<owner_steam_id>"   # e.g. "2:76561198012345678"
```
1. When the owner changes during `IN_LOBBY` (or `NetworkSession.host_disconnected` fires first), peers enter `MIGRATING_HOST`, call `peer.close()` + `multiplayer_peer = null` with shutdown suppression enabled, and start `MIGRATION_TIMEOUT_SEC`.
2. The **new owner** calls `NetworkSession.host_lobby(lobby_id)`. Only after it returns `OK` does the new owner compute `next_epoch = max(_last_seen_epoch, parsed_epoch) + 1` and write `host_gen = "%d:%d" % [next_epoch, local_steam_id]` in **one** `Steam.setLobbyData` call. If `setLobbyData` returns `false`, migration fails cleanly (`LEAVING -> IDLE`, `MIGRATION_FAILED`).
3. **Clients** track `_migration_target_owner` and `_last_dialed_host_gen`. They dial `connect_lobby(lobby_id)` once per unique `host_gen` where `parsed_owner == Steam.getLobbyOwner(lobby_id)`. Even if D writes `"2:D"` after B wrote `"2:B"`, the string differs and C dials D cleanly.
4. If `lobby_data_update` delivers the bumped `host_gen` *before* `lobby_chat_update`, the client enters `MIGRATING_HOST`, dials immediately, and ignores the delayed `lobby_chat_update` as long as `getLobbyOwner()` still matches `_migration_target_owner`.

During `IN_GAME`, host migration is intentionally disabled: losing the host deterministically tears down via `LEAVING -> IDLE` with `LeaveReason.HOST_DISCONNECTED`.

### First-Class JIP / Spectate & Unadmitted-Peer Suppression
Late joiners cannot simply drop straight into `World`; the host must authoritatively validate live capacity, `JipPolicy`, and caller identity:
1. **Separate `max_players` and `max_spectators`:** Steam's lobby member limit is `max_players + max_spectators`. Storing `"max_players"` explicitly ensures spectators can join a full match without enabling extra players to sneak past the player cap.
2. **Suppressed Until Admitted:** During `IN_GAME`, unadmitted JIP peers are held in `_unadmitted_jip_peers` and are **hidden from `members` and `member_joined`/`member_left`** until the host accepts them (`_rpc_peer_jip_admitted`). Rejected or dropped unadmitted peers never cause UI/gameplay flicker, and `member_joined`/`member_left` remain the single roster API in both `IN_LOBBY` and `IN_GAME`.
3. **Authoritative Admission & Enforcement:**
   * Host ignores any client-supplied SteamID and derives caller identity from `NetworkSession`'s cached `get_steam_id_for_peer_id(sender_id)`.
   * Host ignores Steam member-data changes to `role` and `ready` during `IN_GAME` (roles are host-authoritative once the match starts).
   * Host enforces `disconnect_peer(peer_id)` after a brief flush (~300ms) on reject, or immediately if an unadmitted peer fails to send `_rpc_request_jip_handshake` within `JIP_HANDSHAKE_TIMEOUT_SEC`.
   * On `notify_match_ended()`, any still-unadmitted JIP peers are disconnected immediately so `_members` reconciles cleanly with Steam.

### Ready-Up Versioning via Internal `match_epoch`
Steam member data is self-writable only: when the host calls `notify_match_ended()`, the host cannot directly clear remote clients' `"ready"` keys. Without versioning, remote clients remain `"ready"="true"` until their `_rpc_match_ended` round-trips and replicates via Steam.

`LobbyService` stores an internal `"match_epoch"` integer in lobby data (incremented on `notify_match_ended()`). A member's `"ready"` key stores `str(match_epoch)` when ready and `"0"` when unready—so stale ready flags from match `N` immediately read as `is_ready = false` in match `N + 1`. Ready-up is explicitly **advisory UI state** and is not enforced by `start_match()`.

### Steamworks Member Metadata Packing (`"ext_json"`)
Steamworks provides lobby-level key enumeration (wrapped by GodotSteam 4.20 as `Steam.getAllLobbyData(lobby_id)`), **but has no equivalent enumeration API for member data**. Remote peers can only read known member key names.

Therefore, all member custom data written via `set_local_custom_data()` is packed into a single reserved member key `"ext_json"` (compact JSON object, combined UTF-8 size `<= 255` bytes). Remote peers only read three fixed keys per member: `"role"`, `"ready"`, and `"ext_json"`.

### Transactional Async Operations & Orphan-Lobby Prevention
* **Single Error Funnel (Sync vs. Async):** Async commands return `bool` (`true` = accepted / in-flight, `false` = rejected synchronously). On sync rejection, `operation_failed` fires **synchronously before returning `false`**—avoiding both duplicate error dialogs and deferred state-correlation races.
* **Orphaned Steam Lobbies:** Late `lobby_created(OK, id)` callbacks arriving outside `CREATING`, or late/mismatched `lobby_joined(id, SUCCESS)` callbacks arriving outside `JOINING` / `_pending_join_lobby_id` (and not equal to `current_lobby_id`), immediately trigger `Steam.leaveLobby(id)` so the client is never silently stuck in an abandoned lobby.
* **`NetworkSession` Teardown Hygiene:** `shutdown()` sets `_is_shutting_down = true` (preventing spurious `host_disconnected` / `connection_failed` during intentional teardown or migration), calls `peer.close()` **before** `multiplayer.multiplayer_peer = null`, and clears its local `_peer_to_steam` / `_steam_to_peer` caches.

---

## 4. Steamworks Pitfalls & Mitigations

| Pitfall / Quirk | Why It Breaks Naive Setups | Architectural Mitigation |
| :--- | :--- | :--- |
| **No `getLobbyMemberDataCount()` in Steamworks** | Remote peers cannot enumerate dynamic `ext_*` member keys. | Pack all member custom data into one known `"ext_json"` key (`<= 255` UTF-8 bytes combined); enumerate lobby `ext_*` via `Steam.getAllLobbyData(lobby_id)`. |
| **`requestLobbyList()` clears all filters per call** | Subsequent searches silently drop `proto_ver`/distance/slot filters. | `search_lobbies()` always re-applies every filter right before calling `Steam.requestLobbyList()`. |
| **Stalled `requestLobbyList()`** | No timeout leaves the browser spinner stuck indefinitely. | Arm `SEARCH_TIMEOUT_SEC` and invalidate stale callbacks via `_search_request_id`. |
| **`createLobby()` also emits `lobby_joined`** | Host treats its own creation as a client join or emits duplicate signals. | Accompanying `lobby_joined` for `current_lobby.lobby_id` in `IN_LOBBY` is ignored cleanly. |
| **Late `lobby_created` / `lobby_joined` after timeout** | Client silently stays stuck inside a live Steam lobby while FSM is `IDLE`. | Track `_create_active` and `_pending_join_lobby_id`; call `Steam.leaveLobby(id)` immediately on unexpected `OK`/`SUCCESS`. |
| **`host_epoch` collision on cascading owner drop** | Two newly promoted owners both write `"2"`; clients ignore the second and deadlock. | Atomic composite `host_gen = "<epoch>:<owner_steam_id>"` checked against `_last_dialed_host_gen`. |
| **`host_disconnected` fires before `lobby_chat_update`** | Client crashes out of `IN_LOBBY` instead of migrating, or zombies with `peer == null`. | Handle `NetworkSession.host_disconnected` in `IN_LOBBY` by entering `MIGRATING_HOST` and waiting up to `MIGRATION_TIMEOUT_SEC`. |
| **`get_steam_id_for_peer_id()` returns `0` in `peer_disconnected`** | Breaks `member_left(steam_id)` and roster cleanup on disconnect. | `NetworkSession` maintains local `_peer_to_steam` / `_steam_to_peer` caches populated on connect and read *before* eviction on disconnect. |
| **Calling `multiplayer_peer = null` without `peer.close()`** | Leaves Steam listen socket / SDR callbacks dangling during rapid migration re-host. | `NetworkSession.shutdown()` calls `peer.close()` before detaching `multiplayer.multiplayer_peer = null`. |
| **`lobby_data_update` `success` is a `bool`, not `Steam.Result`** | Comparing to `Steam.Result.RESULT_OK` succeeds by coincidence (`0`) or flips logic. | Explicitly check `if not bool(success): return`, and branch on `member_id == lobby_id` vs `!= lobby_id`. |
| **Stale remote `ready` flags after `notify_match_ended()`** | Host cannot overwrite other users' Steam member data. | Version `"ready"` with internal lobby key `"match_epoch"` (incremented on match end). |
| **Client-side `setLobbyMemberData("role")` races / spoofing** | Two clients exceed `max_players` or spoof `role="player"` during `IN_GAME`. | Host checks `1 <= player_count <= max_players` at `start_match()` and ignores Steam `role`/`ready` updates during `IN_GAME`. |
| **Steam `peer_connected` beats `lobby_chat_update` during JIP** | Host sees RPC before member exists in Steam lobby list. | Host inserts synthesized `LobbyMember` on JIP admission and reconciles later `lobby_chat_update` as a diff/no-op. |
| **Client ignores `_rpc_reject_jip` or stays silent** | Malicious/buggy peer remains connected and receives world replication. | Host tracks `_unadmitted_jip_peers` and calls `disconnect_peer()` on reject (after flush) or handshake timeout. |
| **Godot child-before-parent `_ready()` order** | Auto-init emits `steam_initialized` before `AppOrchestrator._ready()` connects. | `LobbyService` does not auto-initialize in `_ready()`; `AppOrchestrator` connects signals then calls `initialize()`. |
| **Dangling `Steam.persona_state_change` listeners** | Freed UI rows stay attached to global `Steam` singleton. | Only `SteamRuntime` connects to raw `Steam` persona/avatar signals; UI uses cached textures and named methods. |
| **Ghost members on app close / crash** | Players linger in lobby until Steam times them out. | `LobbyService` handles `NOTIFICATION_WM_CLOSE_REQUEST` and `NOTIFICATION_CRASH` via synchronous teardown. |

---

## 5. Conceptual Walkthroughs

### Walkthrough A: Create Public Lobby -> Discover -> Join -> Ready -> Start Match
1. `AppOrchestrator._ready()` connects `LobbyService` signals and calls `lobby_service.initialize()`.
2. Host builds `LobbyCreateConfig(visibility=PUBLIC, max_players=4, max_spectators=2, jip_policy=SPECTATE_ONLY)` and calls `create_lobby(cfg)`. FSM moves `IDLE -> CREATING` and starts `OPERATION_TIMEOUT_SEC`.
3. On `lobby_created(OK, id)`: `LobbyService` writes initial `LobbySchema` keys (`proto_ver`, `name`, `visibility`, `phase="staging"`, `jip_policy`, `max_players`, `host_gen="1:<host_id>"`, `match_epoch="1"`) and local member data (`role="player"`, `ready="0"`, `ext_json="{}"`) **before** calling `NetworkSession.host_lobby(id)`. On `OK`, FSM transitions `CREATING -> IN_LOBBY`, updates Rich Presence, emits `state_changed`, then `lobby_entered`. The accompanying `lobby_joined` for the same `id` is ignored cleanly.
4. Client calls `search_lobbies(filter)`. `LobbyService` re-applies all filters, starts `SEARCH_TIMEOUT_SEC`, calls `Steam.requestLobbyList()`, parses matching `PUBLIC` lobbies, and emits `search_completed`.
5. Client calls `join_lobby(id, PLAYER)`. FSM moves `IDLE -> JOINING`. On `lobby_joined(SUCCESS)`, client validates `proto_ver`, writes local member data, and calls `NetworkSession.connect_lobby(id)`.
6. On `connected_to_host`, client re-reads live `phase` (still `"staging"`), populates `current_lobby` + `members`, transitions `JOINING -> IN_LOBBY`, and emits `state_changed` then `lobby_entered`.
7. Players toggle `set_local_ready(true)` (writing `str(match_epoch)`). Host sees `are_all_members_connected()` and `1 <= player_count <= max_players`, calls `start_match(meta)`: applies `jip_policy` lock if `LOCKED`, writes `phase="in_game"`, broadcasts `_rpc_start_match`, transitions atomically `IN_LOBBY -> IN_GAME`, emits `state_changed` then `match_started(payload)`.

### Walkthrough B: In-Lobby Host Disconnects -> Clean Migration (`host_gen`)
1. Players A (host), B, and C are in `IN_LOBBY` with `host_gen = "1:A"`. A drops.
2. Either `NetworkSession.host_disconnected` or `Steam.lobby_chat_update` fires on B and C. Both transition `IN_LOBBY -> MIGRATING_HOST`, suppress disconnect callbacks, call `peer.close()` + `multiplayer_peer = null`, start `MIGRATION_TIMEOUT_SEC`, and emit `state_changed` then `host_migration_started(A, new_owner)`.
3. Steam promotes B (`new_owner == B`). B calls `NetworkSession.host_lobby(id)`. Only after `OK`, B writes `host_gen = "2:B"` (checking `bool` return), re-syncs `phase`/`jip_policy`/`setLobbyJoinable`, transitions `MIGRATING_HOST -> IN_LOBBY`, and emits `state_changed` then `host_migration_completed(B)`.
4. C observes `host_gen = "2:B"` (`!= _last_dialed_host_gen` and owner `== B`), records `_last_dialed_host_gen = "2:B"`, and calls `NetworkSession.connect_lobby(id)`. On `connected_to_host`, C transitions `MIGRATING_HOST -> IN_LOBBY` and emits `state_changed` then `host_migration_completed(B)`.
5. If B also drops mid-migration and D takes over writing `"2:D"` (because D never saw `"2:B"`), `"2:D" != "2:B"` still triggers C to dial D cleanly without deadlocking.

### Walkthrough C: Late Joiner Enters an `IN_GAME` Lobby as Spectator (JIP)
1. Lobby is `IN_GAME` with `jip_policy = SPECTATE_ONLY` (`max_players=4, max_spectators=2`, so Steam limit is `6`).
2. Spectator D calls `join_lobby(id, SPECTATOR)`. FSM moves `IDLE -> JOINING`.
3. `lobby_joined(SUCCESS)` sees `phase == IN_GAME` and `jip_policy != LOCKED`, sets `_awaiting_jip = true`, and connects via `NetworkSession.connect_lobby(id)` (without writing Steam `"role"` yet).
4. On `connected_to_host`, D restarts timer to `JIP_HANDSHAKE_TIMEOUT_SEC` and calls `_rpc_request_jip_handshake(SPECTATOR)` on peer `1`. Meanwhile, on the host, D sits in `_unadmitted_jip_peers`—invisible to `members` and `member_joined`.
5. Host derives D's SteamID from `_peer_to_steam`, validates `jip_policy`, builds metadata via `jip_metadata_provider`, removes D from `_unadmitted_jip_peers`, sends `_rpc_accept_jip` to D, broadcasts `_rpc_peer_jip_admitted` to existing clients, inserts D into `_members`, and emits `member_joined(member_d)`.
6. D receives `_rpc_accept_jip`, writes Steam `"role"="spectator"` for post-match lobby sync, transitions `JOINING -> IN_GAME`, and emits `state_changed` then `match_started(payload)` with `payload.is_jip = true`.
7. If D had requested `PLAYER` under `SPECTATE_ONLY` (or player slots were full), host sends `_rpc_reject_jip`, schedules `disconnect_peer(d_peer_id)` after ~300ms flush, and never emits `member_joined` or `member_left`. D cleanly exits `LEAVING -> IDLE` with `operation_failed(JIP_HANDSHAKE, ...)` and `lobby_left(id, JIP_REJECTED)`.

---

## 6. Deferred to v2

The following features are intentionally out of v1 scope and have clean extension seams without breaking the v1 `LobbyService` contract:
* **Steam Invites:** `Steam.join_requested` signal, cold-boot `+connect_lobby <id>` CLI parsing, `JoinIntent` queue, `open_invite_dialog()`, and `leave_and_join()`.
* **`FRIENDS_ONLY` Discovery:** `LobbyVisibility.FRIENDS_ONLY`, friend-list scanning via `Steam.getFriendGamePlayed()`, and bounded `Steam.requestLobbyData()` hydration inside `search_lobbies()`.
