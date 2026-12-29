extends RefCounted
## منسق ضرر M5: يوصل CarDamage (العام) بأنظمة M5 الخاصة. كل نظام في ملفه:
##   ../m5_damage.gd  جدول القطع ومفاصلها
##   M5Hinge.gd       تدلي القطع من المفاصل
##   M5LampBreak.gd   تكسير اللمبات وإطفاؤها
##   M5PaintScrape.gd قشط الدهان للأبيض

const LampBreak := preload("res://vehicles/cars/m5/damage/M5LampBreak.gd")
const PaintScrape := preload("res://vehicles/cars/m5/damage/M5PaintScrape.gd")

var lamps := LampBreak.new()
var paint := PaintScrape.new()
var _model: Node3D


func setup(car: Node3D, model: Node3D) -> void:
	_model = model
	lamps.setup(car, model)
	paint.setup(model)


func on_hit(world_pos: Vector3, dir: Vector3, force: float) -> void:
	if not is_instance_valid(_model):
		return
	var point := _model.global_transform.affine_inverse() * world_pos
	lamps.on_hit(point, world_pos, dir, force)
	paint.add_hit(point, force)


## لما تطير قطعة أم (صدام) تعتبر القطع اللي عليها (سبليتر، شبك) طارت معها
func on_detach(part: Dictionary, parts: Array) -> void:
	var node: Node = part["node"]
	for q in parts:
		if q != part and node.is_ancestor_of(q["node"]):
			q["gone"] = true


func repair() -> void:
	lamps.repair()
	paint.clear()
