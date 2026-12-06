class_name Dog
extends RigidBody3D
## Port of Quake's Rottweiler (monster_dog), id1 dog.qc, built on the same
## hand-rolled engine as tarbaby.gd: frozen kinematic body, 0.1 s thinks,
## MOVETYPE_STEP physics (falls with gravity and runs touch while airborne).
##
## Behaviour: stands until it sees the player, then runs at about the player's
## speed and never gives up the chase. Up close it bites after a short windup;
## from a little further out it leaps, hurting the player if it lands on them fast.
##
## Differences from Quake, on purpose:
## - each think's walk distance is spread over the 0.1 s instead of teleporting,
##   so it doesn't stutter at 10 Hz;
## - when a step is blocked it commits to a detour heading for a few thinks
##   (a stand-in for SV_NewChaseDir);
## - pain is the project-wide short freeze (as mob/tarbaby), and it cancels a bite
##   that hasn't landed yet.

const U := 1.0 / 64.0			# Quake units -> meters, same as tarbaby.gd

# --- engine ---
const THINK_TIME := 0.1
const GRAVITY := 10.0
const STEP_SIZE := 18.0 * U		# CheckBottom tolerance
const YAW_SPEED := 20.0			# degrees per think (walkmonster_start default)
const SIGHT_RANGE := 20.0

# --- dog.qc ---
const RUN_DIST: Array[float] = [16, 32, 32, 20, 64, 32, 16, 32, 32, 20, 64, 32]	# dog_run1..12
const CHARGE_DIST := 10.0 * U	# ai_charge(10) during the bite
const BITE_RANGE := 100.0 * U
const RANGE_MELEE := 120.0 * U
const LEAP_MIN := 80.0 * U		# CheckDogJump
const LEAP_MAX := 150.0 * U
const LEAP_FORWARD := 300.0 * U
const LEAP_UP := 200.0 * U
const LEAP_DAMAGE_SPEED := 300.0 * U
const LEAP_DAMAGE_MIN := 10.0
const LEAP_DAMAGE_RANDOM := 10.0
const BITE_DAMAGE_PER_ROLL := 8.0	# (random() + random() + random()) * 8
const IDLE_CHANCE := 0.2

# --- our additions ---
const DETOUR_ANGLES := [45.0, 90.0, 135.0]
const DETOUR_THINKS := 5		# keep a detour heading this long before turning back to the player
const PAIN_TIME := 0.25
const PAIN_COOLDOWN := 1.0

# Doom's demon set: one coherent "beast" voice.
const SOUND_SIGHT := preload("res://assets/freedoom-0.13.0/sounds/DSSGTSIT.wav")
const SOUND_IDLE := preload("res://assets/freedoom-0.13.0/sounds/DSDMACT.wav")
const SOUND_BITE := preload("res://assets/freedoom-0.13.0/sounds/DSSGTATK.wav")
const SOUND_PAIN := preload("res://assets/freedoom-0.13.0/sounds/DSDMPAIN.wav")
const SOUND_DEATH := preload("res://assets/freedoom-0.13.0/sounds/DSSGTDTH.wav")

enum State {
	STAND,
	RUN1, RUN2, RUN3, RUN4, RUN5, RUN6, RUN7, RUN8, RUN9, RUN10, RUN11, RUN12,
	ATTACK1, ATTACK2, ATTACK3, ATTACK4, ATTACK5, ATTACK6, ATTACK7, ATTACK8,
	LEAP1, LEAP2, LEAP3, LEAP4, LEAP5, LEAP6, LEAP7, LEAP8, LEAP9,
}
enum AttackState { STRAIGHT, MELEE, MISSILE }

var velocity := Vector3.ZERO
var on_ground := false
var touch_armed := false		# self.touch = Dog_JumpTouch

var next_state := State.STAND
var think_timer := THINK_TIME
var attack_state := AttackState.STRAIGHT
var ideal_yaw := 0.0
var found_player := false
var pain_timer := 0.0
var pain_cooldown := 0.0

var _step_dir := Vector3.ZERO	# current think's walk, spread over the frames
var _step_speed := 0.0
var _step_blocked := false
var _detour_thinks := 0
var _detour_yaw := 0.0

var _hull_min := Vector3.ZERO
var _hull_max := Vector3.ZERO

@onready var player: Node3D = get_tree().get_first_node_in_group("player")
@onready var health_component: HealthComponent = $HealthComponent
@onready var model: QuakeModel = $Model


# In _enter_tree so the player's _ready counts us wherever we sit in the scene.
func _enter_tree() -> void:
	add_to_group("enemy")


func _ready() -> void:
	freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	freeze = true

	var shape_node := $CollisionShape3D as CollisionShape3D
	var aabb: AABB = shape_node.transform * shape_node.shape.get_debug_mesh().get_aabb()
	_hull_min = aabb.position
	_hull_max = aabb.end

	if health_component:
		health_component.damaged.connect(_on_damaged)
		health_component.died.connect(_on_died)


func _physics_process(delta: float) -> void:
	pain_cooldown = maxf(pain_cooldown - delta, 0.0)
	if pain_timer > 0.0:	# frozen mid-whatever, resumes where it was
		pain_timer -= delta
		return

	think_timer -= delta
	if think_timer <= 0.0:
		_enter_state(next_state)
	_physics_step(delta)


# ======================================================================
# Engine
# ======================================================================

# SV_Physics_Step: on the ground only walkmove moves it; in the air it falls,
# and collisions run the touch function before the velocity is clipped.
func _physics_step(delta: float) -> void:
	if on_ground:
		_walk_frame(delta)
		return

	velocity.y -= GRAVITY * delta
	var col := move_and_collide(velocity * delta)
	if col == null:
		return
	if touch_armed:
		_jump_touch(col.get_collider())
	var n := col.get_normal()
	velocity -= n * velocity.dot(n)		# ClipVelocity, backoff 1
	if n.y > 0.7:
		on_ground = true
		velocity = Vector3.ZERO


# walkmove, one frame's share: undone if it would walk into a wall or off a ledge
func _walk_frame(delta: float) -> void:
	if _step_speed <= 0.0:
		return
	var old := global_position
	var motion := _step_dir * _step_speed * delta
	var wall := false
	for _i in 3:	# grazing the floor stops move_and_collide, so slide along it
		var col := move_and_collide(motion)
		if col == null:
			break
		if col.get_normal().y < 0.7:
			wall = true
			break
		motion = col.get_remainder().slide(col.get_normal())
	if wall or not _check_bottom():
		global_position = old
		_step_speed = 0.0
		_step_blocked = true


func _start_step(dir: Vector3, dist: float) -> void:
	_step_dir = dir
	_step_speed = dist / THINK_TIME
	_step_blocked = false


# SV_CheckBottom (slow path), but on the body's own footprint instead of the
# box corners: Quake's box never turns, ours does, and a long body's corners
# hang off narrow walkways when it runs diagonally.
func _check_bottom() -> bool:
	const FOOT := 0.6	# fraction of the half-extents that has to be supported
	var y := _hull_min.y
	var c := (_hull_min + _hull_max) * 0.5
	var hx := (_hull_max.x - _hull_min.x) * 0.5 * FOOT
	var hz := (_hull_max.z - _hull_min.z) * 0.5 * FOOT
	var mid := _ground_y(Vector3(c.x, y, c.z))
	if is_nan(mid):
		return false
	for p in [Vector3(c.x - hx, y, c.z), Vector3(c.x + hx, y, c.z), Vector3(c.x, y, c.z - hz), Vector3(c.x, y, c.z + hz)]:
		var g := _ground_y(p)
		if is_nan(g) or mid - g > STEP_SIZE:
			return false
	return true


func _ground_y(local_point: Vector3) -> float:
	var from := global_transform * (local_point + Vector3.UP * 0.05)
	var to := from + Vector3.DOWN * (2.0 * STEP_SIZE + 0.05)
	var query := PhysicsRayQueryParameters3D.create(from, to, collision_mask, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return NAN if hit.is_empty() else hit.position.y


func _change_yaw() -> void:
	var move := clampf(wrapf(ideal_yaw - global_rotation_degrees.y, -180.0, 180.0), -YAW_SPEED, YAW_SPEED)
	global_rotation_degrees.y = wrapf(global_rotation_degrees.y + move, -180.0, 180.0)


func _facing_ideal() -> bool:
	return absf(wrapf(global_rotation_degrees.y - ideal_yaw, -180.0, 180.0)) <= 45.0


func _yaw_to(target: Vector3) -> float:
	var dir := target - global_position
	return rad_to_deg(atan2(-dir.x, -dir.z))


func _forward() -> Vector3:
	return -global_basis.z


# ======================================================================
# dog.qc
# ======================================================================

# QuakeC "[ $frame, next ] { code }": think/nextthink first, then the code.
func _enter_state(s: State) -> void:
	think_timer = THINK_TIME
	_step_speed = 0.0
	_show_state_frame(s)
	match s:
		State.STAND:
			next_state = State.STAND
			_ai_stand()

		State.RUN1, State.RUN2, State.RUN3, State.RUN4, State.RUN5, State.RUN6, \
		State.RUN7, State.RUN8, State.RUN9, State.RUN10, State.RUN11, State.RUN12:
			next_state = State.RUN1 if s == State.RUN12 else (s + 1) as State
			if s == State.RUN1 and randf() < IDLE_CHANCE:
				Sfx.play_at(self, SOUND_IDLE)
			_ai_run(RUN_DIST[s - State.RUN1] * U)

		State.ATTACK4:	# the bite
			next_state = State.ATTACK5
			Sfx.play_at(self, SOUND_BITE)
			_bite()

		State.ATTACK1, State.ATTACK2, State.ATTACK3, State.ATTACK5, State.ATTACK6, State.ATTACK7:
			next_state = (s + 1) as State
			_ai_charge(CHARGE_DIST)

		State.ATTACK8:
			next_state = State.RUN1
			_ai_charge(CHARGE_DIST)

		State.LEAP1:
			next_state = State.LEAP2
			_ai_face()

		State.LEAP2:	# the launch
			next_state = State.LEAP3
			_ai_face()
			touch_armed = true
			global_position.y += U
			velocity = _forward() * LEAP_FORWARD + Vector3.UP * LEAP_UP
			on_ground = false

		State.LEAP3, State.LEAP4, State.LEAP5, State.LEAP6, State.LEAP7, State.LEAP8:
			next_state = (s + 1) as State

		State.LEAP9:	# hangs here until Dog_JumpTouch lands it
			next_state = State.LEAP9


# The $frame half of "[ $frame, next ]": dog.qc's frame names are the model's animations.
func _show_state_frame(s: State) -> void:
	if s >= State.LEAP1:
		model.show_frame(&"leap", s - State.LEAP1)
	elif s >= State.ATTACK1:
		model.show_frame(&"attack", s - State.ATTACK1)
	elif s >= State.RUN1:
		model.show_frame(&"run", s - State.RUN1)
	else:
		model.play(&"stand")	# one think state, so the 9 stand frames just loop


# dog_bite: rechecks range, so backing off during the windup is a clean dodge
func _bite() -> void:
	if not _has_player():
		return
	_ai_charge(CHARGE_DIST)
	if global_position.distance_to(player.global_position) > BITE_RANGE:
		return
	var hc := player.get_node_or_null("HealthComponent") as HealthComponent
	if hc:
		hc.take_damage((randf() + randf() + randf()) * BITE_DAMAGE_PER_ROLL)


# Dog_JumpTouch
func _jump_touch(other: Object) -> void:
	if other is Node and (other as Node).is_in_group("player"):
		if velocity.length() > LEAP_DAMAGE_SPEED:
			var hc := (other as Node).get_node_or_null("HealthComponent") as HealthComponent
			if hc:
				hc.take_damage(LEAP_DAMAGE_MIN + LEAP_DAMAGE_RANDOM * randf())
				Sfx.play_at(self, SOUND_BITE)

	if not _check_bottom():
		if on_ground:	# stuck somewhere it can't stand: jump again to get unstuck
			touch_armed = false
			next_state = State.LEAP1
			think_timer = THINK_TIME
		return			# not on the ground yet

	touch_armed = false
	next_state = State.RUN1
	think_timer = THINK_TIME


# CheckDogJump: only when roughly level with the player, at short range
func _can_leap(r: float) -> bool:
	var my_bottom := global_position.y + _hull_min.y
	var my_top := global_position.y + _hull_max.y
	var p_bottom := player.global_position.y
	const P_HEIGHT := 2.0		# player capsule
	if my_bottom > p_bottom + 0.75 * P_HEIGHT:
		return false
	if my_top < p_bottom + 0.25 * P_HEIGHT:
		return false
	return r >= LEAP_MIN and r <= LEAP_MAX


# ======================================================================
# ai.qc / fight.qc
# ======================================================================

func _ai_stand() -> void:
	if _has_player() and _can_see_player():
		found_player = true
		Sfx.play_at(self, SOUND_SIGHT)
		next_state = State.RUN1


func _ai_face() -> void:
	if _has_player():
		ideal_yaw = _yaw_to(player.global_position)
	_change_yaw()


func _ai_charge(dist: float) -> void:
	_ai_face()
	if on_ground:
		_start_step(_forward(), dist)


func _ai_run(dist: float) -> void:
	if not _has_player():
		return
	var sees := _can_see_player()
	var flat := player.global_position - global_position
	flat.y = 0.0
	var r := flat.length()

	if sees:
		# ai_run_melee / ai_run_missile: turn to face, then commit
		if attack_state != AttackState.STRAIGHT:
			ideal_yaw = _yaw_to(player.global_position)
			_change_yaw()
			if _facing_ideal():
				var s := State.ATTACK1 if attack_state == AttackState.MELEE else State.LEAP1
				attack_state = AttackState.STRAIGHT
				_enter_state(s)
			return
		# DogCheckAttack
		if r < RANGE_MELEE:
			attack_state = AttackState.MELEE
			return
		if _can_leap(r):
			attack_state = AttackState.MISSILE
			return

	# movetogoal: Quake monsters keep hunting a target they've lost sight of
	_move_to_goal(dist)


# SV_StepDirection: steps along the ideal yaw, not the current facing, and
# only once it has turned within 45 degrees of it (until then it turns in place).
func _move_to_goal(dist: float) -> void:
	if not on_ground:
		return
	if _step_blocked and _detour_thinks <= 0:
		_pick_detour()
	if _detour_thinks > 0:
		_detour_thinks -= 1
		ideal_yaw = _detour_yaw
	else:
		ideal_yaw = _yaw_to(player.global_position)
	_change_yaw()
	if _facing_ideal():
		_start_step(_yaw_dir(ideal_yaw), dist)


# Stand-in for SV_NewChaseDir: widening turns off the line to the player, random side first.
func _pick_detour() -> void:
	var to_player := _yaw_to(player.global_position)
	var flip := 1.0 if randf() < 0.5 else -1.0
	for angle in DETOUR_ANGLES:
		for side in [flip, -flip]:
			var yaw: float = wrapf(to_player + angle * side, -180.0, 180.0)
			if not test_move(global_transform, _yaw_dir(yaw) * 0.5):
				_detour_yaw = yaw
				_detour_thinks = DETOUR_THINKS
				return


func _yaw_dir(yaw: float) -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(yaw))


func _has_player() -> bool:
	return player != null and is_instance_valid(player)


func _can_see_player() -> bool:
	if Cheats.notarget:
		return false
	if global_position.distance_to(player.global_position) > SIGHT_RANGE:
		return false
	var from := global_position + Vector3.UP * 0.5
	var to := player.global_position + Vector3.UP * 0.5
	var query := PhysicsRayQueryParameters3D.create(from, to, collision_mask, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.collider == player


func _on_damaged(_amount: float) -> void:
	if not found_player:	# shot before it noticed: wake up
		found_player = true
		next_state = State.RUN1
	if pain_cooldown > 0.0:
		return
	pain_timer = PAIN_TIME
	pain_cooldown = PAIN_COOLDOWN
	if next_state in [State.ATTACK2, State.ATTACK3, State.ATTACK4]:
		next_state = State.RUN1	# staggering it interrupts the bite
	Sfx.play_at(self, SOUND_PAIN)


func _on_died() -> void:
	Sfx.play_at(self, SOUND_DEATH)
	queue_free()
