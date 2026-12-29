class_name PoliceRadio
extends RefCounted
## Police radio chatter: a short text bubble above the speaker's head ("Cover fire!"), and the unit that gets the order answers
## a moment later ("Copy!"). Pure visuals (Label3D), no gameplay depends on it. Called by PoliceDirector.
##   say(node, key)            one unit speaks
##   order(from, to, key)      `from` gives the order, `to` answers
## ARABIC = true writes the lines in Arabic (needs a font with Arabic glyphs in Label3D, so it is off by default).

const ENABLED: bool = true
const ARABIC: bool = false
const LIFE: float = 2.6
const MAX_BUBBLES: int = 5
const HEAR: float = 65.0           # m from the camera: farther units do not show bubbles
const ACK_DELAY: float = 0.9
const HEIGHT_COP: float = 2.35
const HEIGHT_CAR: float = 2.9
const ACKS: Array[String] = ["copy", "onit", "roger"]

const LINES := {   # key: [english, arabic]
	"front": ["Go in from the front!", "ادخل عليه من القدام!"],
	"flank_l": ["Flank left!", "طوّق من اليسار!"],
	"flank_r": ["Flank right!", "طوّق من اليمين!"],
	"rear": ["Cut off his back!", "سدّ عليه من ورا!"],
	"fire": ["Cover fire!", "غطّوا بالنار!"],
	"tyre": ["Shoot out his tyres!", "اضرب الكفرات!"],
	"car_ram": ["Ramming him!", "بصدمه!"],
	"car_flank": ["Pulling alongside!", "بلزمه من الجنب!"],
	"car_intercept": ["Blocking the road ahead!", "بسدّ الطريق قدامه!"],
	"car_pit": ["PIT maneuver, going in!", "بقلبه بالـPIT!"],
	"car_squeeze": ["Boxing him in, slow him down!", "بحصره، بطّئه!"],
	"car_box": ["Surround him!", "طوّقوه!"],
	"car_chase": ["On his tail!", "ورا ورا!"],
	"gunner": ["Lean out and fire!", "طلّع من الشباك ونزّل عليه!"],
	"spotted": ["Suspect spotted!", "شفته! شفته!"],
	"lost": ["Lost him, spread out!", "ضاع! وزّعوا!"],
	"tyres_down": ["Tyres are gone, move in!", "الكفرات راحت، تقدموا!"],
	"copy": ["Copy!", "تمام!"],
	"onit": ["On it!", "ابشر!"],
	"roger": ["Roger!", "علم!"],
}


static func say(who: Node3D, key: String) -> void:
	if not ENABLED or who == null or not is_instance_valid(who) or not who.is_inside_tree() or not LINES.has(key):
		return
	var cam: Camera3D = who.get_viewport().get_camera_3d()
	if cam != null and cam.global_position.distance_to(who.global_position) > HEAR:
		return
	var old: Node = who.get_node_or_null("RadioBubble")
	if old != null:
		old.queue_free()
		old.name = "RadioBubble_old"
	if who.get_tree().get_nodes_in_group("radio_bubble").size() >= MAX_BUBBLES:
		return
	var l := Label3D.new()
	l.name = "RadioBubble"
	l.text = String((LINES[key] as Array)[1 if ARABIC else 0])
	if ARABIC:
		l.language = "ar"
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.shaded = false
	l.double_sided = true
	l.fixed_size = false
	l.pixel_size = 0.0042
	l.font_size = 30
	l.outline_size = 10
	l.outline_modulate = Color(0.0, 0.0, 0.0, 0.9)
	l.modulate = Color(1.0, 0.92, 0.35, 1.0)
	l.position = Vector3(0.0, HEIGHT_CAR if who is PoliceVehicle else HEIGHT_COP, 0.0)
	l.add_to_group("radio_bubble")
	who.add_child(l)
	var tw: Tween = l.create_tween()
	tw.tween_interval(LIFE - 0.4)
	tw.tween_property(l, "modulate:a", 0.0, 0.4)
	tw.tween_callback(l.queue_free)


## `from` gives the order `key`; `to` answers with a short acknowledgement ACK_DELAY s later.
static func order(from: Node3D, to: Node3D, key: String) -> void:
	say(from, key)
	if to == null or not is_instance_valid(to) or to == from or not to.is_inside_tree():
		return
	var ack: String = ACKS[randi() % ACKS.size()]
	to.get_tree().create_timer(ACK_DELAY + randf_range(0.0, 0.4)).timeout.connect(_ack.bind(to, ack))


static func _ack(who: Variant, key: String) -> void:
	if who != null and is_instance_valid(who):
		say(who as Node3D, key)
