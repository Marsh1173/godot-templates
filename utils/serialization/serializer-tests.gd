extends SceneTree

var _passed: int = 0
var _failed: int = 0
var _captured_errors: Array[String] = []


enum SampleEnum {
	IDLE = 0,
	RUN = 10,
	FALL = -5,
}


class EmptyStruct extends SerializableStruct:
	func serialize(_ctx: StreamContext) -> void:
		pass


class AllPrimitivesStruct extends SerializableStruct:
	var b_false: bool = false
	var b_true: bool = false
	var i_zero: int = 0
	var i_neg: int = 0
	var i_min: int = 0
	var i_max: int = 0
	var f_zero: float = 0.0
	var f_neg: float = 0.0
	var f_pi: float = 0.0
	var s_empty: String = ""
	var s_ascii: String = ""
	var s_utf8: String = ""
	var v2: Vector2 = Vector2.ZERO
	var v3: Vector3 = Vector3.ZERO
	var v2i: Vector2i = Vector2i.ZERO
	var v3i: Vector3i = Vector3i.ZERO
	var q: Quaternion = Quaternion.IDENTITY
	var c: Color = Color.BLACK
	var e: int = SampleEnum.IDLE

	func serialize(ctx: StreamContext) -> void:
		b_false = ctx.bool_val(b_false)
		b_true = ctx.bool_val(b_true)
		i_zero = ctx.int_val(i_zero)
		i_neg = ctx.int_val(i_neg)
		i_min = ctx.int_val(i_min)
		i_max = ctx.int_val(i_max)
		f_zero = ctx.float_val(f_zero)
		f_neg = ctx.float_val(f_neg)
		f_pi = ctx.float_val(f_pi)
		s_empty = ctx.string_val(s_empty)
		s_ascii = ctx.string_val(s_ascii)
		s_utf8 = ctx.string_val(s_utf8)
		v2 = ctx.vec2_val(v2)
		v3 = ctx.vec3_val(v3)
		v2i = ctx.vec2i_val(v2i)
		v3i = ctx.vec3i_val(v3i)
		q = ctx.quat_val(q)
		c = ctx.color_val(c)
		e = ctx.enum_val(e, SampleEnum)


class PlayerMovePacket extends SerializableStruct:
	var tick: int = 0
	var position: Vector3 = Vector3.ZERO
	var is_sprinting: bool = false

	func serialize(ctx: StreamContext) -> void:
		tick = ctx.int_val(tick)
		position = ctx.vec3_val(position)
		is_sprinting = ctx.bool_val(is_sprinting)


class DropAction extends SerializableStruct:
	var item_id: int = 0

	func serialize(ctx: StreamContext) -> void:
		item_id = ctx.int_val(item_id)


class UseAction extends SerializableStruct:
	var slot_index: int = 0

	func serialize(ctx: StreamContext) -> void:
		slot_index = ctx.int_val(slot_index)


class UnlistedAction extends SerializableStruct:
	var value: int = 0

	func serialize(ctx: StreamContext) -> void:
		value = ctx.int_val(value)


class InventoryActionPacket extends SerializableStruct:
	static var DESC_LABEL: TypeDesc = TypeDesc.optional(TypeDesc.STRING)
	static var DESC_ACTION: TypeDesc = TypeDesc.union([DropAction, UseAction])
	static var DESC_SLOTS: TypeDesc = TypeDesc.array(TypeDesc.array(TypeDesc.INT))

	var label: Variant = null
	var action: SerializableStruct = null
	var slots: Array = []

	func serialize(ctx: StreamContext) -> void:
		label = ctx.field(label, DESC_LABEL)
		action = ctx.field(action, DESC_ACTION)
		slots = ctx.field(slots, DESC_SLOTS)


class InnerStruct extends SerializableStruct:
	var tag: String = ""
	var score: int = 0

	func serialize(ctx: StreamContext) -> void:
		tag = ctx.string_val(tag)
		score = ctx.int_val(score)


class MidStruct extends SerializableStruct:
	var inner: InnerStruct = null
	var flag: bool = false

	func serialize(ctx: StreamContext) -> void:
		inner = ctx.struct_val(inner, InnerStruct)
		flag = ctx.bool_val(flag)


class ComposedPacket extends SerializableStruct:
	static var DESC_OPT_INT: TypeDesc = TypeDesc.optional(TypeDesc.INT)
	static var DESC_OPT_STRUCT: TypeDesc = TypeDesc.optional(TypeDesc.struct_type(InnerStruct))
	static var DESC_OPT_UNION: TypeDesc = TypeDesc.optional(TypeDesc.union([DropAction, UseAction]))
	static var DESC_TYPED_INTS: TypeDesc = TypeDesc.array(TypeDesc.INT)
	static var DESC_DICT_STR_ARR: TypeDesc = TypeDesc.dictionary(TypeDesc.STRING, TypeDesc.array(TypeDesc.struct_type(InnerStruct)))
	static var DESC_TYPED_DICT: TypeDesc = TypeDesc.dictionary(TypeDesc.STRING, TypeDesc.INT)
	static var DESC_ENUM_LIST: TypeDesc = TypeDesc.enum_type(SampleEnum)

	var opt_int: Variant = null
	var opt_struct: InnerStruct = null
	var opt_union: SerializableStruct = null
	var mid: MidStruct = null
	var typed_ints: Array[int] = []
	var dict_str_arr: Dictionary = {}
	var typed_dict: Dictionary[String, int] = {}
	var enum_val_field: int = SampleEnum.IDLE

	func serialize(ctx: StreamContext) -> void:
		opt_int = ctx.field(opt_int, DESC_OPT_INT)
		opt_struct = ctx.field(opt_struct, DESC_OPT_STRUCT)
		opt_union = ctx.field(opt_union, DESC_OPT_UNION)
		mid = ctx.struct_val(mid, MidStruct)
		typed_ints = ctx.field(typed_ints, DESC_TYPED_INTS)
		dict_str_arr = ctx.field(dict_str_arr, DESC_DICT_STR_ARR)
		typed_dict = ctx.field(typed_dict, DESC_TYPED_DICT)
		enum_val_field = ctx.enum_val(enum_val_field, DESC_ENUM_LIST)


class RecursiveNode extends SerializableStruct:
	static var DESC_CHILD: TypeDesc = TypeDesc.optional(TypeDesc.union([RecursiveNode]))

	var child: SerializableStruct = null

	func serialize(ctx: StreamContext) -> void:
		child = ctx.field(child, DESC_CHILD)


class DictIntBoolPacket extends SerializableStruct:
	static var DESC_DICT: TypeDesc = TypeDesc.dictionary(TypeDesc.INT, TypeDesc.BOOL)
	var data: Dictionary = {}

	func serialize(ctx: StreamContext) -> void:
		data = ctx.field(data, DESC_DICT)


class SingleBool extends SerializableStruct:
	var flag: bool = false
	func serialize(ctx: StreamContext) -> void:
		flag = ctx.bool_val(flag)


class SingleFloat extends SerializableStruct:
	var val: float = 0.0
	func serialize(ctx: StreamContext) -> void:
		val = ctx.float_val(val)


class SingleVec2 extends SerializableStruct:
	var val: Vector2 = Vector2.ZERO
	func serialize(ctx: StreamContext) -> void:
		val = ctx.vec2_val(val)


class SingleVec3 extends SerializableStruct:
	var val: Vector3 = Vector3.ZERO
	func serialize(ctx: StreamContext) -> void:
		val = ctx.vec3_val(val)


class SingleQuat extends SerializableStruct:
	var val: Quaternion = Quaternion.IDENTITY
	func serialize(ctx: StreamContext) -> void:
		val = ctx.quat_val(val)


class SingleColor extends SerializableStruct:
	var val: Color = Color.BLACK
	func serialize(ctx: StreamContext) -> void:
		val = ctx.color_val(val)


class SingleString extends SerializableStruct:
	var val: String = ""
	func serialize(ctx: StreamContext) -> void:
		val = ctx.string_val(val)


class SingleArrayInt extends SerializableStruct:
	static var DESC_ARR: TypeDesc = TypeDesc.array(TypeDesc.INT)
	var arr: Array = []
	func serialize(ctx: StreamContext) -> void:
		arr = ctx.field(arr, DESC_ARR)


class SingleOptInt extends SerializableStruct:
	static var DESC_OPT: TypeDesc = TypeDesc.optional(TypeDesc.INT)
	var val: Variant = null
	func serialize(ctx: StreamContext) -> void:
		val = ctx.field(val, DESC_OPT)


class NonOptionalStructHolder extends SerializableStruct:
	var inner: InnerStruct = null
	func serialize(ctx: StreamContext) -> void:
		inner = ctx.struct_val(inner, InnerStruct)


class NonOptionalUnionHolder extends SerializableStruct:
	static var DESC_UNION: TypeDesc = TypeDesc.union([DropAction, UseAction])
	var act: SerializableStruct = null
	func serialize(ctx: StreamContext) -> void:
		act = ctx.field(act, DESC_UNION)


class BadArrayHolder extends SerializableStruct:
	static var DESC_ARR: TypeDesc = TypeDesc.array(TypeDesc.INT)
	var arr: Variant = null
	func serialize(ctx: StreamContext) -> void:
		arr = ctx.field(arr, DESC_ARR)


class BadDictHolder extends SerializableStruct:
	static var DESC_DICT: TypeDesc = TypeDesc.dictionary(TypeDesc.INT, TypeDesc.BOOL)
	var d: Variant = null
	func serialize(ctx: StreamContext) -> void:
		d = ctx.field(d, DESC_DICT)


func _on_error(msg: String) -> void:
	_captured_errors.append(msg)


func _assert(cond: bool, label: String) -> void:
	if cond:
		_passed += 1
	else:
		_failed += 1
		printerr("FAIL: ", label)


func _bytes_to_hex(bytes: PackedByteArray) -> String:
	var parts: PackedStringArray = []
	for b in bytes:
		parts.append("%02X" % b)
	return " ".join(parts)


func _hex_to_bytes(hex: String) -> PackedByteArray:
	var bytes := PackedByteArray()
	for part in hex.split(" ", false):
		bytes.append(part.hex_to_int())
	return bytes


func _init() -> void:
	Serializer.ERROR_HANDLER = Callable(self, "_on_error")
	Serializer.LOG_ERRORS = true

	_test_happy_path_primitives()
	_test_happy_path_composed()
	_test_empty_marker_struct()
	_test_wire_example_1_player_move()
	_test_wire_example_2_inventory_action()
	_test_adversarial_decode()
	_test_write_guardrails()
	_test_error_handler_and_logging()
	_test_type_desc_validation()
	_test_action_migration()

	# Restore defaults
	Serializer.ERROR_HANDLER = null
	Serializer.LOG_ERRORS = true
	Serializer.MAX_PACKET_SIZE_BYTES = 65536
	Serializer.MAX_NESTING_DEPTH = 16

	print("Serializer tests finished: %d passed, %d failed" % [_passed, _failed])
	quit(0 if _failed == 0 else 1)


func _test_happy_path_primitives() -> void:
	var src := AllPrimitivesStruct.new()
	src.b_false = false
	src.b_true = true
	src.i_zero = 0
	src.i_neg = -1234567890123
	src.i_min = -9223372036854775808
	src.i_max = 9223372036854775807
	src.f_zero = 0.0
	src.f_neg = -42.5
	src.f_pi = 3.141592653589793
	src.s_empty = ""
	src.s_ascii = "hello world"
	src.s_utf8 = "goblins! 🗡️🔥 日本語 café"
	src.v2 = Vector2(-1.5, 2.25)
	src.v3 = Vector3(1.0, -2.0, 3.5)
	src.v2i = Vector2i(-10, 20)
	src.v3i = Vector3i(1, -2, 3)
	src.q = Quaternion(0.0, 0.70710677, 0.0, 0.70710677)
	src.c = Color(0.25, 0.5, 0.75, 1.0)
	src.e = SampleEnum.FALL

	var bytes = Serializer.encode(src)
	_assert(bytes is PackedByteArray, "AllPrimitives encode returns PackedByteArray")
	var dst: AllPrimitivesStruct = Serializer.decode(bytes, AllPrimitivesStruct)
	_assert(dst != null, "AllPrimitives decode non-null")
	_assert(dst.b_false == false and dst.b_true == true, "bool round-trip")
	_assert(dst.i_zero == 0 and dst.i_neg == src.i_neg, "int negative/zero round-trip")
	_assert(dst.i_min == src.i_min and dst.i_max == src.i_max, "int64 min/max round-trip")
	_assert(dst.f_zero == 0.0 and dst.f_neg == -42.5 and dst.f_pi == src.f_pi, "float round-trip")
	_assert(dst.s_empty == "" and dst.s_ascii == src.s_ascii and dst.s_utf8 == src.s_utf8, "string & utf8 emoji round-trip")
	_assert(dst.v2 == src.v2, "Vector2 round-trip")
	_assert(dst.v3 == src.v3, "Vector3 round-trip")
	_assert(dst.v2i == src.v2i, "Vector2i round-trip")
	_assert(dst.v3i == src.v3i, "Vector3i round-trip")
	_assert(dst.q.is_equal_approx(src.q), "Quaternion round-trip")
	_assert(dst.c.is_equal_approx(src.c), "Color round-trip")
	_assert(dst.e == SampleEnum.FALL, "Enum round-trip")


func _test_happy_path_composed() -> void:
	# Present optionals + populated collections
	var pkt := ComposedPacket.new()
	pkt.opt_int = 42
	var inner1 := InnerStruct.new()
	inner1.tag = "alpha"
	inner1.score = 100
	var inner2 := InnerStruct.new()
	inner2.tag = "beta"
	inner2.score = -7
	pkt.opt_struct = inner1
	var drop := DropAction.new()
	drop.item_id = 99
	pkt.opt_union = drop
	var mid := MidStruct.new()
	mid.inner = inner2
	mid.flag = true
	pkt.mid = mid
	pkt.typed_ints = [1, 2, -3]
	pkt.dict_str_arr = {"group": [inner1, inner2], "empty": []}
	pkt.typed_dict = {"a": 1, "b": -2}
	pkt.enum_val_field = SampleEnum.RUN

	var bytes = Serializer.encode(pkt)
	_assert(bytes is PackedByteArray, "ComposedPacket encode ok")
	var decoded: ComposedPacket = Serializer.decode(bytes, ComposedPacket)
	_assert(decoded != null, "ComposedPacket decode ok")
	_assert(decoded.opt_int == 42, "Optional(int) present")
	_assert(decoded.opt_struct != null and decoded.opt_struct.tag == "alpha" and decoded.opt_struct.score == 100, "Optional(Struct) present")
	_assert(decoded.opt_union is DropAction and (decoded.opt_union as DropAction).item_id == 99, "Optional(Union) present")
	_assert(decoded.mid != null and decoded.mid.flag == true and decoded.mid.inner.tag == "beta", "Nested 3-level struct")
	_assert(decoded.typed_ints == [1, 2, -3], "Typed Array[int] round-trip")
	_assert(decoded.dict_str_arr.has("group") and decoded.dict_str_arr["group"].size() == 2, "Dict(String, Array(Struct))")
	_assert(decoded.dict_str_arr["group"][1].score == -7, "Dict inner struct field")
	_assert(decoded.dict_str_arr["empty"].size() == 0, "Dict empty inner array")
	_assert(decoded.typed_dict == {"a": 1, "b": -2}, "Typed Dictionary[String, int]")
	_assert(decoded.enum_val_field == SampleEnum.RUN, "Enum descriptor round-trip")

	# Null optionals + empty collections
	var pkt2 := ComposedPacket.new()
	pkt2.opt_int = null
	pkt2.opt_struct = null
	pkt2.opt_union = null
	var mid2 := MidStruct.new()
	mid2.inner = InnerStruct.new()
	pkt2.mid = mid2
	pkt2.typed_ints = []
	pkt2.dict_str_arr = {}
	pkt2.typed_dict = {}
	pkt2.enum_val_field = SampleEnum.IDLE

	var bytes2 = Serializer.encode(pkt2)
	_assert(bytes2 is PackedByteArray, "ComposedPacket null/empty encode ok")
	var decoded2: ComposedPacket = Serializer.decode(bytes2, ComposedPacket)
	_assert(decoded2 != null, "ComposedPacket null/empty decode ok")
	_assert(decoded2.opt_int == null and decoded2.opt_struct == null and decoded2.opt_union == null, "Optional null states")
	_assert(decoded2.typed_ints.is_empty() and decoded2.dict_str_arr.is_empty() and decoded2.typed_dict.is_empty(), "Empty collections")


func _test_empty_marker_struct() -> void:
	var marker := EmptyStruct.new()
	var bytes = Serializer.encode(marker)
	_assert(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 0, "EmptyStruct encodes to 0-byte PackedByteArray (not null)")
	var decoded = Serializer.decode(bytes, EmptyStruct)
	_assert(decoded is EmptyStruct, "EmptyStruct decodes from 0 bytes")


func _test_wire_example_1_player_move() -> void:
	var pkt := PlayerMovePacket.new()
	pkt.tick = 1024
	pkt.position = Vector3(1.0, 0.0, -2.0)
	pkt.is_sprinting = true

	var bytes = Serializer.encode(pkt)
	var expected_hex := "00 04 00 00 00 00 00 00 00 00 80 3F 00 00 00 00 00 00 00 C0 01"
	_assert(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 21, "Example 1 size == 21")
	_assert(_bytes_to_hex(bytes) == expected_hex, "Example 1 exact hex match (got %s)" % _bytes_to_hex(bytes))

	var decoded: PlayerMovePacket = Serializer.decode(_hex_to_bytes(expected_hex), PlayerMovePacket)
	_assert(decoded != null and decoded.tick == 1024 and decoded.position == Vector3(1.0, 0.0, -2.0) and decoded.is_sprinting == true, "Example 1 decode from spec hex")


func _test_wire_example_2_inventory_action() -> void:
	var pkt := InventoryActionPacket.new()
	pkt.label = "Hi"
	var use_act := UseAction.new()
	use_act.slot_index = 3
	pkt.action = use_act
	pkt.slots = [[10], []]

	var bytes = Serializer.encode(pkt)
	var expected_hex := "01 02 00 00 00 48 69 01 03 00 00 00 00 00 00 00 02 00 00 00 01 00 00 00 0A 00 00 00 00 00 00 00 00 00 00 00"
	_assert(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 36, "Example 2 size == 36")
	_assert(_bytes_to_hex(bytes) == expected_hex, "Example 2 exact hex match (got %s)" % _bytes_to_hex(bytes))

	var decoded: InventoryActionPacket = Serializer.decode(_hex_to_bytes(expected_hex), InventoryActionPacket)
	_assert(decoded != null and decoded.label == "Hi" and decoded.action is UseAction and (decoded.action as UseAction).slot_index == 3, "Example 2 decode fields")
	_assert(decoded.slots == [[10], []], "Example 2 nested slots")

	# Null label variant (30 bytes)
	pkt.label = null
	var null_bytes = Serializer.encode(pkt)
	_assert(null_bytes is PackedByteArray and (null_bytes as PackedByteArray).size() == 30, "Example 2 null label size == 30")
	_assert(null_bytes[0] == 0, "Example 2 null label flag == 0")
	var decoded_null: InventoryActionPacket = Serializer.decode(null_bytes, InventoryActionPacket)
	_assert(decoded_null != null and decoded_null.label == null and decoded_null.action is UseAction, "Example 2 null label decode")


func _test_adversarial_decode() -> void:
	# Empty buffer for non-empty struct
	_assert(Serializer.decode(PackedByteArray(), PlayerMovePacket) == null, "Empty buffer rejected")

	# Packet exceeding MAX_PACKET_SIZE_BYTES by 1
	var oversized := PackedByteArray()
	oversized.resize(Serializer.MAX_PACKET_SIZE_BYTES + 1)
	_assert(Serializer.decode(oversized, EmptyStruct) == null, "Oversized packet rejected")

	# Truncation of valid packet by 1 byte
	var move := PlayerMovePacket.new()
	move.tick = 5
	var move_bytes: PackedByteArray = Serializer.encode(move)
	_assert(Serializer.decode(move_bytes.slice(0, move_bytes.size() - 1), PlayerMovePacket) == null, "Truncated PlayerMovePacket rejected")

	# Trailing garbage
	var with_garbage := move_bytes.duplicate()
	with_garbage.append(0x00)
	_assert(Serializer.decode(with_garbage, PlayerMovePacket) == null, "Trailing garbage rejected")

	# Bool bytes 2 and 255
	_assert(Serializer.decode(PackedByteArray([2]), SingleBool) == null, "Bool 2 rejected")
	_assert(Serializer.decode(PackedByteArray([255]), SingleBool) == null, "Bool 255 rejected")

	# Optional flag 2
	_assert(Serializer.decode(PackedByteArray([2]), SingleOptInt) == null, "Optional flag 2 rejected")

	# NaN / +Inf / -Inf in float, Vector2, Vector3, Quaternion, Color
	for bad_f in [NAN, INF, -INF]:
		var fb := StreamPeerBuffer.new()
		fb.big_endian = false
		fb.put_double(bad_f)
		_assert(Serializer.decode(fb.data_array, SingleFloat) == null, "Bad float rejected: %s" % str(bad_f))

		var v2b := StreamPeerBuffer.new()
		v2b.big_endian = false
		v2b.put_float(0.0)
		v2b.put_float(bad_f)
		_assert(Serializer.decode(v2b.data_array, SingleVec2) == null, "Bad Vector2 rejected: %s" % str(bad_f))

		var v3b := StreamPeerBuffer.new()
		v3b.big_endian = false
		v3b.put_float(0.0)
		v3b.put_float(bad_f)
		v3b.put_float(0.0)
		_assert(Serializer.decode(v3b.data_array, SingleVec3) == null, "Bad Vector3 rejected: %s" % str(bad_f))

		var qb := StreamPeerBuffer.new()
		qb.big_endian = false
		qb.put_float(0.0)
		qb.put_float(0.0)
		qb.put_float(bad_f)
		qb.put_float(1.0)
		_assert(Serializer.decode(qb.data_array, SingleQuat) == null, "Bad Quaternion rejected: %s" % str(bad_f))

		var cb := StreamPeerBuffer.new()
		cb.big_endian = false
		cb.put_float(1.0)
		cb.put_float(1.0)
		cb.put_float(1.0)
		cb.put_float(bad_f)
		_assert(Serializer.decode(cb.data_array, SingleColor) == null, "Bad Color rejected: %s" % str(bad_f))

	# Invalid UTF-8 sequences
	var bad_utf8_cases := [
		PackedByteArray([0xFF, 0xFE]),             # Invalid start bytes
		PackedByteArray([0xC0, 0xAF]),             # Overlong '/'
		PackedByteArray([0xED, 0xA0, 0x80]),       # UTF-16 surrogate half
		PackedByteArray([0xC2]),                   # Truncated 2-byte sequence
	]
	for bad_raw in bad_utf8_cases:
		var sb := StreamPeerBuffer.new()
		sb.big_endian = false
		sb.put_u32(bad_raw.size())
		sb.put_data(bad_raw)
		_assert(Serializer.decode(sb.data_array, SingleString) == null, "Invalid UTF-8 rejected: %s" % _bytes_to_hex(bad_raw))

	# Out-of-range enum
	var eb := StreamPeerBuffer.new()
	eb.big_endian = false
	eb.put_32(999)
	_assert(Serializer.decode(eb.data_array, Action) == null, "Out-of-range enum rejected")

	# Out-of-range union tag
	var inv_bad_union := _hex_to_bytes("01 02 00 00 00 48 69 05 03 00 00 00 00 00 00 00 02 00 00 00 01 00 00 00 0A 00 00 00 00 00 00 00 00 00 00 00")
	_assert(Serializer.decode(inv_bad_union, InventoryActionPacket) == null, "Invalid union tag rejected")

	# Allocation bomb: String
	var bomb_str := _hex_to_bytes("FF FF FF 7F 41 42 43 44")
	_assert(Serializer.decode(bomb_str, SingleString) == null, "String allocation bomb rejected")

	# Allocation bomb: Array (spec Example 3.1)
	var bomb_arr := _hex_to_bytes("FF FF FF 7F 00 00 00 00")
	_assert(Serializer.decode(bomb_arr, SingleArrayInt) == null, "Array allocation bomb rejected")

	# Allocation bomb: Dictionary
	var bomb_dict := _hex_to_bytes("05 00 00 00 00 00 00 00 00")
	_assert(Serializer.decode(bomb_dict, DictIntBoolPacket) == null, "Dictionary allocation bomb rejected")

	# Duplicate dictionary key (spec Example 3.4)
	var dup_dict := StreamPeerBuffer.new()
	dup_dict.big_endian = false
	dup_dict.put_u32(2)
	dup_dict.put_64(5)
	dup_dict.put_u8(1)
	dup_dict.put_64(5)
	dup_dict.put_u8(0)
	_assert(Serializer.decode(dup_dict.data_array, DictIntBoolPacket) == null, "Duplicate dictionary key rejected")

	# Deeply nested recursive union exceeding MAX_NESTING_DEPTH
	var deep := StreamPeerBuffer.new()
	deep.big_endian = false
	for i in range(Serializer.MAX_NESTING_DEPTH + 2):
		deep.put_u8(1) # Optional present
		deep.put_u8(0) # Union tag 0 -> RecursiveNode
	deep.put_u8(0) # Optional null terminator
	_assert(Serializer.decode(deep.data_array, RecursiveNode) == null, "Excessive nesting depth on decode rejected")


func _test_write_guardrails() -> void:
	# Null non-optional struct, union, array, dictionary
	_assert(Serializer.encode(NonOptionalStructHolder.new()) == null, "Null non-optional struct rejected on write")
	_assert(Serializer.encode(NonOptionalUnionHolder.new()) == null, "Null non-optional union rejected on write")
	_assert(Serializer.encode(BadArrayHolder.new()) == null, "Null non-optional array rejected on write")
	_assert(Serializer.encode(BadDictHolder.new()) == null, "Null non-optional dict rejected on write")

	# NaN / Inf float & vector
	var sf := SingleFloat.new()
	sf.val = NAN
	_assert(Serializer.encode(sf) == null, "NaN float rejected on write")
	sf.val = INF
	_assert(Serializer.encode(sf) == null, "INF float rejected on write")
	var sv3 := SingleVec3.new()
	sv3.val = Vector3(0.0, -INF, 0.0)
	_assert(Serializer.encode(sv3) == null, "-INF Vector3 rejected on write")

	# Invalid enum integer
	var bad_action := Action.new(999 as Action.Name)
	_assert(Serializer.encode(bad_action) == null, "Invalid enum value rejected on write")

	# Struct not in union allow-list
	var inv := InventoryActionPacket.new()
	inv.action = UnlistedAction.new()
	_assert(Serializer.encode(inv) == null, "Unlisted union struct rejected on write")

	# Circular struct reference caught by MAX_NESTING_DEPTH
	var node := RecursiveNode.new()
	node.child = node
	_assert(Serializer.encode(node) == null, "Circular reference rejected on write")

	# Payload larger than MAX_PACKET_SIZE_BYTES
	var big := SingleString.new()
	big.val = "A".repeat(Serializer.MAX_PACKET_SIZE_BYTES)
	_assert(Serializer.encode(big) == null, "Oversized payload rejected on write")

	# Null / non-SerializableStruct passed to encode
	_assert(Serializer.encode(null) == null, "Null root rejected on encode")
	_assert(Serializer.encode(RefCounted.new()) == null, "Non-SerializableStruct root rejected on encode")


func _test_error_handler_and_logging() -> void:
	_captured_errors.clear()
	Serializer.ERROR_HANDLER = Callable(self, "_on_error")
	Serializer.decode(PackedByteArray(), PlayerMovePacket)
	_assert(_captured_errors.size() == 1, "ERROR_HANDLER receives failure reason")

	_captured_errors.clear()
	Serializer.ERROR_HANDLER = null
	Serializer.LOG_ERRORS = false
	_assert(Serializer.decode(PackedByteArray(), PlayerMovePacket) == null, "Decode fails silently when LOG_ERRORS is false")
	Serializer.LOG_ERRORS = true
	Serializer.ERROR_HANDLER = Callable(self, "_on_error")


func _test_type_desc_validation() -> void:
	print("Note: The next 5 [TypeDesc] push_error lines are expected from invalid-descriptor tests.")
	_assert(TypeDesc.optional(TypeDesc.optional(TypeDesc.INT)) == null, "Double optional rejected")
	_assert(TypeDesc.dictionary(TypeDesc.struct_type(InnerStruct), TypeDesc.INT) == null, "Struct dict key rejected")
	_assert(TypeDesc.union([DropAction, DropAction]) == null, "Duplicate union script rejected")
	_assert(TypeDesc.union([]) == null, "Empty union rejected")
	_assert(TypeDesc.enum_type([]) == null, "Empty enum rejected")


func _test_action_migration() -> void:
	for enum_name in Action.Name.keys():
		var val: Action.Name = Action.Name[enum_name]
		var a := Action.new(val)
		var bytes = Serializer.encode(a)
		_assert(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 4, "Action(%s) encodes to 4 bytes" % enum_name)
		var decoded: Action = Serializer.decode(bytes, Action)
		_assert(decoded != null and decoded.name == val, "Action(%s) round-trip" % enum_name)
