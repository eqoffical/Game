extends CharacterBody3D

var SENSITIVITY = 0.05

const SPEED := 5.0				# ground wishspeed
const AIR_CAP := 1.0			# cap on wishspeed used for the air-accel target
const GROUND_ACCEL := 14.0		# ground sv_accelerate
const AIR_ACCEL := 14.0			# air sv_accelerate
const GROUND_FRICTION := 6.0	# sv_friction
const STOP_SPEED := 1.5			# sv_stopspeed
const JUMP_VELOCITY := 4
const GRAVITY := 10.0
const NOCLIP_SPEED_DEFAULT := 6.0
const NOCLIP_SPEED_STEP := 1.25
const NOCLIP_SMOOTHING := 6.0

const SOUND_HURT := preload("res://assets/freedoom-0.13.0/sounds/DSSKLDTH.wav")
const SOUND_SHOOT := preload("res://assets/freedoom-0.13.0/sounds/DSPISTOL.wav")
const SOUND_KEY := preload("res://assets/freedoom-0.13.0/sounds/DSITEMUP.wav")
const SOUND_EMPTY := preload("res://assets/freedoom-0.13.0/sounds/DSTINK.wav")	# "Not enough ammo" warning
# The bar frame (frame.png) is 253 px wide with an opaque 5 px border, which hides the
# first and last 2% of the fill: the last bullet or the last couple of HP looked like 0.
const BAR_BORDER := 5.0 / 253.0


const END_MENU_PATH := "res://scenes/levels/EndMenu.tscn"	# for now an inherited copy of the main menu

const MAX_AMMO := 50
const START_AMMO := 20

var keys: int = Keys.Card.NONE	# bitmask of keycards picked up, read by door.gd
var ammo := START_AMMO
var _finished := false
var _trigger_was_down := false
var noclip_speed := NOCLIP_SPEED_DEFAULT
var _pitch := 0.0
var _camera_offset := Vector3.ZERO

@onready var health_component: HealthComponent = $HealthComponent
@onready var health_bar: TextureProgressBar = %HealthBar
@onready var ammo_bar: TextureProgressBar = %AmmoBar	# a bar, not a number: harder to count shots

var hud: Hud

# Groups are joined here, not in _ready, so monsters placed anywhere in the
# scene find the player in their own _ready / @onready.
func _enter_tree() -> void:
	add_to_group("player")

func _ready():
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	hud = Hud.new()
	add_child(hud)
	_camera_offset = $PlayerCamera.position
	$PlayerCamera.top_level = true
	$PlayerCamera.physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF
	_move_to_start()
	reset_physics_interpolation()
	if health_component:
		health_component.health_changed.connect(_on_health_changed)
		health_component.damaged.connect(_on_damaged)
		health_component.died.connect(_on_died)
		_on_health_changed(health_component.current_hp, health_component.max_hp)
	_update_ammo_bar()
	_apply_visibility_cheats()

# info_player_start from the map, if Vitaliy placed one; otherwise stay where the scene put us.
func _move_to_start() -> void:
	var start := get_tree().get_first_node_in_group("player_start") as Node3D
	if start == null:
		return
	global_position = start.global_position
	rotation.y = start.global_rotation.y

func _process(delta: float) -> void:
	$PlayerCamera.global_transform = Transform3D(
		Basis.from_euler(Vector3(deg_to_rad(_pitch), rotation.y, 0.0)),
		get_global_transform_interpolated().origin + _camera_offset)
	%ViewmodelCamera.global_transform = $PlayerCamera.global_transform	# Copying viewmodel to player camera
	%Shotgun.rotation.y = 0.0

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		rotation_degrees.y -= event.relative.x * SENSITIVITY
		_pitch = clampf(_pitch - event.relative.y * SENSITIVITY, -90.0, 90.0)
	elif Cheats.noclip and event is InputEventMouseButton and event.pressed \
			and event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN]:
		var step := NOCLIP_SPEED_STEP if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / NOCLIP_SPEED_STEP
		noclip_speed *= step
		show_message("noclip speed %.2f" % noclip_speed)
	elif event is InputEventKey and event.pressed and not event.echo:
		match event.physical_keycode:
			KEY_F9:
				Cheats.notarget = not Cheats.notarget
				show_message("notarget %s" % ("ON" if Cheats.notarget else "OFF"))
			KEY_F10:
				Cheats.noclip = not Cheats.noclip
				show_message("noclip %s" % ("ON" if Cheats.noclip else "OFF"))
			KEY_F11:
				Cheats.hide_gun = not Cheats.hide_gun
				_apply_visibility_cheats()
			KEY_F12:
				Cheats.hide_ui = not Cheats.hide_ui
				_apply_visibility_cheats()

func _apply_visibility_cheats() -> void:
	%Shotgun.visible = not Cheats.hide_gun
	health_bar.visible = not Cheats.hide_ui
	ammo_bar.visible = not Cheats.hide_ui
	hud.visible = not Cheats.hide_ui

func _physics_process(delta: float) -> void:
	var input_direction_2D = Input.get_vector("move_left", "move_right", "move_forward", "move_backward")
	var input_direction_3D = Vector3(input_direction_2D.x, 0.0, input_direction_2D.y)

	if Cheats.noclip:
		_noclip_move(input_direction_3D, delta)
	else:
		var raw_wishdir: Vector3 = transform.basis * input_direction_3D	# not normalized
		var wishspeed: float = raw_wishdir.length() * SPEED
		var wishdir: Vector3 = raw_wishdir.normalized()

		if is_on_floor():
			_apply_friction(delta)
			_accelerate(wishdir, wishspeed, GROUND_ACCEL, delta)
			if Input.is_action_just_pressed("jump"):
				velocity.y = JUMP_VELOCITY
		else:
			_air_accelerate(wishdir, wishspeed, AIR_ACCEL, delta)

		velocity.y -= GRAVITY * delta
		move_and_slide()

	# Edge tracked by hand: a pull is the trigger going down, so holding it through
	# the last round doesn't start the warning; every new click while empty does.
	var trigger := Input.is_action_pressed("attack1")
	var pulled := trigger and not _trigger_was_down
	_trigger_was_down = trigger
	if ammo > 0:
		if trigger and %Timer.is_stopped():
			shoot_bullet()
	elif pulled:
		Sfx.play_flat(self, SOUND_EMPTY)
		show_message("Not enough ammo")

func _noclip_move(input_direction_3D: Vector3, delta: float) -> void:
	var wish: Vector3 = $PlayerCamera.global_basis * input_direction_3D
	if Input.is_physical_key_pressed(KEY_SPACE):
		wish += Vector3.UP
	if Input.is_physical_key_pressed(KEY_SHIFT):
		wish += Vector3.DOWN
	var target := wish.limit_length(1.0) * noclip_speed
	velocity = velocity.lerp(target, 1.0 - exp(-NOCLIP_SMOOTHING * delta))
	global_position += velocity * delta

# SV_UserFriction, ground horizontal speed
func _apply_friction(delta: float) -> void:
	var speed := Vector2(velocity.x, velocity.z).length()
	if speed < 0.0001:
		return
	var control := maxf(speed, STOP_SPEED)
	var drop := control * GROUND_FRICTION * delta
	var new_speed := maxf(speed - drop, 0.0)
	var scale := new_speed / speed
	velocity.x *= scale
	velocity.z *= scale

# SV_Accelerate, ground, accelerate toward wishdir up to wishspeed
func _accelerate(wishdir: Vector3, wishspeed: float, accel: float, delta: float) -> void:
	var current_speed := velocity.dot(wishdir)
	var add_speed := wishspeed - current_speed
	if add_speed <= 0:
		return
	var accel_speed: float = min(accel * delta * wishspeed, add_speed)
	velocity += accel_speed * wishdir

# SV_AirAccelerate, air, target is capped (AIR_CAP), but the rate of closing the gap uses the uncapped wishspeed
func _air_accelerate(wishdir: Vector3, wishspeed: float, accel: float, delta: float) -> void:
	var capped_wishspeed: float = min(wishspeed, AIR_CAP)
	var current_speed := velocity.dot(wishdir)
	var add_speed := capped_wishspeed - current_speed
	if add_speed <= 0:
		return
	var accel_speed: float = min(accel * delta * wishspeed, add_speed)
	velocity += accel_speed * wishdir

func shoot_bullet():
	const BULLET_3D = preload("uid://dun60ksa6v0ai")
	var new_bullet = BULLET_3D.instantiate()
	new_bullet.shooter = self
	get_tree().current_scene.add_child(new_bullet)
	new_bullet.global_transform = %Marker3D.global_transform
	Sfx.play_flat(self, SOUND_SHOOT)
	ammo -= 1
	_update_ammo_bar()
	%Timer.start()

# Returns false when already full, so the pickup stays on the floor.
func give_ammo(amount: int) -> bool:
	if ammo >= MAX_AMMO:
		return false
	ammo = mini(ammo + amount, MAX_AMMO)
	_update_ammo_bar()
	Sfx.play_flat(self, SOUND_KEY)
	show_message("Picked up some ammo")
	return true

func _update_ammo_bar() -> void:
	if ammo_bar:
		_set_bar(ammo_bar, ammo, MAX_AMMO)

func give_key(key: int) -> void:
	if Keys.has_all(keys, key):
		return
	keys |= key
	Sfx.play_flat(self, SOUND_KEY)
	show_message("Picked up a %s" % Keys.describe(key))

func show_message(text: String) -> void:
	if hud:
		hud.show_message(text)

# Called by a func_button with "exit" set: the way out of a survival level.
func finish_level() -> void:
	if _finished:
		return
	_finished = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().change_scene_to_file(END_MENU_PATH)

func _on_health_changed(current_hp: float, max_hp: float) -> void:
	if health_bar:
		_set_bar(health_bar, current_hp, max_hp)

func _on_damaged(_amount: float) -> void:
	Sfx.play_flat(self, SOUND_HURT)

func _on_died() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().reload_current_scene.call_deferred()

# Maps value onto the part of the bar between the frame's borders, so anything
# above zero shows at least a sliver. Works at any size, the art stretches evenly.
func _set_bar(bar: TextureProgressBar, value: float, max_value: float) -> void:
	bar.min_value = 0.0
	bar.max_value = 1.0
	bar.step = 0.0
	if value <= 0.0:
		bar.value = 0.0
	else:
		bar.value = BAR_BORDER + (1.0 - 2.0 * BAR_BORDER) * clampf(value / max_value, 0.0, 1.0)
