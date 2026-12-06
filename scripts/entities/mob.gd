extends RigidBody3D

const SPEED := 3.0
const SIGHT_RANGE := 20.0
const MEMORY_TIME := 2.0	# keeps chasing this long after losing sight
const ATTACK_RANGE := 1.8
const ATTACK_DAMAGE := 15.0
const ATTACK_COOLDOWN := 1.0
const ATTACK_WINDUP := 0.35	# telegraph, long enough to read and step out of
const PAIN_TIME := 0.25		# freeze in place (even mid-air) when hit
const PAIN_COOLDOWN := 1.0	# no new flinch until this long after the last one (includes PAIN_TIME)
const GRUNT_MIN := 3.0	# seconds between idle grunts, in any state
const GRUNT_MAX := 8.0
const PROBE_DISTANCE := 0.7	# how far ahead a move is tested for walls
const TURN_ANGLES := [45.0, 90.0, 135.0, 180.0]	# widening detours when blocked
const WANDER_SPEED := 1.5	# half chase speed, it is not in a hurry any more
const WANDER_DIST_MIN := 1.5	# metres covered per leg
const WANDER_DIST_MAX := 4.0
const WANDER_PAUSE_MIN := 1.0	# seconds standing still between legs
const WANDER_PAUSE_MAX := 3.5
const WANDER_LEGS_MIN := 2	# legs per batch, then it settles until it sees the player again
const WANDER_LEGS_MAX := 5
const WANDER_TRIES := 6		# random headings sampled before giving up on a leg

const SOUND_GRUNT := [
	preload("res://assets/freedoom-0.13.0/sounds/DSPOSACT.wav"),
	preload("res://assets/freedoom-0.13.0/sounds/DSMANSIT.wav"),
]
const SOUND_PAIN := [
	preload("res://assets/freedoom-0.13.0/sounds/DSPEPAIN.wav"),
	preload("res://assets/freedoom-0.13.0/sounds/DSDMPAIN.wav"),
]
const SOUND_WINDUP := preload("res://assets/freedoom-0.13.0/sounds/DSSKESWG.wav")
const SOUND_ATTACK := preload("res://assets/freedoom-0.13.0/sounds/DSCLAW.wav")

var memory := 0.0
var attack_timer := 0.0
var windup_timer := 0.0
var pain_timer := 0.0
var pain_cooldown := 0.0
var _saved_velocity := Vector3.ZERO
var _move_dir := Vector3.ZERO	# committed heading, kept until it stops working
var has_seen_player := false	# never disturbed means never wanders
var wander_legs := -1		# -1 asks for a fresh batch
var wander_delay := 0.0
var wander_distance := 0.0	# left to cover on the current leg
var grunt_timer := randf_range(GRUNT_MIN, GRUNT_MAX)

@onready var player: Node3D = get_tree().get_first_node_in_group("player")
@onready var health_component: HealthComponent = $HealthComponent
@onready var model: QuakeModel = $Model

# In _enter_tree so the player's _ready counts us wherever we sit in the scene.
func _enter_tree() -> void:
	add_to_group("enemy")

func _ready() -> void:
	lock_rotation = true	# stop it tipping over when it bumps into things
	if health_component:
		health_component.damaged.connect(_on_damaged)
		health_component.died.connect(_on_died)

func _physics_process(delta: float) -> void:
	pain_cooldown = maxf(pain_cooldown - delta, 0.0)
	if pain_timer > 0.0:
		pain_timer -= delta
		if pain_timer <= 0.0:
			freeze = false
			model.speed_scale = 1.0
			linear_velocity = _saved_velocity
		return

	attack_timer = maxf(attack_timer - delta, 0.0)

	grunt_timer -= delta
	if grunt_timer <= 0.0:
		grunt_timer = randf_range(GRUNT_MIN, GRUNT_MAX)
		Sfx.play_at(self, SOUND_GRUNT)

	if player == null or not is_instance_valid(player):
		return

	if windup_timer > 0.0:	# committed to the swing, no chasing during it
		_stop()
		windup_timer -= delta
		if windup_timer <= 0.0:
			_land_attack()
		return

	if can_see_player():
		if memory <= 0.0:	# first sighting, or found again after losing track completely
			Sfx.play_at(self, SOUND_GRUNT)
			grunt_timer = randf_range(GRUNT_MIN, GRUNT_MAX)	# don't grunt over the shout
		memory = MEMORY_TIME
		has_seen_player = true
		wander_legs = -1	# fresh batch next time it loses track
	else:
		memory = maxf(memory - delta, 0.0)

	if memory <= 0.0:
		_wander(delta)
		return

	var to_player := player.global_position - global_position
	to_player.y = 0.0
	var distance := to_player.length()
	if distance < 0.1:
		return
	var desired := to_player.normalized()

	# A clear line to the player always wins, which is what lets it stop hugging
	# a wall once it has rounded the corner.
	if not _is_blocked(desired):
		_move_dir = desired
	elif _move_dir == Vector3.ZERO or _is_blocked(_move_dir):
		_move_dir = _detour(desired)

	if _move_dir == Vector3.ZERO:
		_stop()
	else:
		linear_velocity.x = _move_dir.x * SPEED
		linear_velocity.z = _move_dir.z * SPEED
		model.global_rotation.y = atan2(-_move_dir.x, -_move_dir.z)
		_anim(&"run")

	if distance <= ATTACK_RANGE and attack_timer <= 0.0:
		_begin_attack()

func _stop() -> void:
	linear_velocity.x = 0.0
	linear_velocity.z = 0.0
	if windup_timer <= 0.0:	# the swing animation owns the model during the windup
		_anim(&"stand")

# Zombie model animations: stand / walk / run / atta (the overhead throw).
func _anim(anim_name: StringName, speed := 1.0, restart := false) -> void:
	model.speed_scale = speed
	model.play(anim_name, restart)

# SV_NewChaseDir: straight on first, then widening turns to either side. The coin
# flip picks which side is tried first, so it doesn't always peel the same way.
func _detour(desired: Vector3) -> Vector3:
	var flip := 1.0 if randf() < 0.5 else -1.0
	for angle in TURN_ANGLES:
		for side in [flip, -flip]:
			var candidate: Vector3 = desired.rotated(Vector3.UP, deg_to_rad(angle) * side)
			if not _is_blocked(candidate):
				return candidate
	return Vector3.ZERO	# boxed in

# test_move sweeps the body's own shape, so it catches what a ray from the centre misses.
func _is_blocked(dir: Vector3) -> bool:
	return test_move(global_transform, dir * PROBE_DISTANCE)

# Only ever after losing track of a player it actually saw: an undisturbed mob stays put.
func _wander(delta: float) -> void:
	if not has_seen_player:
		_stop()
		return

	if wander_legs < 0:
		wander_legs = randi_range(WANDER_LEGS_MIN, WANDER_LEGS_MAX)
		wander_delay = randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
		wander_distance = 0.0

	if wander_distance > 0.0:
		if _is_blocked(_move_dir):
			wander_distance = 0.0	# walked into something, call the leg done
			_stop()
			wander_delay = randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
			return
		linear_velocity.x = _move_dir.x * WANDER_SPEED
		linear_velocity.z = _move_dir.z * WANDER_SPEED
		model.global_rotation.y = atan2(-_move_dir.x, -_move_dir.z)
		_anim(&"walk")
		wander_distance -= WANDER_SPEED * delta
		if wander_distance <= 0.0:
			_stop()
			wander_delay = randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
		return

	_stop()
	if wander_legs == 0:
		return

	wander_delay -= delta
	if wander_delay <= 0.0:
		_begin_wander()

func _begin_wander() -> void:
	wander_legs -= 1
	_move_dir = _pick_wander_dir()
	if _move_dir == Vector3.ZERO:
		wander_delay = randf_range(WANDER_PAUSE_MIN, WANDER_PAUSE_MAX)
		return	# hemmed in, try again after the next pause
	wander_distance = randf_range(WANDER_DIST_MIN, WANDER_DIST_MAX)
	Sfx.play_at(self, SOUND_GRUNT)

# Random heading, and if that way is walled, immediately try the other side.
func _pick_wander_dir() -> Vector3:
	for _attempt in WANDER_TRIES:
		var angle := randf() * TAU
		var dir := Vector3(cos(angle), 0.0, sin(angle))
		if not _is_blocked(dir):
			return dir
		if not _is_blocked(-dir):
			return -dir
	return Vector3.ZERO

func _begin_attack() -> void:
	windup_timer = ATTACK_WINDUP
	attack_timer = ATTACK_COOLDOWN + ATTACK_WINDUP	# cooldown runs from the swing landing
	_stop()
	# Squeeze the whole swing into the windup so it peaks as _land_attack fires.
	_anim(&"atta", model.get_animation_length(&"atta") / ATTACK_WINDUP, true)
	Sfx.play_at(self, SOUND_WINDUP)

# Range is rechecked here, so stepping away during the windup is a clean dodge.
func _land_attack() -> void:
	if player == null or not is_instance_valid(player):
		return
	var to_player := player.global_position - global_position
	to_player.y = 0.0
	if to_player.length() > ATTACK_RANGE:
		return
	var player_health := player.get_node_or_null("HealthComponent") as HealthComponent
	if player_health != null:
		Sfx.play_at(self, SOUND_ATTACK)
		player_health.take_damage(ATTACK_DAMAGE)

func _on_damaged(_amount: float) -> void:
	if pain_cooldown > 0.0:
		return	# still takes the damage, just doesn't flinch
	windup_timer = 0.0	# staggering it interrupts the swing
	_saved_velocity = linear_velocity
	set_deferred("freeze", true)	# deferred: the hit usually arrives mid physics step
	pain_timer = PAIN_TIME
	pain_cooldown = PAIN_COOLDOWN
	model.speed_scale = 0.0	# freeze mid-pose with the body
	Sfx.play_at(self, SOUND_PAIN)

func _on_died() -> void:
	queue_free()

func can_see_player() -> bool:
	if Cheats.notarget:
		return false
	if global_position.distance_to(player.global_position) > SIGHT_RANGE:
		return false
	var from := global_position + Vector3.UP * 0.5
	var to := player.global_position + Vector3.UP * 0.5
	var query := PhysicsRayQueryParameters3D.create(from, to, collision_mask, [get_rid()])
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.collider == player
