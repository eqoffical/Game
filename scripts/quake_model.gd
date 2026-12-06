@tool
class_name QuakeModel
extends Node3D
## Plays a converted Quake .mdl (see tools/import_librequake.gd).
##
## Every frame of the original model is a blend shape on the child "Mesh".
## Animations step at Quake's 10 frames per second and blend between
## neighbouring frames, like modern Quake source ports do.
##
##     $Model.play(&"run")
##     await $Model.animation_finished

signal animation_finished(anim_name: StringName)

const FRAME_TIME := 0.1
const SPIN_DEGREES_PER_SECOND := 100.0

## Animation name -> Vector3i(first_frame, frame_count, loops).
## Set z to 1 to make an animation loop, 0 to play it once and hold the last frame.
@export var animations: Dictionary = {}
## One material per skin from the .mdl. Skin 0 is already on the mesh.
@export var skins: Array[Material] = []
## Currently playing animation. Setting it restarts that animation.
@export var animation: StringName = &"":
	set(value):
		animation = value
		_time = 0.0
		_finished = false
@export var speed_scale := 1.0
## Off = snap between frames like the original software renderer.
@export var interpolate := true
@export var skin := 0:
	set(value):
		skin = value
		_apply_skin()
## Spin around the vertical axis like Quake pickups (set from the .mdl's rotate flag).
@export var spin := false

var _time := 0.0
var _finished := false
var _active: Array[int] = []
# show_frame() mode: blend from _from_frame to _to_frame over FRAME_TIME.
var _manual := false
var _from_frame := 0
var _to_frame := 0
var _blend := 1.0


func _ready() -> void:
	_apply_skin()
	var mesh := get_node_or_null(^"Mesh") as MeshInstance3D
	if mesh and spin:
		mesh.physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF


## Starts an animation. Calling it again with the animation that is already
## playing does nothing unless restart is true or it already finished.
func play(anim_name: StringName, restart := false) -> void:
	if not animations.has(anim_name):
		push_warning("QuakeModel %s has no animation '%s'" % [name, anim_name])
		return
	if anim_name == animation and not restart and not _finished and not _manual:
		return
	_manual = false
	animation = anim_name


## Shows one frame of an animation, for scripts that pick frames themselves
## (QuakeC-style "[ $run3, dog_run4 ]" state machines). The model blends from the
## frame it shows now to this one over FRAME_TIME, then holds it until the next call.
## play() switches back to timed playback.
func show_frame(anim_name: StringName, index: int) -> void:
	if not animations.has(anim_name):
		push_warning("QuakeModel %s has no animation '%s'" % [name, anim_name])
		return
	var a: Vector3i = animations[anim_name]
	var target := a.x + clampi(index, 0, a.y - 1)
	if not _manual:
		_from_frame = _active[0] if not _active.is_empty() else target
	elif _blend < 1.0:
		_from_frame = _to_frame if _blend >= 0.5 else _from_frame
	else:
		_from_frame = _to_frame
	_manual = true
	_to_frame = target
	_blend = 0.0 if interpolate else 1.0


func get_animation_length(anim_name: StringName) -> float:
	var a: Vector3i = animations.get(anim_name, Vector3i.ZERO)
	return a.y * FRAME_TIME


func _process(delta: float) -> void:
	var mesh := get_node_or_null(^"Mesh") as MeshInstance3D
	if mesh == null:
		return
	if spin:
		mesh.rotate_y(deg_to_rad(SPIN_DEGREES_PER_SECOND) * delta)
	if _manual:
		_blend = minf(_blend + delta * speed_scale / FRAME_TIME, 1.0)
		_show(mesh, _from_frame, _to_frame, _blend)
		return
	if not animations.has(animation):
		return

	var a: Vector3i = animations[animation]
	var count := maxi(a.y, 1)
	_time += delta * speed_scale
	var pos := _time / FRAME_TIME
	var f0: int
	var f1: int
	var t: float
	if a.z != 0:
		pos = fposmod(pos, count)
		f0 = int(pos)
		f1 = (f0 + 1) % count
		t = pos - f0
	elif pos >= count - 1:
		f0 = count - 1
		f1 = f0
		t = 0.0
		if pos >= count and not _finished:
			_finished = true
			animation_finished.emit(animation)
	else:
		f0 = int(pos)
		f1 = f0 + 1
		t = pos - f0
	if not interpolate:
		t = 0.0
	_show(mesh, a.x + f0, a.x + f1, t)


func _show(mesh: MeshInstance3D, a: int, b: int, t: float) -> void:
	for i in _active:
		mesh.set_blend_shape_value(i, 0.0)
	_active = [a, b]
	mesh.set_blend_shape_value(a, 1.0 - t)
	if b != a:
		mesh.set_blend_shape_value(b, t)


func _apply_skin() -> void:
	var mesh := get_node_or_null(^"Mesh") as MeshInstance3D
	if mesh == null:
		return
	mesh.material_override = skins[skin] if skin > 0 and skin < skins.size() else null
