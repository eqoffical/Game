@tool
class_name Door
extends AnimatableBody3D
## Quake's func_door, opening upwards. Defined in trenchbroom/fgd/func_door.tres.

const U := 1.0 / 32.0	# map units -> meters, matches inverse_scale_factor in Grind_settings.tres

const SOUND_OPEN := preload("res://assets/freedoom-0.13.0/sounds/DSDOROPN.wav")
const SOUND_CLOSE := preload("res://assets/freedoom-0.13.0/sounds/DSDORCLS.wav")
const SOUND_LOCKED := preload("res://assets/freedoom-0.13.0/sounds/DSTINK.wav")

const TOUCH_MARGIN := 24.0 * U	# Quake uses 60, which opens the door too early
const MIN_MOVE_TIME := 0.05		# a 0 s tween never reports finished
const MESH_INSET := 0.0001		# meters off each visual face, to stop z-fighting with the frame

signal opened
signal closed
signal locked(missing_keys: int)

enum State { CLOSED, OPENING, OPEN, CLOSING }

@export var func_godot_properties: Dictionary = {}

var targetname := ""
var required_key: int = Keys.Card.NONE
var touch_open := true		# false: only a func_button (via targetname) opens it
var speed := 100.0 * U
var wait := 3.0			# negative means it stays open
var state := State.CLOSED

var _closed_pos := Vector3.ZERO
var _open_pos := Vector3.ZERO
var _wait_timer := 0.0
var _occupants := 0		# players in the touch field, the door won't close on them
var _tween: Tween


func _ready() -> void:
	if Engine.is_editor_hint():
		set_physics_process(false)
		return

	sync_to_physics = true	# makes the door carry and push the player
	add_to_group("door")

	targetname = str(func_godot_properties.get("targetname", ""))
	required_key = int(func_godot_properties.get("key", Keys.Card.NONE))
	touch_open = int(func_godot_properties.get("touch", 1)) != 0
	speed = maxf(float(func_godot_properties.get("speed", 100.0)), 1.0) * U
	wait = float(func_godot_properties.get("wait", 3.0))

	var aabb := _local_aabb()

	# Quake's travel distance: the door's own height, less a lip left showing.
	var lip := float(func_godot_properties.get("lip", 8.0)) * U
	var travel := aabb.size.y - lip
	if travel <= 0.0:
		push_warning("%s: lip (%.2f m) is taller than the door (%.2f m), ignoring it" % [name, lip, aabb.size.y])
		travel = aabb.size.y

	_closed_pos = position
	_open_pos = position + Vector3.UP * travel
	_inset_mesh(aabb)
	_build_touch_field(aabb)


func _physics_process(delta: float) -> void:
	if state != State.OPEN or wait < 0.0:
		return
	_wait_timer -= delta
	if _wait_timer <= 0.0:
		close()


func try_open(opener: Node) -> void:
	if state == State.OPEN:
		_wait_timer = wait
		return
	if state == State.OPENING:
		return

	if required_key != Keys.Card.NONE:
		var held: int = opener.keys if "keys" in opener else 0
		if not Keys.has_all(held, required_key):
			var missing := Keys.missing(held, required_key)
			Sfx.play_at(self, SOUND_LOCKED)
			if opener.has_method("show_message"):
				opener.show_message(Keys.required_message(missing))
			locked.emit(missing)
			return

	open()


# No key check, for triggers that have already decided.
func open() -> void:
	if state == State.OPEN or state == State.OPENING:
		return
	state = State.OPENING
	Sfx.play_at(self, SOUND_OPEN)
	_move_to(_open_pos, func() -> void:
		state = State.OPEN
		_wait_timer = wait
		opened.emit()
	)


func close() -> void:
	if state == State.CLOSED or state == State.CLOSING:
		return
	if _occupants > 0:
		_wait_timer = wait
		return
	state = State.CLOSING
	Sfx.play_at(self, SOUND_CLOSE)
	_move_to(_closed_pos, func() -> void:
		state = State.CLOSED
		closed.emit()
	)


func _move_to(target: Vector3, on_done: Callable) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	var duration := maxf(position.distance_to(target) / speed, MIN_MOVE_TIME)
	# sync_to_physics only reports motion if the body moves during the physics step
	_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_tween.tween_property(self, "position", target, duration)
	_tween.finished.connect(on_done)


# The brush sits flush in its opening, so the shared faces z-fight. Pulling the
# visuals in by a hair fixes it; collision keeps the full size.
func _inset_mesh(aabb: AABB) -> void:
	var mesh_instance := _mesh_instance()
	if mesh_instance == null:
		return
	var shrunk := aabb.size - Vector3.ONE * MESH_INSET * 2.0
	if shrunk.x <= 0.0 or shrunk.y <= 0.0 or shrunk.z <= 0.0:
		return
	# Per axis, so every face moves in by MESH_INSET whatever the door's size.
	var factor := shrunk / aabb.size
	mesh_instance.scale = factor
	mesh_instance.position = aabb.get_center() * (Vector3.ONE - factor)


# Parented to the map, not the door, so it stays in the doorway as the door rises.
func _build_touch_field(aabb: AABB) -> void:
	var shape := BoxShape3D.new()
	shape.size = aabb.size + Vector3.ONE * TOUCH_MARGIN * 2.0

	var collision := CollisionShape3D.new()
	collision.shape = shape

	var area := Area3D.new()
	area.name = name + "_touch"
	area.collision_layer = 0
	area.collision_mask = collision_mask
	area.add_child(collision)

	# Placed in the parent's space up front: the node is not in the tree yet, and
	# the parent is still busy adding children during _ready(), so the add defers.
	area.transform = transform.translated_local(aabb.get_center())
	area.body_entered.connect(_on_touch_entered)
	area.body_exited.connect(_on_touch_exited)
	get_parent().add_child.call_deferred(area)


func _mesh_instance() -> MeshInstance3D:
	for child in get_children():
		if child is MeshInstance3D:
			return child as MeshInstance3D
	return null


func _local_aabb() -> AABB:
	var mesh_instance := _mesh_instance()
	if mesh_instance == null:
		push_error("%s: no MeshInstance3D child, was the map built?" % name)
		return AABB()
	return mesh_instance.transform * mesh_instance.get_aabb()


func _on_touch_entered(body: Node3D) -> void:
	if not body.is_in_group("player"):
		return
	_occupants += 1
	if touch_open:
		try_open(body)
	elif state == State.CLOSED:	# Doom's "remote" door: say so instead of staying silent
		Sfx.play_at(self, SOUND_LOCKED)
		if body.has_method("show_message"):
			body.show_message("This door opens elsewhere")


func _on_touch_exited(body: Node3D) -> void:
	if not body.is_in_group("player"):
		return
	_occupants = maxi(_occupants - 1, 0)
