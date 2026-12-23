class_name Serializer
extends RefCounted

static var MAX_PACKET_SIZE_BYTES: int = 65536
static var MAX_NESTING_DEPTH: int = 16
static var LOG_ERRORS: bool = true
static var ERROR_HANDLER: Variant = null


static func _report_error(reason: String) -> void:
	if ERROR_HANDLER is Callable and (ERROR_HANDLER as Callable).is_valid():
		(ERROR_HANDLER as Callable).call(reason)
	elif LOG_ERRORS:
		push_error("[Serializer] " + reason)


static func encode(struct_instance: Variant) -> Variant:
	if struct_instance == null or not (struct_instance is SerializableStruct):
		_report_error("encode requires a non-null SerializableStruct instance")
		return null
	var script: Variant = struct_instance.get_script()
	if script == null or script == SerializableStruct:
		_report_error("encode requires a concrete subclass of SerializableStruct")
		return null
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	var ctx := StreamContext.new(StreamContext.Mode.WRITE, buf, MAX_NESTING_DEPTH, MAX_PACKET_SIZE_BYTES)
	(struct_instance as SerializableStruct).serialize(ctx)
	if ctx.has_error:
		_report_error(ctx.error_message)
		return null
	var bytes: PackedByteArray = buf.data_array
	if bytes.size() > MAX_PACKET_SIZE_BYTES:
		_report_error("Encoded packet exceeds MAX_PACKET_SIZE_BYTES")
		return null
	return bytes


static func decode(bytes: PackedByteArray, struct_script: Variant) -> SerializableStruct:
	if not TypeDesc.is_serializable_script(struct_script):
		_report_error("decode requires a valid SerializableStruct subclass")
		return null
	if bytes.size() > MAX_PACKET_SIZE_BYTES:
		_report_error("Packet exceeds MAX_PACKET_SIZE_BYTES")
		return null
	var buf := StreamPeerBuffer.new()
	buf.big_endian = false
	buf.data_array = bytes
	buf.seek(0)
	var ctx := StreamContext.new(StreamContext.Mode.READ, buf, MAX_NESTING_DEPTH, MAX_PACKET_SIZE_BYTES)
	var instance: SerializableStruct = (struct_script as Script).new()
	instance.serialize(ctx)
	if ctx.has_error:
		_report_error(ctx.error_message)
		return null
	if buf.get_position() != bytes.size():
		_report_error("Trailing unread bytes in packet")
		return null
	return instance
