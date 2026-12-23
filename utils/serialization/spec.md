# Godot RPC Serialization Utility — Technical Specification

## 1. Conventions & Environment

* **Target Engine:** Godot 4.x, pure GDScript (no GDExtension or C# dependencies).
* **Byte Order:** Little-endian for all multi-byte numeric types (`StreamPeerBuffer.big_endian = false`).
* **Length Prefixes:** Unsigned 32-bit integer (`uint32`) for all strings, arrays, and dictionaries.
* **Floating Point:** IEEE-754 binary64 (8 bytes) for `float`; IEEE-754 binary32 (4 bytes) per component for Godot math types (`Vector2`, `Vector3`, `Quaternion`, `Color`).
* **Text Encoding:** UTF-8 without a null terminator.
* **Wire Framing:** Pure positional payload. No packet header, magic bytes, or schema fingerprint.

---

## 2. Global Configuration & Limits

All security bounds are centralized as configurable constants on the top-level serializer:

| Constant | Default Value | Purpose |
| :--- | :--- | :--- |
| `MAX_PACKET_SIZE_BYTES` | `65536` (64 KB) | Hard upper bound on serialized byte array size for both Encode and Decode. |
| `MAX_NESTING_DEPTH` | `16` | Maximum recursion depth across nested structs, unions, arrays, and dictionaries. |
| `LOG_ERRORS` | `true` | Enables/disables error logging on failure. |
| `ERROR_HANDLER` | `null` (default: engine error log) | Optional callback receiving the failure reason string so servers can rate-limit or attach peer IDs to logs. |

---

## 3. Component & API Contract

### 3.1 Serializable Base Struct
* Extends `RefCounted`.
* Defines one overridable method: **Serialize(context)**.
* Concrete subclasses must have a parameterless constructor (so `Decode` can instantiate them cleanly) and must assign every serialized property inside `Serialize(context)` using the assign-back pattern.

### 3.2 Top-Level Serializer
* **Encode(struct_instance) -> PackedByteArray**
  * Validates `struct_instance` is non-null and inherits from the Serializable Base Struct.
  * Initializes a Write Mode `StreamContext` with nesting depth `0`.
  * Invokes `struct_instance.Serialize(context)`.
  * Fails if `context.has_error` is true OR if the resulting buffer exceeds `MAX_PACKET_SIZE_BYTES`.
  * On failure: logs the error and returns an empty `PackedByteArray` (or `null` if typed as `Variant`; recommendation: return `PackedByteArray()` empty array and log loudly, since valid encoded structs of non-empty schemas are at least 1 byte—or return `Variant` `null` if zero-field marker structs are allowed. **Spec default:** return `Variant` (`PackedByteArray` on success, `null` on failure) so empty marker structs remain unambiguous).
* **Decode(bytes: PackedByteArray, struct_script) -> SerializableStruct (or `null`)**
  * Validates `struct_script` is a valid subclass of the Serializable Base Struct.
  * Rejects immediately if `bytes.size() > MAX_PACKET_SIZE_BYTES`.
  * Instantiates `struct_script`, initializes a Read Mode `StreamContext` over `bytes` at cursor `0` and nesting depth `0`.
  * Invokes `instance.Serialize(context)`.
  * Fails if `context.has_error` is true OR if the stream cursor does not equal `bytes.size()` (trailing garbage check).
  * On failure: logs the error and returns `null`.
  * On success: returns the populated struct instance.

### 3.3 Symmetric Stream Context
Maintains: `mode` (READ or WRITE), `buffer` (`StreamPeerBuffer`), `depth` (`int`), `has_error` (`bool`), `error_message` (`String`).

* **Short-Circuit Rule:** Every field operation checks `if has_error: return value` as its very first step.
* **Depth Guard Rule:** Entering any nested struct, union, array, or dictionary increments `depth`; if `depth > MAX_NESTING_DEPTH`, triggers `fail("Max nesting depth exceeded")`. Leaving the scope decrements `depth`.
* **Direct Convenience Methods:**
  * `bool_val(value)`
  * `int_val(value)`
  * `float_val(value)`
  * `string_val(value)`
  * `vec2_val(value)` / `vec3_val(value)`
  * `vec2i_val(value)` / `vec3i_val(value)`
  * `quat_val(value)`
  * `color_val(value)`
  * `enum_val(value, allowed_values)`
  * `struct_val(value, struct_script)`
* **Descriptor Dispatch Method:**
  * `field(value, descriptor)` — Dispatches to the appropriate read/write handler for any Type Descriptor (primitives, enums, structs, optionals, arrays, dictionaries, unions).

### 3.4 Composable Type Descriptors
Each descriptor is a lightweight immutable `RefCounted` object created via static factory methods on a `TypeDesc` helper class:

| Descriptor | Parameters | Construction Validation |
| :--- | :--- | :--- |
| **Primitive / Math** | None (singletons: `BOOL`, `INT`, `FLOAT`, `STRING`, `VEC2`, `VEC3`, `VEC2I`, `VEC3I`, `QUAT`, `COLOR`) | Reused as shared constant instances; zero allocation. |
| **Enum** | `allowed_values` (non-empty list/dictionary of valid integer values) | Must contain at least 1 valid integer value. |
| **Struct** | `struct_script` | Must be a subclass of the Serializable Base Struct. |
| **Optional** | `inner_descriptor` | `inner_descriptor` must be non-null and must not itself be an `Optional` (prevents ambiguous double-optional nesting). |
| **Array** | `element_descriptor` | `element_descriptor` must be non-null. |
| **Dictionary** | `key_descriptor`, `value_descriptor` | Both must be non-null. `key_descriptor` must be a hashable value type (Primitive, Math, or Enum—no Structs, Unions, Optionals, Arrays, or Dictionaries as keys). |
| **Union** | `allowed_scripts` (ordered array of struct scripts) | Must contain between `1` and `256` unique subclasses of the Serializable Base Struct. |

---

## 4. Binary Wire Format & Validation Rules

| Type | Byte Size | Wire Layout | Encode Validation | Decode Validation |
| :--- | :--- | :--- | :--- | :--- |
| **`bool`** | 1 byte | `uint8`: `0x00` (false) or `0x01` (true) | Must be a `bool`. | Remaining >= 1 byte; byte must be `0` or `1`. |
| **`int`** | 8 bytes | `int64` (little-endian) | Must be an `int`. | Remaining >= 8 bytes. |
| **`float`** | 8 bytes | `float64` (IEEE-754, little-endian) | Must be a `float` (or `int` promoted if strictness allows; prefer strict `float`) and `is_finite`. | Remaining >= 8 bytes; decoded value must be `is_finite`. |
| **`String`** | `4 + N` bytes | `uint32` byte length `N`, followed by `N` UTF-8 bytes | Must be a `String`. | Remaining >= 4 bytes; read `N`; remaining >= `N`; bytes must be valid UTF-8. |
| **`Vector2`** | 8 bytes | `float32 x`, `float32 y` | Must be `Vector2`; both components `is_finite`. | Remaining >= 8 bytes; both components `is_finite`. |
| **`Vector3`** | 12 bytes | `float32 x`, `float32 y`, `float32 z` | Must be `Vector3`; all 3 components `is_finite`. | Remaining >= 12 bytes; all 3 components `is_finite`. |
| **`Quaternion`** | 16 bytes | `float32 x`, `float32 y`, `float32 z`, `float32 w` | Must be `Quaternion`; all 4 components `is_finite`. | Remaining >= 16 bytes; all 4 components `is_finite`. |
| **`Color`** | 16 bytes | `float32 r`, `float32 g`, `float32 b`, `float32 a` | Must be `Color`; all 4 components `is_finite`. | Remaining >= 16 bytes; all 4 components `is_finite`. |
| **`Vector2i`** | 8 bytes | `int32 x`, `int32 y` | Must be `Vector2i`. | Remaining >= 8 bytes. |
| **`Vector3i`** | 12 bytes | `int32 x`, `int32 y`, `int32 z` | Must be `Vector3i`. | Remaining >= 12 bytes. |
| **`Enum`** | 4 bytes | `int32` (little-endian) | Must be `int` and present in `allowed_values`. | Remaining >= 4 bytes; decoded int must be present in `allowed_values`. |
| **`Optional(T)`** | `1` or `1 + size(T)` | `uint8` flag (`0` = null, `1` = present); if `1`, immediately followed by `T` | If `null`, write `0`. Otherwise write `1` and encode `T`. | Remaining >= 1 byte; flag must be `0` or `1`. If `0`, return `null`; if `1`, decode `T`. |
| **`Struct(S)`** | `sum(fields)` | Fields of `S` inlined consecutively (no header) | Must be non-null and exact instance of `S`; depth check. | Depth check; instantiate `S`; invoke `S.Serialize(ctx)`. |
| **`Array(T)`** | `4 + sum(elements)` | `uint32` count `C`, followed by `C` items of `T` | Must be `Array`; depth check; write `C`, then encode each item via `T`. | Depth check; remaining >= 4 bytes; read `C`; **remaining >= `C`** (pre-allocation guard); allocate array and decode `C` items via `T`. |
| **`Dictionary(K, V)`** | `4 + sum(pairs)` | `uint32` count `C`, followed by `C` pairs of `(K, V)` | Must be `Dictionary`; depth check; write `C`, then encode each key via `K` and value via `V`. | Depth check; remaining >= 4 bytes; read `C`; **remaining >= `C * 2`** (pre-allocation guard); decode `C` pairs; **reject if key already exists** in result dictionary. |
| **`Union([S0..Sn])`** | `1 + size(Si)` | `uint8` index `i`, followed by inlined fields of `Si` | Must be non-null; runtime script must exist in `allowed_scripts` at index `i`; depth check; write `i`, encode `Si`. | Depth check; remaining >= 1 byte; read `i`; verify `i < allowed_scripts.size()`; instantiate `allowed_scripts[i]` and decode it. |

### Note on Strict UTF-8 Validation
Godot's `PackedByteArray.get_string_from_utf8()` silently replaces malformed byte sequences with the Unicode replacement character (`U+FFFD`) rather than failing. To enforce strict UTF-8 hygiene on decode, validate the raw byte slice before converting (either via a lightweight UTF-8 byte-sequence validator or by verifying that non-ASCII bytes adhere to valid 2-, 3-, and 4-byte UTF-8 bit patterns with no overlong encodings or surrogate code points).

### Note on Pre-Allocation Guards
* For `Array(T)`: every element occupies at least 1 byte on the wire (even an empty struct is discouraged, and if zero-field structs are allowed inside arrays, `Array(EmptyStruct)` should cap `C` or forbid zero-byte elements—**Spec rule:** zero-field structs are permitted as union variants because the union tag consumes 1 byte, and for `Array(Struct)` with a zero-field struct, check `C <= MAX_PACKET_SIZE_BYTES` if remaining bytes aren't consumed; practically, requiring `remaining_bytes >= C` naturally prevents allocation bombs for all non-empty types).
* For `Dictionary(K, V)`: every key consumes at least 1 byte and every value consumes at least 1 byte (for non-empty types), so checking `remaining_bytes >= C * 2` guarantees an O(N) bound relative to packet size before allocating.

---

## 5. Byte-Level Wire Examples

### Example 1: `PlayerMovePacket` (Flat Struct)
**Fields in order:**
1. `tick` (`int`) = `1024` (`0x0000000000000400`)
2. `position` (`Vector3`) = `(1.0, 0.0, -2.0)`
3. `is_sprinting` (`bool`) = `true`

**Wire Layout (Total: 21 bytes):**

| Byte Offset | Length | Field | Hex Bytes (Little-Endian) | Notes |
| :--- | :--- | :--- | :--- | :--- |
| `0..7` | 8 | `tick` | `00 04 00 00 00 00 00 00` | Signed 64-bit `1024` |
| `8..11` | 4 | `position.x` | `00 00 80 3F` | IEEE-754 float32 `1.0` |
| `12..15` | 4 | `position.y` | `00 00 00 00` | IEEE-754 float32 `0.0` |
| `16..19` | 4 | `position.z` | `00 00 00 C0` | IEEE-754 float32 `-2.0` |
| `20` | 1 | `is_sprinting` | `01` | `1` = true |

Cursor ends at byte `21` == `bytes.size()`. Decode succeeds.

---

### Example 2: `InventoryActionPacket` (Composed Types)
**Fields in order:**
1. `label` (`Optional(String)`) = `"Hi"`
2. `action` (`Union([DropAction, UseAction])`) = `UseAction(slot_index: int = 3)`
   * Allow-list index: `DropAction` = `0`, `UseAction` = `1`
3. `slots` (`Array(Array(int))`) = `[[10], []]`

**Wire Layout (Total: 36 bytes):**

| Byte Offset | Length | Field | Hex Bytes (Little-Endian) | Notes |
| :--- | :--- | :--- | :--- | :--- |
| `0` | 1 | `label` flag | `01` | Present (`1`) |
| `1..4` | 4 | `label` length | `02 00 00 00` | `uint32` = `2` bytes |
| `5..6` | 2 | `label` UTF-8 | `48 69` | `"Hi"` |
| `7` | 1 | `action` union tag | `01` | Index `1` -> `UseAction` |
| `8..15` | 8 | `action.slot_index` | `03 00 00 00 00 00 00 00` | Signed 64-bit `3` |
| `16..19` | 4 | `slots` outer count | `02 00 00 00` | `2` inner arrays |
| `20..23` | 4 | `slots[0]` count | `01 00 00 00` | `1` int |
| `24..31` | 8 | `slots[0][0]` | `0A 00 00 00 00 00 00 00` | Signed 64-bit `10` |
| `32..35` | 4 | `slots[1]` count | `00 00 00 00` | `0` ints (empty inner array) |

Cursor ends at byte `36` == `bytes.size()`. Decode succeeds.

*(If `label` were `null`, bytes `0..6` would collapse to a single byte `00`, and total packet size would be 30 bytes.)*

---

### Example 3: Malicious Packet Rejection Walkthroughs

1. **Allocation Bomb (`Array(int)`):**
   * *Input:* 8-byte packet `FF FF FF 7F 00 00 00 00` (claims array length `2,147,483,647`, with only `4` bytes remaining).
   * *Result:* Pre-allocation check (`remaining_bytes >= count`) evaluates `4 >= 2147483647` -> **false**. Context sets sticky error `"Array count exceeds remaining bytes"`, no array is allocated, `Decode` logs the error and returns `null`.
2. **Invalid Union Tag:**
   * *Input:* `InventoryActionPacket` with byte `7` set to `05` (allow-list only has indices `0` and `1`).
   * *Result:* Bounds check `5 < 2` -> **false**. Context sets sticky error `"Union tag out of range"`, short-circuits remaining fields, `Decode` returns `null`.
3. **Trailing Garbage:**
   * *Input:* Valid 21-byte `PlayerMovePacket` with one extra byte `00` appended (22 bytes total).
   * *Result:* All fields decode cleanly, cursor stops at `21`. Top-level `Decode` checks `21 == 22` -> **false**. Logs `"Trailing unread bytes in packet"` and returns `null`.
4. **Duplicate Dictionary Key:**
   * *Input:* `Dictionary(int, bool)` with count `2` and entries `(5, true), (5, false)`.
   * *Result:* Second entry sees key `5` already exists in the dictionary. Context sets sticky error `"Duplicate dictionary key"`, aborts loop, `Decode` returns `null`.

---

## 6. Verification & Testing Checklist

Use this test matrix to validate the implementation:

### Happy Path
* Round-trip every primitive and math type (including negative numbers, zero, empty strings, multi-byte UTF-8 emojis, `int64` min/max boundaries).
* Round-trip `Optional` in both `null` and present states (for primitives, structs, and unions).
* Round-trip nested structs (2–3 levels deep), `Array(Array(int))`, `Dictionary(String, Array(Struct))`, and `Scoped Union` across every variant in its allow-list.
* Round-trip empty arrays (`[]`) and empty dictionaries (`{}`).

### Adversarial Decode Tests (All must return `null` without crashing)
* Empty `PackedByteArray` passed to a non-empty struct.
* Packet exceeding `MAX_PACKET_SIZE_BYTES` by 1 byte.
* Truncated packet (slice 1 byte off the end of every valid test packet).
* Trailing garbage (append 1 extra byte to a valid packet).
* Boolean byte set to `2` and `255`; Optional flag byte set to `2`.
* `NaN`, `+Inf`, and `-Inf` injected into `float`, `Vector2`, `Vector3`, `Quaternion`, and `Color`.
* Invalid UTF-8 byte sequence (e.g., `FF FE`) inside a `String`.
* Out-of-range integer for an `Enum` field.
* Out-of-range tag index for a `Union` field.
* Crafted `String`, `Array`, and `Dictionary` length headers claiming more elements than remaining bytes.
* Duplicate key inside a `Dictionary`.
* Deeply nested recursive union exceeding `MAX_NESTING_DEPTH`.

### Write-Side Guardrail Tests (All must fail encode cleanly)
* Passing `null` to a non-optional struct, union, array, or dictionary field.
* Passing a `NaN` or `Inf` float or vector.
* Passing an invalid enum integer.
* Passing a valid struct instance whose class is *not* in the union's allow-list.
* Triggering a circular struct reference (caught by `MAX_NESTING_DEPTH`).
* Encoding a payload larger than `MAX_PACKET_SIZE_BYTES`.
