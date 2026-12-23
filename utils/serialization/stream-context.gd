class_name StreamContext
extends RefCounted

enum Mode { READ, WRITE }

const INT32_MIN: int = -2147483648
const INT32_MAX: int = 2147483647

var mode: Mode
var buffer: StreamPeerBuffer
var depth: int = 0
var has_error: bool = false
var error_message: String = ""

var _max_nesting_depth: int
var _max_packet_size: int


func _init(p_mode: Mode, p_buffer: StreamPeerBuffer, p_max_nesting_depth: int, p_max_packet_size: int) -> void:
	mode = p_mode
	buffer = p_buffer
	buffer.big_endian = false
	_max_nesting_depth = p_max_nesting_depth
	_max_packet_size = p_max_packet_size


func fail(reason: String, fallback_value: Variant = null) -> Variant:
	if not has_error:
		has_error = true
		error_message = reason
	return fallback_value


func _remaining() -> int:
	return buffer.get_size() - buffer.get_position()


func _can_write(byte_count: int) -> bool:
	return buffer.get_size() + byte_count <= _max_packet_size


static func is_valid_utf8(bytes: PackedByteArray) -> bool:
	var n: int = bytes.size()
	var i: int = 0
	while i < n:
		var b0: int = bytes[i]
		if b0 <= 0x7F:
			i += 1
		elif b0 >= 0xC2 and b0 <= 0xDF:
			if i + 1 >= n:
				return false
			if (bytes[i + 1] & 0xC0) != 0x80:
				return false
			i += 2
		elif b0 >= 0xE0 and b0 <= 0xEF:
			if i + 2 >= n:
				return false
			var b1: int = bytes[i + 1]
			var b2: int = bytes[i + 2]
			if (b1 & 0xC0) != 0x80 or (b2 & 0xC0) != 0x80:
				return false
			if b0 == 0xE0 and b1 < 0xA0:
				return false
			if b0 == 0xED and b1 > 0x9F:
				return false
			i += 3
		elif b0 >= 0xF0 and b0 <= 0xF4:
			if i + 3 >= n:
				return false
			var b1: int = bytes[i + 1]
			var b2: int = bytes[i + 2]
			var b3: int = bytes[i + 3]
			if (b1 & 0xC0) != 0x80 or (b2 & 0xC0) != 0x80 or (b3 & 0xC0) != 0x80:
				return false
			if b0 == 0xF0 and b1 < 0x90:
				return false
			if b0 == 0xF4 and b1 > 0x8F:
				return false
			i += 4
		else:
			return false
	return true


func bool_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_BOOL:
			return fail("Expected bool on write", value)
		if not _can_write(1):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_u8(1 if value else 0)
		return value
	else:
		if _remaining() < 1:
			return fail("Unexpected end of buffer reading bool", value)
		var b: int = buffer.get_u8()
		if b == 0:
			return false
		elif b == 1:
			return true
		return fail("Invalid bool byte: %d" % b, value)


func int_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_INT:
			return fail("Expected int on write", value)
		if not _can_write(8):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_64(value)
		return value
	else:
		if _remaining() < 8:
			return fail("Unexpected end of buffer reading int", value)
		return buffer.get_64()


func float_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_FLOAT:
			return fail("Expected float on write", value)
		if not is_finite(value):
			return fail("Non-finite float on write", value)
		if not _can_write(8):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_double(value)
		return value
	else:
		if _remaining() < 8:
			return fail("Unexpected end of buffer reading float", value)
		var f: float = buffer.get_double()
		if not is_finite(f):
			return fail("Non-finite float on read", value)
		return f


func string_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_STRING:
			return fail("Expected String on write", value)
		var utf8: PackedByteArray = (value as String).to_utf8_buffer()
		var length: int = utf8.size()
		if length > 0xFFFFFFFF:
			return fail("String byte length exceeds uint32", value)
		if not _can_write(4 + length):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_u32(length)
		if length > 0:
			var err: Error = buffer.put_data(utf8)
			if err != OK:
				return fail("Failed writing string bytes", value)
		return value
	else:
		if _remaining() < 4:
			return fail("Unexpected end of buffer reading string length", value)
		var length: int = buffer.get_u32()
		if length < 0 or _remaining() < length:
			return fail("String length exceeds remaining bytes", value)
		if length == 0:
			return ""
		var res: Array = buffer.get_data(length)
		if res[0] != OK:
			return fail("Failed reading string bytes", value)
		var raw: PackedByteArray = res[1]
		if raw.size() != length or not is_valid_utf8(raw):
			return fail("Invalid UTF-8 byte sequence in string", value)
		return raw.get_string_from_utf8()


func vec2_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_VECTOR2:
			return fail("Expected Vector2 on write", value)
		var v: Vector2 = value
		if not (is_finite(v.x) and is_finite(v.y)):
			return fail("Non-finite float in Vector2 on write", value)
		if not _can_write(8):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_float(v.x)
		buffer.put_float(v.y)
		return value
	else:
		if _remaining() < 8:
			return fail("Unexpected end of buffer reading Vector2", value)
		var x: float = buffer.get_float()
		var y: float = buffer.get_float()
		if not (is_finite(x) and is_finite(y)):
			return fail("Non-finite float in Vector2 on read", value)
		return Vector2(x, y)


func vec3_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_VECTOR3:
			return fail("Expected Vector3 on write", value)
		var v: Vector3 = value
		if not (is_finite(v.x) and is_finite(v.y) and is_finite(v.z)):
			return fail("Non-finite float in Vector3 on write", value)
		if not _can_write(12):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_float(v.x)
		buffer.put_float(v.y)
		buffer.put_float(v.z)
		return value
	else:
		if _remaining() < 12:
			return fail("Unexpected end of buffer reading Vector3", value)
		var x: float = buffer.get_float()
		var y: float = buffer.get_float()
		var z: float = buffer.get_float()
		if not (is_finite(x) and is_finite(y) and is_finite(z)):
			return fail("Non-finite float in Vector3 on read", value)
		return Vector3(x, y, z)


func vec2i_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_VECTOR2I:
			return fail("Expected Vector2i on write", value)
		var v: Vector2i = value
		if not _can_write(8):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_32(v.x)
		buffer.put_32(v.y)
		return value
	else:
		if _remaining() < 8:
			return fail("Unexpected end of buffer reading Vector2i", value)
		var x: int = buffer.get_32()
		var y: int = buffer.get_32()
		return Vector2i(x, y)


func vec3i_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_VECTOR3I:
			return fail("Expected Vector3i on write", value)
		var v: Vector3i = value
		if not _can_write(12):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_32(v.x)
		buffer.put_32(v.y)
		buffer.put_32(v.z)
		return value
	else:
		if _remaining() < 12:
			return fail("Unexpected end of buffer reading Vector3i", value)
		var x: int = buffer.get_32()
		var y: int = buffer.get_32()
		var z: int = buffer.get_32()
		return Vector3i(x, y, z)


func quat_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_QUATERNION:
			return fail("Expected Quaternion on write", value)
		var q: Quaternion = value
		if not (is_finite(q.x) and is_finite(q.y) and is_finite(q.z) and is_finite(q.w)):
			return fail("Non-finite float in Quaternion on write", value)
		if not _can_write(16):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_float(q.x)
		buffer.put_float(q.y)
		buffer.put_float(q.z)
		buffer.put_float(q.w)
		return value
	else:
		if _remaining() < 16:
			return fail("Unexpected end of buffer reading Quaternion", value)
		var x: float = buffer.get_float()
		var y: float = buffer.get_float()
		var z: float = buffer.get_float()
		var w: float = buffer.get_float()
		if not (is_finite(x) and is_finite(y) and is_finite(z) and is_finite(w)):
			return fail("Non-finite float in Quaternion on read", value)
		return Quaternion(x, y, z, w)


func color_val(value: Variant) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_COLOR:
			return fail("Expected Color on write", value)
		var c: Color = value
		if not (is_finite(c.r) and is_finite(c.g) and is_finite(c.b) and is_finite(c.a)):
			return fail("Non-finite float in Color on write", value)
		if not _can_write(16):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_float(c.r)
		buffer.put_float(c.g)
		buffer.put_float(c.b)
		buffer.put_float(c.a)
		return value
	else:
		if _remaining() < 16:
			return fail("Unexpected end of buffer reading Color", value)
		var r: float = buffer.get_float()
		var g: float = buffer.get_float()
		var b: float = buffer.get_float()
		var a: float = buffer.get_float()
		if not (is_finite(r) and is_finite(g) and is_finite(b) and is_finite(a)):
			return fail("Non-finite float in Color on read", value)
		return Color(r, g, b, a)


func enum_val(value: Variant, allowed_values: Variant) -> Variant:
	if has_error:
		return value
	if allowed_values is TypeDesc:
		var desc: TypeDesc = allowed_values
		if desc.kind != TypeDesc.Kind.ENUM:
			return fail("TypeDesc passed to enum_val is not an ENUM descriptor", value)
		return _enum_with_set(value, desc.enum_allowed_set)
	var allowed_set: Dictionary = TypeDesc.build_enum_set(allowed_values)
	if allowed_set.is_empty():
		return fail("Invalid enum allowed_values", value)
	return _enum_with_set(value, allowed_set)


func _enum_with_set(value: Variant, allowed_set: Dictionary) -> Variant:
	if has_error:
		return value
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_INT:
			return fail("Expected int enum value on write", value)
		var iv: int = value
		if iv < INT32_MIN or iv > INT32_MAX or not allowed_set.has(iv):
			return fail("Enum value %d not in allowed values on write" % iv, value)
		if not _can_write(4):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_32(iv)
		return value
	else:
		if _remaining() < 4:
			return fail("Unexpected end of buffer reading enum", value)
		var iv: int = buffer.get_32()
		if not allowed_set.has(iv):
			return fail("Enum value %d not in allowed values on read" % iv, value)
		return iv


func struct_val(value: Variant, struct_script: Variant) -> Variant:
	if has_error:
		return value
	if not TypeDesc.is_serializable_script(struct_script):
		return fail("struct_val requires a valid SerializableStruct subclass", value)
	depth += 1
	if depth > _max_nesting_depth:
		depth -= 1
		return fail("Max nesting depth exceeded", value)
	if mode == Mode.WRITE:
		if value == null or not (value is SerializableStruct) or value.get_script() != struct_script:
			depth -= 1
			return fail("Struct value is null or does not match expected script", value)
		(value as SerializableStruct).serialize(self)
		depth -= 1
		return value
	else:
		var inst: SerializableStruct = (struct_script as Script).new()
		inst.serialize(self)
		depth -= 1
		if has_error:
			return value
		return inst


func field(value: Variant, desc: TypeDesc) -> Variant:
	if has_error:
		return value
	if desc == null:
		return fail("Null TypeDesc", value)
	match desc.kind:
		TypeDesc.Kind.BOOL:
			return bool_val(value)
		TypeDesc.Kind.INT:
			return int_val(value)
		TypeDesc.Kind.FLOAT:
			return float_val(value)
		TypeDesc.Kind.STRING:
			return string_val(value)
		TypeDesc.Kind.VEC2:
			return vec2_val(value)
		TypeDesc.Kind.VEC3:
			return vec3_val(value)
		TypeDesc.Kind.VEC2I:
			return vec2i_val(value)
		TypeDesc.Kind.VEC3I:
			return vec3i_val(value)
		TypeDesc.Kind.QUAT:
			return quat_val(value)
		TypeDesc.Kind.COLOR:
			return color_val(value)
		TypeDesc.Kind.ENUM:
			return _enum_with_set(value, desc.enum_allowed_set)
		TypeDesc.Kind.STRUCT:
			return struct_val(value, desc.struct_script)
		TypeDesc.Kind.OPTIONAL:
			return _optional_field(value, desc)
		TypeDesc.Kind.ARRAY:
			return _array_field(value, desc)
		TypeDesc.Kind.DICTIONARY:
			return _dictionary_field(value, desc)
		TypeDesc.Kind.UNION:
			return _union_field(value, desc)
		_:
			return fail("Unknown TypeDesc kind", value)


func _optional_field(value: Variant, desc: TypeDesc) -> Variant:
	if mode == Mode.WRITE:
		if not _can_write(1):
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		if value == null:
			buffer.put_u8(0)
			return null
		buffer.put_u8(1)
		return field(value, desc.inner_desc)
	else:
		if _remaining() < 1:
			return fail("Unexpected end of buffer reading optional flag", value)
		var flag: int = buffer.get_u8()
		if flag == 0:
			return null
		elif flag == 1:
			var decoded: Variant = field(null, desc.inner_desc)
			if has_error:
				return value
			return decoded
		return fail("Invalid optional flag: %d" % flag, value)


func _array_field(value: Variant, desc: TypeDesc) -> Variant:
	depth += 1
	if depth > _max_nesting_depth:
		depth -= 1
		return fail("Max nesting depth exceeded", value)
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_ARRAY:
			depth -= 1
			return fail("Expected Array on write", value)
		var arr: Array = value
		if arr.size() > 0xFFFFFFFF:
			depth -= 1
			return fail("Array count exceeds uint32", value)
		if not _can_write(4):
			depth -= 1
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_u32(arr.size())
		for item in arr:
			field(item, desc.inner_desc)
			if has_error:
				break
		depth -= 1
		return value
	else:
		if _remaining() < 4:
			depth -= 1
			return fail("Unexpected end of buffer reading array count", value)
		var count: int = buffer.get_u32()
		if count < 0 or _remaining() < count:
			depth -= 1
			return fail("Array count exceeds remaining bytes", value)
		var result: Array
		if value is Array and (value as Array).is_typed():
			var typed_val: Array = value
			result = Array([], typed_val.get_typed_builtin(), typed_val.get_typed_class_name(), typed_val.get_typed_script())
		else:
			result = []
		result.resize(count)
		for i in range(count):
			var item: Variant = field(null, desc.inner_desc)
			if has_error:
				break
			result[i] = item
		depth -= 1
		if has_error:
			return value
		return result


func _dictionary_field(value: Variant, desc: TypeDesc) -> Variant:
	depth += 1
	if depth > _max_nesting_depth:
		depth -= 1
		return fail("Max nesting depth exceeded", value)
	if mode == Mode.WRITE:
		if typeof(value) != TYPE_DICTIONARY:
			depth -= 1
			return fail("Expected Dictionary on write", value)
		var dict: Dictionary = value
		if dict.size() > 0xFFFFFFFF:
			depth -= 1
			return fail("Dictionary count exceeds uint32", value)
		if not _can_write(4):
			depth -= 1
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		buffer.put_u32(dict.size())
		for k in dict.keys():
			field(k, desc.key_desc)
			if has_error:
				break
			field(dict[k], desc.value_desc)
			if has_error:
				break
		depth -= 1
		return value
	else:
		if _remaining() < 4:
			depth -= 1
			return fail("Unexpected end of buffer reading dictionary count", value)
		var count: int = buffer.get_u32()
		if count < 0 or _remaining() < count * 2:
			depth -= 1
			return fail("Dictionary count exceeds remaining bytes", value)
		var result: Dictionary
		if value is Dictionary and (value as Dictionary).is_typed():
			var typed_val: Dictionary = value
			result = Dictionary(
				{},
				typed_val.get_typed_key_builtin(),
				typed_val.get_typed_key_class_name(),
				typed_val.get_typed_key_script(),
				typed_val.get_typed_value_builtin(),
				typed_val.get_typed_value_class_name(),
				typed_val.get_typed_value_script()
			)
		else:
			result = {}
		for i in range(count):
			var k: Variant = field(null, desc.key_desc)
			if has_error:
				break
			var v: Variant = field(null, desc.value_desc)
			if has_error:
				break
			if result.has(k):
				fail("Duplicate dictionary key")
				break
			result[k] = v
		depth -= 1
		if has_error:
			return value
		return result


func _union_field(value: Variant, desc: TypeDesc) -> Variant:
	depth += 1
	if depth > _max_nesting_depth:
		depth -= 1
		return fail("Max nesting depth exceeded", value)
	if mode == Mode.WRITE:
		if value == null or not (value is SerializableStruct):
			depth -= 1
			return fail("Union value is null or not a SerializableStruct", value)
		var s: Script = value.get_script()
		if not desc.script_to_index.has(s):
			depth -= 1
			return fail("Union value script not in allow-list", value)
		if not _can_write(1):
			depth -= 1
			return fail("Encoded packet exceeds MAX_PACKET_SIZE_BYTES", value)
		var idx: int = desc.script_to_index[s]
		buffer.put_u8(idx)
		(value as SerializableStruct).serialize(self)
		depth -= 1
		return value
	else:
		if _remaining() < 1:
			depth -= 1
			return fail("Unexpected end of buffer reading union tag", value)
		var idx: int = buffer.get_u8()
		if idx < 0 or idx >= desc.allowed_scripts.size():
			depth -= 1
			return fail("Union tag out of range: %d" % idx, value)
		var inst: SerializableStruct = desc.allowed_scripts[idx].new()
		inst.serialize(self)
		depth -= 1
		if has_error:
			return value
		return inst
