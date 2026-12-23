class_name SerializerTest
extends GdUnitTestSuite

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


func before_test() -> void:
	_captured_errors.clear()
	Serializer.ERROR_HANDLER = Callable(self, "_on_error")
	Serializer.LOG_ERRORS = true
	Serializer.MAX_PACKET_SIZE_BYTES = 65536
	Serializer.MAX_NESTING_DEPTH = 16


func after_test() -> void:
	Serializer.ERROR_HANDLER = null
	Serializer.LOG_ERRORS = true
	Serializer.MAX_PACKET_SIZE_BYTES = 65536
	Serializer.MAX_NESTING_DEPTH = 16
	_captured_errors.clear()


func test_happy_path_primitives() -> void:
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
	assert_bool(bytes is PackedByteArray).override_failure_message("AllPrimitives encode returns PackedByteArray").is_true()
	var dst: AllPrimitivesStruct = Serializer.decode(bytes, AllPrimitivesStruct)
	assert_object(dst).override_failure_message("AllPrimitives decode non-null").is_not_null()
	assert_bool(dst.b_false).override_failure_message("bool false round-trip").is_false()
	assert_bool(dst.b_true).override_failure_message("bool true round-trip").is_true()
	assert_int(dst.i_zero).override_failure_message("int zero round-trip").is_equal(0)
	assert_int(dst.i_neg).override_failure_message("int negative round-trip").is_equal(src.i_neg)
	assert_int(dst.i_min).override_failure_message("int64 min round-trip").is_equal(src.i_min)
	assert_int(dst.i_max).override_failure_message("int64 max round-trip").is_equal(src.i_max)
	assert_float(dst.f_zero).override_failure_message("float zero round-trip").is_equal(0.0)
	assert_float(dst.f_neg).override_failure_message("float neg round-trip").is_equal(-42.5)
	assert_float(dst.f_pi).override_failure_message("float pi round-trip").is_equal(src.f_pi)
	assert_str(dst.s_empty).override_failure_message("empty string round-trip").is_equal("")
	assert_str(dst.s_ascii).override_failure_message("ascii string round-trip").is_equal(src.s_ascii)
	assert_str(dst.s_utf8).override_failure_message("utf8 emoji string round-trip").is_equal(src.s_utf8)
	assert_that(dst.v2).override_failure_message("Vector2 round-trip").is_equal(src.v2)
	assert_that(dst.v3).override_failure_message("Vector3 round-trip").is_equal(src.v3)
	assert_that(dst.v2i).override_failure_message("Vector2i round-trip").is_equal(src.v2i)
	assert_that(dst.v3i).override_failure_message("Vector3i round-trip").is_equal(src.v3i)
	assert_bool(dst.q.is_equal_approx(src.q)).override_failure_message("Quaternion round-trip").is_true()
	assert_bool(dst.c.is_equal_approx(src.c)).override_failure_message("Color round-trip").is_true()
	assert_int(dst.e).override_failure_message("Enum round-trip").is_equal(SampleEnum.FALL)


func test_happy_path_composed() -> void:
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
	assert_bool(bytes is PackedByteArray).override_failure_message("ComposedPacket encode ok").is_true()
	var decoded: ComposedPacket = Serializer.decode(bytes, ComposedPacket)
	assert_object(decoded).override_failure_message("ComposedPacket decode ok").is_not_null()
	assert_that(decoded.opt_int).override_failure_message("Optional(int) present").is_equal(42)
	assert_bool(decoded.opt_struct != null and decoded.opt_struct.tag == "alpha" and decoded.opt_struct.score == 100).override_failure_message("Optional(Struct) present").is_true()
	assert_bool(decoded.opt_union is DropAction and (decoded.opt_union as DropAction).item_id == 99).override_failure_message("Optional(Union) present").is_true()
	assert_bool(decoded.mid != null and decoded.mid.flag == true and decoded.mid.inner.tag == "beta").override_failure_message("Nested 3-level struct").is_true()
	assert_bool(decoded.typed_ints == [1, 2, -3]).override_failure_message("Typed Array[int] round-trip").is_true()
	assert_bool(decoded.dict_str_arr.has("group") and decoded.dict_str_arr["group"].size() == 2).override_failure_message("Dict(String, Array(Struct))").is_true()
	assert_int(decoded.dict_str_arr["group"][1].score).override_failure_message("Dict inner struct field").is_equal(-7)
	assert_int(decoded.dict_str_arr["empty"].size()).override_failure_message("Dict empty inner array").is_equal(0)
	assert_bool(decoded.typed_dict == {"a": 1, "b": -2}).override_failure_message("Typed Dictionary[String, int]").is_true()
	assert_int(decoded.enum_val_field).override_failure_message("Enum descriptor round-trip").is_equal(SampleEnum.RUN)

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
	assert_bool(bytes2 is PackedByteArray).override_failure_message("ComposedPacket null/empty encode ok").is_true()
	var decoded2: ComposedPacket = Serializer.decode(bytes2, ComposedPacket)
	assert_object(decoded2).override_failure_message("ComposedPacket null/empty decode ok").is_not_null()
	assert_that(decoded2.opt_int).override_failure_message("Optional(int) null").is_null()
	assert_object(decoded2.opt_struct).override_failure_message("Optional(Struct) null").is_null()
	assert_object(decoded2.opt_union).override_failure_message("Optional(Union) null").is_null()
	assert_bool(decoded2.typed_ints.is_empty()).override_failure_message("Empty typed_ints").is_true()
	assert_bool(decoded2.dict_str_arr.is_empty()).override_failure_message("Empty dict_str_arr").is_true()
	assert_bool(decoded2.typed_dict.is_empty()).override_failure_message("Empty typed_dict").is_true()


func test_empty_marker_struct() -> void:
	var marker := EmptyStruct.new()
	var bytes = Serializer.encode(marker)
	assert_bool(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 0).override_failure_message("EmptyStruct encodes to 0-byte PackedByteArray (not null)").is_true()
	var decoded = Serializer.decode(bytes, EmptyStruct)
	assert_bool(decoded is EmptyStruct).override_failure_message("EmptyStruct decodes from 0 bytes").is_true()


func test_wire_example_1_player_move() -> void:
	var pkt := PlayerMovePacket.new()
	pkt.tick = 1024
	pkt.position = Vector3(1.0, 0.0, -2.0)
	pkt.is_sprinting = true

	var bytes = Serializer.encode(pkt)
	var expected_hex := "00 04 00 00 00 00 00 00 00 00 80 3F 00 00 00 00 00 00 00 C0 01"
	assert_bool(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 21).override_failure_message("Example 1 size == 21").is_true()
	assert_str(_bytes_to_hex(bytes)).override_failure_message("Example 1 exact hex match").is_equal(expected_hex)

	var decoded: PlayerMovePacket = Serializer.decode(_hex_to_bytes(expected_hex), PlayerMovePacket)
	assert_bool(decoded != null and decoded.tick == 1024 and decoded.position == Vector3(1.0, 0.0, -2.0) and decoded.is_sprinting == true).override_failure_message("Example 1 decode from spec hex").is_true()


func test_wire_example_2_inventory_action() -> void:
	var pkt := InventoryActionPacket.new()
	pkt.label = "Hi"
	var use_act := UseAction.new()
	use_act.slot_index = 3
	pkt.action = use_act
	pkt.slots = [[10], []]

	var bytes = Serializer.encode(pkt)
	var expected_hex := "01 02 00 00 00 48 69 01 03 00 00 00 00 00 00 00 02 00 00 00 01 00 00 00 0A 00 00 00 00 00 00 00 00 00 00 00"
	assert_bool(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 36).override_failure_message("Example 2 size == 36").is_true()
	assert_str(_bytes_to_hex(bytes)).override_failure_message("Example 2 exact hex match").is_equal(expected_hex)

	var decoded: InventoryActionPacket = Serializer.decode(_hex_to_bytes(expected_hex), InventoryActionPacket)
	assert_bool(decoded != null and decoded.label == "Hi" and decoded.action is UseAction and (decoded.action as UseAction).slot_index == 3).override_failure_message("Example 2 decode fields").is_true()
	assert_bool(decoded.slots == [[10], []]).override_failure_message("Example 2 nested slots").is_true()

	# Null label variant (30 bytes)
	pkt.label = null
	var null_bytes = Serializer.encode(pkt)
	assert_bool(null_bytes is PackedByteArray and (null_bytes as PackedByteArray).size() == 30).override_failure_message("Example 2 null label size == 30").is_true()
	assert_int(null_bytes[0]).override_failure_message("Example 2 null label flag == 0").is_equal(0)
	var decoded_null: InventoryActionPacket = Serializer.decode(null_bytes, InventoryActionPacket)
	assert_bool(decoded_null != null and decoded_null.label == null and decoded_null.action is UseAction).override_failure_message("Example 2 null label decode").is_true()


func test_adversarial_decode() -> void:
	# Empty buffer for non-empty struct
	assert_that(Serializer.decode(PackedByteArray(), PlayerMovePacket)).override_failure_message("Empty buffer rejected").is_null()

	# Packet exceeding MAX_PACKET_SIZE_BYTES by 1
	var oversized := PackedByteArray()
	oversized.resize(Serializer.MAX_PACKET_SIZE_BYTES + 1)
	assert_that(Serializer.decode(oversized, EmptyStruct)).override_failure_message("Oversized packet rejected").is_null()

	# Truncation of valid packet by 1 byte
	var move := PlayerMovePacket.new()
	move.tick = 5
	var move_bytes: PackedByteArray = Serializer.encode(move)
	assert_that(Serializer.decode(move_bytes.slice(0, move_bytes.size() - 1), PlayerMovePacket)).override_failure_message("Truncated PlayerMovePacket rejected").is_null()

	# Trailing garbage
	var with_garbage := move_bytes.duplicate()
	with_garbage.append(0x00)
	assert_that(Serializer.decode(with_garbage, PlayerMovePacket)).override_failure_message("Trailing garbage rejected").is_null()

	# Bool bytes 2 and 255
	assert_that(Serializer.decode(PackedByteArray([2]), SingleBool)).override_failure_message("Bool 2 rejected").is_null()
	assert_that(Serializer.decode(PackedByteArray([255]), SingleBool)).override_failure_message("Bool 255 rejected").is_null()

	# Optional flag 2
	assert_that(Serializer.decode(PackedByteArray([2]), SingleOptInt)).override_failure_message("Optional flag 2 rejected").is_null()

	# NaN / +Inf / -Inf in float, Vector2, Vector3, Quaternion, Color
	for bad_f in [NAN, INF, -INF]:
		var fb := StreamPeerBuffer.new()
		fb.big_endian = false
		fb.put_double(bad_f)
		assert_that(Serializer.decode(fb.data_array, SingleFloat)).override_failure_message("Bad float rejected: %s" % str(bad_f)).is_null()

		var v2b := StreamPeerBuffer.new()
		v2b.big_endian = false
		v2b.put_float(0.0)
		v2b.put_float(bad_f)
		assert_that(Serializer.decode(v2b.data_array, SingleVec2)).override_failure_message("Bad Vector2 rejected: %s" % str(bad_f)).is_null()

		var v3b := StreamPeerBuffer.new()
		v3b.big_endian = false
		v3b.put_float(0.0)
		v3b.put_float(bad_f)
		v3b.put_float(0.0)
		assert_that(Serializer.decode(v3b.data_array, SingleVec3)).override_failure_message("Bad Vector3 rejected: %s" % str(bad_f)).is_null()

		var qb := StreamPeerBuffer.new()
		qb.big_endian = false
		qb.put_float(0.0)
		qb.put_float(0.0)
		qb.put_float(bad_f)
		qb.put_float(1.0)
		assert_that(Serializer.decode(qb.data_array, SingleQuat)).override_failure_message("Bad Quaternion rejected: %s" % str(bad_f)).is_null()

		var cb := StreamPeerBuffer.new()
		cb.big_endian = false
		cb.put_float(1.0)
		cb.put_float(1.0)
		cb.put_float(1.0)
		cb.put_float(bad_f)
		assert_that(Serializer.decode(cb.data_array, SingleColor)).override_failure_message("Bad Color rejected: %s" % str(bad_f)).is_null()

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
		assert_that(Serializer.decode(sb.data_array, SingleString)).override_failure_message("Invalid UTF-8 rejected: %s" % _bytes_to_hex(bad_raw)).is_null()

	# Out-of-range enum
	var eb := StreamPeerBuffer.new()
	eb.big_endian = false
	eb.put_32(999)
	assert_that(Serializer.decode(eb.data_array, Action)).override_failure_message("Out-of-range enum rejected").is_null()

	# Out-of-range union tag
	var inv_bad_union := _hex_to_bytes("01 02 00 00 00 48 69 05 03 00 00 00 00 00 00 00 02 00 00 00 01 00 00 00 0A 00 00 00 00 00 00 00 00 00 00 00")
	assert_that(Serializer.decode(inv_bad_union, InventoryActionPacket)).override_failure_message("Invalid union tag rejected").is_null()

	# Allocation bomb: String
	var bomb_str := _hex_to_bytes("FF FF FF 7F 41 42 43 44")
	assert_that(Serializer.decode(bomb_str, SingleString)).override_failure_message("String allocation bomb rejected").is_null()

	# Allocation bomb: Array (spec Example 3.1)
	var bomb_arr := _hex_to_bytes("FF FF FF 7F 00 00 00 00")
	assert_that(Serializer.decode(bomb_arr, SingleArrayInt)).override_failure_message("Array allocation bomb rejected").is_null()

	# Allocation bomb: Dictionary
	var bomb_dict := _hex_to_bytes("05 00 00 00 00 00 00 00 00")
	assert_that(Serializer.decode(bomb_dict, DictIntBoolPacket)).override_failure_message("Dictionary allocation bomb rejected").is_null()

	# Duplicate dictionary key (spec Example 3.4)
	var dup_dict := StreamPeerBuffer.new()
	dup_dict.big_endian = false
	dup_dict.put_u32(2)
	dup_dict.put_64(5)
	dup_dict.put_u8(1)
	dup_dict.put_64(5)
	dup_dict.put_u8(0)
	assert_that(Serializer.decode(dup_dict.data_array, DictIntBoolPacket)).override_failure_message("Duplicate dictionary key rejected").is_null()

	# Deeply nested recursive union exceeding MAX_NESTING_DEPTH
	var deep := StreamPeerBuffer.new()
	deep.big_endian = false
	for i in range(Serializer.MAX_NESTING_DEPTH + 2):
		deep.put_u8(1) # Optional present
		deep.put_u8(0) # Union tag 0 -> RecursiveNode
	deep.put_u8(0) # Optional null terminator
	assert_that(Serializer.decode(deep.data_array, RecursiveNode)).override_failure_message("Excessive nesting depth on decode rejected").is_null()


func test_write_guardrails() -> void:
	# Null non-optional struct, union, array, dictionary
	assert_that(Serializer.encode(NonOptionalStructHolder.new())).override_failure_message("Null non-optional struct rejected on write").is_null()
	assert_that(Serializer.encode(NonOptionalUnionHolder.new())).override_failure_message("Null non-optional union rejected on write").is_null()
	assert_that(Serializer.encode(BadArrayHolder.new())).override_failure_message("Null non-optional array rejected on write").is_null()
	assert_that(Serializer.encode(BadDictHolder.new())).override_failure_message("Null non-optional dict rejected on write").is_null()

	# NaN / Inf float & vector
	var sf := SingleFloat.new()
	sf.val = NAN
	assert_that(Serializer.encode(sf)).override_failure_message("NaN float rejected on write").is_null()
	sf.val = INF
	assert_that(Serializer.encode(sf)).override_failure_message("INF float rejected on write").is_null()
	var sv3 := SingleVec3.new()
	sv3.val = Vector3(0.0, -INF, 0.0)
	assert_that(Serializer.encode(sv3)).override_failure_message("-INF Vector3 rejected on write").is_null()

	# Invalid enum integer
	var bad_action := Action.new(999 as Action.Name)
	assert_that(Serializer.encode(bad_action)).override_failure_message("Invalid enum value rejected on write").is_null()

	# Struct not in union allow-list
	var inv := InventoryActionPacket.new()
	inv.action = UnlistedAction.new()
	assert_that(Serializer.encode(inv)).override_failure_message("Unlisted union struct rejected on write").is_null()

	# Circular struct reference caught by MAX_NESTING_DEPTH
	var node := RecursiveNode.new()
	node.child = node
	assert_that(Serializer.encode(node)).override_failure_message("Circular reference rejected on write").is_null()

	# Payload larger than MAX_PACKET_SIZE_BYTES
	var big := SingleString.new()
	big.val = "A".repeat(Serializer.MAX_PACKET_SIZE_BYTES)
	assert_that(Serializer.encode(big)).override_failure_message("Oversized payload rejected on write").is_null()

	# Null / non-SerializableStruct passed to encode
	assert_that(Serializer.encode(null)).override_failure_message("Null root rejected on encode").is_null()
	assert_that(Serializer.encode(RefCounted.new())).override_failure_message("Non-SerializableStruct root rejected on encode").is_null()


func test_error_handler_and_logging() -> void:
	_captured_errors.clear()
	Serializer.ERROR_HANDLER = Callable(self, "_on_error")
	Serializer.decode(PackedByteArray(), PlayerMovePacket)
	assert_int(_captured_errors.size()).override_failure_message("ERROR_HANDLER receives failure reason").is_equal(1)

	_captured_errors.clear()
	Serializer.ERROR_HANDLER = null
	Serializer.LOG_ERRORS = false
	assert_that(Serializer.decode(PackedByteArray(), PlayerMovePacket)).override_failure_message("Decode fails silently when LOG_ERRORS is false").is_null()


func test_type_desc_validation() -> void:
	assert_that(TypeDesc.optional(TypeDesc.optional(TypeDesc.INT))).override_failure_message("Double optional rejected").is_null()
	assert_that(TypeDesc.dictionary(TypeDesc.struct_type(InnerStruct), TypeDesc.INT)).override_failure_message("Struct dict key rejected").is_null()
	assert_that(TypeDesc.union([DropAction, DropAction])).override_failure_message("Duplicate union script rejected").is_null()
	assert_that(TypeDesc.union([])).override_failure_message("Empty union rejected").is_null()
	assert_that(TypeDesc.enum_type([])).override_failure_message("Empty enum rejected").is_null()


func test_action_migration() -> void:
	for enum_name in Action.Name.keys():
		var val: Action.Name = Action.Name[enum_name]
		var a := Action.new(val)
		var bytes = Serializer.encode(a)
		assert_bool(bytes is PackedByteArray and (bytes as PackedByteArray).size() == 4).override_failure_message("Action(%s) encodes to 4 bytes" % enum_name).is_true()
		var decoded: Action = Serializer.decode(bytes, Action)
		assert_bool(decoded != null and decoded.name == val).override_failure_message("Action(%s) round-trip" % enum_name).is_true()
