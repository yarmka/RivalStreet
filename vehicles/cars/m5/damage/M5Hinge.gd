extends RefCounted
## حركة قطع "flap": إذا انكسرت وحدة من المفصلتين تتدلى القطعة من الثانية وتهتز مع السرعة.

static func pose(p: Dictionary, delta: float, spd: float) -> void:
	var anchors: Array = p["anch"]
	var axis := String(p["cfg"]["axis"])
	var box: AABB = p["mbox"]
	var side := signf(box.get_center().x) if absf(box.get_center().x) > 0.2 else 1.0
	var pivot := 0
	var free_end := 1.0   # اتجاه الطرف السايب من المفصلة
	if axis != "top":
		var d0: bool = anchors[0]["dead"]
		var d1: bool = anchors[1]["dead"]
		if d0 == d1:
			return
		pivot = 1 if d0 else 0
		free_end = 1.0 if d0 else -1.0

	# زنبرك مع تخميد: يتأرجح لما تنكسر المفصلة وبعدين يستقر
	var dt := minf(delta, 0.033)
	var ang := float(p["ang"])
	var vel := float(p["vel"])
	if not bool(p["posed"]):
		vel += 3.5
	p["t"] = float(p["t"]) + delta * (4.0 + spd * 0.6)
	var target := 0.55 if axis == "top" else 0.30
	var flutter := sin(float(p["t"]) * 2.1) * clampf(spd * 0.006, 0.0, 0.14)
	vel += ((target - ang) * 35.0 - vel * 4.5) * dt
	ang = clampf(ang + vel * dt, 0.0, 0.7)
	p["ang"] = ang
	p["vel"] = vel
	var a := maxf(ang + flutter, 0.0)

	var turn := Basis.IDENTITY
	if axis == "z":        # رفرف / جنب: ينفتح للخارج ويطيح شوي
		turn = Basis(Vector3.UP, side * free_end * a) * Basis(Vector3.RIGHT, free_end * minf(a, 0.5) * 0.18)
	elif axis == "x":      # سبليتر / دفيوزر: طرف يلامس الأرض
		turn = Basis(Vector3.BACK, -free_end * minf(a, 0.5) * 0.35)
	else:                  # الشبك: معلق من فوق
		turn = Basis(Vector3.RIGHT, -a * signf(box.get_center().z))

	var node: Node3D = p["node"]
	var h: Vector3 = anchors[pivot]["pos"]
	var bn: Basis = (p["to_model"] as Transform3D).basis.orthonormalized()
	var local: Basis = bn.inverse() * turn * bn
	node.transform = (p["rest"] as Transform3D) * Transform3D(Basis.IDENTITY, h) * Transform3D(local, Vector3.ZERO) * Transform3D(Basis.IDENTITY, -h)
	p["posed"] = true
