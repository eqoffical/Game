class_name DoomFont
extends RefCounted
## Bitmap font built from Freedoom's HUD glyphs (graphics/STCFNxxx.png, xxx = character code).
## Packed into one atlas at runtime and handed to Labels as an ordinary Font, so the HUD
## keeps using Label (wrapping, alignment, theme overrides) and just looks like Doom.
##
## Lowercase has no glyphs of its own and reuses uppercase, like Doom's HUD.
## Characters without a glyph fall back to the default font.

const GLYPH_DIR := "res://assets/freedoom-0.13.0/graphics/STCFN%03d.png"
const HEIGHT := 7			# every STCFN glyph is 7 px tall
const SPACE_WIDTH := 4		# Doom's HU font draws a space as 4 px
const LINE_GAP := 2			# extra pixels between lines
# Which STCFN files exist. 121 is Doom's old stand-in for '|' and is skipped, 124 is the real one.
const CODES: Array[int] = [
	33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54,
	55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76,
	77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 123, 124, 125,
]

static var _font: FontFile


static func get_font() -> FontFile:
	if _font == null:
		_font = _build()
	return _font


static func _build() -> FontFile:
	var images := {}
	var atlas_width := 0
	for code in CODES:
		var img := (load(GLYPH_DIR % code) as Texture2D).get_image()
		img.convert(Image.FORMAT_RGBA8)
		images[code] = img
		atlas_width += img.get_width() + 1	# 1 px gap so nearest filtering never bleeds

	var atlas := Image.create_empty(atlas_width, HEIGHT, false, Image.FORMAT_RGBA8)
	var font := FontFile.new()
	font.fixed_size = HEIGHT
	font.fixed_size_scale_mode = TextServer.FIXED_SIZE_SCALE_INTEGER_ONLY	# 3x, 4x..., never blurry
	font.generate_mipmaps = false

	var size := Vector2i(HEIGHT, 0)
	font.set_cache_ascent(0, HEIGHT, HEIGHT)
	font.set_cache_descent(0, HEIGHT, LINE_GAP)

	var x := 0
	for code in CODES:
		var img: Image = images[code]
		var w := img.get_width()
		atlas.blit_rect(img, Rect2i(0, 0, w, HEIGHT), Vector2i(x, 0))
		var uv := Rect2(x, 0, w, HEIGHT)
		_add_glyph(font, size, code, w, uv)
		if code >= 65 and code <= 90:	# A-Z also stand in for a-z
			_add_glyph(font, size, code + 32, w, uv)
		x += w + 1

	font.set_texture_image(0, size, 0, atlas)
	font.set_glyph_advance(0, HEIGHT, 32, Vector2(SPACE_WIDTH, 0))	# space: advance only
	return font


static func _add_glyph(font: FontFile, size: Vector2i, code: int, width: int, uv: Rect2) -> void:
	font.set_glyph_advance(0, HEIGHT, code, Vector2(width, 0))
	font.set_glyph_offset(0, size, code, Vector2(0, -HEIGHT))	# top-aligned on the ascent line
	font.set_glyph_size(0, size, code, Vector2(width, HEIGHT))
	font.set_glyph_uv_rect(0, size, code, uv)
	font.set_glyph_texture_idx(0, size, code, 0)
