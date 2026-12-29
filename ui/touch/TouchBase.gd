extends CanvasLayer
## الثوابت والمتغيرات والإشارات المشتركة

const WeaponDB = preload("res://ui/WeaponDB.gd")
const WeaponWheel = preload("res://ui/WeaponWheel.gd")
const BuildMenu = preload("res://ui/BuildMenu.gd")
const UIKit = preload("res://ui/UIKit.gd")
const Wallet = preload("res://ui/Wallet.gd")

signal button_pressed(id: String)
signal car_repair_pressed   # the repair button of the car settings panel (vehicles/Car.gd answers: charges the wallet, repairs)
signal button_released(id: String)   # fired when the finger leaves a button (used by push-to-talk)
## Emitted when another weapon is equipped from the wheel (id = WeaponDB id, e.g. "akm", "rpg", "fist").
signal weapon_changed(id: String)

## Opacity of the buttons and the minimap (settings screen: "شفافية الأزرار").
@export_range(0.1, 1.0) var ui_alpha: float = 1.0
## Size multiplier of the whole HUD (settings screen: "حجم الأزرار").
@export_range(0.5, 2.0) var ui_scale: float = 1.0:
	set(value):
		if is_equal_approx(ui_scale, value):
			return
		ui_scale = value
		if is_node_ready():
			call("_layout")
@export var safe_area_enabled: bool = true
@export var haptics_enabled: bool = true
@export var force_visible: bool = false
## Not in the reference layout; turn on to get a jump button above the run button.
@export var show_jump_button: bool = false:
	set(value):
		if show_jump_button == value:
			return
		show_jump_button = value
		if is_node_ready() and _canvas != null:
			_canvas.queue_redraw() # the HUD is redrawn on demand now
## Seconds the run button must be held before the player starts sprinting (small response delay).
@export var run_start_delay: float = 0.18
## Two taps on the run button within this time = jump.
@export var double_tap_jump_time: float = 0.35

const REF := Vector2(1600.0, 720.0)
const FILL := Color(0.10, 0.09, 0.09, 0.58)
const FILL_PRESSED := Color(0.20, 0.17, 0.16, 0.78)
const FILL_LIGHT := Color(0.42, 0.40, 0.40, 0.62)
const ICON := Color(0.86, 0.84, 0.83, 0.94)
const JOY_RING := Color(0.45, 0.43, 0.43, 0.55)

# id -> [reference centre, reference radius, anchor]  anchor: "l" left, "r" right, "c" top-centre, "tl" top-left
const BUTTONS := {
	"exit": [Vector2(60, 28), 28.0, "tl"],
	"more": [Vector2(1200, 58), 55.0, "c"],
	"build": [Vector2(536, 58), 55.0, "c"],   # hammer: opens the build menu (ui/BuildMenu.gd listens to button_pressed("build")); walking only
	"chat": [Vector2(666, 58), 55.0, "c"],
	"mic": [Vector2(796, 58), 55.0, "c"],
	"like": [Vector2(930, 58), 55.0, "c"],
	"video": [Vector2(1064, 58), 55.0, "c"],
	"crouch": [Vector2(1178, 622), 75.0, "r"],
	"run": [Vector2(1380, 603), 93.0, "r"],
	"phone": [Vector2(1602, 720), 122.0, "r"],
	"jump": [Vector2(1380, 470), 62.0, "r"],
	"c_settings": [Vector2(178, 44), 46.0, "tl"],   # driving: car settings (top-left, next to the pause button; the list slides out from the left edge)
	"c_enter": [Vector2(1480, 250), 65.0, "r"],   # "get in the car" button: exactly where / how big / what shape the get-out button is
	"d_eye": [Vector2(1330, 250), 65.0, "r"],   # the drone's eye button (appears when the drone is hovering above the player; vehicles/DroneSystem.gd)
	"d_calib": [Vector2(1480, 420), 58.0, "r"],   # drone view with the gyroscope: re-centre the neutral phone angle
	"d_back": [Vector2(1480, 250), 65.0, "r"],   # drone view: back to the player (DroneView.gd listens to button_pressed("d_back"))
	"d_strike": [Vector2(1318, 262), 76.0, "r"],   # drone view: lock the point under the crosshair, the drone attacks it by itself and explodes
	"d_flip": [Vector2(1318, 440), 60.0, "r"],   # drone view: stunt - flip / barrel roll in the stick direction (the camera turns with the drone)
	"d_vision": [Vector2(1160, 262), 54.0, "r"],   # drone view: day -> night vision -> thermal
}
## ── CAR MODE (vehicles/Car.gd calls set_car_mode) ── positions measured 1:1 from the driving reference screenshot (1600x720).
## While in a car the walking controls (stick, run, crouch, jump, weapon band) are hidden. Driving buttons: arrows, pedals, horn,
## view, lights, handbrake. Hold state: car_is_held(id). Taps arrive through button_pressed(id).
const CAR_BUTTONS := {
	"c_left": [Vector2(200, 580), 93.0, "l"],
	"c_right": [Vector2(420, 580), 93.0, "l"],
	"c_brake": [Vector2(1181, 580), 84.0, "r"],
	"c_gas": [Vector2(1400, 572), 93.0, "r"],
	"c_horn": [Vector2(1330, 250), 65.0, "r"],
	"c_getout": [Vector2(1480, 250), 65.0, "r"],   # driving: get out of the car (this was the camera-switch button; the camera is switched by the top-row camera button)
	"c_lights": [Vector2(1320, 400), 70.0, "r"],
	"c_hand": [Vector2(1480, 400), 70.0, "r"],
	"c_back": [Vector2(1180, 250), 58.0, "r"],   # driving: hold = look back (camera swings to the front of the car; vehicles/Car.gd polls car_is_held)
	"c_gup": [Vector2(1165, 410), 58.0, "r"],     # motorcycle only: gear up
	"c_gdown": [Vector2(1035, 472), 58.0, "r"],   # motorcycle only: gear down
	"c_gmode": [Vector2(1035, 345), 46.0, "r"],   # motorcycle only: automatic / manual gearbox
	"c_sig_l": [Vector2(200, 410), 52.0, "l"],   # motorcycle only: left turn signal
	"c_sig_r": [Vector2(420, 410), 52.0, "l"],   # motorcycle only: right turn signal
	"c_aim": [Vector2(1146, 402), 76.0, "r"],   # armored truck only (car_aim_ok): aim / fire the roof machine gun (vehicles/ArmoredTurret.gd polls car_is_held)
}
## ── HELICOPTER HUD (vehicles/Helicopter.gd, active while heli_getout is true) ── measured from the helicopter reference screenshot (1600x720).
## Left stick = pitch (up/down) + turn (left/right); h_up / h_down = climb / descend; h_lights = lights; h_exit = get out; top row always unfolded.
const HELI_BUTTONS := {
	"h_down": [Vector2(1181, 580), 84.0, "r"],
	"h_up": [Vector2(1400, 572), 93.0, "r"],
	"h_lights": [Vector2(1320, 400), 70.0, "r"],
	"h_exit": [Vector2(1480, 260), 65.0, "r"],
	"h_fire": [Vector2(1146, 402), 76.0, "r"],   # FIRE: the helicopter's bullet guns (hold)
}
const HELI_TOP := {"chat": Vector2(800, 58), "mic": Vector2(920, 58), "like": Vector2(1040, 58), "video": Vector2(1160, 58)}
const HELI_IDS := ["exit", "phone", "chat", "mic", "like", "video", "h_down", "h_up", "h_lights", "h_exit", "h_fire"]
## Helicopter settings (the gear button, same drop-down as the cars): one switch per helicopter feature, all ON by default.
## Helicopter.gd reads heli_setting_on(id) - switch a feature OFF to find out which one slows the flight.
const HELI_SETTING_ROWS := []   # the helicopter has no settings list any more (everything stays at its default)
const HELI_SET_COLS := 3
const HELI_CELL_W := 380.0   # reference px
const HELI_CELL_H := 64.0
var heli_settings: Dictionary = {}   # id -> bool (a missing id = ON)
var _heli_alt: int = 0
var _heli_kmh: int = 0
const CAR_LIGHT_IDS := ["c_left", "c_right", "c_brake", "c_gas", "phone"]
## top row in car mode (centre anchored, reference x): chat | mic | radio ("like" slot) | camera ("video" slot)
const CAR_TOP := {"chat": Vector2(798, 58), "mic": Vector2(931, 58), "like": Vector2(1064, 58), "video": Vector2(1200, 58)}
const FILL_CAR := Color(0.0, 0.0, 0.0, 0.48)           # measured from the reference: every button is plain black at 48 % (inside / outside ring = 0.52 on every background)
const FILL_CAR_PRESSED := Color(0.0, 0.0, 0.0, 0.70)
## button id -> icon cut 1:1 out of the driving reference screenshot (ui/icons/car/*.png, white on transparent)
const CAR_ICON_FILES := {"h_lights": "lights", "c_getout": "view", "c_settings": "gear", "chat": "chat", "mic": "mic", "like": "radio", "video": "cam", "c_horn": "horn",
	"c_lights": "lights", "c_hand": "hand", "c_left": "left", "c_right": "right", "c_brake": "brake", "c_gas": "gas", "c_enter": "view"}
var _car_icons: Dictionary = {}
var car_prompt: bool = false
var drone_ready: bool = false   # the FPV drone hovers above the player: the eye button is shown
## ── DRONE VIEW (vehicles/DroneView.gd calls set_drone_mode) ── two-stick FPV layout: LEFT stick = throttle (up/down) + yaw (x),
## RIGHT stick = pitch (up/down) + roll (x). Read drone_left / drone_right (each -1..1, y up = positive).
var drone_mode: bool = false
var drone_gyro: bool = false   # pitch / roll come from the phone's tilt (DroneView.gd): the right stick is not used, a re-centre button is shown
var drone_right: Vector2 = Vector2.ZERO
var drone_strike_active: bool = false   # the attack run is on (DroneView.gd -> set_drone_extras)
var drone_vision_mode: int = 0          # 0 day, 1 night vision, 2 thermal
var drone_aim_hit: bool = false         # the designator laser sees something: the strike button pulses
var drone_track: bool = false           # a heat source is locked by the thermal auto-track: the strike button blinks
var _rs_touch: int = -1
var _rs_home: Vector2 = Vector2.ZERO
var _rs_center: Vector2 = Vector2.ZERO
var _prompt_heli: bool = false   # the get-in button belongs to the helicopter: it wears the helicopter icon (the same one as its get-out button)
var heli_getout: bool = false   # the helicopter (vehicles/Helicopter.gd) shows only the get-out button of the car HUD
var car_mode: bool = false
var car_drive_ui: bool = false
var bike_mode: bool = false   # الدراجة (MotoSystem): نفس أزرار السيارة بدون إعداداتها
var bike_auto: bool = true    # قير الدراجة أوتوماتيك (حرف الزر A / M)
const BIKE_IDS := ["c_gup", "c_gdown", "c_gmode", "c_sig_l", "c_sig_r"]
var _car_kmh: int = 0
var _bike_gear: int = 0   # قير الدراجة المعروض جنب السرعة (0 = N)
## Car settings (the drop-down under the gear button of the top row). Add a row here and it appears in the list; Car.gd reads car_setting_on(id).
const CAR_SETTING_ROWS := [{"id": "awd", "label": "دفع رباعي", "info": "عزم أكثر وتفحيط أقل"}]
## Extra rows for the armored truck only (car_aim_ok): shown under the 4WD row.
const ARMOR_SETTING_ROWS := [{"id": "armor_autotrack", "label": "تتبّع الرشاش التلقائي", "info": "مقفل: الرشاش يصوّب على اللي تشوفه الكاميرا فقط"}]
var car_settings_open: bool = false
## Repair button at the bottom of the car settings panel: repairs the whole car (health, broken parts, windows, tyres) even while driving, costs CAR_REPAIR_PRICE.
const CAR_REPAIR_PRICE := 50
const REPAIR_H := 100.0   # reference px the button block adds to the panel
var _repair_msg: String = ""
var _repair_msg_ok: bool = true
## Car health ring at the top of the car settings panel (vehicles/Car.gd pushes the numbers with set_car_health). From CAR_HP_PULSE hp down the ring turns red and pulses.
const CAR_HP_PULSE := 80.0
const CAR_HP_BURN := 30.0    # at or below this the pulse is faster (the car is on fire: same number as CarDamage.BURN_HP)
const GAUGE_H := 270.0       # reference px the ring block takes under the panel title
var car_hp: float = 600.0
var car_hp_max: float = 600.0
var _car_hp_shown: float = 600.0   # the ring follows car_hp smoothly
var _hp_pulse_t: float = 0.0
var _cs_t: float = 0.0   # 0..1 slide-in of the car settings list
var car_settings: Dictionary = {"awd": false, "armor_autotrack": true}
var car_aim_ok: bool = false   # the car you drive has the turret (armored): the aim button is shown
var car_aim_state: int = 0     # 0 stowed, 1 aiming, 2 firing (colours the aim button)
var car_gunner: bool = false   # you sit beside the driver: only the gun buttons
var car_passenger: bool = false   # you are a passenger (any other seat): only the pause, camera-switch and door buttons (see _active_ids), NO driving / car-setting buttons
var car_awd_ok: bool = true   # set by vehicles/Car.gd: the car you drive has the 4WD switch (the Supra is rear-wheel drive only)
## Buttons that unfold from "more" (order = stagger order, nearest first).
const FOLD_IDS := ["video", "like", "mic", "chat", "build"]


## Same row while driving (no hammer in a vehicle).
const CAR_FOLD_IDS := ["video", "like", "mic", "chat"]
const CAR_MORE_POS := Vector2(1333, 58)

var move_vector: Vector2 = Vector2.ZERO
var run_held: bool = false
## Inside a mining cave the run button turns into a big pickaxe button (hold = keep swinging). Jump / sprint are off there.
const MINE_BTN_SCALE: float = 1.3
const MINE_FULL_COL := Color(1.0, 0.36, 0.30, 0.96)   # the bag is full: red
var _mine_down: bool = false
var sprint_held: bool = false
var look_delta: Vector2 = Vector2.ZERO
var look_scale: float = 1.0   # set by the weapon controller: aim assist slows the look while the crosshair is on a target
var _jump_requested: bool = false
var _crouch_requested: bool = false
var _camera_requested: bool = false
var _joy_touch: int = -1
var _look_touch: int = -1
var _menu_open: bool = false
var _menu_t: float = 0.0
var _run_down: bool = false
var _run_press_at: float = 0.0
var _last_run_tap: float = -10.0
var _jump_via_double_tap: bool = false   # the pending jump request came from the double tap on the run button (= "two presses" for the climb)
var _minimap: Control
var _wheel: CanvasLayer
var _band_touch: int = -1      # الإصبع اللي نزل على مربع السلاح: يفتح العجلة فقط لو رفعه بدون تمرير (ضغطة وحدة)
var _band_from: Vector2 = Vector2.ZERO
var _band_at: int = 0
var _weapon_pending: bool = false
var _btn_touch: Dictionary = {}      # id -> finger index
var _pos: Dictionary = {}            # id -> Vector2 (screen)
var _rad: Dictionary = {}            # id -> float (screen)
var _press_scale: Dictionary = {}
var _view: Vector2 = Vector2(1152.0, 648.0)
var _safe := Rect2()
var _s: float = 1.0
var _joy_home: Vector2 = Vector2.ZERO
var _joy_center: Vector2 = Vector2.ZERO
var _joy_radius: float = 106.0
var _thumb_radius: float = 63.0
var _canvas: Control
var _icons: Dictionary = {}

var _player: Node
var _hp: float = 100.0
var _hp_max: float = 100.0
var _hp_trail: float = 100.0
var _flash: float = 0.0
var _hud_fade: float = 1.0 # 1 = HUD shown, 0 = hidden (while dead)
var _dead: bool = false
## While true every touch is ignored (the pause menu is open). Set it with set_input_blocked().
var input_blocked: bool = false


const HEADER_H := 58.0   # reference px
const ROW_H := 92.0


static var _heli_tex: Texture2D
static var _heli_tex_checked := false
