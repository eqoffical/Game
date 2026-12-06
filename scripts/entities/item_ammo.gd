class_name ItemAmmo
extends Area3D
## Box of shells. Defined in trenchbroom/fgd/item_ammo.tres.
## Left on the floor if the player is already full, like Doom.

const BOB_HEIGHT := 0.08
const BOB_SPEED := 2.0
const DEFAULT_COUNT := 8

@export var func_godot_properties: Dictionary = {}

var count := DEFAULT_COUNT

var _rest_y := 0.0
var _phase := randf() * TAU


func _ready() -> void:
	physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	count = maxi(int(func_godot_properties.get("count", DEFAULT_COUNT)), 1)
	_rest_y = position.y
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	_phase += delta * BOB_SPEED
	position.y = _rest_y + sin(_phase) * BOB_HEIGHT


func _on_body_entered(body: Node3D) -> void:
	if body.has_method("give_ammo") and body.give_ammo(count):
		queue_free()
