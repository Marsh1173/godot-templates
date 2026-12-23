class_name TypeDesc
extends RefCounted

enum Kind {
	BOOL,
	INT,
	FLOAT,
	STRING,
	VEC2,
	VEC3,
	VEC2I,
	VEC3I,
	QUAT,
	COLOR,
	ENUM,
	STRUCT,
	OPTIONAL,
	ARRAY,
	DICTIONARY,
	UNION,
}

const INT32_MIN: int = -2147483648
const INT32_MAX: int = 2147483647
const MAX_UNION_VARIANTS: int = 256

var kind: Kind
var enum_allowed_set: Dictionary = {}
var struct_script: Script = null
var inner_desc: TypeDesc = null
var key_desc: TypeDesc = null
var value_desc: TypeDesc = null
var allowed_scripts: Array[Script] = []
var script_to_index: Dictionary = {}

static var BOOL: TypeDesc = _make_primitive(Kind.BOOL)
static var INT: TypeDesc = _make_primitive(Kind.INT)
static var FLOAT: TypeDesc = _make_primitive(Kind.FLOAT)
static var STRING: TypeDesc = _make_primitive(Kind.STRING)
static var VEC2: TypeDesc = _make_primitive(Kind.VEC2)
static var VEC3: TypeDesc = _make_primitive(Kind.VEC3)
static var VEC2I: TypeDesc = _make_primitive(Kind.VEC2I)
static var VEC3I: TypeDesc = _make_primitive(Kind.VEC3I)
static var QUAT: TypeDesc = _make_primitive(Kind.QUAT)
static var COLOR: TypeDesc = _make_primitive(Kind.COLOR)


static func _make_primitive(p_kind: Kind) -> TypeDesc:
	var desc := TypeDesc.new()
	desc.kind = p_kind
	return desc


static func is_serializable_script(script: Variant) -> bool:
	if not (script is Script):
		return false
	var cur: Script = script
	if not cur.can_instantiate():
		return false
	if cur == SerializableStruct:
		return false
	var base: Script = cur.get_base_script()
	while base != null:
		if base == SerializableStruct:
			return true
		base = base.get_base_script()
	return false


func is_hashable_key() -> bool:
	match kind:
		Kind.BOOL, Kind.INT, Kind.FLOAT, Kind.STRING, \
		Kind.VEC2, Kind.VEC3, Kind.VEC2I, Kind.VEC3I, \
		Kind.QUAT, Kind.COLOR, Kind.ENUM:
			return true
		_:
			return false


static func build_enum_set(allowed_values: Variant) -> Dictionary:
	var values: Array = []
	if allowed_values is Dictionary:
		values = (allowed_values as Dictionary).values()
	elif allowed_values is Array:
		values = allowed_values
	else:
		return {}

	if values.is_empty():
		return {}

	var result: Dictionary = {}
	for v in values:
		if typeof(v) != TYPE_INT:
			return {}
		var iv: int = v
		if iv < INT32_MIN or iv > INT32_MAX:
			return {}
		result[iv] = true
	return result


static func enum_type(allowed_values: Variant) -> TypeDesc:
	var allowed_set := build_enum_set(allowed_values)
	if allowed_set.is_empty():
		push_error("[TypeDesc] enum_type requires a non-empty Array or Dictionary of int32 values")
		return null
	var desc := TypeDesc.new()
	desc.kind = Kind.ENUM
	desc.enum_allowed_set = allowed_set
	return desc


static func struct_type(script: Variant) -> TypeDesc:
	if not is_serializable_script(script):
		push_error("[TypeDesc] struct_type requires an instantiable subclass of SerializableStruct")
		return null
	var desc := TypeDesc.new()
	desc.kind = Kind.STRUCT
	desc.struct_script = script
	return desc


static func optional(inner: TypeDesc) -> TypeDesc:
	if inner == null:
		push_error("[TypeDesc] optional requires a non-null inner descriptor")
		return null
	if inner.kind == Kind.OPTIONAL:
		push_error("[TypeDesc] optional cannot wrap another optional descriptor")
		return null
	var desc := TypeDesc.new()
	desc.kind = Kind.OPTIONAL
	desc.inner_desc = inner
	return desc


static func array(element: TypeDesc) -> TypeDesc:
	if element == null:
		push_error("[TypeDesc] array requires a non-null element descriptor")
		return null
	var desc := TypeDesc.new()
	desc.kind = Kind.ARRAY
	desc.inner_desc = element
	return desc


static func dictionary(key: TypeDesc, value: TypeDesc) -> TypeDesc:
	if key == null or value == null:
		push_error("[TypeDesc] dictionary requires non-null key and value descriptors")
		return null
	if not key.is_hashable_key():
		push_error("[TypeDesc] dictionary key must be a primitive, math, or enum descriptor")
		return null
	var desc := TypeDesc.new()
	desc.kind = Kind.DICTIONARY
	desc.key_desc = key
	desc.value_desc = value
	return desc


static func union(scripts: Array) -> TypeDesc:
	if scripts.is_empty() or scripts.size() > MAX_UNION_VARIANTS:
		push_error("[TypeDesc] union requires between 1 and 256 scripts")
		return null
	var typed_scripts: Array[Script] = []
	var index_map: Dictionary = {}
	for i in range(scripts.size()):
		var s: Variant = scripts[i]
		if not is_serializable_script(s):
			push_error("[TypeDesc] union script at index %d is not a valid SerializableStruct subclass" % i)
			return null
		if index_map.has(s):
			push_error("[TypeDesc] union contains duplicate script at index %d" % i)
			return null
		typed_scripts.append(s)
		index_map[s] = i
	var desc := TypeDesc.new()
	desc.kind = Kind.UNION
	desc.allowed_scripts = typed_scripts
	desc.script_to_index = index_map
	return desc
