# Godot RPC Serialization Utility — Design Document

## 1. Overview & Goals

This utility provides a lightweight, pure-GDScript binary serialization layer for sending structured data over Godot 4 multiplayer RPCs. It replaces ad-hoc Dictionaries and `var_to_bytes()` payloads with strongly structured, compact binary packets that are safe to decode from untrusted network peers.

### Primary Goals
* **Fast:** Uses fixed-order positional binary encoding over Godot's native `StreamPeerBuffer` and `PackedByteArray`, avoiding string keys, per-field type headers, and runtime reflection overhead.
* **Simple to Implement & Use:** Zero external tools, no IDL compilers, and no separate read/write functions to maintain.
* **Hard to Use Wrong:** Enforces strict typing on collections, validates data on both encode and decode, and rejects untyped `Variant` dumping.
* **Easy to Update:** Adding, removing, or reordering fields on a struct requires changing a single line in one place.
* **Fail-Safe Against Bad Actors:** Any malformed, truncated, oversized, or poisoned packet fails fast, logs an error, and returns `null` without crashing, stalling, or exhausting memory.

### Explicit Non-Goals
* **Cross-Version Backward Compatibility:** Client and server are assumed to run the same build. Packets do not carry schema fingerprints, field names, or numeric field tags. (Not intended for persistent save files or long-term replays.)
* **Bit-Level Packing / Quantization:** Standard Godot type fidelity (`64-bit int`, `64-bit float`, `32-bit` vector components) is used rather than bit-streams or custom quantization.
* **Per-Field Validation Bounds:** Security relies on strict type validation and global resource caps rather than per-field min/max rules.
* **Object Graphs / Cycles:** Serialized data is strictly tree-shaped value data. Circular references and `Node` / `Resource` serialization are unsupported.

---

## 2. Core Architecture

The utility is composed of four small, decoupled parts:

1. **Serializable Struct Contract**
   A minimal base class (extending `RefCounted`) that all network data structs inherit from. Each concrete struct implements a single **symmetric serialization method** that declares its fields in a fixed sequential order.

2. **Symmetric Stream Context**
   A stateful reader/writer object wrapping a `StreamPeerBuffer`. It runs in either **Write Mode** or **Read Mode**:
   * **Write Mode:** Validates and writes each field's value into the buffer, returning the value unchanged.
   * **Read Mode:** Reads and validates the next bytes from the buffer, returning the decoded value so the struct can assign it back to its own property.
   * **Sticky Error State:** On the first error (in either mode), the context records the failure reason and immediately turns all subsequent field calls into no-ops.

3. **Composable Type Descriptors**
   Lightweight, immutable descriptor objects that represent any wire type—primitives, math types, enums, nested structs, optionals, arrays, dictionaries, and scoped unions. Because descriptors can wrap other descriptors, complex nested shapes (such as an array of arrays, a dictionary of arrays, or an optional union) work automatically through a single recursive dispatch path.

4. **Top-Level Entry Point**
   A static utility class exposing two methods—**Encode** and **Decode**—that manage buffer setup, enforce top-level packet limits, invoke the root struct's symmetric method, verify end-of-buffer alignment, and handle error logging.

---

## 3. Key Design Decisions & Rationale

### Symmetric Assign-Back Pattern
GDScript cannot pass primitive variables by reference. To avoid writing separate `write()` and `read()` methods that can drift out of sync, the symmetric method uses an **assign-back pattern**:
* For every field, the struct passes its current property value into a stream context method and assigns the return value directly back to that property.
* **Type-Safe Error Short-Circuiting:** When the stream context enters a sticky error state during Read Mode, every field operation immediately returns the **original passed-in value unchanged**. Because that value already matches the property's static type, assigning it back never triggers a GDScript runtime type-mismatch crash while the symmetric method unwinds.

### Composable Descriptors & Caching
* **Composition:** Simple primitives and math types can be called directly on the stream context for convenience, while compound types (Optional, Array, Dictionary, Union) take child Type Descriptors.
* **Allocation Hygiene:** Constructing descriptor trees inline inside a struct's symmetric method on every RPC would allocate throwaway objects per packet. Structs should declare complex descriptors once as **static cached fields** on the struct class and pass those cached instances into the stream context.

### GDScript Static Typing Notes
* **Nested Typed Arrays:** Godot 4's GDScript does not allow nested typed arrays (an array of typed arrays cannot be declared with nested brackets). When a struct stores a 2D array, the outer property is declared as a standard `Array`, while the serializer's Array-of-Array descriptor still enforces strict inner element types on the wire.
* **Nullable Primitives:** GDScript primitives (`int`, `float`, `bool`, `Vector3`) cannot hold `null`. Any struct property using an `Optional` wrapper around a primitive or math type must be typed as `Variant` (untyped). Optional nested structs and optional unions can remain statically typed to their base struct class because objects are natively nullable.

### Scoped Union Allow-Lists
Polymorphic fields do not use a global class registry. Instead, each union descriptor declares an explicit, ordered allow-list of concrete struct classes:
* **Compact:** Identifies the active subtype with a single unsigned byte (`0..255`).
* **Secure:** Prevents a malicious peer from smuggling an unrelated valid struct into an RPC that only expects a narrow set of action payloads.

---

## 4. Security & Threat Model

Because RPC payloads from clients must be treated as untrusted byte streams, the deserializer enforces defense-in-depth without needing per-field bounds:

| Threat | Mitigation |
| :--- | :--- |
| **Oversized Packet Flood** | Global max packet size check runs before any buffer parsing begins. |
| **Memory Allocation Bomb** | Before allocating any `String`, `Array`, or `Dictionary`, the declared length/count is checked against the remaining unread bytes in the buffer. Because every element consumes at least 1 byte on the wire, a small packet cannot trigger a large allocation. |
| **Stack Overflow (Recursive Unions)** | A nesting depth counter increments on every nested struct, union, array, or dictionary and aborts if it exceeds the global ceiling. |
| **Buffer Over-Read (Truncated Data)** | Every primitive and byte-slice read verifies that sufficient unread bytes remain before touching the buffer. |
| **Trailing Garbage / Schema Mismatch** | After the root struct finishes decoding, the stream cursor must equal the exact length of the input byte array. Any leftover bytes fail the packet. |
| **Physics / NaN Poisoning** | All `float`, `Vector2`, `Vector3`, `Quaternion`, and `Color` components are checked for finiteness (`NaN`, `+Inf`, `-Inf` are rejected). |
| **Invalid State Injection** | Booleans must be `0` or `1`; optional flags must be `0` or `1`; enums must match an allowed integer value; unions must index inside their allow-list; dictionaries reject duplicate keys; strings must be valid UTF-8. |
| **Log Flooding DoS** | Decode failures return `null` and log through a centralized hook that can be toggled off or rate-limited on production servers. |

---

## 5. Developer Guardrails & Extensibility

### Write-Side Validation
Bugs should fail loudly on the sender during development rather than silently producing corrupt packets that fail on the receiver. Write Mode enforces the same strict checks as Read Mode:
* Rejects `null` on non-optional fields.
* Rejects `NaN` / `Inf` floats.
* Rejects enum values outside the allowed set.
* Rejects union values whose runtime class is not in the union's allow-list.
* Enforces max nesting depth (catching accidental object reference cycles) and max packet size.

### Planned Extensibility (Punted for v1)
Adding new Godot built-in leaf types later requires zero architectural changes—only adding a new read/write pair to the stream context and a matching primitive descriptor:
* `StringName` (identical wire format to `String`, converted on decode).
* `PackedByteArray` (4-byte length prefix + raw bytes using the remaining-bytes guard).
* `Transform3D` (12 consecutive 32-bit finite floats).

---

## 6. Conceptual Walkthrough Examples

### Example A: Flat RPC Struct Lifecycle
Consider a `PlayerInputPacket` with three fields: a `sequence_number` (`int`), a `move_direction` (`Vector3`), and a `jump_pressed` (`bool`).

1. **Authoring:** The struct defines those three typed properties and implements its single symmetric method, calling the stream context's `int`, `Vector3`, and `bool` operations in that exact order, assigning each result back to its property.
2. **Sending (Encode):** The caller passes a populated `PlayerInputPacket` to `Encode`. The entry point creates a Write Mode context, invokes the packet's symmetric method (writing 8 + 12 + 1 = 21 bytes), verifies no error occurred and the total size is within the global cap, and returns the `PackedByteArray`.
3. **Receiving (Decode):** The RPC handler passes the received bytes and the `PlayerInputPacket` class to `Decode`. The entry point verifies the byte length is within the global cap, instantiates a fresh `PlayerInputPacket`, creates a Read Mode context, and invokes the same symmetric method. Each field reads its exact bytes, validates them (e.g., finite floats in `Vector3`, `0` or `1` for `bool`), and assigns them to the new instance. Finally, `Decode` confirms the cursor is at byte 21 (end of buffer) and returns the populated instance.

### Example B: Composed Struct with Cached Descriptors
Consider a `TurnActionPacket` containing:
* `chat_note`: an optional `String` (typed as `Variant` on the struct).
* `action`: a scoped union allowing either `AttackAction` or `MoveAction`.
* `grid_highlights`: an array of arrays of `int` (typed as `Array` on the struct).

1. **Static Descriptor Setup:** The struct caches three descriptors once at class level:
   * `DESC_NOTE`: Optional wrapping String.
   * `DESC_ACTION`: Union wrapping `[AttackAction, MoveAction]`.
   * `DESC_GRID`: Array wrapping (Array wrapping Int).
2. **Symmetric Method:** In order, the struct passes `chat_note` with `DESC_NOTE`, `action` with `DESC_ACTION`, and `grid_highlights` with `DESC_GRID` to the stream context's generic descriptor dispatch method, assigning each return value back to its property.
3. **Zero Per-Packet Descriptor Overhead:** Every RPC reuses the same cached descriptor instances. Nesting depth automatically increments when entering the union, each outer array, and each inner array, and decrements on exit.

### Example C: Malformed Packet Short-Circuiting
Suppose a malicious client sends a `PlayerInputPacket` where the `Vector3` contains a `NaN` value in its `y` component, followed by 50 bytes of garbage.

1. `Decode` checks packet size (passes) and starts reading.
2. `sequence_number` reads 8 bytes successfully.
3. `move_direction` reads 3 floats, detects `y` is non-finite, records `"Non-finite float in Vector3"` on the context, sets `has_error = true`, and returns the struct's existing `Vector3.ZERO` unchanged.
4. `jump_pressed` is called next; seeing `has_error == true`, it immediately returns `false` (the existing value) without touching the buffer.
5. Control returns to `Decode`, which sees `has_error == true`, invokes the error logger with the recorded message, discards the partially populated struct, and returns `null` to the RPC handler.
