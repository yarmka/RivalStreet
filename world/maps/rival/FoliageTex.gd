extends RefCounted
## Some leaf textures (city maple) have no alpha channel: the light background around the leaves was drawn as solid white
## squares. This cuts it out once, in memory (no new asset). Textures that already have alpha are returned untouched.

static var _cache := {}


static func keyed(tex: Texture2D) -> Texture2D:
	if tex == null:
		return tex
	if _cache.has(tex):
		return _cache[tex]
	var out: Texture2D = tex
	var img := tex.get_image()
	if img != null and (not img.is_compressed() or img.decompress() == OK):
		img.clear_mipmaps()
		if img.detect_alpha() == Image.ALPHA_NONE:
			img.convert(Image.FORMAT_RGBA8)
			var d := img.get_data()
			var sum := Vector3.ZERO
			var n := 0
			var cut := PackedInt32Array()
			for i in range(0, d.size(), 4):
				if d[i + 1] > 132:            # leaves are dark green / brown, the background is light
					cut.append(i)
				else:
					sum += Vector3(d[i], d[i + 1], d[i + 2])
					n += 1
			if n > 0 and not cut.is_empty():
				var avg := sum / n            # hidden texels take the leaf colour, so mipmaps get no bright fringe
				for i in cut:
					d[i] = int(avg.x)
					d[i + 1] = int(avg.y)
					d[i + 2] = int(avg.z)
					d[i + 3] = 0
				img = Image.create_from_data(img.get_width(), img.get_height(), false, Image.FORMAT_RGBA8, d)
				img.generate_mipmaps()
				out = ImageTexture.create_from_image(img)
	_cache[tex] = out
	return out
