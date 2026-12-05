class_name Hud
extends CanvasLayer
## Text overlay for pickup and door messages, drawn in the Doom font.
## Built in code so player.tscn doesn't need new nodes.

const MESSAGE_TIME := 3.0	# seconds a message stays fully visible
const MESSAGE_FADE := 0.5
# A multiple of DoomFont.HEIGHT (7 px): the bitmap font only scales by whole steps.
const FONT_SIZE := DoomFont.HEIGHT * 3

var _message: Label
var _message_tween: Tween


func _ready() -> void:
	layer = 10	# above the viewmodel and the pause menu's layer

	_message = _label(FONT_SIZE)
	_message.position = Vector2(16, 12)
	_message.modulate.a = 0.0
	add_child(_message)


func show_message(text: String) -> void:
	_message.text = text
	_message.modulate.a = 1.0
	if _message_tween and _message_tween.is_valid():
		_message_tween.kill()
	_message_tween = create_tween()
	_message_tween.tween_interval(MESSAGE_TIME)
	_message_tween.tween_property(_message, "modulate:a", 0.0, MESSAGE_FADE)


# The glyphs are red already, so font_color stays white (it multiplies).
# Bitmap fonts get no outline, so a hard one-texel shadow keeps text readable instead.
func _label(size: int) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", DoomFont.get_font())
	label.add_theme_font_size_override("font_size", size)
	@warning_ignore("integer_division")
	var texel: int = size / DoomFont.HEIGHT
	label.add_theme_color_override("font_shadow_color", Color.BLACK)
	label.add_theme_constant_override("shadow_offset_x", texel)
	label.add_theme_constant_override("shadow_offset_y", texel)
	label.add_theme_constant_override("shadow_outline_size", 0)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label
