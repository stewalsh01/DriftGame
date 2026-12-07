extends TextureRect

@export var inactive_color: Color = Color("#AAAAAA")
@export var active_color: Color = Color("#FF2222")

func _process(_delta: float) -> void:
	var handbrake_pressed: bool = Input.is_action_pressed("handbrake")

	self_modulate = active_color if handbrake_pressed else inactive_color
