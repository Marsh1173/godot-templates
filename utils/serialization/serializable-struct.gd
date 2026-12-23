class_name SerializableStruct
extends RefCounted


func serialize(_ctx: StreamContext) -> void:
	push_error("SerializableStruct.serialize() must be overridden in subclass")
