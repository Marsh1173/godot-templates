# Debugging Report: GodotSteam `SteamMultiplayerPeer` Connection Failure with Custom Goldberg Emulator (`gbe_fork`)

## 1. Context

- **Environment:** Linux x86_64, Godot 4.x, GodotSteam GDExtension.
- **Architecture:**
  - Development builds use a custom Goldberg Steam Emulator fork (`gbe_fork` compiled into `libsteam_api.so`) located in `addons/godotsteam/linux64/`.
  - The custom emulator intercepts OS process command-line arguments (such as `instance=N` passed by Godot's multi-instance runner) to isolate save paths (`~/.local/share/GSE Saves/instance_N/`), configurations (`steam_settings/instance_N/configs.user.ini`), listen ports (`DEFAULT_PORT + N`), and account identities.
  - Production releases swap this with the official Valve Steamworks library.
- **The Problem:**
  When launching two local Godot instances with different profiles:
  1. Both instances initialize Steam successfully.
  2. Both instances join the Steam lobby (managed by `app-orchestrator/lobby-manager.gd`).
  3. When `SteamMultiplayerPeer` attempts to connect the host and client, the following error is logged on **both** the host and the connecting client:
     ```text
     E 0:00:15:522   network_connection_status_changed: A connection was established without a peer being created.
       <C++ Source>  godotsteam/godotsteam_multiplayer_peer.cpp:298 @ network_connection_status_changed()
     ```
  4. The connection fails to establish high-level Godot multiplayer peers.

---

## 2. Searches & Investigation

1. **Godot Project Inspection:**
   - Examined `app-orchestrator/lobby-manager.gd` and `app-orchestrator/network-manager.gd`.
   - Noticed that upon lobby creation, the host calls `peer.host_with_lobby(lobby_id)`.
   - Upon joining the lobby, the client calls `peer.connect_to_lobby(lobby_id)`.
   - The active log files in `~/.local/share/godot/app_userdata/goblin-tribes/logs/godot.log` confirmed the exact sequence:
     ```text
     WARNING: Connection from 76561198212703603 changed from 1 to 3
        at: network_connection_status_changed (godotsteam/godotsteam_multiplayer_peer.cpp:159)
     WARNING: Attempting to send peer ID to 76561198212703603
        at: network_connection_status_changed (godotsteam/godotsteam_multiplayer_peer.cpp:273)
     ERROR: A connection was established without a peer being created.
        at: network_connection_status_changed (godotsteam/godotsteam_multiplayer_peer.cpp:298)
     ```

2. **GodotSteam GDExtension Source Analysis:**
   - Fetched and inspected `godotsteam_multiplayer_peer.cpp` around line 298.
   - Inspected peer lifecycle methods: `network_connection_status_changed`, `_add_pending_peer`, `_upgrade_peer`, `add_peer`, `host_with_lobby`, and `connect_to_lobby`.
   - Inspected `steam_packet_peer.cpp` for how connection handles and user data are managed.

3. **Goldberg Emulator (`gbe_fork`) Source Analysis:**
   - Located the local source repository at `/home/nate/Desktop/gbe_repo/gbe_fork`.
   - Examined `dll/steam_networking_sockets.cpp`, `dll/flat.cpp`, and `dll/dll/steam_networking_sockets.h`.
   - Traced socket lifecycle implementations: `ConnectP2P`, `new_connect_socket`, `AcceptConnection`, `launch_callback`, and packet dispatch in `Callback(Common_Message *msg)`.

4. **Valve Steamworks SDK Networking Specification:**
   - Reviewed Valve's specification and header comments in `isteamnetworkingsockets.h` and `steamnetworkingtypes.h` regarding:
     - Connection state transitions for outbound connection requests.
     - `k_ESteamNetworkingConfig_SymmetricConnect` behavior when both peers connect simultaneously.

---

## 3. Findings

### Finding A: Why GodotSteam produces the error

In `godotsteam_multiplayer_peer.cpp`:

```cpp
void SteamMultiplayerPeer::network_connection_status_changed(
        SteamNetConnectionStatusChangedCallback_t *p_status_change) {
    switch (p_status_change->m_info.m_eState) {
        case k_ESteamNetworkingConnectionState_Connecting: {
            // ...
            _add_pending_peer(
                SteamAPI_SteamNetworkingIdentity_GetSteamID64(&p_status_change->m_info.m_identityRemote),
                p_status_change->m_hConn,
                SteamPacketPeer::PeerState::STATE_CONNECTING
            );
            break;
        }
        case k_ESteamNetworkingConnectionState_Connected: {
            if (steam_connections.has(p_status_change->m_hConn)) {
                // Connection known: ping peer and upgrade
                steam_connections[p_status_change->m_hConn]->ping(_get_unique_id());
            } else {
                ERR_PRINT("A connection was established without a peer being created.");
            }
            break;
        }
    }
}
```

- GodotSteam **only** inserts a connection handle into its `steam_connections` map during the `k_ESteamNetworkingConnectionState_Connecting` event.
- If a connection transitions to `k_ESteamNetworkingConnectionState_Connected` without GodotSteam having previously processed a `Connecting` event for that specific handle (`hConn`), `steam_connections.has(hConn)` returns `false`, causing the error.

### Finding B: Missing initial callback in `gbe_fork`

Under Valve's Steamworks API, when client code invokes `ConnectP2P(...)`:

1. An outbound connection handle is allocated in state `k_ESteamNetworkingConnectionState_Connecting` (1).
2. Valve's runtime immediately fires `SteamNetConnectionStatusChangedCallback_t`:
   - `m_eOldState = k_ESteamNetworkingConnectionState_None (0)`
   - `m_eState = k_ESteamNetworkingConnectionState_Connecting (1)`
3. This callback informs the local application of the outbound handle, allowing GodotSteam to register it in `steam_connections`.

However, in `gbe_fork` (`dll/steam_networking_sockets.cpp`, line 429):

```cpp
HSteamNetConnection Steam_Networking_Sockets::ConnectP2P( const SteamNetworkingIdentity &identityRemote, int nVirtualPort )
{
    // ...
    HSteamNetConnection socket = new_connect_socket(identityRemote, nVirtualPort, SNS_DISABLED_PORT);
    send_packet_new_connection(socket);
    return socket;
}
```

- `gbe_fork` instantiates the socket with internal state `CONNECT_SOCKET_CONNECTING`, sends the network packet `CONNECTION_REQUEST`, but **never calls `launch_callback(socket, CONNECT_SOCKET_NO_CONNECTION)`**.
- Because the initial status callback is omitted, GodotSteam never receives the `0 -> 1` (`None -> Connecting`) transition.
- When the remote host accepts the connection, the remote host transmits `CONNECTION_ACCEPTED`.
- Upon receiving `CONNECTION_ACCEPTED`, `gbe_fork` transitions the socket to `CONNECT_SOCKET_CONNECTED` and dispatches:
  ```cpp
  launch_callback(connect_socket->first, CONNECT_SOCKET_CONNECTING);
  ```
- This callback announces a transition from state `1 -> 3` (`Connecting -> Connected`).
- From GodotSteam's point of view, handle `hConn` appeared out of nowhere without ever going through `_add_pending_peer()`. It logs:
  `ERROR: A connection was established without a peer being created.`

### Finding C: Why this appears on BOTH Host and Client

GodotSteam's networking model operates with symmetric P2P connections:

1. When the client calls `connect_to_lobby(lobby_id)`, it initiates an outbound `ConnectP2P` connection to the host.
2. In GodotSteam's `SteamMultiplayerPeer::lobby_chat_update`, whenever any member enters the lobby:
   ```cpp
   if (p_chat_update->m_rgfChatMemberStateChange & k_EChatMemberStateChangeEntered) {
       add_peer(p_chat_update->m_ulSteamIDUserChanged);
   }
   ```
   The host **also** calls `add_peer(client)` $\rightarrow$ `ConnectP2P(client)`.
3. Under official Steamworks with `k_ESteamNetworkingConfig_SymmetricConnect = 1`, Valve's relay and sockets layer recognizes that both endpoints are connecting to each other and merges them into a single symmetric connection.
4. In `gbe_fork`, `k_ESteamNetworkingConfig_SymmetricConnect` is not implemented (marked `//TODO config options`).
5. Consequently, **both** endpoints initiate outbound connections, **both** endpoints fail to emit the initial `Connecting` status callback for their outbound connection, and **both** endpoints log `A connection was established without a peer being created` when the respective `CONNECTION_ACCEPTED` packet arrives.

---

## 4. Conclusions

1. **Direct Mechanism:**
   The immediate bug is caused by `ConnectP2P` in `gbe_fork` failing to post the mandatory `SteamNetConnectionStatusChangedCallback_t` with state `k_ESteamNetworkingConnectionState_Connecting` when creating an outbound connection.
2. **Cascading Failure:**
   Because `steam_connections` has no record of the handle:
   - The connection is never bound to Godot's poll group (`SetConnectionPollGroup`).
   - Godot peer ID exchange packets (`ping`) are rejected or never routed.
   - `_upgrade_peer` is never reached.
   - Godot's multiplayer scene tree never fires `peer_connected`.
3. **Secondary Issue (revealed after Fix 1):**
   Once Fix 1 is applied, both sides successfully register their outbound handles and reach `peer_connected`. However, because both endpoints also respond to each other's `CONNECTION_REQUEST` with a new inbound socket, **two** concurrent connections are created between the same pair of peers. `peer_connected` fires twice on each side, and Godot's scene cache node path IDs become inconsistent between connections, producing:
   ```text
   E   get_cached_object: ID 1 not found in cache of peer <id>.
   E   process_rpc: Invalid packet received. Requested node was not found.
   ```
   This confirmed that Fix 2 (symmetric connect deduplication) was also necessary.

---

## 5. Fixes Applied

Both fixes were applied to `dll/steam_networking_sockets.cpp` in `/home/nate/Desktop/gbe_repo/gbe_fork` and the library was rebuilt with `./build_linux_premake.sh`. The resulting x64 binary was copied to `addons/godotsteam/linux64/libsteam_api.so`.

### Fix 1: Emit Initial `Connecting` Callback from `ConnectP2P`

**Root cause:** `ConnectP2P` created the outbound socket and sent `CONNECTION_REQUEST` but never called `launch_callback`, so GodotSteam never received the mandatory `None (0) → Connecting (1)` state transition needed to register the handle in `steam_connections`.

```diff
 HSteamNetConnection Steam_Networking_Sockets::ConnectP2P( const SteamNetworkingIdentity &identityRemote, int nVirtualPort )
 {
     // ...
     HSteamNetConnection socket = new_connect_socket(identityRemote, nVirtualPort, SNS_DISABLED_PORT);
+    launch_callback(socket, CONNECT_SOCKET_NO_CONNECTION);
     send_packet_new_connection(socket);
     return socket;
 }
```

> [!NOTE] `ConnectByIPv4Address` at line 481 in the actual source is a **stub** that immediately returns `k_HSteamNetConnection_Invalid` — no patch needed there.

### Fix 2: Symmetric Connect Deduplication in `Callback()`

**Root cause:** When a `CONNECTION_REQUEST` arrived from a peer we had already called `ConnectP2P` on, `gbe_fork` unconditionally created a second inbound socket. With Fix 1 in place this caused two connections per peer pair and duplicate `peer_connected` signals.

**Fix:** In the `CONNECTION_REQUEST` handler inside `Callback(Common_Message *msg)`, after the existing retry-dedup check, add a second check for an outbound `CONNECT_SOCKET_CONNECTING` socket targeting the same peer on the same virtual port. If found, **reconcile via the outbound socket** — set its `remote_id`, mark it `CONNECTED`, send `CONNECTION_ACCEPTED` (confirming the remote's outbound too), and fire the `Connecting → Connected` callback — without creating a new inbound socket.

```diff
             if (conn != sbcs->listen_sockets.end()) {
-                auto connect_socket = std::find_if(...NOT_ACCEPTED or CONNECTED + remote_id match...);
+                // Check 1: existing inbound socket for this remote handle (dedup retries)
+                auto connect_socket = std::find_if(...NOT_ACCEPTED or CONNECTED + remote_id match...);
                 if (connect_socket == sbcs->connect_sockets.end()) {
-                    SteamNetworkingIdentity identity;
-                    identity.SetSteamID64(msg->source_id());
-                    HSteamNetConnection new_connection = new_connect_socket(...CONNECT_SOCKET_NOT_ACCEPTED...);
-                    launch_callback(new_connection, CONNECT_SOCKET_NO_CONNECTION);
+                    // Check 2: outbound socket to this same peer (symmetric connect)
+                    auto outbound = std::find_if(...listen_socket_id == Invalid + CONNECTING/CONNECTED + same virtual_port...);
+                    if (outbound != sbcs->connect_sockets.end()) {
+                        if (outbound->second.status == CONNECT_SOCKET_CONNECTING) {
+                            outbound->second.remote_id = msg->networking_sockets().connection_id_from();
+                            outbound->second.status = CONNECT_SOCKET_CONNECTED;
+                            send_packet_new_connection(outbound->first); // CONNECTION_ACCEPTED to remote
+                            launch_callback(outbound->first, CONNECT_SOCKET_CONNECTING); // local: 1 -> 3
+                        }
+                        // Already CONNECTED = duplicate/retry REQUEST, silently ignore.
+                    } else {
+                        // Normal inbound: no outbound to this peer exists.
+                        SteamNetworkingIdentity identity;
+                        identity.SetSteamID64(msg->source_id());
+                        HSteamNetConnection new_connection = new_connect_socket(...CONNECT_SOCKET_NOT_ACCEPTED...);
+                        launch_callback(new_connection, CONNECT_SOCKET_NO_CONNECTION);
+                    }
                 }
             }
```

**Result:** each side ends up with exactly one connection handle per peer (the outbound one), `peer_connected` fires exactly once per side, and the scene cache is consistent.

---

## 6. Verification & Build Steps

1. Apply Fix 1 and Fix 2 to `dll/steam_networking_sockets.cpp` in `/home/nate/Desktop/gbe_repo/gbe_fork`.
2. Compile: `./build_linux_premake.sh` — the x86 `api_experimental` target fails due to a missing `libX11:i386` system package; this is a pre-existing environment issue and does not affect the x64 regular build used by Godot.
3. Copy `build/linux/gmake/debug/regular/x64/libsteam_api.so` to `addons/godotsteam/linux64/libsteam_api.so`.
4. Launch Godot with 2 instances and verify:
   - `network_connection_status_changed` logs `changed from 0 to 1` (Fix 1 working).
   - `A connection was established without a peer being created` no longer appears.
   - `PEER CONNECTED` fires **exactly once** per peer per side (Fix 2 working).
   - No `get_cached_object: ID not found` or `process_rpc: Invalid packet` errors.
   - Ping/pong RPC loop in `NetworkManager` completes without error.

Resume: agy --conversation=9b508759-c58b-4fba-b07c-d162928688bb
• Fix 1 (ConnectP2P, line ~446): added launch_callback(socket, CONNECT_SOCKET_NO_CONNECTION) so outbound handles are registered in GodotSteam's
steam_connections before the Connected event fires.
• Fix 2 (Callback(), line ~2135): symmetric connect deduplication — when a CONNECTION_REQUEST arrives from a peer we already have an outbound socket to, reconcile via that outbound instead of spawning a second inbound socket.
