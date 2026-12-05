@tool
class_name MapButton
extends AnimatableBody3D
## Quake's func_button (button.qc). Defined in trenchbroom/fgd/func_button.tres.
##
## Pressed by walking into it: slides along "angle" by its own depth less "lip",
## then fires. Firing opens every func_door whose targetname matches "target",
## and with "exit" set it ends the level. After "wait" seconds it slides back out;
## a negative wait keeps it pressed for good.

const U := 1.0 / 32.0			# map units -> meters, matches inverse_scale_factor in Grind_settings.tres
const TOUCH_MARGIN := 8.0 * U	# how close the player has to get to count as pressing it
const MIN_MOVE_TIME := 0.05		# a 0 s tween never reports finished

const SOUND_PRESS := preload("res://assets/freedoom-0.13.0/sounds/DSSWTCHN.wav")
const SOUND_LOCKED := preload("res://assets/freedoom-0.13.0/sounds/DSOOF.wav")	# same as door.gd

signal pressed
signal locked(missing_keys: int)

enum State { BOTTOM, UP, TOP, DOWN }

@export var func_godot_properties: Dictionary = {}

var target := ""
var exit := false
var required_key: int = Keys.Card.NONE
var speed := 40.0 * U
var wait := 1.0
var state := State.BOTTOM

var _out_pos := Vector3.ZERO
var _in_pos := Vector3.ZERO
var _wait_timer := 0.0
var _tween: Tween


func _ready() -> void:
	if Engine.is_editor_hint():
		set_physics_process(false)
		return

	sync_to_physics = true

	target = str(func_godot_properties.get("target", ""))
	exit = int(func_godot_properties.get("exit", 0)) != 0
	required_key = int(func_godot_properties.get("key", Keys.Card.NONE))
	speed = maxf(float(func_godot_properties.get("speed", 40.0)), 1.0) * U
	wait = float(func_godot_properties.get("wait", 1.0))

	var aabb := _local_aabb()
	var dir := _move_dir(float(func_godot_properties.get("angle", 0.0)))
	var lip := float(func_godot_properties.get("lip", 4.0)) * U
	# Quake: travel = |movedir . size| - lip
	var depth := absf(dir.x) * aabb.size.x + absf(dir.y) * aabb.size.y + absf(dir.z) * aabb.size.z
	var travel := maxf(depth - lip, 0.0)

	_out_pos = position
	_in_pos = position + dir * travel
	_build_touch_field(aabb)


func _physics_process(delta: float) -> void:
	if state != State.TOP or wait < 0.0:
		return
	_wait_timer -= delta
	if _wait_timer <= 0.0:
		_return()


# Pressed by someone: checks their keycards first, like door.gd's try_open.
func try_press(presser: Node) -> void:
	if state == State.UP or state == State.TOP:
		return
	if required_key != Keys.Card.NONE:
		var held: int = presser.keys if "keys" in presser else 0
		if not Keys.has_all(held, required_key):
			var missing := Keys.missing(held, required_key)
			Sfx.play_at(self, SOUND_LOCKED)
			if presser.has_method("show_message"):
				presser.show_message(Keys.required_message(missing))
			locked.emit(missing)
			return
	press()


# button_fire, no key check
func press() -> void:
	if state == State.UP or state == State.TOP:
		return
	state = State.UP
	Sfx.play_at(self, SOUND_PRESS)
	_move_to(_in_pos, func() -> void:
		state = State.TOP
		_wait_timer = wait
		_use_targets()
	)


# button_return
func _return() -> void:
	state = State.DOWN
	_move_to(_out_pos, func() -> void:
		state = State.BOTTOM
	)


# SUB_UseTargets
func _use_targets() -> void:
	pressed.emit()
	if not target.is_empty():
		for door in get_tree().get_nodes_in_group("door"):
			if door.targetname == target:
				door.open()
	if exit:
		get_tree().call_group("player", "finish_level")


# TrenchBroom angle -> direction in the map node's space.
# Map axes (x, y, z) land on Godot (y, z, x), so (cos, sin, 0) becomes (sin, 0, cos).
# -1 / -2 are Quake's "up" / "down".
func _move_dir(angle: float) -> Vector3:
	if is_equal_approx(angle, -1.0):
		return Vector3.UP
	if is_equal_approx(angle, -2.0):
		return Vector3.DOWN
	var r := deg_to_rad(angle)
	return Vector3(sin(r), 0.0, cos(r))


func _move_to(dest: Vector3, on_done: Callable) -> void:
	if _tween and _tween.is_valid():
		_tween.kill()
	var duration := maxf(position.distance_to(dest) / speed, MIN_MOVE_TIME)
	_tween = create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	_tween.tween_property(self, "position", dest, duration)
	_tween.finished.connect(on_done)


# Same trick as door.gd: parented to the map, so it stays put while the button moves.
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
	area.transform = transform.translated_local(aabb.get_center())
	area.body_entered.connect(_on_touch_entered)
	get_parent().add_child.call_deferred(area)


func _local_aabb() -> AABB:
	for child in get_children():
		if child is MeshInstance3D:
			return child.transform * (child as MeshInstance3D).get_aabb()
	push_error("%s: no MeshInstance3D child, was the map built?" % name)
	return AABB()


func _on_touch_entered(body: Node3D) -> void:
	if body.is_in_group("player"):
		try_press(body)
