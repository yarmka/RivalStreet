extends Node3D
## تفحيط الدراجة: علامات ودخان وصرير الكفرات (نفس TyreFx / TyreSfx حق السيارات) + احمرار الديسكات.
## يقرأ من MotoBike فقط (slip_f / slip_r / wheels_locked / disc_heat)، فيشتغل لدراجتي ولدراجات اللاعبين الثانيين.

const TyreFxScript = preload("res://vehicles/fx/TyreFx.gd")
const TyreSfxScript = preload("res://vehicles/audio/TyreSfx.gd")

const HEAT_COOL := 0.055        # تبريد الديسك بالثانية
const GLOW_FROM := 0.4          # تحتها ما فيه احمرار
const BURN_SPIN := 45.0         # راديان/ث زيادة للكفر الخلفي وهو يفحط
const SFX_RANGE := 45.0         # م: صرير دراجة لاعب ثاني

var bike: MotoBike
var rig: MotoRig
var _remote := false
var _fx: Node3D                 # ينبني أول مرة يزحط الكفر (ما يأخذ ذاكرة قبلها)
var _sfx: Node
var _discs: Array = [[], []]    # أمامي، خلفي
var _glow: Array[StandardMaterial3D] = []


func setup(moto: MotoBike, moto_rig: MotoRig, remote: bool) -> void:
	bike = moto
	rig = moto_rig
	_remote = remote
	for n in rig.model.find_children("*brake_disc*", "Node3D", true, false):
		var side := 0 if String(n.name).begins_with("front") else 1
		if n is MeshInstance3D:
			(_discs[side] as Array).append(n)
		else:
			(_discs[side] as Array).append_array(n.find_children("*", "MeshInstance3D", true, false))
	for i in 2:
		var m := StandardMaterial3D.new()
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		m.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		_glow.append(m)


func _process(delta: float) -> void:
	if bike == null or not is_instance_valid(bike) or rig == null or not is_instance_valid(rig):
		return
	bike.disc_heat = maxf(0.0, bike.disc_heat - HEAT_COOL * delta)
	var heat := 0.0 if bike.destroyed else bike.disc_heat
	_update_glow(clampf((heat - GLOW_FROM) / (1.0 - GLOW_FROM), 0.0, 1.0))

	var sf := 0.0 if bike.destroyed else bike.slip_f
	var sr := 0.0 if bike.destroyed else bike.slip_r
	# دوران الكفرات المرسوم: مقفلة = ما تدور، تفحيط = الخلفي يدور أسرع
	if bike.wheels_locked:
		var stop := bike.forward_speed * delta / MotoRig.WHEEL_R
		rig.front_spin -= stop
		rig.rear_spin -= stop
	elif bike.throttle > 0.0:
		rig.rear_spin += sr * BURN_SPIN * delta

	if _fx == null:
		if maxf(sf, sr) <= 0.06:
			return
		_build()
	var xf := bike.global_transform
	var front := xf * Vector3(0.0, 0.0, bike.front_z)
	var rear := xf * Vector3(0.0, 0.0, bike.rear_z)
	var up := xf.basis.y.normalized()
	_fx.call("update", delta, [front, front, rear, rear], [up, up, up, up], [sf, 0.0, sr, 0.0],
		[sf > 0.0, false, true, true], maxf(sr, sf), xf.basis)

	var gain := 0.7
	if _remote:
		var cam := get_viewport().get_camera_3d()
		var far := 1.0 if cam == null else clampf(cam.global_position.distance_to(rear) / SFX_RANGE, 0.0, 1.0)
		gain *= (1.0 - far) * (1.0 - far)
	_sfx.set("gain", gain)
	var speed := maxf(absf(bike.forward_speed), maxf(sf, sr) * 6.0)   # تفحيط من الوقوف له صوت أيضاً
	_sfx.call("update", delta, float(_fx.get("mark_level")), speed)


func _build() -> void:
	_fx = TyreFxScript.new()
	_fx.set("mark_w", 0.19)        # كفر دراجة أضيق من السيارة
	_fx.set("smoke_delay", 0.15)   # الدخان يطلع بسرعة: تفحيطة الدعسة قصيرة
	_fx.set("smoke_ramp", 0.6)
	add_child(_fx)
	_sfx = TyreSfxScript.new()
	add_child(_sfx)


func _update_glow(k: float) -> void:
	for i in 2:
		var m := _glow[i]
		if k > 0.0:
			m.albedo_color = Color(1.0, 0.06 + 0.28 * k * k, 0.01, 0.9 * k)
		for mi: Variant in _discs[i]:
			if not is_instance_valid(mi):
				continue
			if k > 0.0 and mi.material_overlay == null:
				mi.material_overlay = m
			elif k <= 0.0 and mi.material_overlay == m:
				mi.material_overlay = null
