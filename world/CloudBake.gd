class_name CloudBake
extends RefCounted
## Loads the sculpted 3D cloud volumes (assets/clouds/cumulus.bin, made by tools/bake_clouds.py).
## Nothing is baked on the phone any more: one small file is unpacked into two 3D textures (about 2.7 MB of video memory).
## Boot / BakeManager call ensure() on the loading screen; CloudField calls it again (cheap when already loaded).

const PATH: String = "res://assets/clouds/cumulus.bin"

static var shape_tex: ImageTexture3D
static var detail_tex: ImageTexture3D
static var foot: PackedByteArray = PackedByteArray()   # variants x foot_n x foot_n: top-down footprints (ground shadows)
static var foot_n: int = 0
static var box_min: PackedVector3Array = PackedVector3Array()   # tight box of each shape, -0.5 .. 0.5
static var box_max: PackedVector3Array = PackedVector3Array()


static func ready() -> bool:
	return shape_tex != null and detail_tex != null


static func ensure() -> void:
	if ready():
		return
	var f: FileAccess = FileAccess.open(PATH, FileAccess.READ)
	if f == null or f.get_buffer(4).get_string_from_ascii() != "RSC1":
		push_warning("CloudBake: missing or bad " + PATH)
		return
	var w: int = f.get_32()
	var h: int = f.get_32()
	var d: int = f.get_32()
	var dn: int = f.get_32()
	var variants: int = f.get_32()
	foot_n = f.get_32()
	var shape_len: int = f.get_32()
	var detail_len: int = f.get_32()
	var foot_len: int = f.get_32()
	var shape: PackedByteArray = f.get_buffer(shape_len).decompress(w * h * d * 2, FileAccess.COMPRESSION_GZIP)
	var detail: PackedByteArray = f.get_buffer(detail_len).decompress(dn * dn * dn, FileAccess.COMPRESSION_GZIP)
	foot = f.get_buffer(foot_len).decompress(variants * foot_n * foot_n, FileAccess.COMPRESSION_GZIP)
	var bounds: PackedByteArray = f.get_buffer(variants * 6)
	if shape.size() != w * h * d * 2 or detail.size() != dn * dn * dn or bounds.size() != variants * 6:
		push_warning("CloudBake: damaged " + PATH)
		return
	var grid: Vector3 = Vector3(w / 2.0, h, d / 2.0)   # the atlas holds 2 x 2 shapes
	box_min.clear()
	box_max.clear()
	for i in variants:
		box_min.append(Vector3(bounds[i * 6], bounds[i * 6 + 1], bounds[i * 6 + 2]) / grid - Vector3.ONE * 0.5)
		box_max.append(Vector3(bounds[i * 6 + 3], bounds[i * 6 + 4], bounds[i * 6 + 5]) / grid - Vector3.ONE * 0.5)
	shape_tex = _volume(shape, w, h, d, Image.FORMAT_RG8, 2)
	detail_tex = _volume(detail, dn, dn, dn, Image.FORMAT_R8, 1)


static func _volume(data: PackedByteArray, w: int, h: int, d: int, format: Image.Format, bytes: int) -> ImageTexture3D:
	var slices: Array[Image] = []
	var step: int = w * h * bytes
	for z in d:
		slices.append(Image.create_from_data(w, h, false, format, data.slice(z * step, (z + 1) * step)))
	var tex: ImageTexture3D = ImageTexture3D.new()
	tex.create(format, w, h, d, false, slices)
	return tex
