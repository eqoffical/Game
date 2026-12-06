class_name ItemKey
extends Area3D
## Keycard pickup. Defined in trenchbroom/fgd/item_key.tres.

const BOB_HEIGHT := 0.08
const BOB_SPEED := 2.0

@export var func_godot_properties: Dictionary = {}

var key: int = Keys.Card.RED

var _rest_y := 0.0
var _phase := randf() * TAU	# so keys in the same room don't bob in lockstep

@onready var sprite: Sprite3D = $Sprite3D


func _ready() -> void:
	physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	key = int(func_godot_properties.get("key", Keys.Card.RED))
	if key in Keys.SPRITES:
		sprite.texture = Keys.SPRITES[key]
	else:
		push_warning("%s: unknown key value %d" % [name, key])

	_rest_y = position.y
	body_entered.connect(_on_body_entered)


func _process(delta: float) -> void:
	_phase += delta * BOB_SPEED
	position.y = _rest_y + sin(_phase) * BOB_HEIGHT


func _on_body_entered(body: Node3D) -> void:
	if not body.has_method("give_key"):
		return
	body.give_key(key)
	queue_free()
