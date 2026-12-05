class_name Hud
extends CanvasLayer
## Text overlay: pickup/door messages and the "room cleared" screen.
## Built in code so player.tscn doesn't need new nodes.

const MENU_PATH := "res://scenes/levels/MainMenu.tscn"

const MESSAGE_TIME := 3.0	# seconds a message stays fully visible
const MESSAGE_FADE := 0.5
const END_INPUT_DELAY := 1.0	# so a held fire button doesn't skip the end screen
const FONT_SIZE := 22
const TITLE_SIZE := 56

var _message: Label
var _end_screen: Control
var _end_stats: Label
var _message_tween: Tween
var _end_ready_at := -1.0	# msec; -1 while the end screen is hidden


func _ready() -> void:
	layer = 10	# above the viewmodel and the pause menu's layer
	process_mode = Node.PROCESS_MODE_ALWAYS	# the end screen pauses the tree

	_message = _label(FONT_SIZE)
	_message.position = Vector2(16, 12)
	_message.modulate.a = 0.0
	add_child(_message)

	_build_end_screen()


func show_message(text: String) -> void:
	_message.text = text
	_message.modulate.a = 1.0
	if _message_tween and _message_tween.is_valid():
		_message_tween.kill()
	_message_tween = create_tween()
	_message_tween.tween_interval(MESSAGE_TIME)
	_message_tween.tween_property(_message, "modulate:a", 0.0, MESSAGE_FADE)


# No total on purpose: not knowing how many are left is part of the horror.
func show_end_screen(time_sec: float, killed: int) -> void:
	@warning_ignore("integer_division")
	var minutes := int(time_sec) / 60
	var seconds := int(time_sec) % 60
	_end_stats.text = "TIME  %d:%02d\nKILLS  %d\n\nclick or press any key" % [minutes, seconds, killed]
	_end_screen.visible = true
	_end_ready_at = Time.get_ticks_msec() + END_INPUT_DELAY * 1000.0
	get_tree().paused = true
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _unhandled_input(event: InputEvent) -> void:
	if not _end_screen.visible:
		return
	get_viewport().set_input_as_handled()	# keeps Esc away from the pause menu
	if Time.get_ticks_msec() < _end_ready_at:
		return
	var pressed := (event is InputEventKey or event is InputEventMouseButton) and event.is_pressed() and not event.is_echo()
	if pressed:
		get_tree().paused = false
		get_tree().change_scene_to_file(MENU_PATH)


func _build_end_screen() -> void:
	_end_screen = ColorRect.new()
	(_end_screen as ColorRect).color = Color(0.0, 0.0, 0.0, 0.7)
	_end_screen.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_end_screen.visible = false
	_end_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE	# clicks must reach _unhandled_input
	add_child(_end_screen)

	var box := VBoxContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	box.grow_horizontal = Control.GROW_DIRECTION_BOTH
	box.grow_vertical = Control.GROW_DIRECTION_BOTH
	box.add_theme_constant_override("separation", 24)
	_end_screen.add_child(box)

	var title := _label(TITLE_SIZE)
	title.text = "ROOM CLEARED"
	title.add_theme_color_override("font_color", Color(0.85, 0.1, 0.1))
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(title)

	_end_stats = _label(FONT_SIZE)
	_end_stats.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(_end_stats)


func _label(size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_constant_override("outline_size", maxi(int(size * 0.2), 4))
	label.add_theme_color_override("font_outline_color", Color.BLACK)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
