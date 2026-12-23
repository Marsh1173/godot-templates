class_name Action
extends SerializableStruct

enum Name {
	StartJump,
	StopJump,
	StartSprint,
	StopSprint,
	Roll,
	Explode,
	StartPrimaryAbility,
	StopPrimaryAbility,
}

@export var name: Name

func _init(_name: Name = Name.StartJump):
	name = _name

# Some actions are applied locally instantly for snappy responsiveness, e.g. jumping
func is_locally_applied_action() -> bool:
	return name == Name.StartJump or\
		name == Name.StopJump

func serialize(ctx: StreamContext) -> void:
	name = ctx.enum_val(name, Name)
