extends SceneTree
## Converts LibreQuake's pak files into Godot-ready assets.
##
##   godot --headless --path . --script res://tools/import_librequake.gd
##
## Output:
##   trenchbroom/textures/librequake/*.png  textures pulled out of every .bsp (for TrenchBroom/func_godot)
##   assets/librequake/models/*.scn         one QuakeModel scene per .mdl, frames as blend shapes
##   assets/librequake/sound/**.wav         sounds, unchanged
##
## Safe to re-run: existing output files are overwritten.

const SRC_DIR := "res://assets/librequake/id1"
const PAKS: Array[String] = ["pak0.pak", "pak1.pak"]  # later paks override earlier ones, like the engine
const OUT_TEXTURES := "res://trenchbroom/textures/librequake"
const OUT_MODELS := "res://assets/librequake/models"
const OUT_SOUNDS := "res://assets/librequake/sound"
const QUAKE_MODEL_SCRIPT := "res://scripts/quake_model.gd"
## LibreQuake's .mdl files only carry generic names (frame1, frame2...). The real
## names come from the $frame lists in LibreQuake's QuakeC (qcsrc/*.qc), which
## the animation ranges are built from.
const FRAME_NAMES_JSON := "res://tools/librequake_frames.json"

## func_godot's default inverse_scale_factor: 32 Quake units = 1 Godot unit.
const SCALE := 1.0 / 32.0
const EF_ROTATE := 8
## Palette indices 224+ are drawn fullbright (ignoring lighting) by Quake.
const FULLBRIGHT_START := 224
const LOOPING_HINTS: Array[String] = ["stand", "stnd", "walk", "run", "swim", "fly", "hover", "idle", "flame"]

var _entries := {}  # path in pak -> [pak file path, offset, size]
var _rgb := PackedByteArray()  # 256 * 3 palette


func _initialize() -> void:
	for pak in PAKS:
		_read_pak_directory(SRC_DIR.path_join(pak))
	if not _entries.has("gfx/palette.lmp"):
		push_error("gfx/palette.lmp not found in %s" % SRC_DIR)
		quit(1)
		return
	_rgb = _read_entry("gfx/palette.lmp")

	_export_sounds()
	_export_textures()
	_export_models()
	quit()


# --- pak ----------------------------------------------------------------------

func _read_pak_directory(pak_path: String) -> void:
	var f := FileAccess.open(pak_path, FileAccess.READ)
	if f == null:
		push_error("Can't open %s" % pak_path)
		return
	if f.get_buffer(4).get_string_from_ascii() != "PACK":
		push_error("%s is not a pak file" % pak_path)
		return
	var dir_ofs := f.get_32()
	var dir_len := f.get_32()
	f.seek(dir_ofs)
	for i in dir_len >> 6:  # 64 bytes per directory entry
		var file_name := _cstring(f.get_buffer(56))
		var ofs := f.get_32()
		var size := f.get_32()
		_entries[file_name] = [pak_path, ofs, size]


func _read_entry(entry_name: String) -> PackedByteArray:
	var e: Array = _entries[entry_name]
	var f := FileAccess.open(e[0], FileAccess.READ)
	f.seek(e[1])
	return f.get_buffer(e[2])


func _entries_matching(prefix: String, extension: String) -> Array[String]:
	var out: Array[String] = []
	for entry_name: String in _entries:
		if entry_name.begins_with(prefix) and entry_name.get_extension() == extension:
			out.append(entry_name)
	out.sort()
	return out


# --- sounds -------------------------------------------------------------------

func _export_sounds() -> void:
	var names := _entries_matching("sound/", "wav")
	for entry_name in names:
		var out_path := OUT_SOUNDS.path_join(entry_name.trim_prefix("sound/"))
		DirAccess.make_dir_recursive_absolute(out_path.get_base_dir())
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		f.store_buffer(_read_entry(entry_name))
	print("sounds: %d -> %s" % [names.size(), OUT_SOUNDS])


# --- textures (from .bsp miptex lumps) -----------------------------------------

func _export_textures() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_TEXTURES)
	var bsps := {}  # label -> bytes loader
	for entry_name in _entries_matching("maps/", "bsp"):
		bsps["pak:" + entry_name] = entry_name
	for file_name in DirAccess.get_files_at(SRC_DIR.path_join("maps")):
		if file_name.get_extension() == "bsp":
			bsps["file:" + file_name] = SRC_DIR.path_join("maps").path_join(file_name)

	var written := {}
	for label: String in bsps:
		var data: PackedByteArray
		if label.begins_with("pak:"):
			data = _read_entry(bsps[label])
		else:
			data = FileAccess.get_file_as_bytes(bsps[label])
		for tex in _bsp_textures(data, label):
			var tex_name: String = tex[0]
			if written.has(tex_name):
				continue
			written[tex_name] = true
			var img := _indexed_to_image(tex[3], tex[1], tex[2], tex_name.begins_with("{"))
			img.save_png(OUT_TEXTURES.path_join(_texture_file_name(tex_name) + ".png"))
	print("textures: %d unique from %d maps -> %s" % [written.size(), bsps.size(), OUT_TEXTURES])


## Returns [name, width, height, pixels] for every texture embedded in the map.
func _bsp_textures(d: PackedByteArray, label: String) -> Array:
	var magic := d.slice(0, 4).get_string_from_ascii()
	var version := d.decode_s32(0)
	if version != 29 and magic != "BSP2" and magic != "2PSB":
		push_warning("%s: unsupported bsp version %d / '%s'" % [label, version, magic])
		return []
	var lump := d.decode_s32(4 + 2 * 8)  # lump 2 = LUMP_TEXTURES
	var lump_len := d.decode_s32(4 + 2 * 8 + 4)
	if lump_len <= 0:
		return []
	var out := []
	var count := d.decode_s32(lump)
	for i in count:
		var rel := d.decode_s32(lump + 4 + i * 4)
		if rel < 0:
			continue
		var m := lump + rel
		var tex_name := _cstring(d.slice(m, m + 16)).to_lower()
		var w := d.decode_u32(m + 16)
		var h := d.decode_u32(m + 20)
		var pixels_ofs := d.decode_u32(m + 24)
		if tex_name.is_empty() or pixels_ofs == 0 or w == 0 or h == 0:
			continue  # stored in an external .wad, not in this map
		out.append([tex_name, w, h, d.slice(m + pixels_ofs, m + pixels_ofs + w * h)])
	return out


## '*' (liquids) isn't safe in file names on every OS, so "*water1" becomes "liquid_water1".
func _texture_file_name(tex_name: String) -> String:
	if tex_name.begins_with("*"):
		return "liquid_" + tex_name.substr(1)
	return tex_name


# --- models -------------------------------------------------------------------

func _export_models() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_MODELS)
	var model_script: Script = load(QUAKE_MODEL_SCRIPT)
	var frame_names: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(FRAME_NAMES_JSON))
	var names := _entries_matching("progs/", "mdl")
	var inverted: Array[String] = []
	for entry_name in names:
		var model_name := entry_name.get_file().get_basename()
		var mdl := _parse_mdl(_read_entry(entry_name), entry_name)
		if mdl.is_empty():
			continue
		if frame_names.has(model_name):
			var known: Array = frame_names[model_name]
			if known.size() == mdl.frames.size():
				for i in known.size():
					mdl.frames[i][0] = known[i]
			else:
				push_warning("%s: %d frames but %d names in %s; keeping generic names" % [model_name, mdl.frames.size(), known.size(), FRAME_NAMES_JSON])
		var model_root := _build_model_scene(mdl, model_name, model_script)
		if mdl.outward_score < 0.0:
			inverted.append(model_name)
		var scene := PackedScene.new()
		scene.pack(model_root)
		var out_path := OUT_MODELS.path_join(model_name + ".scn")
		var err := ResourceSaver.save(scene, out_path, ResourceSaver.FLAG_COMPRESS)
		if err != OK:
			push_error("Saving %s failed: %s" % [out_path, error_string(err)])
		var anim_names: Array = model_root.get("animations").keys()
		print("  %-10s %3d frames, %d skins, anims: %s" % [model_name, mdl.frames.size(), mdl.skins.size(), ", ".join(anim_names)])
		model_root.free()
	print("models: %d -> %s" % [names.size(), OUT_MODELS])
	if not inverted.is_empty():
		print("WARNING: faces look inside-out on: %s" % ", ".join(inverted))


func _parse_mdl(d: PackedByteArray, label: String) -> Dictionary:
	if d.slice(0, 4).get_string_from_ascii() != "IDPO" or d.decode_s32(4) != 6:
		push_warning("%s: not a Quake 1 mdl" % label)
		return {}
	var scale := Vector3(d.decode_float(8), d.decode_float(12), d.decode_float(16))
	var origin := Vector3(d.decode_float(20), d.decode_float(24), d.decode_float(28))
	var num_skins := d.decode_s32(48)
	var skin_w := d.decode_s32(52)
	var skin_h := d.decode_s32(56)
	var num_verts := d.decode_s32(60)
	var num_tris := d.decode_s32(64)
	var num_frames := d.decode_s32(68)
	var flags := d.decode_s32(76)
	var o := 84

	var skins: Array[PackedByteArray] = []
	var skin_size := skin_w * skin_h
	for i in num_skins:
		var group := d.decode_s32(o)
		o += 4
		if group == 0:
			skins.append(d.slice(o, o + skin_size))
			o += skin_size
		else:  # animated skin group: keep every image as its own skin
			var n := d.decode_s32(o)
			o += 4 + n * 4
			for j in n:
				skins.append(d.slice(o, o + skin_size))
				o += skin_size

	var on_seam := PackedInt32Array()
	var st := PackedVector2Array()
	for i in num_verts:
		on_seam.append(d.decode_s32(o))
		st.append(Vector2(d.decode_s32(o + 4), d.decode_s32(o + 8)))
		o += 12

	var tris := []  # [faces_front, v0, v1, v2]
	for i in num_tris:
		tris.append([d.decode_s32(o), d.decode_s32(o + 4), d.decode_s32(o + 8), d.decode_s32(o + 12)])
		o += 16

	var frames := []  # [name, PackedVector3Array in Godot space]
	for i in num_frames:
		var kind := d.decode_s32(o)
		o += 4
		var n := 1
		if kind != 0:
			n = d.decode_s32(o)
			o += 4 + 8 + n * 4  # count, bbox min/max, intervals
		for j in n:
			var frame_name := _cstring(d.slice(o + 8, o + 24))
			o += 24
			var verts := PackedVector3Array()
			verts.resize(num_verts)
			for v in num_verts:
				var q := Vector3(d.decode_u8(o), d.decode_u8(o + 1), d.decode_u8(o + 2)) * scale + origin
				verts[v] = _quake_to_godot(q)
				o += 4
			frames.append([frame_name, verts])

	return {
		skin_w = skin_w, skin_h = skin_h, skins = skins, on_seam = on_seam, st = st,
		tris = tris, frames = frames, flags = flags, outward_score = 0.0,
	}


## Quake: +X forward, +Y left, +Z up. Godot: -Z forward, +Y up (what func_godot's
## "angle" handling expects of a point entity's scene).
func _quake_to_godot(q: Vector3) -> Vector3:
	return Vector3(-q.y, q.z, -q.x) * SCALE


func _build_model_scene(mdl: Dictionary, model_name: String, model_script: Script) -> Node3D:
	var w: int = mdl.skin_w
	var h: int = mdl.skin_h
	var on_seam: PackedInt32Array = mdl.on_seam
	var st: PackedVector2Array = mdl.st

	# Quake shares a vertex between the front and back half of the skin when it
	# sits on the seam; Godot needs one vertex per distinct UV, so split those.
	var split_index := {}  # orig_vertex * 2 + is_back -> new index
	var source := PackedInt32Array()  # new index -> orig vertex
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	for tri: Array in mdl.tris:
		for k in 3:
			var v: int = tri[k + 1]
			var back: bool = tri[0] == 0 and on_seam[v] != 0
			var key := v * 2 + int(back)
			if not split_index.has(key):
				split_index[key] = source.size()
				source.append(v)
				var s := st[v].x + (w / 2.0 if back else 0.0)
				uvs.append(Vector2((s + 0.5) / w, (st[v].y + 0.5) / h))
			indices.append(split_index[key])

	var mesh := ArrayMesh.new()
	mesh.blend_shape_mode = Mesh.BLEND_SHAPE_MODE_NORMALIZED
	var shapes := []
	var used_names := {}
	var aabb: AABB
	var first := true
	for frame: Array in mdl.frames:
		var verts: PackedVector3Array = frame[1]
		var normals := _vertex_normals(verts, mdl.tris)
		var pos := PackedVector3Array()
		var nrm := PackedVector3Array()
		pos.resize(source.size())
		nrm.resize(source.size())
		for i in source.size():
			pos[i] = verts[source[i]]
			nrm[i] = normals[source[i]]
			if first:
				aabb = AABB(pos[i], Vector3.ZERO)
				first = false
			else:
				aabb = aabb.expand(pos[i])
		var shape := []
		shape.resize(Mesh.ARRAY_MAX)
		shape[Mesh.ARRAY_VERTEX] = pos
		shape[Mesh.ARRAY_NORMAL] = nrm
		shapes.append(shape)
		mesh.add_blend_shape(_unique_name(frame[0], used_names))
	if shapes.is_empty():
		return Node3D.new()
	mdl.outward_score = _outward_score(mdl.frames[0][1], mdl.tris)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = shapes[0][Mesh.ARRAY_VERTEX]
	arrays[Mesh.ARRAY_NORMAL] = shapes[0][Mesh.ARRAY_NORMAL]
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, shapes)
	mesh.custom_aabb = aabb  # cover every frame so animated parts don't get culled

	var skins: Array[Material] = []
	for skin: PackedByteArray in mdl.skins:
		skins.append(_skin_material(skin, w, h))
	if not skins.is_empty():
		mesh.surface_set_material(0, skins[0])

	var model_root := Node3D.new()
	model_root.name = model_name
	model_root.set_script(model_script)
	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	mi.mesh = mesh
	model_root.add_child(mi)
	mi.owner = model_root

	var anims := _group_animations(mdl.frames)
	model_root.set("animations", anims)
	model_root.set("skins", skins)
	model_root.set("spin", (mdl.flags & EF_ROTATE) != 0)
	# Autoplay "stand" (or the first looping animation) so the scene looks alive in the editor.
	var autoplay := "stand" if anims.has("stand") else ""
	for anim_name: String in anims:
		if autoplay.is_empty() and anims[anim_name].z != 0:
			autoplay = anim_name
	model_root.set("animation", StringName(autoplay))
	return model_root


## Smooth per-vertex normals for one frame. Godot treats clockwise triangles as
## front-facing, so the outward normal is (c - a) x (b - a).
func _vertex_normals(verts: PackedVector3Array, tris: Array) -> PackedVector3Array:
	var normals := PackedVector3Array()
	normals.resize(verts.size())
	for tri: Array in tris:
		var a := verts[tri[1]]
		var n := (verts[tri[3]] - a).cross(verts[tri[2]] - a)
		normals[tri[1]] += n
		normals[tri[2]] += n
		normals[tri[3]] += n
	for i in normals.size():
		normals[i] = normals[i].normalized() if normals[i].length_squared() > 0.0 else Vector3.UP
	return normals


## Sanity check on winding: positive when faces mostly point away from the centre.
func _outward_score(verts: PackedVector3Array, tris: Array) -> float:
	var center := Vector3.ZERO
	for v in verts:
		center += v
	center /= maxi(verts.size(), 1)
	var score := 0.0
	for tri: Array in tris:
		var a := verts[tri[1]]
		var b := verts[tri[2]]
		var c := verts[tri[3]]
		var n := (c - a).cross(b - a)
		score += signf(n.dot((a + b + c) / 3.0 - center))
	return score


## Consecutive frames sharing a name minus trailing digits form one animation:
## stand1..stand9 -> "stand".
func _group_animations(frames: Array) -> Dictionary:
	var anims := {}
	var current := ""
	for i in frames.size():
		var key := _strip_digits(frames[i][0])
		if key == current and anims.has(current):
			anims[current].y += 1
			continue
		current = _unique_name(key, anims)
		var loops := 0
		for hint in LOOPING_HINTS:
			if hint in key:
				loops = 1
		anims[current] = Vector3i(i, 1, loops)
	return anims


func _skin_material(pixels: PackedByteArray, w: int, h: int) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	var img := _indexed_to_image(pixels, w, h, false)
	img.generate_mipmaps()
	mat.albedo_texture = ImageTexture.create_from_image(img)
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS
	mat.metallic_specular = 0.0

	var glow := PackedByteArray()
	glow.resize(w * h * 3)
	var any_glow := false
	for i in pixels.size():
		var p := pixels[i]
		if p >= FULLBRIGHT_START and p != 255:
			any_glow = true
			glow[i * 3] = _rgb[p * 3]
			glow[i * 3 + 1] = _rgb[p * 3 + 1]
			glow[i * 3 + 2] = _rgb[p * 3 + 2]
	if any_glow:
		var glow_img := Image.create_from_data(w, h, false, Image.FORMAT_RGB8, glow)
		glow_img.generate_mipmaps()
		mat.emission_enabled = true
		mat.emission = Color.BLACK
		mat.emission_texture = ImageTexture.create_from_image(glow_img)
	return mat


# --- helpers ------------------------------------------------------------------

func _indexed_to_image(pixels: PackedByteArray, w: int, h: int, index_255_transparent: bool) -> Image:
	var rgba := PackedByteArray()
	rgba.resize(w * h * 4)
	for i in w * h:
		var p := pixels[i]
		rgba[i * 4] = _rgb[p * 3]
		rgba[i * 4 + 1] = _rgb[p * 3 + 1]
		rgba[i * 4 + 2] = _rgb[p * 3 + 2]
		rgba[i * 4 + 3] = 0 if index_255_transparent and p == 255 else 255
	var img := Image.create_from_data(w, h, false, Image.FORMAT_RGBA8, rgba)
	if not index_255_transparent:
		img.convert(Image.FORMAT_RGB8)
	return img


func _cstring(bytes: PackedByteArray) -> String:
	var end := bytes.find(0)
	return (bytes if end < 0 else bytes.slice(0, end)).get_string_from_ascii()


func _strip_digits(s: String) -> String:
	var i := s.length()
	while i > 0 and s.unicode_at(i - 1) >= 48 and s.unicode_at(i - 1) <= 57:
		i -= 1
	return s.substr(0, i) if i > 0 else "frame"


func _unique_name(base: String, taken: Dictionary) -> String:
	if base.is_empty():
		base = "frame"
	var n := base
	var k := 2
	while taken.has(n):
		n = "%s_%d" % [base, k]
		k += 1
	taken[n] = true
	return n
