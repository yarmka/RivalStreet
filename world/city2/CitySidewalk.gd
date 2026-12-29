extends RefCounted
## القسم 2: أرصفة حقيقية (ميش + تصادم) على كل الشوارع الأفقية والرأسية وطرق ضفاف النهر.
##
## المقطع (من منتصف الشارع): الأسفلت حتى 5.625 م، وجه الرصيف (curb) عند D0 = 5.7 م وارتفاعه 15 سم، سطح بلاط حتى D1 = 11.25 م
## (= 15 وحدة مخطط، نفس عرض البلاط المرسوم في city_ground.gdshader ونفس منطقة الأرض المسطّحة ROAD_CORE)، ثم حافة مائلة 30 سم.
## عرض الرصيف 5.55 م (كان 3.3 م).
##
## التقاطعات: كل الأرصفة تتقسم بدون تداخل ولا فراغ، والسطح كله بنفس الارتفاع (بدون درجات بين شارع وشارع):
##  - الرصيف الأفقي (H) "يملك" مربعات الزوايا: يمتد من حافة الشارع العمودي (x = VX ± D0) إلى الحافة المقابلة، وسطحه يكمل مسطّح حتى الصف الخارجي
##    في آخر 5.55 م قبل الشارع المتقاطع (flush)، وعند نهايته جدار الحافة الذي يكمل خط حافة الشارع العمودي بدون انقطاع.
##  - الرصيف العمودي (V) وأرصفة طرق الضفاف تبدأ من z = HZ ± D1 (بعد مربع الزاوية) فتلتصق به تماماً. مثلثات صغيرة (notch) تسد الشق عند الزاوية الداخلية.
##  - مقابل طريق الضفة (مائل) تنتهي أرصفة H على خط حافته المائل (لكل صف نهايته).
##  - ضفاف النهر: الرصيف الأفقي ورصيف الضفة وممشى النهر سطح واحد مسطّح (flush) حتى حافة الرصيف المقابل للنهر.
## منع الوميض (z-fighting): حافة الحافة السفلية والحافة المائلة الخارجية تنزلان 5 سم تحت الأرض (SINK) فلا يوجد سطحان على نفس الارتفاع.
## مداخل المحلات (aprons) تُسجَّل من CityBuildings عبر add_gap() فينقطع الرصيف عندها بدون حافة.
## الشبكة تتبع ارتفاع ميش التضاريس (NewCity.mesh_y) فلا تطفو ولا تغوص. تصادم: ConcavePolygonShape3D لكل قطعة 150 م.
## خطة الشوارع (HZ / VX / ضفاف النهر) نفسها في NewCity.gd والشيدر: غيّرها في الثلاثة.

const S: float = 0.75
const HZ := [-325.0, -200.0, -65.0, 75.0, 205.0, 325.0]
const VX := [-475.0, -350.0, -230.0, 230.0, 350.0, 475.0]
const CITY_X: float = 489.0
const CITY_Z: float = 339.0
const BANK_OFF: float = 88.0
const RIVER_END: float = 66.0           # وحدات مخطط: حيث يبدأ سطح الجسر
const ROAD_HALF: float = 7.5 * S        # نصف عرض الأسفلت (م)
const D0: float = 5.7                   # وجه الرصيف (م من منتصف الشارع)
const D1: float = 11.25                 # الحافة الخارجية (= 15 وحدة مخطط)
const CH: float = 0.3                   # عرض الحافة المائلة الخارجية
const RISE: float = 0.15
const MIN_RISE: float = 0.03
const SINK: float = 0.05                # الحواف السفلية تنزل تحت الأرض بهذا المقدار (لا سطحين على نفس الارتفاع)
const STEP: float = 4.5
const CHUNK: float = 150.0
const GAP_CELL: float = 10.0
const TEX_SCALE: float = 1.0 / 2.4      # التكستر يغطي 2.4 م (4 بلاطات)
const COLOR_PATH := "res://assets/city2/sidewalk_tiles_color.jpg"
const NORMAL_PATH := "res://assets/city2/sidewalk_tiles_normal.png"

static var _gaps: Dictionary = {}
static var _pad_mat: StandardMaterial3D = null

var _city: Node3D
var _chunks: Dictionary = {}   # Vector2i -> Chunk


class Chunk:
	var v := PackedVector3Array()
	var n := PackedVector3Array()
	var u := PackedVector2Array()
	var c := PackedColorArray()
	var t := PackedFloat32Array()


static func river_x(z: float) -> float:
	return sin(z * 0.008) * 110.0


## كم يتسع الأفق عند طريق ضفة مائل: الإزاحة الأفقية = الإزاحة العمودية × هذا العامل (z بالمتر).
static func _kw(zm: float) -> float:
	var sl: float = cos(zm / S * 0.008) * 0.88
	return sqrt(1.0 + sl * sl)


# ---------------------------------------------------------------- gaps (driveways / forecourts)
static func reset_gaps() -> void:
	_gaps = {}
	_pad_mat = null


## r = Rect2(x, z, width, depth) بالمتر (عالم CityRoot).
static func add_gap(r: Rect2) -> void:
	var x0: int = int(floor(r.position.x / GAP_CELL))
	var x1: int = int(floor(r.end.x / GAP_CELL))
	var z0: int = int(floor(r.position.y / GAP_CELL))
	var z1: int = int(floor(r.end.y / GAP_CELL))
	for i in range(x0, x1 + 1):
		for j in range(z0, z1 + 1):
			var k := Vector2i(i, j)
			if not _gaps.has(k):
				_gaps[k] = []
			(_gaps[k] as Array).append(r)


static func in_gap(x: float, z: float) -> bool:
	var l: Variant = _gaps.get(Vector2i(int(floor(x / GAP_CELL)), int(floor(z / GAP_CELL))))
	if l == null:
		return false
	var p := Vector2(x, z)
	for r in (l as Array):
		if (r as Rect2).has_point(p):
			return true
	return false


# ---------------------------------------------------------------- materials
static func _tex(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return load(path) as Texture2D
	return null


## مادة بلاطة رصيف كبيرة (للقطع تحت المباني): triplanar بالإحداثيات العالمية، مع normal (بدون tangents في CityMesh).
static func pad_material() -> StandardMaterial3D:
	if _pad_mat != null:
		return _pad_mat
	var m := StandardMaterial3D.new()
	m.roughness = 0.92
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	m.normal_scale = 0.5
	m.uv1_triplanar = true
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3(TEX_SCALE, TEX_SCALE, TEX_SCALE)
	var c: Texture2D = _tex(COLOR_PATH)
	if c != null:
		m.albedo_texture = c
	else:
		m.albedo_color = Color(0.6, 0.59, 0.56)
	var n: Texture2D = _tex(NORMAL_PATH)
	if n != null:
		m.normal_enabled = true
		m.normal_texture = n
	_pad_mat = m
	return m


func _material() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.roughness = 0.92
	m.vertex_color_use_as_albedo = true
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC   # no shimmer/grain at distance
	m.normal_scale = 0.5
	var c: Texture2D = _tex(COLOR_PATH)
	if c != null:
		m.albedo_texture = c
	else:
		m.albedo_color = Color(0.6, 0.59, 0.56)
	var n: Texture2D = _tex(NORMAL_PATH)
	if n != null:
		m.normal_enabled = true
		m.normal_texture = n
	return m


# ---------------------------------------------------------------- height of the walk at a world point (for citizens / street furniture)
## 0.15 فوق الأرض على الرصيف، غير ذلك 0. نفس المنطقة المبنية في build(): w = أقرب مسافة لمحور شارع (وحدات مخطط) بين 7.6 و 15،
## وممشى النهر بين حافة النهر ورصيف الضفة. تقريب رخيص (يُستدعى كل فريم لكل مشاة).
static func rise_at(wx: float, wz: float) -> float:
	var qx: float = wx / S
	var qz: float = wz / S
	if absf(qx) >= CITY_X or absf(qz) >= CITY_Z:
		return 0.0
	var rx: float = river_x(qz)
	var rd: float = absf(qx - rx)
	var dz: float = 1e9
	var dx: float = 1e9
	for a in HZ:
		dz = minf(dz, absf(qz - float(a)))
	if rd <= RIVER_END:   # الجسر: أرصفته جزء من سطحه (NewCity.road_y)
		return RISE if dz >= 7.6 and dz <= 15.0 else 0.0
	for a in VX:
		dx = minf(dx, absf(qx - float(a)))
	var kw: float = sqrt(1.0 + pow(cos(qz * 0.008) * 0.88, 2.0))
	var db: float = absf(rd - BANK_OFF) / kw
	if dz < 7.5 or dx < 7.5 or db < 7.5:
		return 0.0
	if rd < BANK_OFF - 15.0 * kw and dz >= 15.0:   # ممشى النهر (سطح واحد مع رصيف الضفة)
		return RISE
	var w: float = minf(dz, minf(dx, db))
	if w < 7.6 or w >= 15.0:
		return 0.0
	if in_gap(wx, wz):
		return 0.0
	return RISE


# ---------------------------------------------------------------- build
func build(parent: Node3D, city: Node3D) -> void:
	_city = city
	for i in 6:
		_street_h(float(HZ[i]) * S)
	for m in 6:
		_street_v(float(VX[m]) * S)
	for sd in [-1.0, 1.0]:
		_street_bank(sd)
		_promenade(sd)
	var mat: StandardMaterial3D = _material()
	for k in _chunks:
		var ch: Chunk = _chunks[k]
		if ch.v.is_empty():
			continue
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = ch.v
		arr[Mesh.ARRAY_NORMAL] = ch.n
		arr[Mesh.ARRAY_TEX_UV] = ch.u
		arr[Mesh.ARRAY_COLOR] = ch.c
		arr[Mesh.ARRAY_TANGENT] = ch.t
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
		mesh.surface_set_material(0, mat)
		var mi := MeshInstance3D.new()
		mi.name = "Sidewalk_%d_%d" % [k.x, k.y]
		mi.mesh = mesh
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		parent.add_child(mi)
		var sh := ConcavePolygonShape3D.new()
		sh.backface_collision = true
		sh.set_faces(ch.v)
		var cs := CollisionShape3D.new()
		cs.shape = sh
		var sb := StaticBody3D.new()
		sb.name = "SidewalkBody_%d_%d" % [k.x, k.y]
		sb.set_meta("surface", "concrete")
		sb.add_child(cs)
		parent.add_child(sb)
	_chunks.clear()


# ---------------------------------------------------------------- the four kinds of bands
## kind 0 = أفقي (z = c، t = x) | 1 = رأسي (x = c، t = z) | 2 = طريق ضفة (side -1 / +1، t = z) | 3 = ممشى النهر (side، t = z)

## نقطة (x, z) بالمتر: t على طول الشريط، off = إزاحة جانبية من محور الشارع (م).
func _pt(kind: int, c: float, side: float, t: float, off: float) -> Vector2:
	if kind == 0:
		return Vector2(t, c + off)
	if kind == 1:
		return Vector2(c + off, t)
	if kind == 3:
		return Vector2((river_x(t / S) + side * RIVER_END) * S + off, t)
	return Vector2((river_x(t / S) + side * BANK_OFF) * S + off * _kw(t), t)


## عرض ممشى النهر (م) عند z = t: من حافة النهر إلى الحافة الخارجية لرصيف الضفة.
func _prom_width(t: float) -> float:
	return maxf(0.5, (BANK_OFF - RIVER_END - (D1 / S) * _kw(t)) * S)


## الإزاحات الثلاث للصفوف (a = الحافة، c = نهاية السطح المستوي، d = الحافة الخارجية)، موقّعة.
func _offs(kind: int, side: float, sg: float, t: float) -> Array:
	if kind == 3:
		var w: float = _prom_width(t)
		return [0.0, w - CH, w]
	return [sg * D0, sg * (D1 - CH), sg * D1]


func _y(x: float, z: float) -> float:
	return _city.mesh_y(x, z)


## x (بالمتر) حيث ينتهي رصيف أفقي عند عائق على الصف z: spec = [محور x, النوع, جانب الضفة]، is_start = بداية الفترة (العائق على اليسار).
func _edge_x(spec: Array, zrow: float, is_start: bool) -> float:
	var kind: String = spec[1]
	var ax: float = float(spec[0])
	if kind == "v":
		return ax + D0 if is_start else ax - D0
	if kind == "bank":
		var b: float = (river_x(zrow / S) + float(spec[2]) * BANK_OFF) * S
		var half: float = D0 * _kw(zrow)
		return b + half if is_start else b - half
	if kind == "river":
		var r: float = river_x(zrow / S) * S
		return r + RIVER_END * S if is_start else r - RIVER_END * S
	return ax


## طول منطقة الزاوية (م) عند طرف رصيف أفقي: D1 - D0 (× عامل الميل عند طريق الضفة) أو 0.
func _zone_len(spec: Array, zrow: float) -> float:
	var kind: String = spec[1]
	if kind == "v":
		return D1 - D0
	if kind == "bank":
		return (D1 - D0) * _kw(zrow)
	return 0.0


func _street_h(zc: float) -> void:
	var rx: float = river_x(zc / S)
	var obs: Array = []   # [x محور (م), نوع, جانب]
	for v in VX:
		obs.append([float(v) * S, "v", 0.0])
	obs.append([(rx - BANK_OFF) * S, "bank", -1.0])
	obs.append([(rx + BANK_OFF) * S, "bank", 1.0])
	obs.append([rx * S, "river", 0.0])
	obs.sort_custom(func(p: Array, q: Array) -> bool: return float(p[0]) < float(q[0]))
	var list: Array = [[-CITY_X * S, "free", 0.0]]
	list.append_array(obs)
	list.append([CITY_X * S, "free", 0.0])
	for i in range(list.size() - 1):
		var left: Array = list[i]
		var right: Array = list[i + 1]
		if str(left[1]) == "river" and str(right[1]) == "river":
			continue
		for sg in [-1.0, 1.0]:
			var ts := PackedFloat64Array()
			var te := PackedFloat64Array()
			for off in [D0, D1 - CH, D1]:
				var zrow: float = zc + sg * off
				ts.append(_edge_x(left, zrow, true))
				te.append(_edge_x(right, zrow, false))
			var zd: float = zc + sg * D1
			var quay: bool = str(left[1]) == "river" or str(right[1]) == "river"
			var cfg := {
				"kind": 0, "c": zc, "side": 0.0, "sg": sg, "ts": ts, "te": te,
				"zone_s": _zone_len(left, zd), "zone_e": _zone_len(right, zd),
				"flush_all": quay, "cap_s": true, "cap_e": true, "notch_s": false, "notch_e": false,
			}
			_band(cfg)


func _street_v(xc: float) -> void:
	for i in range(5):
		var z0: float = float(HZ[i]) * S + D1
		var z1: float = float(HZ[i + 1]) * S - D1
		for sg in [-1.0, 1.0]:
			_band({
				"kind": 1, "c": xc, "side": 0.0, "sg": sg,
				"ts": PackedFloat64Array([z0, z0, z0]), "te": PackedFloat64Array([z1, z1, z1]),
				"zone_s": 0.0, "zone_e": 0.0, "flush_all": false,
				"cap_s": false, "cap_e": false, "notch_s": true, "notch_e": true,
			})


func _street_bank(side: float) -> void:
	for i in range(5):
		var z0: float = float(HZ[i]) * S + D1
		var z1: float = float(HZ[i + 1]) * S - D1
		for sg in [-1.0, 1.0]:
			var river_side: bool = sg == -side   # الجهة المقابلة للنهر ممشى مسطّح
			_band({
				"kind": 2, "c": 0.0, "side": side, "sg": sg,
				"ts": PackedFloat64Array([z0, z0, z0]), "te": PackedFloat64Array([z1, z1, z1]),
				"zone_s": 0.0, "zone_e": 0.0, "flush_all": river_side,
				"cap_s": false, "cap_e": false, "notch_s": not river_side, "notch_e": not river_side,
			})


func _promenade(side: float) -> void:
	for i in range(5):
		var z0: float = float(HZ[i]) * S + D1
		var z1: float = float(HZ[i + 1]) * S - D1
		_band({
			"kind": 3, "c": 0.0, "side": side, "sg": side,
			"ts": PackedFloat64Array([z0, z0, z0]), "te": PackedFloat64Array([z1, z1, z1]),
			"zone_s": 0.0, "zone_e": 0.0, "flush_all": true,
			"cap_s": false, "cap_e": false, "notch_s": false, "notch_e": false,
		})


# ---------------------------------------------------------------- one band between two ends
func _band(cfg: Dictionary) -> void:
	var kind: int = cfg["kind"]
	var c: float = cfg["c"]
	var side: float = cfg["side"]
	var sg: float = cfg["sg"]
	var ts: PackedFloat64Array = cfg["ts"]
	var te: PackedFloat64Array = cfg["te"]
	var len_d: float = absf(te[2] - ts[2])
	var len_a: float = absf(te[0] - ts[0])
	if len_d < 1.0 or len_a < 1.0:
		return
	# fractions of the cells; the corner zones (flush: the walking surface goes flat to the outer row) get their own cells
	var fr: Array = [0.0]
	var zone_s: float = float(cfg["zone_s"])
	var zone_e: float = float(cfg["zone_e"])
	var flush_cells: Array = []
	var merged: bool = zone_s + zone_e >= len_d - 0.5
	if bool(cfg["flush_all"]) or merged:
		var n_all: int = maxi(1, int(ceil(len_d / STEP)))
		for k in range(1, n_all + 1):
			fr.append(float(k) / float(n_all))
			flush_cells.append(true)
	else:
		var f_a: float = zone_s / len_d
		var f_b: float = 1.0 - zone_e / len_d
		if zone_s > 0.01:
			var nz: int = maxi(1, int(ceil(zone_s / STEP)))
			for k in range(1, nz + 1):
				fr.append(f_a * float(k) / float(nz))
				flush_cells.append(true)
		else:
			f_a = 0.0
		var mid_len: float = (f_b - f_a) * len_d
		var nm: int = maxi(1, int(ceil(mid_len / STEP)))
		for k in range(1, nm + 1):
			fr.append(f_a + (f_b - f_a) * float(k) / float(nm))
			flush_cells.append(false)
		if zone_e > 0.01:
			var ne: int = maxi(1, int(ceil(zone_e / STEP)))
			for k in range(1, ne + 1):
				fr.append(f_b + (1.0 - f_b) * float(k) / float(ne))
				flush_cells.append(true)
	var ns: int = fr.size()
	# positions of all samples (without the height of the curb yet)
	var tl: Array = []
	var gap_at := PackedByteArray()
	for i in range(ns):
		var tr := PackedFloat64Array()
		for r in 3:
			tr.append(ts[r] + (te[r] - ts[r]) * float(fr[i]))
		tl.append(tr)
		var offs: Array = _offs(kind, side, sg, tr[0])
		var pa: Vector2 = _pt(kind, c, side, tr[0], offs[0])
		var pd: Vector2 = _pt(kind, c, side, tr[2], offs[2])
		var pm: Vector2 = (pa + pd) * 0.5
		gap_at.append(1 if (kind != 3 and in_gap(pm.x, pm.y)) else 0)
	var smp: Array = []
	for i in range(ns):
		var rise: float = RISE
		for j in [i - 1, i, i + 1]:   # ramp down beside driveways
			if j >= 0 and j < ns and gap_at[j] == 1:
				rise = MIN_RISE
		smp.append(_sample(kind, c, side, sg, tl[i], rise))
	var prev_built: bool = false
	for i in range(1, ns):
		var p: Dictionary = smp[i - 1]
		var q: Dictionary = smp[i]
		var arc0: float = len_a * float(fr[i - 1])
		var arc1: float = len_a * float(fr[i])
		var flush: bool = bool(flush_cells[i - 1])
		var mp: Vector3 = (p["m"] as Vector3)
		var mq: Vector3 = (q["m"] as Vector3)
		if kind != 3 and (gap_at[i - 1] == 1 or gap_at[i] == 1 or in_gap((mp.x + mq.x) * 0.5, (mp.z + mq.z) * 0.5)):
			if prev_built:
				_cap(p, 1.0, flush)   # the previous cell ends here: close it
			prev_built = false
			continue
		_cell(p, q, arc0, arc1, flush)
		if not prev_built:
			if i == 1:
				if bool(cfg["cap_s"]):
					_cap(p, -1.0, flush)
				elif bool(cfg["notch_s"]) and not flush:
					_notch(p, 1.0)
			else:
				_cap(p, -1.0, flush)
		# where a flat (flush) cell meets a sloped one, close the little wedge at the outer edge
		if i >= 2 and prev_built:
			var before: bool = bool(flush_cells[i - 2])
			if before and not flush:
				_notch(p, 1.0)
			elif flush and not before:
				_notch(p, -1.0)
		if i == ns - 1:
			if bool(cfg["cap_e"]):
				_cap(q, 1.0, flush)
			elif bool(cfg["notch_e"]) and not flush:
				_notch(q, -1.0)
		prev_built = true


## One cross-section of a band: t = [t of row a, row c, row d].
func _sample(kind: int, c: float, side: float, sg: float, trow: PackedFloat64Array, rise: float) -> Dictionary:
	var offs: Array = _offs(kind, side, sg, trow[0])
	var pa: Vector2 = _pt(kind, c, side, trow[0], offs[0])
	var pc: Vector2 = _pt(kind, c, side, trow[1], offs[1])
	var pd: Vector2 = _pt(kind, c, side, trow[2], offs[2])
	var ya: float = _y(pa.x, pa.y)
	var yc: float = _y(pc.x, pc.y)
	var yd: float = _y(pd.x, pd.y)
	var out2: Vector2 = pd - pa
	var nout := Vector3(out2.x, 0.0, out2.y).normalized()
	var p2: Vector2 = _pt(kind, c, side, trow[0] + 0.5, offs[0])
	var p1: Vector2 = _pt(kind, c, side, trow[0] - 0.5, offs[0])
	var tg := Vector3(p2.x - p1.x, 0.0, p2.y - p1.y).normalized()
	var pm: Vector2 = (pa + pd) * 0.5
	return {
		"a0": Vector3(pa.x, ya - SINK, pa.y), "a1": Vector3(pa.x, ya + rise, pa.y),
		"c1": Vector3(pc.x, yc + rise, pc.y), "c0": Vector3(pc.x, yc - SINK, pc.y),
		"d0": Vector3(pd.x, yd - SINK, pd.y), "dt": Vector3(pd.x, yd + rise, pd.y),
		"m": Vector3(pm.x, 0.0, pm.y), "n": nout, "t": tg, "rise": rise,
	}


func _chunk(p: Vector3) -> Chunk:
	var k := Vector2i(int(floor(p.x / CHUNK)), int(floor(p.z / CHUNK)))
	if not _chunks.has(k):
		_chunks[k] = Chunk.new()
	return _chunks[k]


## Triangle whose visible side faces out_dir (Godot front faces are clockwise); the tangent frame is for the normal map.
func _tri(a: Vector3, b: Vector3, c: Vector3, out_dir: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, col: Color, tan: Vector3, vdir: Vector3) -> void:
	var n: Vector3 = (b - a).cross(c - a)
	if n.length_squared() < 0.0000001:
		return
	if n.dot(out_dir) > 0.0:
		var tp: Vector3 = b
		b = c
		c = tp
		var tu: Vector2 = ub
		ub = uc
		uc = tu
	else:
		n = -n
	n = n.normalized()
	var w: float = 1.0 if n.cross(tan).dot(vdir) >= 0.0 else -1.0
	var ch: Chunk = _chunk(a)
	ch.v.append(a)
	ch.v.append(b)
	ch.v.append(c)
	for k in 3:
		ch.n.append(n)
		ch.c.append(col)
		ch.t.append(tan.x)
		ch.t.append(tan.y)
		ch.t.append(tan.z)
		ch.t.append(w)
	ch.u.append(ua)
	ch.u.append(ub)
	ch.u.append(uc)


func _quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3, out_dir: Vector3, ua: Vector2, ub: Vector2, uc: Vector2, ud: Vector2, col: Color, tan: Vector3, vdir: Vector3) -> void:
	_tri(a, b, c, out_dir, ua, ub, uc, col, tan, vdir)
	_tri(a, c, d, out_dir, ua, uc, ud, col, tan, vdir)


## One cell between two samples. flush = the walking surface stays flat all the way to the outer row (no slope: the next band continues it).
func _cell(p: Dictionary, q: Dictionary, arc0: float, arc1: float, flush: bool) -> void:
	var u0: float = arc0 * TEX_SCALE
	var u1: float = arc1 * TEX_SCALE
	var up := Vector3.UP
	var tg: Vector3 = p["t"]
	var no: Vector3 = p["n"]
	var vcurb: float = float(p["rise"]) * TEX_SCALE
	var vcurb2: float = float(q["rise"]) * TEX_SCALE
	var v0: float = D0 * TEX_SCALE
	var v1: float = (D1 - CH) * TEX_SCALE
	var v2: float = D1 * TEX_SCALE
	var curb := Color(0.74, 0.74, 0.72)
	var top := Color(1.0, 1.0, 1.0)
	var edge := Color(0.86, 0.86, 0.84)
	# curb face (towards the road)
	_quad(p["a0"], q["a0"], q["a1"], p["a1"], -no, Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, vcurb2), Vector2(u0, vcurb), curb, tg, up)
	# walking surface
	_quad(p["a1"], q["a1"], q["c1"], p["c1"], up, Vector2(u0, v0), Vector2(u1, v0), Vector2(u1, v1), Vector2(u0, v1), top, tg, no)
	if flush:
		_quad(p["c1"], q["c1"], q["dt"], p["dt"], up, Vector2(u0, v1), Vector2(u1, v1), Vector2(u1, v2), Vector2(u0, v2), top, tg, no)
	else:
		# small slope down (below the ground a little: no coplanar edge with the terrain)
		_quad(p["c1"], q["c1"], q["d0"], p["d0"], up + no * 0.6, Vector2(u0, v1), Vector2(u1, v1), Vector2(u1, v2), Vector2(u0, v2), edge, tg, no)


## End face of a run of sidewalk (only where it is higher than 6 cm). dir = +1 faces along the street, -1 against it.
func _cap(s: Dictionary, dir: float, flush: bool) -> void:
	if float(s["rise"]) < 0.06:
		return
	var tg: Vector3 = s["t"]
	var od: Vector3 = tg * dir
	var z := Vector2.ZERO
	var col := Color(0.74, 0.74, 0.72)
	_tri(s["a0"], s["a1"], s["c1"], od, z, Vector2(0.0, 0.06), Vector2(0.9, 0.06), col, tg, Vector3.UP)
	if flush:
		_tri(s["a0"], s["c1"], s["dt"], od, z, Vector2(0.9, 0.06), Vector2(1.2, 0.06), col, tg, Vector3.UP)
		_tri(s["a0"], s["dt"], s["d0"], od, z, Vector2(1.2, 0.06), Vector2(1.2, 0.0), col, tg, Vector3.UP)
	else:
		_tri(s["a0"], s["c1"], s["c0"], od, z, Vector2(0.9, 0.06), Vector2(0.9, 0.0), col, tg, Vector3.UP)
		_tri(s["c0"], s["c1"], s["d0"], od, Vector2(0.9, 0.0), Vector2(0.9, 0.06), Vector2(1.2, 0.0), col, tg, Vector3.UP)


## The wedge under the outer slope where a sloped cell meets a flat surface: one small triangle facing `dir` (along the street).
func _notch(s: Dictionary, dir: float) -> void:
	if float(s["rise"]) < 0.06:
		return
	var tg: Vector3 = s["t"]
	_tri(s["c1"], s["dt"], s["d0"], tg * dir, Vector2.ZERO, Vector2(0.3, 0.0), Vector2(0.3, 0.2), Color(0.86, 0.86, 0.84), tg, Vector3.UP)
